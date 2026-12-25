import Foundation

public enum PageChunker {
    /// Calculates the exact whole number of items that fit cleanly inside a paged viewport.
    public static func itemsPerPage(
        viewportHeight: Double,
        viewportWidth: Double,
        viewMode: FeedViewMode,
        density: ViewDensity
    ) -> Int {
        let usableHeight = max(240.0, viewportHeight - 28.0)
        let isWide = viewportWidth >= 680.0

        switch viewMode {
        case .titleOnly:
            let rowHeight = density == .compact ? 64.0 : 82.0
            let rows = max(3, Int(floor(usableHeight / rowHeight)))
            return min(rows, isWide ? 18 : 14)

        case .magazine:
            let rowHeight = density == .compact ? 112.0 : 138.0
            let rows = max(2, Int(floor(usableHeight / rowHeight)))
            return min(rows * (isWide ? 2 : 1), isWide ? 12 : 8)

        case .cards:
            if isWide {
                let columns = viewportWidth >= 980.0 ? 3 : 2
                let cardHeight = density == .compact ? 290.0 : 330.0
                let rows = max(1, Int(floor(usableHeight / cardHeight)))
                return max(columns, min(columns * rows, 6))
            } else {
                let cardHeight = density == .compact ? 290.0 : 350.0
                let rows = max(1, Int(floor(usableHeight / cardHeight)))
                return max(2, min(rows, 3))
            }

        case .fullArticles:
            return 1
        }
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
}
