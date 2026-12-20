import Foundation

/// The whole user-facing configuration: one JSON5 file (`config.json5` in the app's
/// Files folder). JSON5 means comments, trailing commas and unquoted keys are fine.
/// Every key is optional: a missing key takes its default, so a config can be as short as `{}`.
public struct PhaineinConfig: Equatable, Sendable {
    public var search = Search()
    public var blocking = Blocking()
    public var layout = Layout()
    public var session = Session()
    public var haptics = true
    /// Per-site overrides, keyed by host (`example.com` also covers `*.example.com`).
    public var sites: [String: SiteSettings] = [:]

    public init() {}

    public struct Search: Equatable, Sendable {
        /// A key of `engines` or a built-in engine (duckduckgo, google, kagi, bing, startpage, brave, ecosia).
        public var engine = "duckduckgo"
        /// Extra engines: name → URL template with `%s`.
        public var engines: [String: String] = [:]
        /// Address-field shortcuts: `w swift` searches with keyword `w`. Value: engine name or template.
        public var keywords: [String: String] = ["w": "https://en.wikipedia.org/wiki/Special:Search?search=%s"]
    }

    public struct Blocking: Equatable, Sendable {
        public var enabled = true
        public var lists: [FilterListSource] = FilterListSource.defaults
        public var updateEveryDays = 7
    }

    public struct Layout: Equatable, Sendable {
        public var outer = Outer()
        public var inner = Inner()

        /// Closed (compact width): the single summon handle.
        public struct Outer: Equatable, Sendable {
            public var handleSide: Side = .trailing
            public var fadeWhileScrolling = true
        }

        /// Open (regular width): the vertical control strip.
        public struct Inner: Equatable, Sendable {
            /// `system` follows the system's vertical-bar edge (UITraitCollection.verticalBarEdge).
            public var stripEdge: StripEdge = .trailing
            public var autoHide = true
        }
    }

    public struct Session: Equatable, Sendable {
        public var restore = true
    }

    public enum Side: String, Codable, Sendable, CaseIterable { case leading, trailing }
    public enum StripEdge: String, Codable, Sendable, CaseIterable { case leading, trailing, system }

    // MARK: Derived

    public func searchEngine() -> SearchEngine {
        resolveEngine(search.engine) ?? SearchEngine.builtIn["duckduckgo"]!
    }

    public func keywordEngines() -> [String: SearchEngine] {
        search.keywords.reduce(into: [:]) { result, pair in
            if let engine = resolveEngine(pair.value) { result[pair.key.lowercased()] = engine }
        }
    }

    public func inputClassifier() -> InputClassifier {
        InputClassifier(defaultEngine: searchEngine(), keywords: keywordEngines())
    }

    private func resolveEngine(_ nameOrTemplate: String) -> SearchEngine? {
        if nameOrTemplate.contains("%s") { return SearchEngine(name: nameOrTemplate, template: nameOrTemplate) }
        let key = nameOrTemplate.lowercased()
        if let template = search.engines[key] ?? search.engines[nameOrTemplate] { return SearchEngine(name: nameOrTemplate, template: template) }
        return SearchEngine.builtIn[key]
    }
}

public struct SiteSettings: Equatable, Sendable, Codable {
    /// nil = follow the global setting.
    public var blocking: Bool?

    public init(blocking: Bool? = nil) { self.blocking = blocking }
    var isEmpty: Bool { blocking == nil }
}

public struct FilterListSource: Equatable, Sendable, Codable {
    public var id: String
    public var url: String
    public var enabled: Bool

