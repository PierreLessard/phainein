import Foundation

/// Reads and writes `config.json5`.
///
/// Reading accepts any JSON5. Writing (only when you change a setting from inside the
/// app) produces a canonical, commented file: values are kept, free-form comments you
/// added yourself are not.
public enum ConfigFile {
    public struct ParseError: Error, CustomStringConvertible {
        public var description: String
    }

    public static func parse(_ data: Data) throws -> PhaineinConfig {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        do {
            return try decoder.decode(PhaineinConfig.self, from: data)
        } catch let DecodingError.dataCorrupted(context) {
            throw ParseError(description: "config.json5: \(context.debugDescription)")
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            throw ParseError(description: "config.json5: \(path): \(context.debugDescription)")
        } catch let DecodingError.keyNotFound(key, context) {
            let path = (context.codingPath + [key]).map(\.stringValue).joined(separator: ".")
            throw ParseError(description: "config.json5: missing \(path)")
        }
    }

    public static func render(_ config: PhaineinConfig) -> String {
        func json<T: Encodable>(_ value: T) -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: (try? encoder.encode(value)) ?? Data("null".utf8), as: UTF8.self)
        }
        func object(_ dict: [String: String], indent: String) -> String {
            if dict.isEmpty { return "{}" }
            let lines = dict.keys.sorted().map { "\(indent)  \(json($0)): \(json(dict[$0]!))," }
            return "{\n" + lines.joined(separator: "\n") + "\n\(indent)}"
        }
        let lists = config.blocking.lists.map {
            "      { id: \(json($0.id)), url: \(json($0.url))\($0.enabled ? "" : ", enabled: false") },"
        }.joined(separator: "\n")
        let sites = config.sites.keys.sorted().compactMap { key -> String? in
            guard let blocking = config.sites[key]?.blocking else { return nil }
            return "    \(json(key)): { blocking: \(blocking) },"
        }.joined(separator: "\n")

        return """
        // Phainein configuration. JSON5: comments and trailing commas are fine.
        // Every key is optional; delete one to get its default back.
        // Changes apply when you return to the app.
        {
          search: {
            // duckduckgo, google, kagi, bing, startpage, brave, ecosia, or a key of `engines`.
            engine: \(json(config.search.engine)),
            // Your own engines: name → URL template, %s is the query.
            engines: \(object(config.search.engines, indent: "    ")),
            // Address-field shortcuts: type `w swift` to search with `w`. Engine name or template.
            keywords: \(object(config.search.keywords, indent: "    ")),
          },

          blocking: {
            enabled: \(config.blocking.enabled),
            // Adblock-syntax lists, compiled on the phone into WebKit content rule lists.
            lists: [
        \(lists)
            ],
            updateEveryDays: \(config.blocking.updateEveryDays),
          },

          layout: {
            // Closed (outer display): the summon handle's corner.
            outer: { handleSide: \(json(config.layout.outer.handleSide.rawValue)), fadeWhileScrolling: \(config.layout.outer.fadeWhileScrolling) },
            // Open (inner display): the control strip's edge: leading, trailing or system.
            inner: { stripEdge: \(json(config.layout.inner.stripEdge.rawValue)), autoHide: \(config.layout.inner.autoHide) },
          },

          session: { restore: \(config.session.restore) },
          haptics: \(config.haptics),

          // Per-site overrides. `example.com` also covers its subdomains.
          sites: {
        \(sites)
          },
        }

        """
    }
}
