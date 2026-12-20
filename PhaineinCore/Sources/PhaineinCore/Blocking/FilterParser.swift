import Foundation

/// WebKit content-blocker resource types (the `resource-type` trigger field).
public enum ResourceType: String, CaseIterable, Codable, Sendable, Comparable {
    case topDocument = "top-document"
    case childDocument = "child-document"
    case image
    case styleSheet = "style-sheet"
    case script
    case font
    case media
    case svgDocument = "svg-document"
    case popup
    case ping
    case fetch
    case websocket
    case other

    /// What an Adblock rule with no type options applies to: every subresource,
    /// but not the page you navigate to and not popups (Adblock Plus semantics).
    public static let subresources: Set<ResourceType> = Set(allCases).subtracting([.topDocument, .popup])

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Why a filter line was not converted. Counted so the settings screen (and the CLI)
/// can say exactly what a list lost in translation.
public enum SkipReason: String, CaseIterable, Sendable, Error {
    case regexRule = "regex rule"
    case unsupportedOption = "unsupported option"
    case unsupportedCosmetic = "extended/scriptlet cosmetic"
    case nonASCII = "non-ASCII"
    case tooBroad = "matches everything"
    case unsupportedPattern = "pattern WebKit can't express"
    case malformed = "malformed"
}

public struct NetworkFilter: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case block
        case blockImportant
        case allow          // @@ exception for matching requests
        case allowDocument  // @@...$document: disable everything on the site
        case allowElemHide  // @@...$elemhide: disable all cosmetic rules on the site
        case allowGenericHide // @@...$generichide: disable generic cosmetic rules on the site
    }

    public var kind: Kind
    /// WebKit url-filter regex.
    public var urlFilter: String
    public var caseSensitive: Bool
    public var resourceTypes: Set<ResourceType>
    public var loadType: LoadType?
    public var ifDomains: [String]
    public var unlessDomains: [String]

    public enum LoadType: String, Sendable { case firstParty = "first-party", thirdParty = "third-party" }
}

public struct CosmeticFilter: Equatable, Sendable {
    public var selector: String
    public var ifDomains: [String]
    public var unlessDomains: [String]
    public var isException: Bool
}

public enum ParsedFilter: Equatable, Sendable {
    case network(NetworkFilter)
    case cosmetic(CosmeticFilter)
    /// `$badfilter`: cancels the identical rule without this option.
    case badfilter(String)
}

/// Parses Adblock Plus / uBlock Origin filter syntax (EasyList, EasyPrivacy) into
/// the subset WebKit's content blockers can express. Anything it cannot express
/// faithfully is skipped with a reason, never approximated into overblocking.
public enum FilterParser {
    /// Returns nil for blank lines, comments and headers.
    public static func parse(_ rawLine: String) -> Result<ParsedFilter, SkipReason>? {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") { return nil }
        if line.hasPrefix("#") && !line.hasPrefix("##") && !line.hasPrefix("#@#") && !line.hasPrefix("#?#") { return nil }

        if let cosmetic = parseCosmetic(line) { return cosmetic }
        return parseNetwork(line)
    }

    // MARK: Cosmetic

    static let cosmeticSeparators: [(String, Bool)] = [("#@#", true), ("##", false)]
    static let extendedSeparators = ["#?#", "#$#", "#@$#", "#@?#", "#%#", "#@%#", "$$", "$@$", "##^", "##+js", "#@#+js"]
    static let unsupportedPseudo = [
        ":-abp-", ":has-text(", ":contains(", ":xpath(", ":upward(", ":remove(", ":style(", ":matches-css",
        ":min-text-length(", ":watch-attr(", ":others(", ":if(", ":if-not(", ":matches-path(", ":matches-attr(",
        ":matches-prop(", ":nth-ancestor(", ":remove-attr(", ":remove-class(", ":-ext-",
    ]

    static func parseCosmetic(_ line: String) -> Result<ParsedFilter, SkipReason>? {
        for sep in extendedSeparators where line.contains(sep) {
            // `$$` and `$@$` only mean HTML filtering when they start the rule body;
            // network rules legitimately contain `$`.
            if sep.hasPrefix("$") {
                if let r = line.range(of: sep), !line[..<r.lowerBound].contains("/") { return .failure(.unsupportedCosmetic) }
                continue
            }
            return .failure(.unsupportedCosmetic)
        }
        for (sep, isException) in cosmeticSeparators {
            guard let range = line.range(of: sep) else { continue }
            let domainPart = line[..<range.lowerBound]
            let selector = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if selector.isEmpty { return .failure(.malformed) }
            if !selector.allSatisfy(\.isASCII) { return .failure(.nonASCII) }
            if unsupportedPseudo.contains(where: selector.contains) { return .failure(.unsupportedCosmetic) }
            guard let domains = parseDomainList(domainPart, separator: ",") else { return .failure(.nonASCII) }
            if domainPart.isEmpty == false && domains.include.isEmpty && domains.exclude.isEmpty {
                return .failure(.unsupportedPattern) // only wildcard-TLD domains like `example.*`
            }
            if isException && domains.include.isEmpty { return .failure(.tooBroad) }
            return .success(.cosmetic(CosmeticFilter(
                selector: selector, ifDomains: domains.include, unlessDomains: domains.exclude, isException: isException)))
        }
        return nil
    }

