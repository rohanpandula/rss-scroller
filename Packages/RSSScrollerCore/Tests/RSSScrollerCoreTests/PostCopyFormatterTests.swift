import Foundation
import XCTest
@testable import RSSScrollerCore

final class PostCopyFormatterTests: XCTestCase {
    func testXClusterIncludesAISummaryAllTweetsGitHubReposAndLinks() {
        let html = """
        <p><em>Your X circle · Matches topics you save</em></p>
        <p><strong>Developers are combining local Qwen models with fast terminal agents to cut coding costs by 95%. Multiple teams shipped open-source harnesses this morning.</strong></p>
        <ul>
          <li><a href="https://x.com/alice/status/101"><strong>@alice</strong></a>: Released our new harness on <a href="https://github.com/alice/fast-agent">github.com/alice/fast-agent</a> today! <em>(412 likes · 58 reposts)</em></li>
          <li><a href="https://x.com/bob/status/102"><strong>@bob</strong></a>: Tested it alongside <a href="https://github.com/bob/bench-suite">github.com/bob/bench-suite</a> and docs at <a href="https://example.com/guide">example.com/guide</a> <em>(95 likes · 12 reposts)</em></li>
          <li><a href="https://x.com/carol/status/103"><strong>@carol</strong></a>: Agree with this thread.<br/><a href="https://x.com/dave/status/999">Quoted @dave</a> <em>(30 likes · 4 reposts)</em></li>
        </ul>
        """
        let entry = RSSEntry(
            id: 42,
            feedId: 7,
            title: "3 voices: Local coding agents slash costs",
            url: "https://x.com/alice/status/101",
            author: "@alice, @bob, @carol",
            content: html,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_000),
            feed: EntryFeedRef(id: 7, title: "Trending AI on X")
        )

        XCTAssertTrue(entry.isXCluster)
        let payload = PostCopyFormatter.buildPayload(entry: entry)

        XCTAssertTrue(payload.hasAISummary)
        XCTAssertEqual(payload.tweetCount, 3)
        XCTAssertEqual(payload.githubRepoCount, 2)
        XCTAssertEqual(payload.linkCount, 1)

        XCTAssertTrue(payload.text.contains("AI Summary:"))
        XCTAssertTrue(payload.text.contains("cut coding costs by 95%"))
        XCTAssertTrue(payload.text.contains("Tweets:"))
        XCTAssertTrue(payload.text.contains("@alice (https://x.com/alice/status/101)"))
        XCTAssertTrue(payload.text.contains("@bob (https://x.com/bob/status/102)"))
        XCTAssertTrue(payload.text.contains("@carol (https://x.com/carol/status/103)"))
        XCTAssertTrue(payload.text.contains("Quoted @dave (https://x.com/dave/status/999)"))
        XCTAssertTrue(payload.text.contains("GitHub Repos:\n- https://github.com/alice/fast-agent\n- https://github.com/bob/bench-suite"))
        XCTAssertTrue(payload.text.contains("Links:\n- https://example.com/guide"))
        XCTAssertTrue(payload.summaryBadge.contains("AI summary"))
        XCTAssertTrue(payload.summaryBadge.contains("3 tweets"))
        XCTAssertTrue(payload.summaryBadge.contains("2 GitHub repos"))
    }

    func testSingleXPostFormatsBodyQuotedAndGitHubRepo() {
        let html = """
        <p><em>Your X circle · 14 likes · 2 reposts · 3 bookmarks</em></p>
        <p>Shipped v2 of the CLI at <a href="https://github.com/rohan/demo-cli">github.com/rohan/demo-cli</a> — notes here: <a href="https://example.com/notes">example.com/notes</a></p>
        <p><a href="https://x.com/other/status/555">Quoted @other</a></p>
        """
        let entry = RSSEntry(
            id: 43,
            feedId: 7,
            title: "@dev: Shipped v2 of the CLI",
            url: "https://x.com/dev/status/123",
            author: "@dev",
            content: html,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_000),
            feed: EntryFeedRef(id: 7, title: "Trending AI on X")
        )

        let payload = PostCopyFormatter.buildPayload(entry: entry)
        XCTAssertFalse(payload.hasAISummary)
        XCTAssertEqual(payload.tweetCount, 1)
        XCTAssertEqual(payload.githubRepoCount, 1)
        XCTAssertEqual(payload.linkCount, 1)
        XCTAssertTrue(payload.text.contains("https://github.com/rohan/demo-cli"))
        XCTAssertTrue(payload.text.contains("https://example.com/notes"))
        XCTAssertTrue(payload.text.contains("Quoted Posts:"))
        XCTAssertTrue(payload.text.contains("https://x.com/other/status/555"))
    }

    func testStandardArticleIncludesYouTubeSummaryAndDeduplicatesLinks() {
        let html = """
        <h2>Overview</h2>
        <p>Read the <a href="https://github.com/org/repo">source repo</a> and <a href="https://github.com/org/repo/">mirror</a>.</p>
        <p>Full benchmark at <a href="https://example.com/bench">example.com/bench</a>.</p>
        """
        let entry = RSSEntry(
            id: 44,
            feedId: 1,
            title: "Benchmarking Swift Parsers",
            url: "https://example.com/article",
            content: html,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_000),
            feed: EntryFeedRef(id: 1, title: "Swift Blog")
        )
        let yt = YouTubeSummary(videoId: "abc", durationSeconds: 300, summary: "Key takeaway: 3x faster parsing.")
        let payload = PostCopyFormatter.buildPayload(entry: entry, youtubeSummary: yt)

        XCTAssertTrue(payload.hasAISummary)
        XCTAssertEqual(payload.githubRepoCount, 1)
        XCTAssertEqual(payload.linkCount, 1)
        XCTAssertTrue(payload.text.contains("AI Summary:\nKey takeaway: 3x faster parsing."))
        XCTAssertTrue(payload.text.contains("source repo (https://github.com/org/repo)"))
        XCTAssertTrue(payload.text.contains("GitHub Repos:\n- https://github.com/org/repo"))
    }
}
