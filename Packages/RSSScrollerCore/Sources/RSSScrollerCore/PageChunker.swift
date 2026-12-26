import Foundation

public enum PageChunker {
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
        let isNarrowDuo = viewportWidth < 385.0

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
                if isNarrowDuo { return density == .compact ? 86.0 : 108.0 }
                return density == .compact ? 104.0 : 130.0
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
            let textHeight = (density == .compact ? 94.0 : 100.0) + (entry.snippet.isEmpty ? 0 : 40)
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
}
