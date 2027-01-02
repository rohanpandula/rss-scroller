import Foundation

public enum PageChunker {
    /// Unified narrow viewport threshold (iPhone Duo Closed ~352pt and compact phones < 385pt).
    public static let narrowWidthThreshold: Double = 385.0
    /// Reserved vertical height for the floating page bar (44pt hit targets + vertical margin).
    public static let pagedBarChromeReserve: Double = 60.0

    /// Calculates the exact whole number of items that fit cleanly inside a paged viewport.
    public static func itemsPerPage(
        viewportHeight: Double,
        viewportWidth: Double,
        viewMode: FeedViewMode,
        density: ViewDensity,
        chromeHeight: Double = 28.0
    ) -> Int {
        let usableHeight = max(220.0, viewportHeight - chromeHeight)
        let isWide = viewportWidth >= 680.0
        let isNarrowDuo = viewportWidth < narrowWidthThreshold

        switch viewMode {
        case .titleOnly:
            let rowHeight: Double = {
                if isNarrowDuo { return density == .compact ? 70.0 : 86.0 }
                return density == .compact ? 74.0 : 90.0
            }()
            let rows = max(3, Int(floor(usableHeight / rowHeight)))
            return min(rows, isWide ? 18 : 14)

        case .magazine:
            let rowHeight: Double = {
                if isNarrowDuo { return density == .compact ? 140.0 : 172.0 }
                if !isWide { return density == .compact ? 136.0 : 164.0 }
                return density == .compact ? 128.0 : 156.0
            }()
            let rows = max(2, Int(floor(usableHeight / rowHeight)))
            return min(rows * (isWide ? 2 : 1), isWide ? 12 : 8)

        case .cards:
            if isWide {
                let columns = viewportWidth >= 980.0 ? 3 : 2
                let cardHeight = density == .compact ? 290.0 : 330.0
                let rows = max(1, Int(floor(usableHeight / cardHeight)))
                return max(columns, min(columns * rows, 6))
            } else {
                let cardHeight = isNarrowDuo
                    ? (density == .compact ? 236.0 : 284.0)
                    : (density == .compact ? 290.0 : 350.0)
                let rows = max(1, Int(floor(usableHeight / cardHeight)))
                return max(1, min(rows, 3))
            }

        case .fullArticles:
            return 1
        }
    }

    /// A compact card without artwork needs much less room than a full image card.
    public static func singleColumnCardPages(
        entries: [RSSEntry], height: Double, density: ViewDensity, isCover: Bool,
        hasImage: (RSSEntry) -> Bool
    ) -> [[RSSEntry]] {
        let imageHeight = isCover ? (density == .compact ? 116.0 : 148.0) : (density == .compact ? 148.0 : 184.0)
        var pages: [[RSSEntry]] = []
        var page: [RSSEntry] = []
        var used = 0.0
        for entry in entries {
            let summary = HTMLContentParser.extractEditorialSummary(html: entry.content, title: entry.title, maxLength: 180)
            let textHeight = (density == .compact ? 94.0 : 100.0) + (summary.isEmpty ? 0 : 40)
            let required = textHeight + (hasImage(entry) ? imageHeight : 4) + 12
            if !page.isEmpty && (used + required > height || page.count == 3) {
                pages.append(page)
                page = []
                used = 0
            }
            page.append(entry)
            used += required
        }
        if !page.isEmpty { pages.append(page) }
        return pages
    }

    public static func paginate(entries: [RSSEntry], pageSize: Int) -> [[RSSEntry]] {
        guard !entries.isEmpty else { return [] }
        let safeSize = max(1, pageSize)
        var pages: [[RSSEntry]] = []
        pages.reserveCapacity((entries.count + safeSize - 1) / safeSize)
        var index = 0
        while index < entries.count {
            let end = min(index + safeSize, entries.count)
            pages.append(Array(entries[index..<end]))
            index = end
        }
        return pages
    }

    /// Returns entry IDs on pages passed when advancing forward (for Classic auto-mark-read on page turn).
    public static func entryIDsPassedWhenAdvancing(
        from oldPage: Int,
        to newPage: Int,
        pages: [[RSSEntry]]
    ) -> [Int] {
        guard newPage > oldPage, !pages.isEmpty else { return [] }
        let lower = max(0, oldPage)
        let upper = min(newPage, pages.count)
        guard lower < upper else { return [] }
        var ids: [Int] = []
        for idx in lower..<upper {
            for entry in pages[idx] where entry.isUnread {
                ids.append(entry.id)
            }
        }
        return ids
    }