    public init(id: String, url: String, enabled: Bool = true) {
        self.id = id
        self.url = url
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey { case id, url, enabled }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    public static let defaults: [FilterListSource] = [
        .init(id: "easylist", url: "https://easylist.to/easylist/easylist.txt"),
        .init(id: "easyprivacy", url: "https://easylist.to/easylist/easyprivacy.txt"),
    ]
}

// MARK: - Site lookup

extension PhaineinConfig {
    /// Normalized key for a host: lowercased, without a leading `www.`.
    public static func siteKey(for host: String) -> String {
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// The most specific site entry that covers `host` (`a.b.example.com` → `b.example.com` → `example.com`).
    public func siteSettings(for host: String) -> SiteSettings {
        var candidate = Self.siteKey(for: host)
        while true {
            if let s = sites[candidate] { return s }
            guard let dot = candidate.firstIndex(of: ".") else { return SiteSettings() }
            candidate = String(candidate[candidate.index(after: dot)...])
            if !candidate.contains(".") { return SiteSettings() } // don't match bare TLDs
        }
    }

    public func isBlockingEnabled(forHost host: String?) -> Bool {
        guard blocking.enabled else { return false }
        guard let host else { return true }
        return siteSettings(for: host).blocking ?? true
    }

    public mutating func setBlocking(_ enabled: Bool, forHost host: String) {
        let key = Self.siteKey(for: host)
        var s = sites[key] ?? SiteSettings()
        // Back to the default? Drop the override rather than storing noise.
        s.blocking = (enabled == blocking.enabled) ? nil : enabled
        sites[key] = s.isEmpty ? nil : s
    }
}

// MARK: - Decoding (every key optional)

extension PhaineinConfig: Codable {
    enum CodingKeys: String, CodingKey { case search, blocking, layout, session, haptics, sites }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        search = try c.decodeIfPresent(Search.self, forKey: .search) ?? search
        blocking = try c.decodeIfPresent(Blocking.self, forKey: .blocking) ?? blocking
        layout = try c.decodeIfPresent(Layout.self, forKey: .layout) ?? layout
        session = try c.decodeIfPresent(Session.self, forKey: .session) ?? session
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? haptics
        sites = try c.decodeIfPresent([String: SiteSettings].self, forKey: .sites) ?? sites
        sites = Dictionary(sites.map { (Self.siteKey(for: $0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
    }
}

extension PhaineinConfig.Search: Codable {
    enum CodingKeys: String, CodingKey { case engine, engines, keywords }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = try c.decodeIfPresent(String.self, forKey: .engine) ?? engine
        engines = try c.decodeIfPresent([String: String].self, forKey: .engines) ?? engines
        keywords = try c.decodeIfPresent([String: String].self, forKey: .keywords) ?? keywords
    }
}

extension PhaineinConfig.Blocking: Codable {
    enum CodingKeys: String, CodingKey { case enabled, lists, updateEveryDays }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        lists = try c.decodeIfPresent([FilterListSource].self, forKey: .lists) ?? lists
        updateEveryDays = max(1, try c.decodeIfPresent(Int.self, forKey: .updateEveryDays) ?? updateEveryDays)
    }
}

extension PhaineinConfig.Layout: Codable {
    enum CodingKeys: String, CodingKey { case outer, inner }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outer = try c.decodeIfPresent(Outer.self, forKey: .outer) ?? outer
        inner = try c.decodeIfPresent(Inner.self, forKey: .inner) ?? inner
    }
}

extension PhaineinConfig.Layout.Outer: Codable {
    enum CodingKeys: String, CodingKey { case handleSide, fadeWhileScrolling }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handleSide = try c.decodeIfPresent(PhaineinConfig.Side.self, forKey: .handleSide) ?? handleSide
        fadeWhileScrolling = try c.decodeIfPresent(Bool.self, forKey: .fadeWhileScrolling) ?? fadeWhileScrolling
    }
}

extension PhaineinConfig.Layout.Inner: Codable {
    enum CodingKeys: String, CodingKey { case stripEdge, autoHide }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stripEdge = try c.decodeIfPresent(PhaineinConfig.StripEdge.self, forKey: .stripEdge) ?? stripEdge
        autoHide = try c.decodeIfPresent(Bool.self, forKey: .autoHide) ?? autoHide
    }
}

extension PhaineinConfig.Session: Codable {
    enum CodingKeys: String, CodingKey { case restore }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restore = try c.decodeIfPresent(Bool.self, forKey: .restore) ?? restore
    }
}
