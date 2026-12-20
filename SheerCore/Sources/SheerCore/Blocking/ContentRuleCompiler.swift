import Foundation

/// One WebKit content-blocker rule, as it appears in the JSON WKContentRuleListStore compiles.
public struct WebKitRule: Encodable, Equatable, Sendable {
    public struct Trigger: Encodable, Equatable, Sendable {
        public var urlFilter: String
        public var urlFilterIsCaseSensitive: Bool?
        public var ifDomain: [String]?
        public var unlessDomain: [String]?
        public var resourceType: [String]?
        public var loadType: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
            case resourceType = "resource-type"
            case loadType = "load-type"
        }
    }

    public struct Action: Encodable, Equatable, Sendable {
        public var type: String
        public var selector: String?
    }

    public var trigger: Trigger
    public var action: Action
}

public struct CompileStats: Equatable, Sendable, CustomStringConvertible {
    public var lines = 0
    public var converted = 0
    public var badfiltered = 0
    public var skipped: [SkipReason: Int] = [:]
    public var rulesEmitted = 0
    public var chunks = 0

    public var skippedTotal: Int { skipped.values.reduce(0, +) }

    public var description: String {
        var s = "\(lines) filters → \(converted) converted, \(skippedTotal) skipped, \(badfiltered) badfiltered; "
        s += "\(rulesEmitted) WebKit rules in \(chunks) list(s)"
        for reason in SkipReason.allCases {
            if let n = skipped[reason] { s += "\n  skipped \(n): \(reason.rawValue)" }
        }
        return s
    }
}

public struct CompiledRuleSet: Sendable {
    /// One JSON array per WKContentRuleList, each at most `maxRulesPerList` rules.
    public var chunks: [String]
    public var stats: CompileStats
}

/// Compiles Adblock-syntax filter lists into WebKit content-blocker JSON.
///
/// Rule order matters in WebKit: `ignore-previous-rules` only cancels rules above it,
/// and only within the same list. So the output is laid out in sections:
///
///   1. generic element hiding        (`##sel`)
///   2. generichide exceptions         (`@@||site^$generichide`)
///   3. site-specific element hiding  (`site##sel`)
///   4. elemhide exceptions            (`@@||site^$elemhide`)
///   5. network blocking
///   6. network exceptions             (`@@||cdn.site^`)
///   7. site-wide exceptions           (`@@||site^$document`)
///   8. `$important` blocking, which wins over exceptions
///
/// When a list exceeds the per-list cap, blocking rules are split across chunks and every
/// chunk repeats all exception rules, so splitting never changes what gets blocked.
public struct ContentRuleCompiler: Sendable {
    /// Apple engineer statement (developer forums thread 734111): "The maximum is 150,000."
    public static let webKitRuleLimit = 150_000

    public var maxRulesPerList: Int
    /// Selectors joined per css-display-none rule. Grouping is much faster in WebKit, but one
    /// selector WebKit can't parse invalidates its whole group, so groups stay modest.
    public var selectorsPerRule: Int

    public init(maxRulesPerList: Int = ContentRuleCompiler.webKitRuleLimit, selectorsPerRule: Int = 64) {
        precondition(maxRulesPerList > 0 && selectorsPerRule > 0)
        self.maxRulesPerList = maxRulesPerList
        self.selectorsPerRule = selectorsPerRule
    }

    private enum Section: Int, CaseIterable {
        case genericHide, genericHideExceptions, specificHide, elemHideExceptions,
             block, allow, allowDocument, important

        var isException: Bool {
            switch self {
            case .genericHideExceptions, .elemHideExceptions, .allow, .allowDocument: true
            default: false
            }
        }
    }

