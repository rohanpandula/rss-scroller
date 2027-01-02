import Foundation

/// Selectively joins the last two short words of a multi-word editorial headline
/// with a non-breaking space (`\u{00A0}`) to prevent single-word orphan lines
/// on 3+-line display titles. Never mutates underlying `entry.title` data.
public enum HeadlineBalancer {
    private static let nonBreakingSpace = "\u{00A0}"

    public static func balanceForEditorialDisplay(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return title }

        let lower = trimmed.lowercased()
        if lower.contains("://") || lower.contains("http:") || lower.contains("https:") {
            return title
        }

        // Split by spaces while preserving the original trailing substring boundaries.
        let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 4 else { return title }

        let prev = String(parts[parts.count - 2])
        let last = String(parts[parts.count - 1])

        // Avoid awkward wraps on long tokens, handles, paths, hyphenated compounds, or CJK/Arabic scripts.
        guard last.count <= 10, prev.count + 1 + last.count <= 18 else {
            return title
        }

        let tailCombined = prev + last
        if tailCombined.contains("@") || tailCombined.contains("/") || tailCombined.contains("-") || tailCombined.contains("—") {
            return title
        }
        if containsNonLatinComplexScript(tailCombined) {
            return title
        }

        // Replace only the final space separator between `parts[count - 2]` and `parts[count - 1]`.
        let head = parts.dropLast(2).joined(separator: " ")
        return "\(head) \(prev)\(nonBreakingSpace)\(last)"
    }

    private static func containsNonLatinComplexScript(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            // CJK Unified Ideographs, Hiragana, Katakana, Hangul, Arabic, Hebrew, Thai, Devanagari
            if (0x0590...0x06FF).contains(v)
                || (0x0900...0x097F).contains(v)
                || (0x0E00...0x0E7F).contains(v)
                || (0x1100...0x11FF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0x3400...0x9FFF).contains(v)
                || (0xAC00...0xD7AF).contains(v) {
                return true
            }
        }
        return false
    }
}
