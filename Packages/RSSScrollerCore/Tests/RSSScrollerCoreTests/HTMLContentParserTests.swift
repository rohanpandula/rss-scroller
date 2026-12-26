import XCTest
@testable import RSSScrollerCore

final class HTMLContentParserTests: XCTestCase {
    func testHeroImagePrefersEnclosure() {
        let html = #"<p><img src="https://example.com/inline.jpg" /></p>"#
        let enc = [RSSEnclosure(id: 1, url: "https://example.com/hero.webp", mimeType: "image/webp", size: 42000)]
        let url = HTMLContentParser.extractHeroImageURL(html: html, enclosures: enc)
        XCTAssertEqual(url?.absoluteString, "https://example.com/hero.webp")
    }

    func testHeroImageSkipsTrackingPixelsAndResolvesRelativeURL() {
        let html = """
        <img src="https://feeds.feedburner.com/~r/blog/1" width="1" height="1">
        <img src="https://example.com/pixel.gif" width="1" height="1">
        <img src="https://secure.gravatar.com/avatar/abc123" alt="avatar">
        <img data-src="/media/cover.jpg" alt="Cover photo">
        """
        let base = URL(string: "https://blog.example.com/posts/1")!
        let url = HTMLContentParser.extractHeroImageURL(html: html, baseURL: base)
        XCTAssertEqual(url?.absoluteString, "https://blog.example.com/media/cover.jpg")
    }

    func testHeroImageReadsSrcset() {
        let html = #"<img srcset="https://cdn.example.com/sm.jpg 400w, https://cdn.example.com/lg.jpg 1200w" />"#
        let url = HTMLContentParser.extractHeroImageURL(html: html)
        XCTAssertEqual(url?.absoluteString, "https://cdn.example.com/lg.jpg")
    }

    func testSnippetStripsTagsScriptsAndDecodesEntities() {
        let html = """
        <style>.hidden { display: none; }</style>
        <script>alert('hi');</script>
        <p>Hello &amp; welcome &mdash; it&#39;s a &ldquo;great&rdquo; day&#x21;</p>
        <p>Second paragraph with   extra   whitespace.</p>
        """
        let snippet = HTMLContentParser.extractPlainTextSnippet(html: html, maxLength: 200)
        XCTAssertEqual(snippet, "Hello & welcome — it's a “great” day! Second paragraph with extra whitespace.")
    }

    func testParseArticleBlocksHandlesRichStructure() {
        let html = """
        <h2>Section Title</h2>
        <p>Read <a href="/guide">the guide</a> with <strong>bold</strong>, <em>italic</em>, and <code>swift test</code>.</p>
        <blockquote>Design is how it works.</blockquote>
        <ul>
          <li>First item</li>
          <li>Second item</li>
        </ul>
        <ol>
          <li>Step one</li>
          <li>Step two</li>
        </ol>
        <pre><code>let x = 42\nprint(x)</code></pre>
        <img src="https://example.com/diagram.png" alt="Architecture">
        <hr>
        """
        let blocks = HTMLContentParser.parseArticleBlocks(
            html: html,
            baseURL: URL(string: "https://example.com/article")!
        )

        XCTAssertEqual(blocks.count, 10)
        if case .heading(_, let level, let text) = blocks[0] {
            XCTAssertEqual(level, 2)
            XCTAssertEqual(text, "Section Title")
        } else {
            XCTFail("Expected heading")
        }
        if case .paragraph(_, let runs) = blocks[1] {
            XCTAssertTrue(runs.contains(.link(text: "the guide", url: URL(string: "https://example.com/guide")!)))
            XCTAssertTrue(runs.contains(.bold("bold")))
            XCTAssertTrue(runs.contains(.italic("italic")))
            XCTAssertTrue(runs.contains(.code("swift test")))
        } else {
            XCTFail("Expected paragraph")
        }
        if case .blockquote(_, let text) = blocks[2] {
            XCTAssertEqual(text, "Design is how it works.")
        } else {
            XCTFail("Expected blockquote")
        }
        if case .listItem(_, let ordered, _, _) = blocks[3] {
            XCTAssertFalse(ordered)
        } else {
            XCTFail("Expected unordered listItem")
        }
        if case .listItem(_, let ordered, let index, _) = blocks[5] {
            XCTAssertTrue(ordered)
            XCTAssertEqual(index, 1)
        } else {
            XCTFail("Expected ordered listItem")
        }
        if case .codeBlock(_, let code) = blocks[7] {
            XCTAssertEqual(code, "let x = 42\nprint(x)")
        } else {
            // Note: img is index 7, hr is index 8, pre is index 7? Let's verify listItem indices:
            // 0:h2, 1:p, 2:blockquote, 3:ul li1, 4:ul li2, 5:ol li1, 6:ol li2, 7:pre, 8:img, 9:hr (count=10)
            XCTFail("Expected codeBlock, got \(blocks[7])")
        }
    }

