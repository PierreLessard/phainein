import Foundation

/// A user script (`scripts/*.js`) or user style (`styles/*.css`) from the app's Files folder.
///
/// Both use a Greasemonkey-style header to say where they run:
///
///     // ==UserScript==
///     // @match    *://*.example.com/*
///     // @exclude  *://example.com/login*
///     // @run-at   document-start        (default: document-end)
///     // @all-frames                      (default: main frame only)
///     // ==/UserScript==
///
/// Styles use the same keys inside `/* ==UserStyle== ... ==/UserStyle== */`.
/// A file with no `@match` runs everywhere.
public struct UserContentItem: Equatable, Sendable {
    public enum Kind: Sendable { case script, style }
    public enum RunAt: String, Sendable { case documentStart = "document-start", documentEnd = "document-end" }

    public var name: String
    public var kind: Kind
    public var source: String
    public var matches: [MatchPattern]
    public var excludes: [MatchPattern]
    public var runAt: RunAt
    public var allFrames: Bool

    public init(name: String, kind: Kind, source: String) {
        self.name = name
        self.kind = kind
        self.source = source
        let header = Self.header(in: source, kind: kind)
        matches = header.values("match").compactMap(MatchPattern.init)
        excludes = header.values("exclude").compactMap(MatchPattern.init)
        runAt = header.values("run-at").last.flatMap(RunAt.init) ?? (kind == .style ? .documentStart : .documentEnd)
        allFrames = header.flags.contains("all-frames")
    }

    public func applies(to url: URL) -> Bool {
        let s = url.absoluteString
        if excludes.contains(where: { $0.matches(s) }) { return false }
        return matches.isEmpty || matches.contains { $0.matches(s) }
    }

    /// JavaScript for a WKUserScript. Every item is wrapped in a URL guard, because
    /// WKUserScript itself can't be limited to sites; styles become a `<style>` element.
    public func wrappedJavaScript() -> String {
        let guardExpr = Self.guardExpression(matches: matches, excludes: excludes)
        let body: String
        switch kind {
        case .script:
            body = source
        case .style:
            body = """
            const s = document.createElement('style');
            s.dataset.phainein = \(Self.jsString(name));
            s.textContent = \(Self.jsString(source));
            (document.head || document.documentElement).appendChild(s);
            """
        }
        return "(function(){ if (!(\(guardExpr))) return;\n\(body)\n})();"
    }

    static func guardExpression(matches: [MatchPattern], excludes: [MatchPattern]) -> String {
        let href = "location.href"
        let include = matches.isEmpty ? "true" : matches.map { "/\($0.jsRegex)/.test(\(href))" }.joined(separator: " || ")
        guard !excludes.isEmpty else { return include }
        let exclude = excludes.map { "/\($0.jsRegex)/.test(\(href))" }.joined(separator: " || ")
        return "(\(include)) && !(\(exclude))"
    }

    static func jsString(_ s: String) -> String {
        let data = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        // JSON is a JS string literal except for U+2028/2029 in old engines; escape them anyway.
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "</", with: "<\\/")
    }

    struct Header {
        var pairs: [(String, String)] = []
        var flags: Set<String> = []
        func values(_ key: String) -> [String] { pairs.filter { $0.0 == key }.map(\.1) }
    }

    static func header(in source: String, kind: Kind) -> Header {
        let (open, close) = kind == .script ? ("==UserScript==", "==/UserScript==") : ("==UserStyle==", "==/UserStyle==")
        guard let start = source.range(of: open), let end = source.range(of: close, range: start.upperBound..<source.endIndex)
        else { return Header() }
        var header = Header()
        for rawLine in source[start.upperBound..<end.lowerBound].split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            for prefix in ["//", "/*", "*"] where line.hasPrefix(prefix) {
                line = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            }
            guard line.hasPrefix("@") else { continue }
            let parts = line.dropFirst().split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let key = parts.first.map({ $0.lowercased() }) else { continue }
            if parts.count == 2 {
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                header.pairs.append((key == "include" ? "match" : key, value))
            } else {
                header.flags.insert(key)
            }
        }
        return header
    }
}

/// A WebExtension-style match pattern: `<scheme>://<host><path>`, where scheme is `*`,
/// `http` or `https`; host is `*`, `*.example.com` or `example.com`; path may use `*`.
/// `<all_urls>` matches everything. A bare host (`example.com`) is accepted as a shorthand
/// for `*://example.com/*`, and `*.example.com` also matches `example.com` itself.
public struct MatchPattern: Equatable, Sendable {
    public let raw: String
    /// An ECMAScript-and-NSRegularExpression-compatible regex, anchored.
    public let jsRegex: String

    public init?(_ raw: String) {
        let pattern = raw.trimmingCharacters(in: .whitespaces)
        self.raw = pattern
        if pattern == "<all_urls>" || pattern == "*" { jsRegex = "^https?:\\/\\/"; return }

        var scheme = "*", rest = Substring(pattern)
        if let sep = pattern.range(of: "://") {
            scheme = String(pattern[..<sep.lowerBound])
            rest = pattern[sep.upperBound...]
        }
        let slash = rest.firstIndex(of: "/") ?? rest.endIndex
        let host = String(rest[..<slash]).lowercased()
        let path = rest[slash...].isEmpty ? "/*" : String(rest[slash...])

        let schemeRe: String
        switch scheme {
        case "*": schemeRe = "https?"
        case "http", "https": schemeRe = scheme
        default: return nil
        }

        let hostRe: String
        if host == "*" {
            hostRe = "[^/]+"
        } else if host.hasPrefix("*.") {
            let base = String(host.dropFirst(2))
            guard !base.isEmpty, !base.contains("*") else { return nil }
            hostRe = "([^/]+\\.)?" + Self.escape(base)
        } else {
            guard !host.isEmpty, !host.contains("*") else { return nil }
            hostRe = Self.escape(host)
        }
        let pathRe = path.split(separator: "*", omittingEmptySubsequences: false).map { Self.escape(String($0)) }.joined(separator: ".*")
        jsRegex = "^\(schemeRe):\\/\\/\(hostRe)(:\\d+)?\(pathRe)$"
    }

    public func matches(_ urlString: String) -> Bool {
        urlString.range(of: jsRegex, options: .regularExpression) != nil
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            if "\\^$.|?*+()[]{}/".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }
}