    /// Parses `a.com,~b.com` (cosmetic) or `a.com|~b.com` (network `domain=`).
    /// Returns nil if any domain is non-ASCII. Entries WebKit can't express
    /// (`example.*`, regex domains) are dropped.
    static func parseDomainList(_ text: Substring, separator: Character) -> (include: [String], exclude: [String])? {
        var include: [String] = [], exclude: [String] = []
        for raw in text.split(separator: separator) {
            var entry = raw.trimmingCharacters(in: .whitespaces).lowercased()
            let negated = entry.hasPrefix("~")
            if negated { entry.removeFirst() }
            if entry.isEmpty { continue }
            guard entry.allSatisfy(\.isASCII) else { return nil }
            if entry.contains("*") || entry.hasPrefix("/") { continue }
            guard entry.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { continue }
            if negated { exclude.append(entry) } else { include.append(entry) }
        }
        return (include, exclude)
    }

    // MARK: Network

    static let typeOptions: [String: Set<ResourceType>] = [
        "script": [.script], "image": [.image], "stylesheet": [.styleSheet], "css": [.styleSheet],
        "font": [.font], "media": [.media], "object": [.other], "xmlhttprequest": [.fetch], "xhr": [.fetch],
        "subdocument": [.childDocument], "frame": [.childDocument], "websocket": [.websocket], "ping": [.ping],
        "beacon": [.ping], "other": [.other], "popup": [.popup], "document": [.topDocument], "doc": [.topDocument],
        "svg": [.svgDocument],
    ]
    /// Options that change what a rule does in ways WebKit can't do; the rule is skipped.
    static let unsupportedOptions: Set<String> = [
        "csp", "redirect", "redirect-rule", "removeparam", "queryprune", "rewrite", "replace", "header", "permissions",
        "urltransform", "uritransform", "denyallow", "to", "genericblock", "sitekey", "webrtc", "inline-script",
        "inline-font", "empty", "mp4", "cookie", "stealth", "jsonprune", "hls", "network", "app", "method",
        "urlskip", "strict1p", "strict3p", "ipaddress", "reason",
    ]