    func testPlainTextFallbackCreatesParagraphs() {
        let blocks = HTMLContentParser.parseArticleBlocks(html: "First paragraph.\n\nSecond paragraph.")
        XCTAssertEqual(blocks.count, 2)
    }

    func testSnippetStripsHackerNewsAndRedditBoilerplate() {
        let hnHTML = """
        <p>Article URL: https://github.com/CyberTofue/Superintelligence-1</p>
        <p>Comments URL: https://news.ycombinator.com/item?id=42900101</p>
        <p>Points: 312</p>
        <p># Comments: 148</p>
        """
        XCTAssertEqual(HTMLContentParser.extractPlainTextSnippet(html: hnHTML), "")

        let redditHTML = #"<p>submitted by /u/someuser to r/swift [link] [comments]</p>"#
        let redditClean = HTMLContentParser.extractPlainTextSnippet(html: redditHTML)
        XCTAssertFalse(redditClean.contains("submitted by"))
        XCTAssertFalse(redditClean.contains("[link]"))
        XCTAssertFalse(redditClean.contains("[comments]"))

        let mixed = "<p>Comments URL: https://news.ycombinator.com/item?id=1</p><p>Points: 50</p><p>Real summary text here.</p>"
        XCTAssertEqual(HTMLContentParser.extractPlainTextSnippet(html: mixed), "Real summary text here.")
    }

    func testDisplayHostAndExternalAggregatorLink() {
        let hnFeed = EntryFeedRef(id: 2, title: "Hacker News: Front Page", siteURL: "https://news.ycombinator.com")
        let hnEntry = RSSEntry(
            id: 1, feedId: 2, title: "Story",
            url: "https://www.github.com/example/repo",
            content: "", publishedAt: Date(), feed: hnFeed
        )
        XCTAssertEqual(hnEntry.displayHost, "github.com")
        XCTAssertEqual(hnEntry.feedHost, "news.ycombinator.com")
        XCTAssertTrue(hnEntry.isExternalAggregatorLink)

        let vergeFeed = EntryFeedRef(id: 1, title: "The Verge", siteURL: "https://www.theverge.com")
        let vergeEntry = RSSEntry(
            id: 2, feedId: 1, title: "Review",
            url: "https://www.theverge.com/2026/review",
            content: "", publishedAt: Date(), feed: vergeFeed
        )
        XCTAssertEqual(vergeEntry.displayHost, "theverge.com")
        XCTAssertEqual(vergeEntry.feedHost, "theverge.com")
        XCTAssertFalse(vergeEntry.isExternalAggregatorLink)
    }

    func testXPostFormatterHandlesSmashedLegacyPayload() {
        let xFeed = EntryFeedRef(id: 8, title: "For You on X", siteURL: "https://x.com")
        let smashed = "Your X circle · Matches topics you save · 14 likes · 1 reposts · 3 bookmarks Finally got @buk57 @ https://fly.pieter.com 😂 https://x.com/levelsio/status/2136891322493776084/video/1 https://twitter.com/levelsio/status/2136856156303917226 https://fly.pieter.com View on X"
        let entry = RSSEntry(
            id: 7701,
            feedId: 8,
            title: "@levelsio: Finally got @buk57 @ 😂",
            url: "https://x.com/levelsio/status/2136891322493776084",
            author: "@levelsio",
            content: smashed,
            publishedAt: Date(),
            feed: xFeed
        )

        XCTAssertTrue(entry.isXPost)
        XCTAssertFalse(entry.isXCluster)

        let parsed = XPostFormatter.parseSinglePost(entry: entry)
        XCTAssertEqual(parsed.handle, "@levelsio")
        XCTAssertEqual(parsed.reason, "Your X circle · Matches topics you save")
        XCTAssertEqual(parsed.metrics, XPostMetrics(likes: "14", reposts: "1", bookmarks: "3"))
        XCTAssertEqual(parsed.quotedPosts.count, 1)
        XCTAssertEqual(parsed.quotedPosts.first?.handle, "@levelsio")
        XCTAssertEqual(parsed.quotedPosts.first?.url.absoluteString, "https://x.com/levelsio/status/2136856156303917226")
        XCTAssertTrue(parsed.externalLinks.isEmpty)

        let joinedText = parsed.paragraphs.flatMap { $0 }.map { run -> String in
            switch run {
            case .plain(let s), .bold(let s), .italic(let s), .code(let s): s
            case .link(let text, _): text
            }
        }.joined()
        XCTAssertFalse(joinedText.contains("/video/1"))
        XCTAssertFalse(joinedText.contains("twitter.com/levelsio/status"))
        XCTAssertFalse(joinedText.contains("View on X"))
        XCTAssertEqual(joinedText.components(separatedBy: "fly.pieter.com").count - 1, 1)
        XCTAssertTrue(parsed.paragraphs.flatMap { $0 }.contains(.link(text: "fly.pieter.com", url: URL(string: "https://fly.pieter.com")!)))
        XCTAssertTrue(parsed.paragraphs.flatMap { $0 }.contains(.bold("@buk57")))
    }

