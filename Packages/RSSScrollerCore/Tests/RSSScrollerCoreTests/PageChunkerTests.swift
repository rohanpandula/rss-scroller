import Foundation
import XCTest
@testable import RSSScrollerCore

final class PageChunkerTests: XCTestCase {
    private func makeEntry(_ id: Int, status: EntryStatus = .unread, hasImage: Bool = false) -> RSSEntry {
        let content = hasImage ? #"<img src="https://example.com/\#(id).jpg"><p>Story \#(id)</p>"# : "<p>Story \(id)</p>"
        return RSSEntry(
            id: id,
            feedId: 1,
            title: "Title \(id)",
            url: "https://example.com/\(id)",
            content: content,
            publishedAt: Date(timeIntervalSince1970: Double(1_700_000_000 + id * 60)),
            status: status
        )
    }

    func testItemsPerPageAcrossModesAndDevices() {
        let titleCompactPhone = PageChunker.itemsPerPage(viewportHeight: 720, viewportWidth: 393, viewMode: .titleOnly, density: .compact)
        let titleComfortPhone = PageChunker.itemsPerPage(viewportHeight: 720, viewportWidth: 393, viewMode: .titleOnly, density: .comfortable)
        XCTAssertGreaterThan(titleCompactPhone, titleComfortPhone)
        XCTAssertGreaterThanOrEqual(titleCompactPhone, 9)

        let magPhone = PageChunker.itemsPerPage(viewportHeight: 720, viewportWidth: 393, viewMode: .magazine, density: .compact)
        let magIPad = PageChunker.itemsPerPage(viewportHeight: 900, viewportWidth: 1024, viewMode: .magazine, density: .compact)
        XCTAssertGreaterThan(magIPad, magPhone)

        let cardsPhone = PageChunker.itemsPerPage(viewportHeight: 720, viewportWidth: 393, viewMode: .cards, density: .compact)
        let cardsIPad = PageChunker.itemsPerPage(viewportHeight: 900, viewportWidth: 1024, viewMode: .cards, density: .compact)
        XCTAssertEqual(cardsPhone, 2)
        XCTAssertGreaterThanOrEqual(cardsIPad, 4)

        XCTAssertEqual(PageChunker.itemsPerPage(viewportHeight: 800, viewportWidth: 1024, viewMode: .fullArticles, density: .compact), 1)
    }

    func testPaginateAndPassedIDs() {
        let entries = [
            makeEntry(1, status: .unread),
            makeEntry(2, status: .read),
            makeEntry(3, status: .unread),
            makeEntry(4, status: .unread),
            makeEntry(5, status: .unread)
        ]
        let pages = PageChunker.paginate(entries: entries, pageSize: 2)
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages[2].count, 1)

        // Advancing from page 0 -> 1 returns only unread IDs on page 0
        XCTAssertEqual(PageChunker.entryIDsPassedWhenAdvancing(from: 0, to: 1, pages: pages), [1])
        // Going backwards returns empty
        XCTAssertEqual(PageChunker.entryIDsPassedWhenAdvancing(from: 2, to: 1, pages: pages), [])
        // Jumping 0 -> 2 marks unread on pages 0 and 1
        XCTAssertEqual(PageChunker.entryIDsPassedWhenAdvancing(from: 0, to: 2, pages: pages), [1, 3, 4])
    }

    func testSplitTodayHighlights() {
        let entries = [
            makeEntry(1, hasImage: false),
            makeEntry(2, hasImage: true),
            makeEntry(3, hasImage: true),
            makeEntry(4, hasImage: false),
            makeEntry(5, hasImage: true),
            makeEntry(6, hasImage: true)
        ]
        let (highlights, remainder) = PageChunker.splitTodayHighlights(entries: entries, maxHighlights: 3)
        XCTAssertEqual(highlights.map(\.id), [2, 3, 5])
        XCTAssertEqual(remainder.map(\.id), [1, 4, 6])
    }

    func testBuildMagazineCoverRankingAndDiversity() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func entry(_ id: Int, feed: Int, image: Bool = true, unread: Bool = true) -> RSSEntry {
            RSSEntry(
                id: id,
                feedId: feed,
                title: "Story \(id)",
                url: "https://example.com/\(id)",
                content: image ? #"<img src="https://example.com/\#(id).jpg"><p>Text</p>"# : "<p>Text</p>",
                publishedAt: now.addingTimeInterval(Double(id * 60)),
                status: unread ? .unread : .read
            )
        }

        // Under 5 entries returns no cover
        let small = [entry(1, feed: 1), entry(2, feed: 2), entry(3, feed: 3), entry(4, feed: 4)]
        let smallCover = PageChunker.buildMagazineCover(entries: small, triageScores: [:])
        XCTAssertFalse(smallCover.hasCover)
        XCTAssertEqual(smallCover.remainder.count, 4)

        // With 7 entries across 5+ feeds, highest score leads and topFour are diverse
        let pool = [
            entry(1, feed: 10),
            entry(2, feed: 10), // same feed as lead
            entry(3, feed: 20),
            entry(4, feed: 30),
            entry(5, feed: 40),
            entry(6, feed: 50),
            entry(7, feed: 60)
        ]
        let scores: [Int: TriagePrediction] = [
            1: TriagePrediction(articleId: 1, bucket: .mustRead, score: 95, reason: "Lead pick"),
            2: TriagePrediction(articleId: 2, bucket: .mustRead, score: 92, reason: "Same feed"),
            3: TriagePrediction(articleId: 3, bucket: .mustRead, score: 85, reason: "Feed 20"),
            4: TriagePrediction(articleId: 4, bucket: .mustRead, score: 80, reason: "Feed 30"),
            5: TriagePrediction(articleId: 5, bucket: .skim, score: 75, reason: "Feed 40"),
            6: TriagePrediction(articleId: 6, bucket: .skim, score: 70, reason: "Feed 50"),
            7: TriagePrediction(articleId: 7, bucket: .skip, score: 20, reason: "Low")
        ]
        let cover = PageChunker.buildMagazineCover(entries: pool, triageScores: scores)
        XCTAssertTrue(cover.hasCover)
        XCTAssertEqual(cover.lead?.id, 1)
        XCTAssertEqual(cover.topFour.map(\.id), [3, 4, 5, 6])
        XCTAssertEqual(cover.remainder.map(\.id), [2, 7])
        XCTAssertEqual(Set(cover.allCoverEntries.map(\.id)).count, 5)
        XCTAssertEqual(cover.allCoverEntries.count + cover.remainder.count, pool.count)
    }
}
