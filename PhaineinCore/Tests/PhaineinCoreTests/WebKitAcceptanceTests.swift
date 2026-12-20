#if canImport(WebKit)
import Foundation
import Testing
import WebKit
@testable import PhaineinCore

/// The real check for the rule compiler: does WebKit itself accept the output?
/// Runs wherever WebKit exists (macOS CI, Xcode). On Linux this file compiles to nothing.
///
/// Set PHAINEIN_LISTS_DIR to a folder of downloaded `.txt` lists (CI does this with EasyList
/// and EasyPrivacy) to compile the full lists too, and print WebKit's compile time.
@Suite(.serialized) @MainActor struct WebKitAcceptanceTests {
    func compileWithWebKit(_ json: String, id: String) async throws -> TimeInterval {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("phainein-wk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try #require(WKContentRuleListStore(url: dir))
        let start = Date()
        _ = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json)
        return Date().timeIntervalSince(start)
    }

    @Test func sampleCompiles() async throws {
        let result = try ContentRuleCompiler(selectorsPerRule: 2).compile(ContentRuleCompilerTests.sample)
        for (i, chunk) in result.chunks.enumerated() {
            _ = try await compileWithWebKit(chunk, id: "sample-\(i)")
        }
    }

    @Test func everyPatternShapeCompiles() async throws {
        let lines = [
            "||ads.example.com^", "|https://tracker.", "/banner/*/ad.", "swf|", "^ad^", "a**b",
            "ad(1)+[x]?$script", "||x.com^$third-party,domain=a.com|b.org", "/p.$~image,~third-party,match-case",
            "@@||example.com^$document", "@@||example.com^$elemhide", "@@||example.com^$generichide",
            "||evil.com^$important,popup", "*$websocket,third-party", "||x.com^$xhr,ping,font,media,subdocument,other",
        ]
        let result = try ContentRuleCompiler().compile(lines.joined(separator: "\n"))
        _ = try await compileWithWebKit(result.chunks[0], id: "shapes")
    }

    @Test func downloadedListsCompile() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PHAINEIN_LISTS_DIR"] else { return }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".txt") }
        for file in files {
            let text = try String(contentsOfFile: "\(dir)/\(file)", encoding: .utf8)
            let result = try ContentRuleCompiler().compile(text)
            for (i, chunk) in result.chunks.enumerated() {
                let seconds = try await compileWithWebKit(chunk, id: "\(file)-\(i)")
                print("[webkit] \(file) chunk \(i): \(result.stats.rulesEmitted) rules, WebKit compile \(Int(seconds * 1000)) ms")
            }
        }
    }
}
#endif
