import Foundation
import XCTest
@testable import FeedlyClassicCore

final class LocalCacheStoreTests: XCTestCase {
    func testSnapshotMutationAndFaviconRoundTrip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FeedlyClassicCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalCacheStore(baseDirectory: tempDir)
        let entry = RSSEntry(
            id: 42,
            feedId: 1,
            title: "Cached Story",
            url: "https://example.com/42",
            content: "<p>Hello</p>",
            publishedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let snapshot = CachedSnapshot(
            categories: [RSSCategory(id: 1, title: "Tech")],
            feeds: [RSSFeed(id: 1, categoryId: 1, categoryTitle: "Tech", title: "Example", siteURL: "https://example.com", feedURL: "https://example.com/rss")],
            counters: FeedCounters(reads: [:], unreads: [1: 1]),
            entriesByID: [42: entry],
            lastSyncedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )

        try await store.saveSnapshot(snapshot)
        let loaded = await store.loadSnapshot()
        XCTAssertEqual(loaded?.categories.first?.title, "Tech")
        XCTAssertEqual(loaded?.feeds.first?.id, 1)
        XCTAssertEqual(loaded?.counters.unreadCount(forFeedId: 1), 1)
        XCTAssertEqual(loaded?.entriesByID[42]?.title, "Cached Story")

        try await store.enqueueMutation(.setStatus(entryIDs: [42], status: .read))
        try await store.enqueueMutation(.toggleBookmark(entryId: 42))
        let queue = await store.loadPendingMutations()
        XCTAssertEqual(queue.count, 2)
        try await store.replacePendingMutations([])
        let cleared = await store.loadPendingMutations()
        XCTAssertTrue(cleared.isEmpty)

        let iconData = Data([1, 2, 3, 4])
        try await store.saveFavicon(iconData, feedId: 1)
        let loadedIcon = await store.loadFavicon(feedId: 1)
        XCTAssertEqual(loadedIcon, iconData)
    }
}
