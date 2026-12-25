import Foundation
import XCTest
@testable import FeedlyClassicCore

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
}