    /// Splits visual stories for the iconic classic "Today" top cover carousel.
    public static func splitTodayHighlights(
        entries: [RSSEntry],
        maxHighlights: Int = 3
    ) -> (highlights: [RSSEntry], remainder: [RSSEntry]) {
        guard maxHighlights > 0, entries.count > maxHighlights else {
            return ([], entries)
        }
        var highlightIDs: Set<Int> = []
        var highlights: [RSSEntry] = []

        for entry in entries where entry.heroImageURL != nil {
            highlights.append(entry)
            highlightIDs.insert(entry.id)
            if highlights.count == maxHighlights { break }
        }

        if highlights.isEmpty {
            return ([], entries)
        }

        let remainder = entries.filter { !highlightIDs.contains($0.id) }
        return (highlights, remainder)
    }

    /// Magazine Front Cover split: 1 AI-ranked Lead Hero + 2x2 Top Stories grid + remainder pages.
    public struct MagazineCoverSplit: Equatable, Sendable {
        public let lead: RSSEntry?
        public let topFour: [RSSEntry]
        public let remainder: [RSSEntry]

        public init(lead: RSSEntry?, topFour: [RSSEntry], remainder: [RSSEntry]) {
            self.lead = lead
            self.topFour = topFour
            self.remainder = remainder
        }

        public var hasCover: Bool { lead != nil && topFour.count == 4 }

        public var allCoverEntries: [RSSEntry] {
            guard let lead else { return [] }
            return [lead] + topFour
        }
    }

    public static func buildMagazineCover(
        entries: [RSSEntry],
        triageScores: [Int: TriagePrediction]
    ) -> MagazineCoverSplit {
        guard entries.count >= 5 else {
            return MagazineCoverSplit(lead: nil, topFour: [], remainder: entries)
        }

        let ranked = entries.sorted { lhs, rhs in
            let s1 = coverScore(for: lhs, triageScores: triageScores)
            let s2 = coverScore(for: rhs, triageScores: triageScores)
            if s1 != s2 { return s1 > s2 }
            return lhs.publishedAt > rhs.publishedAt
        }

        let lead = ranked[0]
        let distinctFeeds = Set(ranked.map(\.feedId)).count
        let maxPerFeed = distinctFeeds >= 5 ? 1 : 2

        var feedCounts: [Int: Int] = [lead.feedId: 1]
        var topFour: [RSSEntry] = []
        var pickedIDs: Set<Int> = [lead.id]

        // Pass 1: diversify sources
        for candidate in ranked.dropFirst() {
            if topFour.count == 4 { break }
            let count = feedCounts[candidate.feedId, default: 0]
            if count < maxPerFeed {
                topFour.append(candidate)
                pickedIDs.insert(candidate.id)
                feedCounts[candidate.feedId] = count + 1
            }
        }

        // Pass 2: fill any remaining slots by rank
        if topFour.count < 4 {
            for candidate in ranked.dropFirst() {
                if topFour.count == 4 { break }
                if !pickedIDs.contains(candidate.id) {
                    topFour.append(candidate)
                    pickedIDs.insert(candidate.id)
                }
            }
        }

        let remainder = entries.filter { !pickedIDs.contains($0.id) }
        return MagazineCoverSplit(lead: lead, topFour: topFour, remainder: remainder)
    }

    private static func coverScore(for entry: RSSEntry, triageScores: [Int: TriagePrediction]) -> Double {
        let base = triageScores[entry.id]?.score ?? 50.0
        let unreadBoost = entry.isUnread ? 6.0 : 0.0
        let mediaBoost = (entry.heroImageURL != nil || entry.isYouTubeVideo) ? 5.0 : 0.0
        return base + unreadBoost + mediaBoost
    }

    // MARK: - Stream Organization by News Source vs Aggregated Topic

    public enum StreamSectionKind: Equatable, Hashable, Sendable {
        case aggregatedTopic(categoryId: Int, title: String)
        case newsSource(feedId: Int, title: String)
    }

    public struct StreamSection: Identifiable, Equatable, Sendable {
        public let id: String
        public let kind: StreamSectionKind
        public let title: String
        public let destination: StreamDestination
        public let entries: [RSSEntry]
        public let isTopic: Bool
        public let leadFeedId: Int?

