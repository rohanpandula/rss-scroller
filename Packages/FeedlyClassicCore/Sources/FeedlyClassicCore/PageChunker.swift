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

    /// Splits visual stories for the iconic Feedly Classic "Today" top cover carousel.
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
}