    static func parseNetwork(_ line: String) -> Result<ParsedFilter, SkipReason> {
        var body = line
        var isException = false
        if body.hasPrefix("@@") { isException = true; body.removeFirst(2) }

        // Options start at the last `$` that isn't part of a regex rule.
        var optionText = ""
        if let dollar = body.lastIndex(of: "$"), !(body.hasPrefix("/") && body[body.index(after: dollar)...].contains("/")) {
            optionText = String(body[body.index(after: dollar)...])
            body = String(body[..<dollar])
        }

        var included: Set<ResourceType> = []
        var excluded: Set<ResourceType> = []
        var loadType: NetworkFilter.LoadType?
        var caseSensitive = false
        var important = false
        var domains: (include: [String], exclude: [String]) = ([], [])
        var special: NetworkFilter.Kind?

        if !optionText.isEmpty {
            for rawOption in optionText.split(separator: ",") {
                var option = rawOption.trimmingCharacters(in: .whitespaces).lowercased()
                let negated = option.hasPrefix("~")
                if negated { option.removeFirst() }
                let name = option.split(separator: "=", maxSplits: 1).first.map(String.init) ?? option

                if name == "badfilter" {
                    let original = line
                        .replacingOccurrences(of: ",badfilter", with: "")
                        .replacingOccurrences(of: "$badfilter,", with: "$")
                        .replacingOccurrences(of: "$badfilter", with: "")
                    return .success(.badfilter(original))
                }
                if unsupportedOptions.contains(name) { return .failure(.unsupportedOption) }

                switch name {
                case "third-party", "3p":
                    loadType = negated ? .firstParty : .thirdParty
                case "first-party", "1p":
                    loadType = negated ? .thirdParty : .firstParty
                case "match-case":
                    caseSensitive = !negated
                case "important":
                    important = true
                case "domain", "from":
                    guard let value = option.split(separator: "=", maxSplits: 1).dropFirst().first,
                          let parsed = parseDomainList(value, separator: "|") else { return .failure(.nonASCII) }
                    if parsed.include.isEmpty && parsed.exclude.isEmpty { return .failure(.unsupportedPattern) }
                    domains = parsed
                case "all":
                    included.formUnion(ResourceType.allCases)
                case "elemhide", "ehide":
                    guard isException else { return .failure(.unsupportedOption) }
                    special = .allowElemHide
                case "generichide", "ghide", "shide", "specifichide":
                    guard isException, name != "specifichide", name != "shide" else { return .failure(.unsupportedOption) }
                    special = .allowGenericHide
                default:
                    guard let types = typeOptions[name] else { return .failure(.unsupportedOption) }
                    if isException && types == [.topDocument] && !negated {
                        special = .allowDocument
                    } else if negated {
                        excluded.formUnion(types)
                    } else {
                        included.formUnion(types)
                    }
                }
            }
        }

        if body.count > 1 && body.hasPrefix("/") && body.hasSuffix("/") { return .failure(.regexRule) }
        guard body.allSatisfy(\.isASCII) else { return .failure(.nonASCII) }
        guard let urlFilter = urlFilter(fromPattern: body) else { return .failure(.unsupportedPattern) }

        var types: Set<ResourceType>
        if !included.isEmpty {
            types = included.subtracting(excluded)
        } else {
            types = ResourceType.subresources.subtracting(excluded)
        }
        if types.isEmpty { return .failure(.unsupportedOption) }

        let kind: NetworkFilter.Kind
        if let special {
            kind = special
            types = special == .allowDocument ? Set(ResourceType.allCases) : [.topDocument, .childDocument]
        } else if isException {
            kind = .allow
        } else {
            kind = important ? .blockImportant : .block
        }

        // A rule that matches every URL needs something else to narrow it.
        let unconstrained = urlFilter == ".*" && domains.include.isEmpty && domains.exclude.isEmpty
            && loadType == nil && types == ResourceType.subresources
        if unconstrained && (kind == .block || kind == .blockImportant || kind == .allow) { return .failure(.tooBroad) }

        // `$document`/`$elemhide` exceptions are keyed on the page's domain. `@@||site.com^$document`
        // means "on site.com", so its host becomes the if-domain.
        var ifDomains = domains.include
        var finalFilter = urlFilter
        if kind == .allowDocument || kind == .allowElemHide || kind == .allowGenericHide {
            if ifDomains.isEmpty, let host = anchoredHost(body) { ifDomains = [host] }
            guard !ifDomains.isEmpty else { return .failure(.tooBroad) }
            finalFilter = ".*"
        }

        return .success(.network(NetworkFilter(
            kind: kind, urlFilter: finalFilter, caseSensitive: caseSensitive, resourceTypes: types,
            loadType: loadType, ifDomains: ifDomains,
            unlessDomains: ifDomains.isEmpty ? domains.exclude : [])))
    }

    /// `||example.com^` → `example.com`, for site-level exceptions.
    static func anchoredHost(_ pattern: String) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        let host = pattern.dropFirst(2).prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        return host.contains(".") ? host.lowercased() : nil
    }

    /// Converts an Adblock pattern to the regex subset WebKit accepts
    /// (no alternation `|`, no `{n}` quantifiers, ASCII only).
    public static func urlFilter(fromPattern pattern: String) -> String? {
        var p = Substring(pattern)
        var prefix = ""
        var suffix = ""
        if p.hasPrefix("||") {
            prefix = "^[a-z][a-z0-9+.-]*://([^/:]+\\.)?"
            p = p.dropFirst(2)
        } else if p.hasPrefix("|") {
            prefix = "^"
            p = p.dropFirst()
        }
        if p.hasSuffix("|") {
            suffix = "$"
            p = p.dropLast()
        }
        // Leading and trailing wildcards add nothing: url-filter is already a substring search.
        while prefix.isEmpty && p.hasPrefix("*") { p = p.dropFirst() }
        while suffix.isEmpty && p.hasSuffix("*") { p = p.dropLast() }
        if p.contains("|") { return nil }

        var out = prefix
        var previousWasStar = false
        for (i, ch) in zip(p.indices, p) {
            let isLast = p.index(after: i) == p.endIndex
            switch ch {
            case "*":
                if !previousWasStar { out += ".*" }
                previousWasStar = true
                continue
            case "^":
                // Separator: any of `/:?=&` or the end of the URL. Mid-pattern, the end
                // can't follow, so a character class is exact. At the end, an optional
                // group keeps "or the end" without alternation.
                out += (isLast && suffix.isEmpty) ? "([/:?=&].*)?$" : "[/:?=&]"
            case ".", "+", "?", "(", ")", "[", "]", "\\", "$":
                out += "\\" + String(ch)
            case "{", "}":
                return nil
            default:
                out.append(ch)
            }
            previousWasStar = false
        }
        out += suffix
        if out.isEmpty || out == "^" { return ".*" }
        return out
    }
}
