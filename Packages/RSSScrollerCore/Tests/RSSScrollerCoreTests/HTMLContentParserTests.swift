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
}
