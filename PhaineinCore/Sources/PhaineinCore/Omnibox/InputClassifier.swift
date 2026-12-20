import Foundation

/// What the text typed into the address field means.
public enum OmniboxIntent: Equatable, Sendable {
    /// Load this URL in the current tab.
    case load(URL)
    /// Hand this URL to the system (mailto:, tel:, App Store links...).
    case openExternally(URL)
}

/// A search engine: a name and a URL template where `%s` is the encoded query.
public struct SearchEngine: Codable, Equatable, Sendable {
    public var name: String
    public var template: String

    public init(name: String, template: String) {
        self.name = name
        self.template = template
    }

    public func url(for query: String) -> URL? {
        guard template.contains("%s") else { return nil }
        return URL(string: template.replacingOccurrences(of: "%s", with: InputClassifier.encodeQuery(query)))
    }

    public static let builtIn: [String: SearchEngine] = [
        "duckduckgo": .init(name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        "google": .init(name: "Google", template: "https://www.google.com/search?q=%s"),
        "kagi": .init(name: "Kagi", template: "https://kagi.com/search?q=%s"),
        "bing": .init(name: "Bing", template: "https://www.bing.com/search?q=%s"),
        "startpage": .init(name: "Startpage", template: "https://www.startpage.com/do/search?q=%s"),
        "brave": .init(name: "Brave Search", template: "https://search.brave.com/search?q=%s"),
        "ecosia": .init(name: "Ecosia", template: "https://www.ecosia.org/search?q=%s"),
    ]
}

/// Turns address-field input into a URL or a search.
///
/// Rules, in order:
/// 1. A leading `?` forces a search (`?node.js` searches for "node.js").
/// 2. `<keyword> <query>` uses a configured keyword engine (`w swift` → Wikipedia).
/// 3. A known scheme (`https:`, `about:`, `mailto:`...) is taken as a URL.
/// 4. Anything shaped like a host (`example.com`, `localhost:3000`, `10.0.0.2/x`,
///    `devbox:8080`) becomes a URL. Plain HTTP is used only for hosts that are
///    almost never HTTPS: localhost, IP addresses, `.local` and single-label names.
/// 5. Everything else is a search with the default engine.
public struct InputClassifier: Sendable {
    public var defaultEngine: SearchEngine
    public var keywords: [String: SearchEngine]

    public init(defaultEngine: SearchEngine, keywords: [String: SearchEngine] = [:]) {
        self.defaultEngine = defaultEngine
        self.keywords = keywords
    }

    static let loadableSchemes: Set<String> = ["http", "https", "about", "data", "blob"]
    static let externalSchemes: Set<String> = [
        "mailto", "tel", "sms", "facetime", "facetime-audio", "maps", "itms-apps", "itms-appss", "shortcuts",
    ]

    public func classify(_ raw: String) -> OmniboxIntent? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if text.hasPrefix("?") {
            let query = text.dropFirst().trimmingCharacters(in: .whitespaces)
            return query.isEmpty ? nil : search(query, with: defaultEngine)
        }

        if let space = text.firstIndex(of: " ") {
            let word = text[..<space].lowercased()
            if let engine = keywords[word] {
                let query = text[space...].trimmingCharacters(in: .whitespaces)
                if !query.isEmpty { return search(query, with: engine) }
            }
        }

        if let scheme = Self.explicitScheme(of: text) {
            if Self.loadableSchemes.contains(scheme) {
                let encoded = text.replacingOccurrences(of: " ", with: "%20")
                if let url = URL(string: encoded) { return .load(url) }
            } else if Self.externalSchemes.contains(scheme), let url = URL(string: text) {
                return .openExternally(url)
            }
        }

        if !text.contains(where: \.isWhitespace), let url = Self.urlFromHostLike(text) {
            return .load(url)
        }
        return search(text, with: defaultEngine)
    }

