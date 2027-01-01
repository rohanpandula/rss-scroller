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

    func testGroupIntoSectionsBySourceAndAggregatedTopic() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cats = [
            RSSCategory(id: 2, title: "Tech"),
            RSSCategory(id: 3, title: "Apple & iOS"),
            RSSCategory(id: 4, title: "Photography")
        ]
        let feeds = [
            RSSFeed(id: 1, categoryId: 2, categoryTitle: "Tech", title: "The Verge", siteURL: "https://theverge.com", feedURL: "https://theverge.com/rss"),
            RSSFeed(id: 2, categoryId: 2, categoryTitle: "Tech", title: "Hacker News", siteURL: "https://news.ycombinator.com", feedURL: "https://hnrss.org/frontpage"),
            RSSFeed(id: 3, categoryId: 4, categoryTitle: "Photography", title: "PetaPixel", siteURL: "https://petapixel.com", feedURL: "https://petapixel.com/feed"),
            RSSFeed(id: 4, categoryId: 4, categoryTitle: "Photography", title: "DPReview", siteURL: "https://dpreview.com", feedURL: "https://dpreview.com/feed"),
            RSSFeed(id: 5, categoryId: 3, categoryTitle: "Apple & iOS", title: "9to5Mac", siteURL: "https://9to5mac.com", feedURL: "https://9to5mac.com/feed")
        ]
        let entries = [
            RSSEntry(id: 10, feedId: 1, title: "Verge Story", url: "https://theverge.com/1", content: "<p>a</p>", publishedAt: now.addingTimeInterval(300), feed: EntryFeedRef(id: 1, title: "The Verge")),
            RSSEntry(id: 11, feedId: 2, title: "HN Story", url: "https://hn.example/1", content: "<p>b</p>", publishedAt: now.addingTimeInterval(200), feed: EntryFeedRef(id: 2, title: "Hacker News")),
            RSSEntry(id: 12, feedId: 3, title: "Lens Review", url: "https://petapixel.com/1", content: "<p>c</p>", publishedAt: now.addingTimeInterval(400), feed: EntryFeedRef(id: 3, title: "PetaPixel")),
            RSSEntry(id: 13, feedId: 4, title: "Camera News", url: "https://dpreview.com/1", content: "<p>d</p>", publishedAt: now.addingTimeInterval(150), feed: EntryFeedRef(id: 4, title: "DPReview")),
            RSSEntry(id: 14, feedId: 5, title: "iOS Beta", url: "https://9to5mac.com/1", content: "<p>e</p>", publishedAt: now.addingTimeInterval(100), feed: EntryFeedRef(id: 5, title: "9to5Mac"))
        ]

        let sections = PageChunker.groupIntoSections(
            entries: entries,
            feeds: feeds,
            categories: cats,
            aggregatedTopicCategoryIDs: [3, 4],
            sortOrder: .latest
        )
        XCTAssertEqual(sections.count, 4)
        XCTAssertEqual(sections[0].title, "Photography")
        XCTAssertTrue(sections[0].isTopic)
        XCTAssertEqual(sections[0].entries.map(\.id), [12, 13])

        XCTAssertEqual(sections[1].title, "The Verge")
        XCTAssertFalse(sections[1].isTopic)

        XCTAssertEqual(sections[2].title, "Hacker News")
        XCTAssertFalse(sections[2].isTopic)

        XCTAssertEqual(sections[3].title, "Apple & iOS")
        XCTAssertTrue(sections[3].isTopic)

        let total = sections.reduce(0) { $0 + $1.entries.count }
        XCTAssertEqual(total, entries.count)
    }

    func testNarrowDuoCoverItemsPerPageWithExactChromeReserve() {
        // Closed Duo viewport ~554pt tall after header, 352pt wide, grouped section header (38) + pageBar (52) = 90
        let magCompact = PageChunker.itemsPerPage(
            viewportHeight: 554,
            viewportWidth: 352,
            viewMode: .magazine,
            density: .compact,
            chromeHeight: 90
        )
        XCTAssertEqual(magCompact, 3)

        let titleCompact = PageChunker.itemsPerPage(
            viewportHeight: 554,
            viewportWidth: 352,
            viewMode: .titleOnly,
            density: .compact,
            chromeHeight: 90
        )
        XCTAssertEqual(titleCompact, 6)
    }
}

