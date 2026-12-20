import Foundation
import WebKit
import PhaineinCore

/// Downloads Adblock-syntax filter lists, compiles them with PhaineinCore into WebKit
/// JSON, and hands the JSON to WKContentRuleListStore, which compiles it to bytecode
/// and keeps it on disk. After that, launching only *looks up* the stored lists.
///
/// Per-site toggling never recompiles anything: a tab simply attaches or detaches the
/// rule lists on its WKUserContentController before the page's main-frame load.
/// (WebKit's `ignore-previous-rules` only works within one list, so an allowlist in a
/// separate list could not override EasyList anyway.)
@MainActor
final class ContentBlocker {
    enum Status: Equatable {
        case idle
        case updating(String)
        case failed(String)
    }

    struct ListMeta: Codable {
        var updated: Date
        var etag: String?
        var identifiers: [String]
        var summary: String
        var rules: Int
    }

    private(set) var ruleLists: [WKContentRuleList] = []
    private(set) var status: Status = .idle
    private var meta: [String: ListMeta] = [:]
    private let metadataURL: URL
    private let store: WKContentRuleListStore = .default()
    private var updating = false

    init(metadataURL: URL) {
        self.metadataURL = metadataURL
        if let data = try? Data(contentsOf: metadataURL),
           let decoded = try? JSONDecoder().decode([String: ListMeta].self, from: data) {
            meta = decoded
        }
    }

    var totalRules: Int { meta.values.reduce(0) { $0 + $1.rules } }
    var lastUpdated: Date? { meta.values.map(\.updated).min() }

    var summary: String {
        switch status {
        case .updating(let what): return "Updating \(what)…"
        case .failed(let why): return "Update failed: \(why)"
        case .idle:
            guard totalRules > 0 else { return "No filter lists yet" }
            let rules = totalRules.formatted(.number.notation(.compactName))
            let when = lastUpdated.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? ""
            return "\(rules) rules · updated \(when)"
        }
    }

    func loadCompiled() async {
        let signpost = Perf.begin("blocker.lookup")
        var lists: [WKContentRuleList] = []
        for id in meta.values.flatMap(\.identifiers).sorted() {
            if let list = await lookUp(id) {
                lists.append(list)
            }
        }
        ruleLists = lists
        Perf.end(signpost)
    }

    /// The completion-handler API, wrapped: the iOS 27.1 SDK has no async variant of lookup.
    private func lookUp(_ identifier: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    /// Re-downloads lists that are stale (or all of them with `force`) and drops lists
    /// that are no longer in the config.
    func update(_ settings: PhaineinConfig.Blocking, force: Bool) async {
        guard !updating else { return }
        updating = true
        defer { updating = false }

        let wanted = settings.lists.filter(\.enabled)
        let maxAge = TimeInterval(settings.updateEveryDays) * 86_400
        var changed = false

        for source in wanted {
            let current = meta[source.id]
            let stale = current.map { Date().timeIntervalSince($0.updated) > maxAge } ?? true
            guard force || stale else { continue }
            status = .updating(source.id)
            do {
                try await refresh(source, previous: current)
                changed = true
            } catch {
                status = .failed("\(source.id): \(error.localizedDescription)")
                return
            }
        }

        let wantedIDs = Set(wanted.map(\.id))
        for (id, old) in meta where !wantedIDs.contains(id) {
            for identifier in old.identifiers { try? await store.removeContentRuleList(forIdentifier: identifier) }
            meta[id] = nil
            changed = true
        }

        status = .idle
        if changed {
            saveMeta()
            await loadCompiled()
        }
    }

    private func refresh(_ source: FilterListSource, previous: ListMeta?) async throws {
        guard let url = URL(string: source.url) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        if let etag = previous?.etag, !(previous?.identifiers.isEmpty ?? true) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if http?.statusCode == 304, var unchanged = previous {
            unchanged.updated = Date()
            meta[source.id] = unchanged
            return
        }
        guard let http, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }

        // PhaineinCore's part runs off the main thread; it's pure Swift.
        let text = String(decoding: data, as: UTF8.self)
        let signpost = Perf.begin("blocker.convert")
        let compiled = try await Task.detached(priority: .utility) {
            try ContentRuleCompiler().compile(text)
        }.value
        Perf.end(signpost)

        // WebKit's part: JSON → bytecode, stored on disk by the store.
        let wkSignpost = Perf.begin("blocker.webkitCompile")
        var identifiers: [String] = []
        for (index, json) in compiled.chunks.enumerated() {
            let identifier = "\(source.id)-\(index)"
            let _: WKContentRuleList? = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
            identifiers.append(identifier)
        }
        Perf.end(wkSignpost)

        for stale in (previous?.identifiers ?? []) where !identifiers.contains(stale) {
            try? await store.removeContentRuleList(forIdentifier: stale)
        }
        meta[source.id] = ListMeta(
            updated: Date(), etag: http.value(forHTTPHeaderField: "ETag"), identifiers: identifiers,
            summary: compiled.stats.description, rules: compiled.stats.rulesEmitted)
    }

    private func saveMeta() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(meta).write(to: metadataURL, options: .atomic)
    }

    /// Attach or detach every list. Takes effect for loads that start afterwards.
    func apply(to controller: WKUserContentController, enabled: Bool) {
        controller.removeAllContentRuleLists()
        guard enabled else { return }
        for list in ruleLists { controller.add(list) }
    }
}