    func testXPostFormatterCleansClusterHTML() {
        let raw = """
        <p><em>Your X circle · Matches topics you save</em></p>
        <ul>
        <li><a href="https://x.com/levelsio/status/1"><strong>@levelsio</strong></a>: First line

        Second line https://x.com/levelsio/status/1/video/1 https://twitter.com/other/status/222 https://particle.ai/ <em>(185 likes · 1 reposts · 1 bookmarks)</em><br/><a href="https://particle.ai/">https://particle.ai/</a></li>
        </ul>
        """
        let cleaned = XPostFormatter.cleanClusterHTML(raw)
        XCTAssertFalse(cleaned.contains("/video/1"))
        XCTAssertTrue(cleaned.contains("1 repost"))
        XCTAssertFalse(cleaned.contains("1 reposts"))
        XCTAssertTrue(cleaned.contains("1 bookmark"))
        XCTAssertFalse(cleaned.contains("1 bookmarks"))
        XCTAssertTrue(cleaned.contains("Quoted @other"))
        XCTAssertTrue(cleaned.contains("<br/><br/>"))
        XCTAssertEqual(cleaned.components(separatedBy: "particle.ai").count - 1, 1)
    }

    func testPlainTextAndHTMLAutoLinkifyBareURLs() {
        let blocks = HTMLContentParser.parseArticleBlocks(html: "Try https://example.com/docs today.\n\nSecond paragraph.")
        XCTAssertEqual(blocks.count, 2)
        if case .paragraph(_, let runs) = blocks[0] {
            XCTAssertTrue(runs.contains(.link(text: "example.com/docs", url: URL(string: "https://example.com/docs")!)))
        } else {
            XCTFail("Expected paragraph with linkified URL")
        }
    }

    func testSnippetStripsXBoilerplateAndMediaURLs() {
        let xHTML = "<p><em>Your X circle · Matches topics you save · 14 likes · 1 reposts · 3 bookmarks</em></p><p>Finally got @buk57 @ https://fly.pieter.com 😂 https://x.com/levelsio/status/2136891322493776084/video/1 https://twitter.com/levelsio/status/2136856156303917226</p><p><a href=\"https://x.com/levelsio/status/2136891322493776084\">View on X</a></p>"
        let snippet = HTMLContentParser.extractPlainTextSnippet(html: xHTML, maxLength: 200)
        XCTAssertFalse(snippet.contains("Your X circle"))
        XCTAssertFalse(snippet.contains("bookmarks"))
        XCTAssertFalse(snippet.contains("/video/1"))
        XCTAssertFalse(snippet.contains("View on X"))
        XCTAssertTrue(snippet.contains("Finally got @buk57"))
    }

