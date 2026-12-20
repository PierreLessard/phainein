import Foundation
import Testing
@testable import PhaineinCore

@Suite struct FilterParserTests {
    func network(_ line: String) throws -> NetworkFilter {
        guard case .success(.network(let n))? = FilterParser.parse(line) else {
            Issue.record("not a network filter: \(line) → \(String(describing: FilterParser.parse(line)))")
            throw CancellationError()
        }
        return n
    }

    func skipped(_ line: String) -> SkipReason? {
        if case .failure(let r)? = FilterParser.parse(line) { return r }
        return nil
    }

    @Test func ignoresCommentsAndHeaders() {
        #expect(FilterParser.parse("! Title: EasyList") == nil)
        #expect(FilterParser.parse("[Adblock Plus 2.0]") == nil)
        #expect(FilterParser.parse("") == nil)
        #expect(FilterParser.parse("# hosts-style comment") == nil)
    }

    @Test(arguments: [
        ("||ads.example.com^", "^[a-z][a-z0-9+.-]*://([^/:]+\\.)?ads\\.example\\.com([/:?=&].*)?$"),
        ("|https://tracker.", "^https://tracker\\."),
        ("/banner/*/ad.", "/banner/.*/ad\\."),
        ("*/ads/*", "/ads/"),
        ("swf|", "swf$"),
        ("^ad^", "[/:?=&]ad([/:?=&].*)?$"),
        ("a**b", "a.*b"),
        ("ad(1)+[x]?$", "ad\\(1\\)\\+\\[x\\]\\?\\$"),
    ])
    func patternConversion(pattern: String, regex: String) {
        #expect(FilterParser.urlFilter(fromPattern: pattern) == regex)
    }

    @Test func patternsWebKitCannotExpress() {
        #expect(FilterParser.urlFilter(fromPattern: "a|b") == nil)
        #expect(FilterParser.urlFilter(fromPattern: "a{2}") == nil)
    }

    @Test func blockWithOptions() throws {
        let n = try network("||tracker.net^$script,third-party,domain=a.com|b.org")
        #expect(n.kind == .block)
        #expect(n.resourceTypes == [.script])
        #expect(n.loadType == .thirdParty)
        #expect(n.ifDomains == ["a.com", "b.org"])
        #expect(n.unlessDomains.isEmpty)
    }

    @Test func defaultTypesExcludePageAndPopup() throws {
        let n = try network("||tracker.net^")
        #expect(n.resourceTypes == ResourceType.subresources)
        #expect(!n.resourceTypes.contains(.topDocument))
    }

    @Test func negatedTypesAndFirstParty() throws {
        let n = try network("/pixel.$~image,~third-party,match-case")
        #expect(n.resourceTypes == ResourceType.subresources.subtracting([.image]))
        #expect(n.loadType == .firstParty)
        #expect(n.caseSensitive)
    }

    @Test func mixedDomainsKeepOnlyIncludes() throws {
        let n = try network("/ad.js$domain=a.com|~b.a.com")
        #expect(n.ifDomains == ["a.com"])
        #expect(n.unlessDomains.isEmpty)
        let m = try network("/ad.js$domain=~b.com")
        #expect(m.unlessDomains == ["b.com"])
    }

    @Test func exceptions() throws {
        #expect(try network("@@||cdn.example.com/ads.js").kind == .allow)
        let doc = try network("@@||example.com^$document")
        #expect(doc.kind == .allowDocument)
        #expect(doc.ifDomains == ["example.com"])
        #expect(doc.urlFilter == ".*")
        #expect(try network("@@||example.com^$elemhide").kind == .allowElemHide)
        #expect(try network("@@||example.com^$generichide").kind == .allowGenericHide)
        #expect(try network("||x.com^$important").kind == .blockImportant)
    }

    @Test func skips() {
        #expect(skipped("/ads[0-9]+/") == .regexRule)
        #expect(skipped("||x.com^$redirect=noop.js") == .unsupportedOption)
        #expect(skipped("||x.com^$csp=script-src 'none'") == .unsupportedOption)
        #expect(skipped("||x.com^$someunknownoption") == .unsupportedOption)
        #expect(skipped("*$third-party") == nil) // constrained by load type: allowed
        #expect(skipped("*") == .tooBroad)
        #expect(skipped("||пример.рф^") == .nonASCII)
        #expect(skipped("example.com#?#div:-abp-has(.ad)") == .unsupportedCosmetic)
        #expect(skipped("example.com##+js(set-constant, x, 1)") == .unsupportedCosmetic)
        #expect(skipped("example.com##div:has-text(Sponsored)") == .unsupportedCosmetic)
        #expect(skipped("example.*##.ad") == .unsupportedPattern)
        #expect(skipped("#@#.ad") == .tooBroad)
        #expect(skipped("@@*$document") == .tooBroad)
    }

    @Test func cosmetic() {
        #expect(FilterParser.parse("##.ad-banner") == .success(.cosmetic(.init(selector: ".ad-banner", ifDomains: [], unlessDomains: [], isException: false))))
        #expect(FilterParser.parse("example.com,~shop.example.com##div:has(> .sponsored)") ==
            .success(.cosmetic(.init(selector: "div:has(> .sponsored)", ifDomains: ["example.com"], unlessDomains: ["shop.example.com"], isException: false))))
        #expect(FilterParser.parse("Example.COM#@#.ad") == .success(.cosmetic(.init(selector: ".ad", ifDomains: ["example.com"], unlessDomains: [], isException: true))))
    }

    @Test func badfilter() {
        #expect(FilterParser.parse("||x.com^$script,badfilter") == .success(.badfilter("||x.com^$script")))
        #expect(FilterParser.parse("||x.com^$badfilter") == .success(.badfilter("||x.com^")))
    }
}