    private func search(_ query: String, with engine: SearchEngine) -> OmniboxIntent? {
        if let url = engine.url(for: query) { return .load(url) }
        // A broken template in the config: fall back to the built-in default rather than failing.
        return SearchEngine.builtIn["duckduckgo"]?.url(for: query).map(OmniboxIntent.load)
    }

    /// The scheme, lowercased, if the text starts with one that is not really `host:port`.
    static func explicitScheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let candidate = text[..<colon]
        guard let first = candidate.first, first.isASCII, first.isLetter,
              candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) })
        else { return nil }
        let rest = text[text.index(after: colon)...]
        // `localhost:3000` and `devbox:8080/x` are host:port, not a scheme.
        if let firstRest = rest.first, firstRest.isNumber {
            let port = rest.prefix { $0.isNumber }
            let after = rest.dropFirst(port.count)
            if after.isEmpty || after.first == "/" { return nil }
        }
        let scheme = candidate.lowercased()
        return loadableSchemes.contains(scheme) || externalSchemes.contains(scheme) ? scheme : nil
    }

    static func urlFromHostLike(_ text: String) -> URL? {
        let hostEnd = text.firstIndex(where: { "/?#".contains($0) }) ?? text.endIndex
        var authority = String(text[..<hostEnd])
        if let at = authority.lastIndex(of: "@") { authority = String(authority[authority.index(after: at)...]) }

        var host = authority
        var hasPort = false
        if authority.hasPrefix("[") {
            // IPv6 literal, optionally with a port.
            guard let close = authority.firstIndex(of: "]") else { return nil }
            host = String(authority[...close])
            let tail = authority[authority.index(after: close)...]
            if !tail.isEmpty {
                guard tail.first == ":", tail.dropFirst().allSatisfy(\.isNumber), tail.count > 1 else { return nil }
                hasPort = true
            }
        } else if let colon = authority.lastIndex(of: ":") {
            let port = authority[authority.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy(\.isNumber) else { return nil }
            host = String(authority[..<colon])
            hasPort = true
        }

        let kind = HostKind(host)
        let accepted: Bool
        switch kind {
        case .localhost, .ipv4, .ipv6, .domain, .mdns: accepted = true
        case .singleLabel: accepted = hasPort  // `devbox:8080` yes, `devbox` alone is a search
        case .invalid: accepted = false
        }
        guard accepted else { return nil }

        let scheme = kind.prefersPlainHTTP ? "http" : "https"
        let escaped = text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(["#", "%", "[", "]"])) ?? text
        return URL(string: "\(scheme)://\(escaped)")
    }

    /// Form-style encoding for a search query: everything except unreserved characters is escaped.
    public static func encodeQuery(_ query: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
    }
}

enum HostKind: Equatable {
    case localhost, ipv4, ipv6, domain, mdns, singleLabel, invalid

    init(_ rawHost: String) {
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        if host.isEmpty { self = .invalid; return }
        if host == "localhost" || host.hasSuffix(".localhost") { self = .localhost; return }
        if host.hasPrefix("[") && host.hasSuffix("]") && host.contains(":") { self = .ipv6; return }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) && Int($0)! <= 255 }) {
            self = .ipv4; return
        }
        func validLabel(_ label: Substring) -> Bool {
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0 == "-" || $0.isLetter || $0.isNumber }
        }
        guard labels.allSatisfy(validLabel) else { self = .invalid; return }
        if labels.count == 1 { self = .singleLabel; return }
        let tld = labels.last!
        let tldOK = (tld.count >= 2 && tld.allSatisfy(\.isLetter)) || tld.hasPrefix("xn--")
        self = tldOK ? (tld == "local" ? .mdns : .domain) : .invalid
    }

    var prefersPlainHTTP: Bool {
        switch self {
        case .localhost, .ipv4, .ipv6, .mdns, .singleLabel: true
        case .domain, .invalid: false
        }
    }
}

public extension URL {
    /// `www.example.com/path` → `example.com`: what the chrome shows when it shows anything.
    var phaineinDisplayHost: String {
        guard let host = host() else { return absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