extension PageChunkerTests {
    func testSingleCardInShortViewport() {
        for width in [352.0, 393.0] {
            XCTAssertEqual(PageChunker.itemsPerPage(viewportHeight: 554, viewportWidth: width,
                                                    viewMode: .cards, density: .comfortable, chromeHeight: 90), 1)
        }
    }
}

extension PageChunkerTests {
    func testMixedCardHeightsKeepSmallRowsTogether() {
        let items = (1...3).map { makeEntry($0) }
        let pages = PageChunker.singleColumnCardPages(entries: items, height: 464, density: .compact, isCover: true) {
            $0.id != 1
        }
        XCTAssertEqual(pages.map { $0.map(\.id) }, [[1, 2], [3]])
    }

    func testPackSmallSourcesIntoSingleCondensedPageOnDuo() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func sec(_ feedId: Int, _ title: String, _ count: Int) -> PageChunker.StreamSection {
            let items = (0..<count).map { i in
                RSSEntry(
                    id: feedId * 100 + i,
                    feedId: feedId,
                    title: "\(title) Story \(i)",
                    url: "https://example.com/\(feedId)/\(i)",
                    content: "<p>Summary \(i)</p>",
                    publishedAt: now.addingTimeInterval(Double(-i * 60)),
                    feed: EntryFeedRef(id: feedId, title: title)
                )
            }
            return PageChunker.StreamSection(
                id: "source-\(feedId)",
                kind: .newsSource(feedId: feedId, title: title),
                title: title,
                destination: .feed(id: feedId, title: title),
                entries: items,
                isTopic: false,
                leadFeedId: feedId
            )
        }

        let sections = [
            sec(1, "Simon Willison", 2),
            sec(2, "The Verge", 2),
            sec(3, "Linus Tech Tips", 1)
        ]

        let packed = PageChunker.packSectionsIntoPages(
            sections: sections,
            viewportHeight: 620,
            viewportWidth: 352,
            viewMode: .magazine,
            density: .compact,
            capPerSectionToOnePage: true,
            isCover: true
        )