@Suite struct ContentRuleCompilerTests {
    struct Rule: Decodable, Equatable {
        struct Trigger: Decodable, Equatable {
            var urlFilter: String
            var ifDomain: [String]?
            var unlessDomain: [String]?
            var resourceType: [String]?
            var loadType: [String]?
            enum CodingKeys: String, CodingKey {
                case urlFilter = "url-filter", ifDomain = "if-domain", unlessDomain = "unless-domain"
                case resourceType = "resource-type", loadType = "load-type"
            }
        }
        struct Action: Decodable, Equatable { var type: String; var selector: String? }
        var trigger: Trigger
        var action: Action
    }

    func decode(_ json: String) throws -> [Rule] {
        try JSONDecoder().decode([Rule].self, from: Data(json.utf8))
    }

    static let sample = """
    [Adblock Plus 2.0]
    ! comment
    ||ads.example.com^
    ||tracker.net^$third-party
    @@||ads.example.com/allowed.js
    ##.ad-banner
    ##.sponsored
    ##.promo
    news.example.com##.paywall-ad
    news.example.com##.sidebar-ad
    shop.example.com#@#.promo
    @@||trusted.org^$document
    @@||blog.example^$elemhide
    ||evil.com^$important
    ||broken.com^$badfilter
    ||broken.com^
    /regex/
    """

    @Test func sectionOrder() throws {
        let result = try ContentRuleCompiler(selectorsPerRule: 2).compile(Self.sample)
        #expect(result.chunks.count == 1)
        let rules = try decode(result.chunks[0])
        let types = rules.map(\.action.type)

        // Generic hiding first: .promo has an exception so it is alone with unless-domain;
        // the other two are grouped.
        #expect(rules[0].action == .init(type: "css-display-none", selector: ".promo"))
        #expect(rules[0].trigger.unlessDomain == ["*shop.example.com"])
        #expect(rules[1].action == .init(type: "css-display-none", selector: ".ad-banner, .sponsored"))
        // Site-specific hiding, grouped by domain set.
        #expect(rules[2].action.selector == ".paywall-ad, .sidebar-ad")
        #expect(rules[2].trigger.ifDomain == ["*news.example.com"])
        // Then elemhide exceptions, network blocks, network exceptions, document exceptions, important.
        #expect(Array(types[3...]) == ["ignore-previous-rules", "block", "block", "ignore-previous-rules", "ignore-previous-rules", "block"])
        #expect(rules.last!.trigger.urlFilter.contains("evil"))
        #expect(rules[7].trigger.ifDomain == ["*trusted.org"])
        // badfilter removed broken.com; the regex rule was skipped.
        #expect(!result.chunks[0].contains("broken"))
        #expect(result.stats.badfiltered == 1)
        #expect(result.stats.skipped[.regexRule] == 1)
        #expect(result.stats.rulesEmitted == rules.count)
    }

    @Test func chunkingRepeatsExceptionsInEveryChunk() throws {
        var lines = (0..<10).map { "||block\($0).example^" }
        lines += ["@@||block3.example/ok", "@@||site.example^$document"]
        let result = try ContentRuleCompiler(maxRulesPerList: 5).compile(lines.joined(separator: "\n"))
        // 2 exceptions per chunk leave room for 3 blocking rules: 10 → 4 chunks.
        #expect(result.chunks.count == 4)
        var blocked: [String] = []
        for chunk in result.chunks {
            let rules = try decode(chunk)
            #expect(rules.count <= 5)
            // Exceptions come after this chunk's blocks, so they still cancel them.
            #expect(Array(rules.suffix(2)).map(\.action.type) == ["ignore-previous-rules", "ignore-previous-rules"])
            blocked += rules.filter { $0.action.type == "block" }.map(\.trigger.urlFilter)
        }
        #expect(blocked.count == 10)
        #expect(Set(blocked).count == 10)
    }

    @Test func tooManyExceptionsIsAnError() {
        let lines = (0..<5).map { "@@||ok\($0).example^" }.joined(separator: "\n")
        #expect(throws: ContentRuleCompiler.CompileError.self) {
            try ContentRuleCompiler(maxRulesPerList: 3).compile(lines)
        }
    }

    @Test func emptyListProducesNoChunks() throws {
        let result = try ContentRuleCompiler().compile("! nothing here\n")
        #expect(result.chunks.isEmpty)
    }

    @Test func outputIsValidJSONWithExpectedKeys() throws {
        let result = try ContentRuleCompiler().compile("||x.com^$script,third-party,domain=a.com")
        let rule = try #require(try decode(result.chunks[0]).first)
        #expect(rule.trigger.resourceType == ["script"])
        #expect(rule.trigger.loadType == ["third-party"])
        #expect(rule.trigger.ifDomain == ["*a.com"])
        #expect(result.chunks[0].contains("\"url-filter\""))
    }

    /// Every url-filter must stay inside WebKit's regex subset.
    @Test func regexSubset() throws {
        let result = try ContentRuleCompiler().compile(Self.sample)
        for rule in try decode(result.chunks[0]) {
            let f = rule.trigger.urlFilter
            #expect(!f.contains("|") && !f.contains("{") && f.allSatisfy(\.isASCII), "\(f)")
        }
    }
}