    func testSponsorFilterDetectsAdsAndAvoidsFalsePositives() {
        // Real Six Colors & Daring Fireball sponsor entries
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "(Sponsor) Obscura VPN",
            url: "https://sixcolors.com/sponsor/2026/12/obscura-vpn-2/"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "(Sponsor) Obscura VPN: What if Private Relay worked for every app?",
            url: "https://sixcolors.com/feed-only/2026/12/obscura-vpn-what-if-private-relay-worked-for-every-app-2/"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "[Sponsor] WorkOS: Give AI Agents Their Own Identity",
            url: "https://www.agentauth.com/"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "[Sponsor] Queue: Your New Contacts App",
            url: "https://queue.community/?ref=df-post"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "Sponsored: Better backups for Mac",
            url: "https://example.com/mac-backup"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "Paid tool review",
            url: "https://example.com/paid-post/acme-cloud"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "Obscura VPN",
            url: "https://example.com/obscura",
            contentHTML: "<p>My thanks to Obscura VPN for sponsoring this week’s site. Try it free for 30 days.</p>"
        ))
        XCTAssertTrue(SponsorFilter.isSponsoredAd(
            title: "Some Post (Ad)",
            url: "https://example.com/post"
        ))

        // Must NOT false-positive on real editorial articles mentioning sponsors
        XCTAssertFalse(SponsorFilter.isSponsoredAd(
            title: "Apple ends sponsor deal with Formula 1 broadcast partner",
            url: "https://theverge.com/2026/12/apple-f1-sponsor",
            contentHTML: "<p>After three seasons, Apple decided not to renew its sponsorship package with F1.</p>"
        ))
        XCTAssertFalse(SponsorFilter.isSponsoredAd(
            title: "How podcast sponsors measure return on ad spend",
            url: "https://example.com/podcast-sponsors",
            contentHTML: "<p>" + String(repeating: "Detailed industry reporting on podcast ads and attribution. ", count: 25) + "</p>"
        ))
        XCTAssertFalse(SponsorFilter.isSponsoredAd(
            title: "My favorite and least favorite iPhone Duo accessories so far",
            url: "https://sixcolors.com/post/2026/12/my-favorite-and-least-favorite-iphone-duo-accessories-so-far/"
        ))
        // Podcast episodes with show-note sponsor reads must NOT be filtered as ads
        XCTAssertFalse(SponsorFilter.isSponsoredAd(
            title: "(Podcast) The Rebound 630: Get Your Kvetch In",
            url: "https://sixcolors.com/podcast/2026/12/the-rebound-630-get-your-kvetch-in/",
            contentHTML: "<p>This Week's Sponsor Obscura VPN. We discuss the 27.3 updates.</p>"
        ))
    }

    func testReaderPreferencesDefaultHideSponsoredPostsTrue() throws {
        let legacyJSON = #"{"scrollMode":"pagedStack","defaultView":"magazine"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ReaderPreferences.self, from: legacyJSON)
        XCTAssertTrue(decoded.hideSponsoredPosts)
        XCTAssertTrue(decoded.hideYouTubeShorts)
    }

    func testDiscussionTreeHelperCollapsing() {
        let comments = [
            DiscussionComment(id: "r1", author: "alice", text: "Root 1", depth: 0),
            DiscussionComment(id: "r1c1", author: "bob", text: "Reply 1", depth: 1),
            DiscussionComment(id: "r1c1g1", author: "carol", text: "Grandchild", depth: 2),
            DiscussionComment(id: "r1c2", author: "dave", text: "Reply 2", depth: 1),
            DiscussionComment(id: "r2", author: "eve", text: "Root 2", depth: 0)
        ]

        XCTAssertEqual(DiscussionTreeHelper.allRootCommentIDs(in: comments), ["r1", "r2"])

        let expanded = DiscussionTreeHelper.visibleComments(from: comments, collapsedIDs: [])
        XCTAssertEqual(expanded.map(\.id), ["r1", "r1c1", "r1c1g1", "r1c2", "r2"])
        XCTAssertEqual(expanded[0].totalDescendantCount, 3)
        XCTAssertEqual(expanded[0].hiddenDescendantCount, 0)
        XCTAssertEqual(expanded[2].rootCommentID, "r1")
        XCTAssertEqual(expanded[4].rootCommentID, "r2")

        let collapsedMid = DiscussionTreeHelper.visibleComments(from: comments, collapsedIDs: ["r1c1"])
        XCTAssertEqual(collapsedMid.map(\.id), ["r1", "r1c1", "r1c2", "r2"])
        XCTAssertEqual(collapsedMid[1].isCollapsed, true)
        XCTAssertEqual(collapsedMid[1].hiddenDescendantCount, 1)

        let collapsedRoot = DiscussionTreeHelper.visibleComments(from: comments, collapsedIDs: ["r1"])
        XCTAssertEqual(collapsedRoot.map(\.id), ["r1", "r2"])
        XCTAssertEqual(collapsedRoot[0].isCollapsed, true)
        XCTAssertEqual(collapsedRoot[0].hiddenDescendantCount, 3)
    }

    func testXPostFormatterDecodesDoubleEscapedEntities() {
        let xFeed = EntryFeedRef(id: 8, title: "For You on X", siteURL: "https://x.com")
        let entry = RSSEntry(
            id: 1482,
            feedId: 8,
            title: "@levelsio: Quote post",
            url: "https://x.com/levelsio/status/2136859872591569346",
            author: "@levelsio",
            content: "<p><em>Your X circle · 293 likes · 3 reposts · 50 bookmarks</em></p><p>&amp;gt; the baseline position &amp;amp; reality</p>",
            publishedAt: Date(),
            feed: xFeed
        )
        let parsed = XPostFormatter.parseSinglePost(entry: entry)
        let text = parsed.paragraphs.flatMap { $0 }.map { run -> String in
            switch run {
            case .plain(let s), .bold(let s), .italic(let s), .code(let s): s
            case .link(let t, _): t
            }
        }.joined()
        XCTAssertTrue(text.hasPrefix("> the baseline position & reality"))
    }
}