    public func compile(_ text: String) throws -> CompiledRuleSet {
        var stats = CompileStats()
        var parsed: [(line: String, filter: ParsedFilter)] = []
        var badfilters: Set<String> = []

        text.enumerateLines { line, _ in
            guard let result = FilterParser.parse(line) else { return }
            stats.lines += 1
            switch result {
            case .success(.badfilter(let original)): badfilters.insert(original)
            case .success(let filter): parsed.append((line.trimmingCharacters(in: .whitespaces), filter))
            case .failure(let reason): stats.skipped[reason, default: 0] += 1
            }
        }

        var sections: [Section: [WebKitRule]] = [:]
        var genericSelectors: [String] = []
        var genericExceptions: [String: [String]] = [:]   // selector → domains where it must not apply
        var specific: [String: (ifDomains: [String], unlessDomains: [String], selectors: [String])] = [:]
        var specificOrder: [String] = []

        for (line, filter) in parsed {
            if badfilters.contains(line) { stats.badfiltered += 1; continue }
            stats.converted += 1
            switch filter {
            case .badfilter:
                break
            case .cosmetic(let c) where c.isException:
                for domain in c.ifDomains { genericExceptions[c.selector, default: []].append(domain) }
            case .cosmetic(let c) where c.ifDomains.isEmpty && c.unlessDomains.isEmpty:
                genericSelectors.append(c.selector)
            case .cosmetic(let c):
                let key = c.ifDomains.joined(separator: ",") + "|" + c.unlessDomains.joined(separator: ",")
                if specific[key] == nil {
                    specific[key] = (c.ifDomains, c.unlessDomains, [])
                    specificOrder.append(key)
                }
                specific[key]!.selectors.append(c.selector)
            case .network(let n):
                let section: Section = switch n.kind {
                case .block: .block
                case .blockImportant: .important
                case .allow: .allow
                case .allowDocument: .allowDocument
                case .allowElemHide: .elemHideExceptions
                case .allowGenericHide: .genericHideExceptions
                }
                sections[section, default: []].append(rule(for: n))
            }
        }

        // Generic selectors that have #@# exceptions get their own rule with unless-domain;
        // the rest are grouped.
        var grouped: [String] = []
        var seen: Set<String> = []
        for selector in genericSelectors where seen.insert(selector).inserted {
            if let domains = genericExceptions[selector] {
                sections[.genericHide, default: []].append(hideRule([selector], ifDomains: [], unlessDomains: domains))
            } else {
                grouped.append(selector)
            }
        }
        for batch in grouped.chunked(selectorsPerRule) {
            sections[.genericHide, default: []].append(hideRule(batch, ifDomains: [], unlessDomains: []))
        }
        for key in specificOrder {
            let group = specific[key]!
            for batch in group.selectors.chunked(selectorsPerRule) {
                sections[.specificHide, default: []].append(hideRule(batch, ifDomains: group.ifDomains, unlessDomains: group.unlessDomains))
            }
        }

        let chunks = try layout(sections)
        stats.chunks = chunks.count
        stats.rulesEmitted = chunks.reduce(0) { $0 + $1.count }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = try chunks.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        return CompiledRuleSet(chunks: json, stats: stats)
    }

    private func layout(_ sections: [Section: [WebKitRule]]) throws -> [[WebKitRule]] {
        let exceptionCount = Section.allCases.filter(\.isException).reduce(0) { $0 + (sections[$1]?.count ?? 0) }
        let budget = maxRulesPerList - exceptionCount
        guard budget > 0 else { throw CompileError.tooManyExceptions(exceptionCount, limit: maxRulesPerList) }

        // Assign every blocking rule to a chunk, in order (mutated in place: no copies).
        var assigned: [[Section: [WebKitRule]]] = [[:]]
        var used = 0
        for section in Section.allCases where !section.isException {
            for rule in sections[section] ?? [] {
                if used == budget { assigned.append([:]); used = 0 }
                assigned[assigned.count - 1][section, default: []].append(rule)
                used += 1
            }
        }
        var chunks: [[WebKitRule]] = []
        for blocking in assigned {
            var chunk: [WebKitRule] = []
            for section in Section.allCases {
                chunk += section.isException ? (sections[section] ?? []) : (blocking[section] ?? [])
            }
            // WebKit rejects an empty list.
            if !chunk.isEmpty { chunks.append(chunk) }
        }
        return chunks
    }

    private func rule(for n: NetworkFilter) -> WebKitRule {
        let action: String = switch n.kind {
        case .block, .blockImportant: "block"
        default: "ignore-previous-rules"
        }
        return WebKitRule(
            trigger: .init(
                urlFilter: n.urlFilter,
                urlFilterIsCaseSensitive: n.caseSensitive ? true : nil,
                ifDomain: n.ifDomains.isEmpty ? nil : n.ifDomains.map { "*" + $0 },
                unlessDomain: n.unlessDomains.isEmpty ? nil : n.unlessDomains.map { "*" + $0 },
                resourceType: n.resourceTypes == Set(ResourceType.allCases) ? nil : n.resourceTypes.sorted().map(\.rawValue),
                loadType: n.loadType.map { [$0.rawValue] }),
            action: .init(type: action, selector: nil))
    }

    private func hideRule(_ selectors: [String], ifDomains: [String], unlessDomains: [String]) -> WebKitRule {
        WebKitRule(
            trigger: .init(
                urlFilter: ".*",
                ifDomain: ifDomains.isEmpty ? nil : ifDomains.map { "*" + $0 },
                unlessDomain: (ifDomains.isEmpty && !unlessDomains.isEmpty) ? unlessDomains.map { "*" + $0 } : nil),
            action: .init(type: "css-display-none", selector: selectors.joined(separator: ", ")))
    }

    public enum CompileError: Error, Equatable {
        case tooManyExceptions(Int, limit: Int)
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