        // All 3 small sources fit onto 1 condensed page (or at most 2 if tight), never 3 separate pages.
        XCTAssertLessThanOrEqual(packed.count, 2)
        XCTAssertTrue(packed.first?.isCondensed ?? false)
        let allIDs = packed.flatMap(\.entries).map(\.id)
        XCTAssertEqual(allIDs.count, 5)
        XCTAssertEqual(Set(allIDs).count, 5)
    }

    func testPackFirstFitIsolatesBusyCappedSourceAndCombinesSmallNeighbors() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func sec(_ feedId: Int, _ title: String, _ count: Int) -> PageChunker.StreamSection {
            let items = (0..<count).map { i in
                RSSEntry(
                    id: feedId * 100 + i,
                    feedId: feedId,
                    title: "\(title) Story \(i)",
                    url: "https://example.com/\(feedId)/\(i)",
                    content: "<p>Summary \(i)</p>",
                    publishedAt: now.addingTimeInterval(Double(-i * 60)),
                    feed: EntryFeedRef(id: feedId, title: title)
                )
            }
            return PageChunker.StreamSection(
                id: "source-\(feedId)",
                kind: .newsSource(feedId: feedId, title: title),
                title: title,
                destination: .feed(id: feedId, title: title),
                entries: items,
                isTopic: false,
                leadFeedId: feedId
            )
        }

        let sections = [
            sec(1, "Simon Willison", 1),
            sec(2, "Hacker News", 12), // busy capped source in Today view
            sec(3, "Linus Tech Tips", 1)
        ]

        let packed = PageChunker.packSectionsIntoPages(
            sections: sections,
            viewportHeight: 620,
            viewportWidth: 352,
            viewMode: .magazine,
            density: .compact,
            capPerSectionToOnePage: true,
            isCover: true
        )

        XCTAssertEqual(packed.count, 2)
        XCTAssertTrue(packed[0].isCondensed)
        XCTAssertEqual(packed[0].slices.map(\.section.title), ["Simon Willison", "Linus Tech Tips"])
        XCTAssertFalse(packed[1].isCondensed)
        XCTAssertEqual(packed[1].slices[0].section.title, "Hacker News")
        XCTAssertTrue(packed[1].slices[0].isCappedPreview)
    }

    func testMultiPageSectionStaysDedicatedInAllView() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func sec(_ feedId: Int, _ title: String, _ count: Int) -> PageChunker.StreamSection {
            let items = (0..<count).map { i in
                RSSEntry(
                    id: feedId * 100 + i,
                    feedId: feedId,
                    title: "\(title) Story \(i)",
                    url: "https://example.com/\(feedId)/\(i)",
                    content: "<p>Summary \(i)</p>",
                    publishedAt: now.addingTimeInterval(Double(-i * 60)),
                    feed: EntryFeedRef(id: feedId, title: title)
                )
            }
            return PageChunker.StreamSection(
                id: "source-\(feedId)",
                kind: .newsSource(feedId: feedId, title: title),
                title: title,
                destination: .feed(id: feedId, title: title),
                entries: items,
                isTopic: false,
                leadFeedId: feedId
            )
        }

        let sections = [
            sec(1, "Alpha", 1),
            sec(2, "Busy", 10),
            sec(3, "Beta", 1)
        ]

        let packed = PageChunker.packSectionsIntoPages(
            sections: sections,
            viewportHeight: 620,
            viewportWidth: 352,
            viewMode: .titleOnly,
            density: .compact,
            capPerSectionToOnePage: false,
            isCover: true
        )

        let busyPages = packed.filter { $0.slices.contains(where: { $0.section.title == "Busy" }) }
        XCTAssertGreaterThan(busyPages.count, 1)
        for p in busyPages {
            XCTAssertFalse(p.isCondensed)
            XCTAssertGreaterThan(p.slices[0].pageCount, 1)
        }

        let smallPages = packed.filter { $0.slices.contains(where: { $0.section.title == "Alpha" }) }
        XCTAssertEqual(smallPages.count, 1)
        XCTAssertEqual(smallPages[0].slices.map(\.section.title), ["Alpha", "Beta"])
    }

    func testPackRespectsMaxSectionsPerPageAndTitleCardsBudgets() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let sixSingles = (1...6).map { fid in
            PageChunker.StreamSection(
                id: "source-\(fid)",
                kind: .newsSource(feedId: fid, title: "Feed \(fid)"),
                title: "Feed \(fid)",
                destination: .feed(id: fid, title: "Feed \(fid)"),
                entries: [RSSEntry(
                    id: fid,
                    feedId: fid,
                    title: "Single \(fid)",
                    url: "https://example.com/\(fid)",
                    content: "<p>Text</p>",
                    publishedAt: now,
                    feed: EntryFeedRef(id: fid, title: "Feed \(fid)")
                )],
                isTopic: false,
                leadFeedId: fid
            )
        }

        let titlePacked = PageChunker.packSectionsIntoPages(
            sections: sixSingles,
            viewportHeight: 700,
            viewportWidth: 393,
            viewMode: .titleOnly,
            density: .compact,
            capPerSectionToOnePage: true,
            maxSectionsPerPage: 4
        )
        XCTAssertEqual(titlePacked.count, 2)
        XCTAssertEqual(titlePacked[0].slices.count, 4)
        XCTAssertEqual(titlePacked[1].slices.count, 2)

        let cardPacked = PageChunker.packSectionsIntoPages(
            sections: Array(sixSingles.prefix(4)),
            viewportHeight: 700,
            viewportWidth: 393,
            viewMode: .cards,
            density: .compact,
            capPerSectionToOnePage: true,
            hasImage: { _ in false },
            maxSectionsPerPage: 4
        )
        XCTAssertLessThan(cardPacked.count, 4)
        XCTAssertEqual(cardPacked.flatMap(\.entries).count, 4)
    }

    func testOverviewPanelLayoutFitsViewportAndResizesMonotonically() {
        let viewports: [(Double, Double)] = [
            (352, 554),  // iPhone Duo Closed
            (393, 720),  // Standard iPhone
            (834, 1060)  // iPad Pro 11"
        ]

        for (w, h) in viewports {
            let headerReserve = 24.0
            let verticalPad = 14.0
            let footerReserve = 34.0
            let usable = h - headerReserve - verticalPad - footerReserve
            var prevArea = Double.greatestFiniteMagnitude

            for count in 1...6 {
                let layout = PageChunker.overviewPanelLayout(
                    count: count,
                    viewportWidth: w,
                    viewportHeight: h,
                    hasFooterStrip: true
                )
                XCTAssertEqual(layout.count, count)
                XCTAssertGreaterThan(layout.cardHeight, 0)
                XCTAssertGreaterThan(layout.leadHeight, 0)
                XCTAssertGreaterThanOrEqual(layout.cardSummaryLines, 1)

                let totalHeight: Double
                if layout.hasFullWidthLead {
                    let rem = count - 1
                    let rows = ceil(Double(rem) / Double(layout.gridColumns))
                    totalHeight = layout.leadHeight + rows * layout.cardHeight + rows * layout.spacing
                } else {
                    let rows = ceil(Double(count) / Double(layout.gridColumns))
                    totalHeight = rows * layout.cardHeight + (rows - 1.0) * layout.spacing
                }
                XCTAssertLessThanOrEqual(totalHeight, usable + 0.5, "Overflow for count=\(count) at \(w)x\(h)")

                let totalArea: Double
                if layout.hasFullWidthLead {
                    totalArea = (w * layout.leadHeight) + Double(count - 1) * (w / Double(layout.gridColumns)) * layout.cardHeight
                } else {
                    totalArea = Double(count) * (w / Double(layout.gridColumns)) * layout.cardHeight
                }
                let avgArea = totalArea / Double(count)
                XCTAssertLessThanOrEqual(avgArea, prevArea + 1.0, "Average panel area grew from \(count - 1) to \(count) at \(w)x\(h)")
                prevArea = avgArea
            }
        }
    }

    func testExtractEditorialSummaryStripsTitleAndPrefersSentenceBoundary() {
        let html = "<p>Apple ships new SwiftUI tools: Developers get faster previews and improved layout primitives. Memory usage also drops by 30% in large lists. Additional benchmarking details follow in the appendix.</p>"
        let summary = HTMLContentParser.extractEditorialSummary(
            html: html,
            title: "Apple ships new SwiftUI tools",
            maxLength: 120
        )
        XCTAssertFalse(summary.lowercased().hasPrefix("apple ships new swiftui tools"))
        XCTAssertTrue(summary.hasPrefix("Developers get faster previews"))
        XCTAssertTrue(summary.hasSuffix("."), "Expected clean sentence boundary, got: \(summary)")
        XCTAssertLessThanOrEqual(summary.count, 120)

        let entities = HTMLContentParser.extractEditorialSummary(
            html: "<p>It&#x27;s a great release &amp; worth upgrading.</p>",
            title: "Other Title",
            maxLength: 200
        )
        XCTAssertEqual(entities, "It's a great release & worth upgrading.")
    }

    func testShouldUseAdaptivePanelsForAnyOneToSixStoryPage() {
        for count in 1...6 {
            XCTAssertTrue(PageChunker.shouldUseAdaptivePanels(pageEntryCount: count, viewMode: .magazine))
            XCTAssertTrue(PageChunker.shouldUseAdaptivePanels(pageEntryCount: count, viewMode: .cards))
            XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: count, viewMode: .titleOnly))
            XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: count, viewMode: .fullArticles))
        }
        XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 0, viewMode: .magazine))
        XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 7, viewMode: .magazine))
        XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 4, viewMode: .cards, isMagazineCover: true))
        XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 4, viewMode: .magazine, hasHeroHighlights: true))
    }

    func testExtractEditorialSummaryStripsHandlePrefixTweetDuplication() {
        let html = "<p>Snapchat is getting major safety changes for teenagers as Snap agrees to pay $350 million in a landmark settlement.</p>"
        let dup = HTMLContentParser.extractEditorialSummary(
            html: html,
            title: "@petapixel: Snapchat is getting major safety changes for teenagers as Snap agrees to pay $350 million...",
            maxLength: 200
        )
        XCTAssertEqual(dup, "", "Expected duplicate tweet body to be suppressed when already shown in headline")
    }

    func testAdaptivePanelsCapOnNarrowDuoAndAvoidSquishedHero() {
        XCTAssertTrue(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 4, viewMode: .magazine, viewportWidth: 352))
        XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 5, viewMode: .magazine, viewportWidth: 352))
        XCTAssertFalse(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 6, viewMode: .magazine, viewportWidth: 352))
        XCTAssertTrue(PageChunker.shouldUseAdaptivePanels(pageEntryCount: 6, viewMode: .magazine, viewportWidth: 834))

        let fiveNarrow = PageChunker.overviewPanelLayout(count: 5, viewportWidth: 352, viewportHeight: 554, hasFooterStrip: false)
        XCTAssertFalse(fiveNarrow.hasFullWidthLead)
        XCTAssertFalse(fiveNarrow.usesTopHeroImage)
    }
}
