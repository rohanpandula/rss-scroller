import Foundation

public struct CommandPaletteItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: String
    public let systemImage: String
    public let shortcutHint: String?
    public let keywords: [String]

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        category: String,
        systemImage: String,
        shortcutHint: String? = nil,
        keywords: [String] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.systemImage = systemImage
        self.shortcutHint = shortcutHint
        self.keywords = keywords
    }
}

public enum CommandPaletteMatcher {
    /// Deterministically ranks command palette items for `query`.
    /// Empty queries return `items` in their original order.
    public static func rank(query: String, items: [CommandPaletteItem]) -> [CommandPaletteItem] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return items }

        let tokens = normalizedQuery.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var scored: [(index: Int, score: Int, item: CommandPaletteItem)] = []
        scored.reserveCapacity(items.count)

        for (index, item) in items.enumerated() {
            guard let score = matchScore(query: normalizedQuery, tokens: tokens, item: item) else {
                continue
            }
            scored.append((index, score, item))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        return scored.map(\.item)
    }

    private static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func matchScore(query: String, tokens: [String], item: CommandPaletteItem) -> Int? {
        let title = normalize(item.title)
        let subtitle = normalize(item.subtitle)
        let category = normalize(item.category)
        let keywords = item.keywords.map(normalize)

        if title == query { return 1000 }
        if title.hasPrefix(query) { return 850 }

        let titleWords = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if titleWords.contains(where: { $0.hasPrefix(query) }) {
            return 720
        }

        if title.contains(query) { return 620 }

        if keywords.contains(where: { $0 == query }) { return 560 }
        if keywords.contains(where: { $0.hasPrefix(query) }) { return 520 }
        if keywords.contains(where: { $0.contains(query) }) || subtitle.contains(query) || category.contains(query) {
            return 440
        }

        // Multi-token AND match across searchable fields
        if tokens.count > 1 {
            let haystack = ([title, subtitle, category] + keywords).joined(separator: " ")
            if tokens.allSatisfy({ haystack.contains($0) }) {
                return 380
            }
        }

        // Ordered subsequence fuzzy match against title (strictly requires all query characters in order)
        let compactQuery = query.filter { !$0.isWhitespace }
        if compactQuery.count >= 2 && isSubsequence(compactQuery, of: title) {
            return 220 - min(80, title.count - compactQuery.count)
        }

        return nil
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var needleIdx = needle.startIndex
        for ch in haystack {
            if ch == needle[needleIdx] {
                needleIdx = needle.index(after: needleIdx)
                if needleIdx == needle.endIndex {
                    return true
                }
            }
        }
        return false
    }
}
