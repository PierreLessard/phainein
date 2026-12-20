import Foundation
import Testing
@testable import PhaineinCore

@Suite struct InputClassifierTests {
    let classifier = PhaineinConfig().inputClassifier()

    func loaded(_ text: String) -> String? {
        if case .load(let url) = classifier.classify(text) { return url.absoluteString }
        return nil
    }

    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("  example.com/path?q=1#frag  ", "https://example.com/path?q=1#frag"),
        ("sub.example.co.uk", "https://sub.example.co.uk"),
        ("https://example.com/a b", "https://example.com/a%20b"),
        ("HTTP://Example.com", "HTTP://Example.com"),
        ("localhost:3000", "http://localhost:3000"),
        ("localhost", "http://localhost"),
        ("192.168.1.10/admin", "http://192.168.1.10/admin"),
        ("[::1]:8080/", "http://[::1]:8080/"),
        ("devbox:8080", "http://devbox:8080"),
        ("printer.local", "http://printer.local"),
        ("xn--bcher-kva.example", "https://xn--bcher-kva.example"),
        ("about:blank", "about:blank"),
        ("example.com.", "https://example.com."),
    ])
    func urls(input: String, expected: String) {
        #expect(loaded(input) == expected)
    }

    @Test(arguments: [
        ("swift concurrency", "https://duckduckgo.com/?q=swift%20concurrency"),
        ("devbox", "https://duckduckgo.com/?q=devbox"),
        ("?node.js", "https://duckduckgo.com/?q=node.js"),
        ("a.b", "https://duckduckgo.com/?q=a.b"),
        ("1.2.3", "https://duckduckgo.com/?q=1.2.3"),
        ("c++ & rust?", "https://duckduckgo.com/?q=c%2B%2B%20%26%20rust%3F"),
        ("what is example.com", "https://duckduckgo.com/?q=what%20is%20example.com"),
        ("w Swift (language)", "https://en.wikipedia.org/wiki/Special:Search?search=Swift%20%28language%29"),
        ("javascript:alert(1)", "https://duckduckgo.com/?q=javascript%3Aalert%281%29"),
    ])
    func searches(input: String, expected: String) {
        #expect(loaded(input) == expected)
    }

    @Test func externalSchemes() {
        #expect(classifier.classify("mailto:me@example.com") == .openExternally(URL(string: "mailto:me@example.com")!))
        #expect(classifier.classify("tel:+15551234") == .openExternally(URL(string: "tel:+15551234")!))
    }

    @Test func emptyInput() {
        #expect(classifier.classify("   ") == nil)
        #expect(classifier.classify("?") == nil)
    }

    @Test func configuredEngineAndKeywords() throws {
        var config = PhaineinConfig()
        config.search.engine = "mine"
        config.search.engines = ["mine": "https://search.example/?s=%s"]
        config.search.keywords = ["gh": "https://github.com/search?q=%s", "g": "google", "bad": "nonexistent"]
        let c = config.inputClassifier()
        #expect(c.classify("hello") == .load(URL(string: "https://search.example/?s=hello")!))
        #expect(c.classify("gh phainein browser") == .load(URL(string: "https://github.com/search?q=phainein%20browser")!))
        #expect(c.classify("G cats") == .load(URL(string: "https://www.google.com/search?q=cats")!))
        // Unknown keyword engines are ignored, so the whole text is searched.
        #expect(c.classify("bad idea") == .load(URL(string: "https://search.example/?s=bad%20idea")!))
    }

    @Test func unknownEngineFallsBackToDuckDuckGo() {
        var config = PhaineinConfig()
        config.search.engine = "nope"
        #expect(config.searchEngine().name == "DuckDuckGo")
    }

    @Test func displayHost() {
        #expect(URL(string: "https://www.example.com/x")!.phaineinDisplayHost == "example.com")
        #expect(URL(string: "https://docs.example.com")!.phaineinDisplayHost == "docs.example.com")
    }
}
