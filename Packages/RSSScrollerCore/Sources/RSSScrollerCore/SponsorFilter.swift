import Foundation

/// Detects paid sponsor blurbs and inline ad posts published inside RSS feeds
/// (e.g., Six Colors `(Sponsor)` / `/sponsor/`, Daring Fireball `[Sponsor]`, paid posts)
/// without false-positiving on editorial news stories that mention sponsorships.
public enum SponsorFilter {
    private static let titlePrefixTagRegex = try? NSRegularExpression(
        pattern: #"^\s*[\(\[]\s*(?:sponsor(?:ed)?|ad|advert(?:isement)?|promoted|partner(?:ed)?(?:\s+content)?|paid\s+post)\s*[\)\]]"#,
        options: [.caseInsensitive]
    )

    private static let titleColonPrefixRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:sponsor(?:ed)?|sponsored\s+post|partner\s+content|paid\s+post|advertisement)\s*[:\-–—]"#,
        options: [.caseInsensitive]
    )

    private static let titleTrailingTagRegex = try? NSRegularExpression(
        pattern: #"\s*[\(\[]\s*(?:sponsor(?:ed)?|ad|paid\s+post)\s*[\)\]]\s*$"#,
        options: [.caseInsensitive]
    )

    private static let urlPathRegex = try? NSRegularExpression(
        pattern: #"/(?:sponsor|sponsors|sponsored|sponsored-post|sponsored-content|paid-post|partner-content|advertorial)(?:/|$)"#,
        options: [.caseInsensitive]
    )

    private static let shortDisclosureRegex = try? NSRegularExpression(
        pattern: #"^(?:(?:my\s+)?thanks\s+to\s+.{1,80}\s+for\s+sponsoring\b|(?:this\s+week['’]s|today['’]s|our)\s+sponsor\b|sponsored\s+by\b)"#,
        options: [.caseInsensitive]
    )

    private static let podcastIndicatorRegex = try? NSRegularExpression(
        pattern: #"^\s*[\(\[]\s*podcast\s*[\)\]]|/(?:podcast|podcasts|episodes?)(?:/|$)"#,
        options: [.caseInsensitive]
    )

    public static func isSponsoredAd(title: String, url: String, contentHTML: String = "") -> Bool {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            if matches(titlePrefixTagRegex, in: trimmedTitle)
                || matches(titleColonPrefixRegex, in: trimmedTitle)
                || matches(titleTrailingTagRegex, in: trimmedTitle) {
                return true
            }
        }

        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty {
            let lowerURL = trimmedURL.lowercased()
            if matches(urlPathRegex, in: trimmedURL) {
                return true
            }
            if lowerURL.contains("sixcolors.com/feed-only/") &&
                (trimmedTitle.localizedCaseInsensitiveContains("sponsor") || contentHTML.localizedCaseInsensitiveContains("sponsor")) {
                return true
            }
        }

        // Podcast episodes often list a show sponsor at the top of short show notes;
        // do not treat them as standalone ad posts unless title/URL is tagged as sponsored.
        let isPodcast = matches(podcastIndicatorRegex, in: trimmedTitle) || matches(podcastIndicatorRegex, in: trimmedURL)
        if !isPodcast && !contentHTML.isEmpty {
            let plain = HTMLContentParser.extractPlainTextSnippet(html: contentHTML, maxLength: 920)
            if !plain.isEmpty && plain.count < 900 && matches(shortDisclosureRegex, in: plain) {
                return true
            }
        }

        return false
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }
}
