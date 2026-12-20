import Foundation
import Testing
@testable import PhaineinCore

@Suite struct SessionStoreTests {
    func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("phainein-tests-\(UUID().uuidString)")
            .appendingPathComponent("session.plist")
    }

    @Test func roundTripKeepsStateAndSelection() throws {
        let store = SessionStore(fileURL: tempFile())
        let a = TabRecord(url: URL(string: "https://a.example"), title: "A", interactionState: Data([1, 2, 3]))
        let b = TabRecord(url: URL(string: "https://b.example"), title: "B")
        try store.save(SessionSnapshot(tabs: [a, b], selectedTabID: b.id))
        guard case .restored(let s) = store.load() else { Issue.record("not restored"); return }
        #expect(s.tabs.map(\.title) == ["A", "B"])
        #expect(s.tabs[0].interactionState == Data([1, 2, 3]))
        #expect(s.selectedTabID == b.id)
    }

    @Test func privateTabsAreNeverWritten() throws {
        let store = SessionStore(fileURL: tempFile())
        let open = TabRecord(url: URL(string: "https://open.example"), lastActive: Date(timeIntervalSince1970: 1))
        let secret = TabRecord(url: URL(string: "https://secret.example"), isPrivate: true, lastActive: Date(timeIntervalSince1970: 2))
        try store.save(SessionSnapshot(tabs: [open, secret], selectedTabID: secret.id))
        let raw = try Data(contentsOf: store.fileURL)
        #expect(!String(decoding: raw, as: UTF8.self).contains("secret.example"))
        guard case .restored(let s) = store.load() else { Issue.record("not restored"); return }
        #expect(s.tabs.map(\.id) == [open.id])
        // Selection falls back to a tab that was written.
        #expect(s.selectedTabID == open.id)
    }

    @Test func onlyRecentTabsKeepInteractionState() {
        let tabs = (0..<5).map { i in
            TabRecord(url: nil, interactionState: Data([UInt8(i)]), lastActive: Date(timeIntervalSince1970: Double(i)))
        }
        let p = SessionSnapshot(tabs: tabs, selectedTabID: nil).persistable(stateLimit: 2)
        #expect(p.tabs.map { $0.interactionState != nil } == [false, false, false, true, true])
        #expect(p.selectedTabID == tabs[4].id)
    }

    @Test func missingFile() {
        #expect(SessionStore(fileURL: tempFile()).load() == .none)
    }

    @Test func corruptFileIsQuarantinedNotFatal() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("definitely not a plist".utf8).write(to: url)
        let store = SessionStore(fileURL: url)
        guard case .discarded = store.load() else { Issue.record("expected discarded"); return }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("bad").path))
        #expect(store.load() == .none)
    }

    @Test func futureVersionIsDiscarded() throws {
        let url = tempFile()
        var snapshot = SessionSnapshot(tabs: [TabRecord(url: nil)], selectedTabID: nil)
        snapshot.version = 99
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(snapshot).write(to: url)
        guard case .discarded(let reason) = SessionStore(fileURL: url).load() else { Issue.record("expected discarded"); return }
        #expect(reason.contains("99"))
    }
}

@Suite struct ConfigTests {
    @Test func emptyObjectGivesDefaults() throws {
        #expect(try ConfigFile.parse(Data("{}".utf8)) == PhaineinConfig())
    }

    @Test func json5WithCommentsAndPartialKeys() throws {
        let text = """
        // mine
        {
          search: { engine: 'kagi', },   // trailing comma, single quotes
          layout: { inner: { stripEdge: "leading" } },
          sites: { "WWW.Example.com": { blocking: false } },
        }
        """
        let config = try ConfigFile.parse(Data(text.utf8))
        #expect(config.search.engine == "kagi")
        #expect(config.search.keywords["w"] != nil)            // untouched default
        #expect(config.layout.inner.stripEdge == .leading)
        #expect(config.layout.inner.autoHide)                   // untouched default
        #expect(config.layout.outer.handleSide == .trailing)
        #expect(config.sites["example.com"]?.blocking == false) // key normalized
    }

