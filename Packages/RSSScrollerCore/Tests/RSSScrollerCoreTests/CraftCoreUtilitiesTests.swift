import XCTest
@testable import RSSScrollerCore

final class CraftCoreUtilitiesTests: XCTestCase {
    func testInFlightMutationGateCoalescesAndProtectsOwnership() {
        var gate = InFlightMutationGate()
        let token1 = gate.begin(key: "follow:42")
        XCTAssertNotNil(token1)
        XCTAssertTrue(gate.isInFlight(key: "follow:42"))
        // Duplicate attempt while active is rejected
        XCTAssertNil(gate.begin(key: "follow:42"))

        // Wrong token cannot release key
        XCTAssertFalse(gate.finish(key: "follow:42", token: UUID()))
        XCTAssertTrue(gate.isInFlight(key: "follow:42"))

        // Owning token releases cleanly
        XCTAssertTrue(gate.finish(key: "follow:42", token: token1!))
        XCTAssertFalse(gate.isInFlight(key: "follow:42"))

        // Next registration succeeds with a new token; stale token1 cannot clear it
        let token2 = gate.begin(key: "follow:42")
        XCTAssertNotNil(token2)
        XCTAssertFalse(gate.finish(key: "follow:42", token: token1!))
        XCTAssertTrue(gate.isInFlight(key: "follow:42"))
        XCTAssertTrue(gate.finish(key: "follow:42", token: token2!))
    }

    func testSyncRefreshCoalescerUpgradesWeakerRefreshToTrailing() {
        var coalescer = SyncRefreshCoalescer()
        XCTAssertEqual(coalescer.request(triggerServerRefresh: false), .startNow)
        XCTAssertEqual(coalescer.request(triggerServerRefresh: false), .coalesce)
        // Stronger request during weak sync queues trailing refresh
        XCTAssertEqual(coalescer.request(triggerServerRefresh: true), .queuedTrailingRefresh)
        // Additional strong request coalesces into the same trailing refresh
        XCTAssertEqual(coalescer.request(triggerServerRefresh: true), .coalesce)

        // Finishing weak sync instructs caller to immediately start trailing server refresh
        XCTAssertTrue(coalescer.finish())
        XCTAssertTrue(coalescer.isRunning)
        XCTAssertTrue(coalescer.runningIncludesServerRefresh)

        // Weak sync arriving during strong sync simply coalesces
        XCTAssertEqual(coalescer.request(triggerServerRefresh: false), .coalesce)
        XCTAssertNil(coalescer.finishNextMode())
        XCTAssertFalse(coalescer.isRunning)

        // Post-subscription mutation during weak sync guarantees a trailing metadata fetch
        XCTAssertEqual(coalescer.request(triggerServerRefresh: false), .startNow)
        coalescer.markMetadataDirty()
        XCTAssertEqual(coalescer.finishNextMode(), false)
        XCTAssertTrue(coalescer.isRunning)
        XCTAssertNil(coalescer.finishNextMode())
        XCTAssertFalse(coalescer.isRunning)
    }

    func testCommandPaletteMatcherRankingAndDiacritics() {
        let items = [
            CommandPaletteItem(id: "1", title: "Café Stories", category: "Feed", systemImage: "dot"),
            CommandPaletteItem(id: "2", title: "Settings", subtitle: "Appearance & sync", category: "Action", systemImage: "gear"),
            CommandPaletteItem(id: "3", title: "Triage Mode", category: "Action", systemImage: "rectangle.stack", keywords: ["swipe", "inbox"]),
            CommandPaletteItem(id: "4", title: "The Verge", category: "Feed", systemImage: "dot")
        ]

        XCTAssertEqual(CommandPaletteMatcher.rank(query: "", items: items).map(\.id), ["1", "2", "3", "4"])
        XCTAssertEqual(CommandPaletteMatcher.rank(query: "cafe", items: items).first?.id, "1")
        XCTAssertEqual(CommandPaletteMatcher.rank(query: "swipe", items: items).first?.id, "3")
        XCTAssertEqual(CommandPaletteMatcher.rank(query: "verge", items: items).first?.id, "4")
        XCTAssertEqual(CommandPaletteMatcher.rank(query: "trmd", items: items).first?.id, "3") // ordered subsequence
        XCTAssertTrue(CommandPaletteMatcher.rank(query: "zzzzzz", items: items).isEmpty)
    }

    func testHeadlineBalancerPreventsOrphansAndSkipsUnsafeTitles() {
        // Multi-word editorial title joins last two short words with NBSP
        let balanced = HeadlineBalancer.balanceForEditorialDisplay("Apple introduces faster chips for new Mac")
        XCTAssertEqual(balanced, "Apple introduces faster chips for new\u{00A0}Mac")

        // Short (< 4 words) untouched
        XCTAssertEqual(HeadlineBalancer.balanceForEditorialDisplay("Short title here"), "Short title here")

        // URL untouched
        let urlTitle = "Check out https://example.com/some/path now please"
        XCTAssertEqual(HeadlineBalancer.balanceForEditorialDisplay(urlTitle), urlTitle)

        // Handles / slashes / hyphens in tail untouched
        XCTAssertEqual(HeadlineBalancer.balanceForEditorialDisplay("Big announcement today from @levelsio live"), "Big announcement today from @levelsio live")
        XCTAssertEqual(HeadlineBalancer.balanceForEditorialDisplay("Comparing chip design for multi-core laptops"), "Comparing chip design for multi-core laptops")

        // Long final word untouched
        let longLast = "Understanding the future of semiconductors and commercialization"
        XCTAssertEqual(HeadlineBalancer.balanceForEditorialDisplay(longLast), longLast)

        // CJK untouched
        let cjk = "新しい アップル 発表 について"
        XCTAssertEqual(HeadlineBalancer.balanceForEditorialDisplay(cjk), cjk)
    }

    func testPageChunkerBoundaryWidths() {
        let widths: [Double] = [350, 352, 384, 385, 480, 680, 980]
        for w in widths {
            let narrow = w < PageChunker.narrowWidthThreshold
            XCTAssertEqual(
                PageChunker.shouldUseAdaptivePanels(pageEntryCount: 5, viewMode: .magazine, viewportWidth: w),
                !narrow,
                "Unexpected adaptive cap at width \(w)"
            )
            XCTAssertTrue(
                PageChunker.shouldUseAdaptivePanels(pageEntryCount: 4, viewMode: .magazine, viewportWidth: w),
                "Expected 4-item adaptive panel support at width \(w)"
            )
            let layout = PageChunker.overviewPanelLayout(count: 3, viewportWidth: w, viewportHeight: 600, hasFooterStrip: true)
            XCTAssertGreaterThan(layout.cardHeight, 0)
            XCTAssertEqual(layout.isWide, w >= 480.0)
        }
    }
}