        public init(
            id: String,
            kind: StreamSectionKind,
            title: String,
            destination: StreamDestination,
            entries: [RSSEntry],
            isTopic: Bool,
            leadFeedId: Int?
        ) {
            self.id = id
            self.kind = kind
            self.title = title
            self.destination = destination
            self.entries = entries
            self.isTopic = isTopic
            self.leadFeedId = leadFeedId
        }
    }

    public static func groupIntoSections(
        entries: [RSSEntry],
        feeds: [RSSFeed],
        categories: [RSSCategory],
        aggregatedTopicCategoryIDs: Set<Int>,
        triageScores: [Int: TriagePrediction] = [:],
        sortOrder: SortOrder = .latest
    ) -> [StreamSection] {
        guard !entries.isEmpty else { return [] }
        let feedCatMap = Dictionary(uniqueKeysWithValues: feeds.map { ($0.id, $0.categoryId) })
        let catTitleMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.title) })

        struct Bucket {
            let kind: StreamSectionKind
            let title: String
            let destination: StreamDestination
            let isTopic: Bool
            let leadFeedId: Int?
            var entries: [RSSEntry] = []
        }

        var buckets: [String: Bucket] = [:]
        var order: [String] = []

        for entry in entries {
            let catId = feedCatMap[entry.feedId]
            let key: String
            if let catId, aggregatedTopicCategoryIDs.contains(catId) {
                let title = catTitleMap[catId] ?? entry.feed?.categoryTitle ?? "Topic"
                key = "topic-\(catId)"
                if buckets[key] == nil {
                    buckets[key] = Bucket(
                        kind: .aggregatedTopic(categoryId: catId, title: title),
                        title: title,
                        destination: .category(id: catId, title: title),
                        isTopic: true,
                        leadFeedId: nil
                    )
                    order.append(key)
                }
            } else {
                let title = entry.sourceTitle
                key = "source-\(entry.feedId)"
                if buckets[key] == nil {
                    buckets[key] = Bucket(
                        kind: .newsSource(feedId: entry.feedId, title: title),
                        title: title,
                        destination: .feed(id: entry.feedId, title: title),
                        isTopic: false,
                        leadFeedId: entry.feedId
                    )
                    order.append(key)
                }
            }
            buckets[key]?.entries.append(entry)
        }

        let sections = order.compactMap { key -> StreamSection? in
            guard let b = buckets[key] else { return nil }
            return StreamSection(
                id: key,
                kind: b.kind,
                title: b.title,
                destination: b.destination,
                entries: b.entries,
                isTopic: b.isTopic,
                leadFeedId: b.leadFeedId
            )
        }

        return sections.sorted { lhs, rhs in
            switch sortOrder {
            case .topRanked:
                let s1 = lhs.entries.map { triageScores[$0.id]?.score ?? 50.0 }.max() ?? 50.0
                let s2 = rhs.entries.map { triageScores[$0.id]?.score ?? 50.0 }.max() ?? 50.0
                if s1 != s2 { return s1 > s2 }
                let d1 = lhs.entries.map(\.publishedAt).max() ?? .distantPast
                let d2 = rhs.entries.map(\.publishedAt).max() ?? .distantPast
                return d1 > d2
            case .oldest:
                let d1 = lhs.entries.map(\.publishedAt).min() ?? .distantFuture
                let d2 = rhs.entries.map(\.publishedAt).min() ?? .distantFuture
                return d1 < d2
            case .latest:
                let d1 = lhs.entries.map(\.publishedAt).max() ?? .distantPast
                let d2 = rhs.entries.map(\.publishedAt).max() ?? .distantPast
                return d1 > d2
            }
        }
    }

    // MARK: - Condensing Small News Sources Onto Shared Pages

    public struct SectionSlice: Identifiable, Equatable, Sendable {
        public let id: String
        public let section: StreamSection
        public let entries: [RSSEntry]
        public let pageIndex: Int
        public let pageCount: Int
        public let isCappedPreview: Bool

        public init(
            id: String,
            section: StreamSection,
            entries: [RSSEntry],
            pageIndex: Int,
            pageCount: Int,
            isCappedPreview: Bool
        ) {
            self.id = id
            self.section = section
            self.entries = entries
            self.pageIndex = pageIndex
            self.pageCount = pageCount
            self.isCappedPreview = isCappedPreview
        }
    }

    public struct PackedSectionPage: Equatable, Sendable {
        public let slices: [SectionSlice]

        public init(slices: [SectionSlice]) {
            self.slices = slices
        }

        public var entries: [RSSEntry] { slices.flatMap(\.entries) }
        public var isCondensed: Bool { slices.count > 1 }
    }

    /// Packs small single-page news sources (e.g. 1-3 articles) onto shared pages using First-Fit
    /// so low-volume feeds don't each strand on a mostly empty screen, while busy multi-page or
    /// capped sources retain their own dedicated pages.
    public static func packSectionsIntoPages(
        sections: [StreamSection],
        viewportHeight: Double,
        viewportWidth: Double,
        viewMode: FeedViewMode,
        density: ViewDensity,
        capPerSectionToOnePage: Bool,
        isCover: Bool = false,
        hasImage: (RSSEntry) -> Bool = { $0.heroImageURL != nil },
        maxSectionsPerPage: Int = 4
    ) -> [PackedSectionPage] {
        guard !sections.isEmpty else { return [] }
        let bottomChrome = pagedBarChromeReserve
        let headerHeight = 34.0
        let budgetHeight = max(220.0, viewportHeight - bottomChrome)
        let compact = density == .compact
        let isWide = viewportWidth >= 680.0
        let isNarrowDuo = viewportWidth < narrowWidthThreshold

        let perPage = itemsPerPage(
            viewportHeight: viewportHeight,
            viewportWidth: viewportWidth,
            viewMode: viewMode,
            density: density,
            chromeHeight: bottomChrome + headerHeight
        )

        func estimatedSliceHeight(_ entries: [RSSEntry]) -> Double {
            switch viewMode {
            case .titleOnly:
                let rowH = isNarrowDuo ? (compact ? 72.0 : 88.0) : (compact ? 76.0 : 92.0)
                return headerHeight + Double(entries.count) * rowH

            case .magazine:
                if isWide {
                    let rows = ceil(Double(entries.count) / 2.0)
                    let rowH = compact ? 128.0 : 156.0
                    return headerHeight + rows * rowH
                } else {
                    let rowH = isNarrowDuo ? (compact ? 138.0 : 168.0) : (compact ? 136.0 : 164.0)
                    return headerHeight + Double(entries.count) * rowH
                }

            case .cards:
                if isWide {
                    let cols = viewportWidth >= 980.0 ? 3.0 : 2.0
                    let rows = ceil(Double(entries.count) / cols)
                    let cardH = compact ? 290.0 : 330.0
                    return headerHeight + rows * cardH + 18.0
                } else {
                    let imageH = isCover ? (compact ? 116.0 : 148.0) : (compact ? 148.0 : 184.0)
                    var sum = headerHeight + 14.0
                    for entry in entries {
                        let summary = HTMLContentParser.extractEditorialSummary(html: entry.content, title: entry.title, maxLength: 180)
                        let textH = (compact ? 94.0 : 100.0) + (summary.isEmpty ? 0.0 : 40.0)
                        sum += textH + (hasImage(entry) ? imageH : 4.0) + 12.0
                    }
                    return sum
                }

            case .fullArticles:
                return budgetHeight
            }
        }

        var slices: [SectionSlice] = []
        for section in sections {
            guard !section.entries.isEmpty else { continue }
            let chunks: [[RSSEntry]] = (viewMode == .cards && !isWide)
                ? singleColumnCardPages(
                    entries: section.entries,
                    height: max(180.0, budgetHeight - headerHeight),
                    density: density,
                    isCover: isCover,
                    hasImage: hasImage
                )
                : paginate(entries: section.entries, pageSize: perPage)

            if capPerSectionToOnePage, let firstChunk = chunks.first {
                slices.append(SectionSlice(
                    id: "\(section.id)-p0",
                    section: section,
                    entries: firstChunk,
                    pageIndex: 0,
                    pageCount: 1,
                    isCappedPreview: section.entries.count > firstChunk.count
                ))
            } else {
                for (idx, chunk) in chunks.enumerated() {
                    slices.append(SectionSlice(
                        id: "\(section.id)-p\(idx)",
                        section: section,
                        entries: chunk,
                        pageIndex: idx,
                        pageCount: chunks.count,
                        isCappedPreview: false
                    ))
                }
            }
        }

        var buckets: [(slices: [SectionSlice], usedHeight: Double, canPackMore: Bool)] = []
        let safeMaxSections = max(1, maxSectionsPerPage)

        for slice in slices {
            if slice.pageCount > 1 || slice.isCappedPreview {
                buckets.append((slices: [slice], usedHeight: budgetHeight, canPackMore: false))
                continue
            }

            let h = estimatedSliceHeight(slice.entries)
            if let fitIndex = buckets.firstIndex(where: {
                $0.canPackMore && $0.slices.count < safeMaxSections && $0.usedHeight + h <= budgetHeight
            }) {
                buckets[fitIndex].slices.append(slice)
                buckets[fitIndex].usedHeight += h
            } else {
                buckets.append((slices: [slice], usedHeight: h, canPackMore: h < budgetHeight * 0.78))
            }
        }

        return buckets.map { PackedSectionPage(slices: $0.slices) }
    }

    // MARK: - Dynamic Big Panels for Small Overviews (1–6 Stories)

    public struct OverviewPanelLayout: Equatable, Sendable {
        public let count: Int
        public let isWide: Bool
        public let hasFullWidthLead: Bool
        public let gridColumns: Int
        public let spacing: Double
        public let leadHeight: Double
        public let cardHeight: Double
        public let leadSummaryLines: Int
        public let cardSummaryLines: Int
        public let leadTitleLines: Int
        public let cardTitleLines: Int
        public let usesTopHeroImage: Bool

        public init(
            count: Int,
            isWide: Bool,
            hasFullWidthLead: Bool,
            gridColumns: Int,
            spacing: Double,
            leadHeight: Double,
            cardHeight: Double,
            leadSummaryLines: Int,
            cardSummaryLines: Int,
            leadTitleLines: Int,
            cardTitleLines: Int,
            usesTopHeroImage: Bool
        ) {
            self.count = count
            self.isWide = isWide
            self.hasFullWidthLead = hasFullWidthLead
            self.gridColumns = gridColumns
            self.spacing = spacing
            self.leadHeight = leadHeight
            self.cardHeight = cardHeight
            self.leadSummaryLines = leadSummaryLines
            self.cardSummaryLines = cardSummaryLines
            self.leadTitleLines = leadTitleLines
            self.cardTitleLines = cardTitleLines
            self.usesTopHeroImage = usesTopHeroImage
        }
    }

    /// Returns true whenever a page (or whole single-page stream) should render
    /// dynamic big editorial panels instead of flat rows.
    /// Narrow Duo Closed caps single-page adaptive overview at 1–4 stories so 5–6 story
    /// feeds split cleanly into spacious 3-panel pages with room to breathe.
    public static func shouldUseAdaptivePanels(
        pageEntryCount: Int,
        viewMode: FeedViewMode,
        isMagazineCover: Bool = false,
        hasHeroHighlights: Bool = false,
        viewportWidth: Double? = nil
    ) -> Bool {
        guard !isMagazineCover, !hasHeroHighlights else { return false }
        guard viewMode == .magazine || viewMode == .cards else { return false }
        let maxCount = (viewportWidth.map { $0 < narrowWidthThreshold } ?? false) ? 4 : 6
        return pageEntryCount >= 1 && pageEntryCount <= maxCount
    }

    /// Computes exact non-overflowing panel geometry when an overview contains 1–6 stories,
    /// scaling panel heights and summary line counts dynamically so stories fill the screen.
    public static func overviewPanelLayout(
        count: Int,
        viewportWidth: Double,
        viewportHeight: Double,
        hasFooterStrip: Bool = true,
        avoidCenterCrease: Bool = false
    ) -> OverviewPanelLayout {
        let clampedCount = max(1, min(6, count))
        let isWide = viewportWidth >= 480.0
        let spacing = viewportWidth < narrowWidthThreshold ? 10.0 : 12.0

        let headerReserve = 30.0
        let verticalPad = 14.0
        let footerReserve = hasFooterStrip ? 34.0 : 6.0
        let usable = max(240.0, viewportHeight - headerReserve - verticalPad - footerReserve)

        var hasFullWidthLead = false
        var gridColumns = 1
        var leadHeight = 0.0
        var cardHeight = 0.0
        var leadSummaryLines = 3
        var cardSummaryLines = 2
        var leadTitleLines = 3
        var cardTitleLines = 2

        switch clampedCount {
        case 1:
            gridColumns = 1
            leadHeight = min(760.0, usable)
            cardHeight = leadHeight
            leadSummaryLines = 7
            cardSummaryLines = 7
            leadTitleLines = 4
            cardTitleLines = 4

        case 2:
            if viewportWidth >= 780.0 {
                gridColumns = 2
                cardHeight = min(680.0, usable)
                cardSummaryLines = 6
                cardTitleLines = 4
            } else {
                gridColumns = 1
                cardHeight = floor((usable - spacing) / 2.0)
                cardSummaryLines = cardHeight >= 210.0 ? 4 : 3
                cardTitleLines = 3
            }
            leadHeight = cardHeight
            leadSummaryLines = cardSummaryLines
            leadTitleLines = cardTitleLines

        case 3:
            if isWide {
                hasFullWidthLead = true
                gridColumns = 2
                leadHeight = floor((usable - spacing) * 0.46)
                cardHeight = floor((usable - spacing) - leadHeight)
                leadSummaryLines = 3
                cardSummaryLines = 3
                leadTitleLines = 4
                cardTitleLines = 4
            } else {
                gridColumns = 1
                cardHeight = floor((usable - spacing * 2.0) / 3.0)
                leadHeight = cardHeight
                cardSummaryLines = cardHeight >= 150.0 ? 3 : 2
                leadSummaryLines = cardSummaryLines
                cardTitleLines = 4
                leadTitleLines = 4
            }

        case 4:
            if isWide {
                gridColumns = 2
                cardHeight = floor((usable - spacing) / 2.0)
                cardSummaryLines = cardHeight >= 210.0 ? 4 : 3
                cardTitleLines = 4
            } else {
                gridColumns = 1
                cardHeight = floor((usable - spacing * 3.0) / 4.0)
                cardSummaryLines = 2
                cardTitleLines = 4
            }
            leadHeight = cardHeight
            leadSummaryLines = cardSummaryLines
            leadTitleLines = cardTitleLines

        case 5:
            if isWide {
                hasFullWidthLead = true
                gridColumns = 2
                leadHeight = floor((usable - spacing * 2.0) * 0.36)
                cardHeight = floor((usable - spacing * 2.0 - leadHeight) / 2.0)
                leadSummaryLines = 3
                cardSummaryLines = 2
                leadTitleLines = 4
                cardTitleLines = 4
            } else {
                hasFullWidthLead = false
                gridColumns = 1
                cardHeight = floor((usable - spacing * 4.0) / 5.0)
                leadHeight = cardHeight
                leadSummaryLines = cardHeight >= 90.0 ? 2 : 1
                cardSummaryLines = leadSummaryLines
                leadTitleLines = 3
                cardTitleLines = 3
            }

        default: // 6
            if isWide {
                gridColumns = (!avoidCenterCrease && viewportWidth >= 820.0) ? 3 : 2
                let rows = ceil(6.0 / Double(gridColumns))
                cardHeight = floor((usable - spacing * (rows - 1.0)) / rows)
                cardSummaryLines = cardHeight >= 190.0 ? 3 : 2
                cardTitleLines = 4
            } else {
                gridColumns = 1
                cardHeight = floor((usable - spacing * 5.0) / 6.0)
                cardSummaryLines = cardHeight >= 84.0 ? 2 : 1
                cardTitleLines = 3
            }
            leadHeight = cardHeight
            leadSummaryLines = cardSummaryLines
            leadTitleLines = cardTitleLines
        }

        let usesTopHeroImage = (clampedCount <= 2 && cardHeight >= 185.0) || cardHeight >= 200.0 || (isWide && cardHeight >= 190.0)

        return OverviewPanelLayout(
            count: clampedCount,
            isWide: isWide,
            hasFullWidthLead: hasFullWidthLead,
            gridColumns: gridColumns,
            spacing: spacing,
            leadHeight: max(72.0, leadHeight),
            cardHeight: max(68.0, cardHeight),
            leadSummaryLines: leadSummaryLines,
            cardSummaryLines: cardSummaryLines,
            leadTitleLines: leadTitleLines,
            cardTitleLines: cardTitleLines,
            usesTopHeroImage: usesTopHeroImage
        )
    }
}