    @Test func helpfulErrors() {
        #expect {
            try ConfigFile.parse(Data(#"{ layout: { inner: { stripEdge: "top" } } }"#.utf8))
        } throws: { error in
            "\(error)".contains("config.json5")
        }
    }

    @Test func renderRoundTrips() throws {
        var config = PhaineinConfig()
        config.search.engine = "mine"
        config.search.engines = ["mine": "https://s.example/?q=%s&x=\"1\""]
        config.blocking.lists.append(.init(id: "custom", url: "https://lists.example/my.txt", enabled: false))
        config.layout.outer.handleSide = .leading
        config.layout.inner.stripEdge = .system
        config.haptics = false
        config.setBlocking(false, forHost: "www.news.example")
        let rendered = ConfigFile.render(config)
        #expect(rendered.contains("// Phainein configuration"))
        #expect(try ConfigFile.parse(Data(rendered.utf8)) == config)
    }

    @Test func siteLookupWalksParentDomains() {
        var config = PhaineinConfig()
        config.setBlocking(false, forHost: "example.com")
        #expect(!config.isBlockingEnabled(forHost: "example.com"))
        #expect(!config.isBlockingEnabled(forHost: "www.example.com"))
        #expect(!config.isBlockingEnabled(forHost: "a.b.example.com"))
        #expect(config.isBlockingEnabled(forHost: "example.org"))
        #expect(config.isBlockingEnabled(forHost: "notexample.com"))
        #expect(config.isBlockingEnabled(forHost: nil))

        // A more specific entry wins.
        config.setBlocking(true, forHost: "shop.example.com")
        #expect(config.sites["shop.example.com"]?.blocking == nil) // equal to global default: not stored
        config.sites["shop.example.com"] = SiteSettings(blocking: true)
        #expect(config.isBlockingEnabled(forHost: "shop.example.com"))

        // Turning a site back on removes the override.
        config.setBlocking(true, forHost: "example.com")
        #expect(config.sites["example.com"] == nil)

        config.blocking.enabled = false
        #expect(!config.isBlockingEnabled(forHost: "example.org"))
    }
}

@Suite struct UserContentTests {
    let script = """
    // ==UserScript==
    // @name     Quiet
    // @match    *://*.example.com/*
    // @match    https://news.site/articles/*
    // @exclude  *://example.com/login*
    // @run-at   document-start
    // @all-frames
    // ==/UserScript==
    document.body.classList.add('quiet');
    """

    @Test func parsesHeader() {
        let item = UserContentItem(name: "quiet.js", kind: .script, source: script)
        #expect(item.matches.map(\.raw) == ["*://*.example.com/*", "https://news.site/articles/*"])
        #expect(item.excludes.count == 1)
        #expect(item.runAt == .documentStart)
        #expect(item.allFrames)
    }

    @Test(arguments: [
        ("https://example.com/", true),
        ("http://a.b.example.com/x?y", true),
        ("https://example.com/login?next=/", false),
        ("https://notexample.com/", false),
        ("https://news.site/articles/1", true),
        ("http://news.site/articles/1", false),
        ("https://news.site/other", false),
        ("https://example.com:8443/x", true),
    ])
    func matching(url: String, expected: Bool) {
        let item = UserContentItem(name: "quiet.js", kind: .script, source: script)
        #expect(item.applies(to: URL(string: url)!) == expected)
    }

    @Test func noHeaderRunsEverywhereAtDocumentEnd() {
        let item = UserContentItem(name: "a.js", kind: .script, source: "console.log(1)")
        #expect(item.matches.isEmpty)
        #expect(item.runAt == .documentEnd)
        #expect(item.applies(to: URL(string: "https://anything.example/")!))
        #expect(item.wrappedJavaScript().contains("if (!(true)) return;"))
    }

    @Test func styleBecomesEscapedStyleElement() {
        let css = """
        /* ==UserStyle==
         * @match example.com
         * ==/UserStyle== */
        body::after { content: "</style><script>alert(1)</script>"; }
        """
        let item = UserContentItem(name: "x.css", kind: .style, source: css)
        #expect(item.runAt == .documentStart)
        #expect(item.applies(to: URL(string: "https://example.com/page")!))
        #expect(!item.applies(to: URL(string: "https://sub.example.com/page")!))
        let js = item.wrappedJavaScript()
        #expect(js.contains("document.createElement('style')"))
        #expect(!js.contains("</script>"))
    }

    @Test func badPatternsAreDropped() {
        #expect(MatchPattern("ftp://example.com/*") == nil)
        #expect(MatchPattern("*://exa*mple.com/*") == nil)
        #expect(MatchPattern("<all_urls>")!.matches("https://x.y/"))
    }
}
