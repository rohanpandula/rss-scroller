import Foundation

public struct PostCopyPayload: Equatable, Sendable {
    public let text: String
    public let tweetCount: Int
    public let githubRepoCount: Int
    public let linkCount: Int
    public let hasAISummary: Bool

    public init(
        text: String,
        tweetCount: Int,
        githubRepoCount: Int,
        linkCount: Int,
        hasAISummary: Bool
    ) {
        self.text = text
        self.tweetCount = tweetCount
        self.githubRepoCount = githubRepoCount
        self.linkCount = linkCount
        self.hasAISummary = hasAISummary
    }

    public var summaryBadge: String {
        var parts: [String] = []
        if hasAISummary {
            parts.append("AI summary")
        }
        if tweetCount > 0 {
            parts.append("\(tweetCount) \(tweetCount == 1 ? "tweet" : "tweets")")
        }
        if githubRepoCount > 0 {
            parts.append("\(githubRepoCount) GitHub \(githubRepoCount == 1 ? "repo" : "repos")")
        }
        if linkCount > 0 {
            parts.append("\(linkCount) \(linkCount == 1 ? "link" : "links")")
        }
        if parts.isEmpty {
            return "Full post text"
        }
        return parts.joined(separator: " · ")
    }
}

/// Builds a complete clipboard-ready plain-text payload containing the AI summary,
/// every tweet/paragraph with expanded URLs, GitHub repositories, and referenced links.
public enum PostCopyFormatter {
    public static func buildPayload(
        entry: RSSEntry,
        youtubeSummary: YouTubeSummary? = nil
    ) -> PostCopyPayload {
        if entry.isXCluster {
            return buildXClusterPayload(entry: entry)
        }
        if entry.isXPost {
            return buildSingleXPostPayload(entry: entry)
        }
        return buildStandardPayload(entry: entry, youtubeSummary: youtubeSummary)
    }

    // MARK: - X Cluster (AI Summary + Multiple Tweets)

    private static func buildXClusterPayload(entry: RSSEntry) -> PostCopyPayload {
        let cleanedHTML = XPostFormatter.cleanClusterHTML(entry.content)
        let blocks = HTMLContentParser.parseArticleBlocks(
            html: cleanedHTML,
            baseURL: URL(string: entry.url)
        )

        var collectedURLs: [URL] = []
        var reasonLine: String?
        var summaryParagraphs: [String] = []
        var tweetLines: [String] = []

        for block in blocks {
            switch block {
            case .paragraph(_, let runs):
                let rendered = renderRuns(runs, collectedURLs: &collectedURLs).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rendered.isEmpty else { continue }
                if isPureReasonLine(rendered) {
                    if reasonLine == nil { reasonLine = rendered }
                } else {
                    summaryParagraphs.append(rendered)
                }

            case .listItem(_, _, _, let runs):
                let rendered = renderRuns(runs, collectedURLs: &collectedURLs).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rendered.isEmpty else { continue }
                tweetLines.append(rendered)

            case .blockquote(_, let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { summaryParagraphs.append("> \(trimmed)") }

            case .heading(_, _, let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { summaryParagraphs.append(trimmed) }

            default:
                break
            }
        }

        let (githubURLs, otherURLs) = partitionLinks(collectedURLs, excludeXStatus: true)
        let hasAISummary = !summaryParagraphs.isEmpty

        var sections: [String] = []
        var header = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        header += "\nSource: \(entry.sourceTitle)"
        if let reasonLine {
            header += "\n\(reasonLine)"
        }
        sections.append(header)

        if !summaryParagraphs.isEmpty {
            sections.append("AI Summary:\n" + summaryParagraphs.joined(separator: "\n\n"))
        }

        if !tweetLines.isEmpty {
            let formatted = tweetLines.map { "- \($0)" }.joined(separator: "\n\n")
            sections.append("Tweets:\n" + formatted)
        }

        if !githubURLs.isEmpty {
            sections.append("GitHub Repos:\n" + githubURLs.map { "- \($0.absoluteString)" }.joined(separator: "\n"))
        }

        if !otherURLs.isEmpty {
            sections.append("Links:\n" + otherURLs.map { "- \($0.absoluteString)" }.joined(separator: "\n"))
        }

        return PostCopyPayload(
            text: sections.joined(separator: "\n\n"),
            tweetCount: tweetLines.count,
            githubRepoCount: githubURLs.count,
            linkCount: otherURLs.count,
            hasAISummary: hasAISummary
        )
    }

    // MARK: - Single X Post

    private static func buildSingleXPostPayload(entry: RSSEntry) -> PostCopyPayload {
        let parsed = XPostFormatter.parseSinglePost(entry: entry)
        var collectedURLs: [URL] = []

        var header = "@\(parsed.handle)"
        if let url = URL(string: entry.url) {
            header += "\n\(url.absoluteString)"
        }
        if let reason = parsed.reason, !reason.isEmpty {
            header += "\n\(reason)"
        }

        var bodyLines: [String] = []
        for runs in parsed.paragraphs {
            let rendered = renderRuns(runs, collectedURLs: &collectedURLs).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rendered.isEmpty {
                bodyLines.append(rendered)
            }
        }

        for q in parsed.quotedPosts {
            collectedURLs.append(q.url)
        }
        for ext in parsed.externalLinks {
            collectedURLs.append(ext.url)
        }

        var sections: [String] = [header]
        if !bodyLines.isEmpty {
            sections.append(bodyLines.joined(separator: "\n\n"))
        }

        if !parsed.quotedPosts.isEmpty {
            let quotes = parsed.quotedPosts.map { q in
                let label = q.handle.map { "Quoted @\($0)" } ?? "Quoted post"
                return "- \(label): \(q.url.absoluteString)"
            }.joined(separator: "\n")
            sections.append("Quoted Posts:\n" + quotes)
        }

        if let m = parsed.metrics, !m.isEmpty {
            var parts: [String] = []
            if let likes = m.likes { parts.append(XPostFormatter.pluralize(likes, singular: "like", plural: "likes")) }
            if let reposts = m.reposts { parts.append(XPostFormatter.pluralize(reposts, singular: "repost", plural: "reposts")) }
            if let bookmarks = m.bookmarks { parts.append(XPostFormatter.pluralize(bookmarks, singular: "bookmark", plural: "bookmarks")) }
            if !parts.isEmpty {
                sections.append(parts.joined(separator: " · "))
            }
        }

        let (githubURLs, otherURLs) = partitionLinks(collectedURLs, excludeXStatus: true)
        if !githubURLs.isEmpty {
            sections.append("GitHub Repos:\n" + githubURLs.map { "- \($0.absoluteString)" }.joined(separator: "\n"))
        }
        if !otherURLs.isEmpty {
            sections.append("Links:\n" + otherURLs.map { "- \($0.absoluteString)" }.joined(separator: "\n"))
        }

        return PostCopyPayload(
            text: sections.joined(separator: "\n\n"),
            tweetCount: 1,
            githubRepoCount: githubURLs.count,
            linkCount: otherURLs.count,
            hasAISummary: false
        )
    }

    // MARK: - Standard Article / YouTube Video

    private static func buildStandardPayload(
        entry: RSSEntry,
        youtubeSummary: YouTubeSummary?
    ) -> PostCopyPayload {
        var collectedURLs: [URL] = []
        let blocks = HTMLContentParser.parseArticleBlocks(
            html: entry.content,
            baseURL: URL(string: entry.url)
        )

        var headerLines = [entry.title.trimmingCharacters(in: .whitespacesAndNewlines), "Source: \(entry.sourceTitle)"]
        if !entry.url.isEmpty {
            headerLines.append(entry.url)
        }
        var sections: [String] = [headerLines.joined(separator: "\n")]

        var hasAISummary = false
        if let yt = youtubeSummary?.summary.trimmingCharacters(in: .whitespacesAndNewlines), !yt.isEmpty {
            sections.append("AI Summary:\n\(yt)")
            hasAISummary = true
        }

        var bodyParts: [String] = []
        for block in blocks {
            switch block {
            case .heading(_, _, let text):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { bodyParts.append(t) }
            case .paragraph(_, let runs):
                let t = renderRuns(runs, collectedURLs: &collectedURLs).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { bodyParts.append(t) }
            case .blockquote(_, let text):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { bodyParts.append("> \(t)") }
            case .listItem(_, let ordered, let idx, let runs):
                let t = renderRuns(runs, collectedURLs: &collectedURLs).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { bodyParts.append(ordered ? "\(idx). \(t)" : "- \(t)") }
            case .codeBlock(_, let code):
                let t = code.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { bodyParts.append("```\n\(t)\n```") }
            case .image, .divider:
                break
            }
        }

        if !bodyParts.isEmpty {
            sections.append(bodyParts.joined(separator: "\n\n"))
        }

        let primaryURLNormalized = entry.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let filteredURLs = collectedURLs.filter {
            $0.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() != primaryURLNormalized
        }
        let (githubURLs, otherURLs) = partitionLinks(filteredURLs, excludeXStatus: false)

        if !githubURLs.isEmpty {
            sections.append("GitHub Repos:\n" + githubURLs.map { "- \($0.absoluteString)" }.joined(separator: "\n"))
        }
        if !otherURLs.isEmpty {
            sections.append("Links:\n" + otherURLs.map { "- \($0.absoluteString)" }.joined(separator: "\n"))
        }

        return PostCopyPayload(
            text: sections.joined(separator: "\n\n"),
            tweetCount: 0,
            githubRepoCount: githubURLs.count,
            linkCount: otherURLs.count,
            hasAISummary: hasAISummary
        )
    }

    // MARK: - Helpers

    private static func renderRuns(_ runs: [InlineTextRun], collectedURLs: inout [URL]) -> String {
        var out = ""
        for run in runs {
            switch run {
            case .plain(let s), .bold(let s), .italic(let s), .code(let s):
                out += s
            case .link(let label, let url):
                collectedURLs.append(url)
                let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
                let lowerLabel = cleanLabel.lowercased()
                let host = (url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
                let looksLikeDisplayURL = lowerLabel.isEmpty
                    || lowerLabel.hasPrefix("http://")
                    || lowerLabel.hasPrefix("https://")
                    || lowerLabel.contains("…")
                    || (!host.isEmpty && lowerLabel.contains(host))
                if looksLikeDisplayURL {
                    out += url.absoluteString
                } else {
                    out += "\(cleanLabel) (\(url.absoluteString))"
                }
            }
        }
        return out
    }

    private static func isPureReasonLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        return (lower.hasPrefix("your x circle") || lower.hasPrefix("breakout radar")) && text.count < 120
    }

    private static func isGitHubURL(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        return host == "github.com" || host == "www.github.com" || host == "gist.github.com"
    }

    private static func isXStatusURL(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        let isX = host == "x.com" || host == "www.x.com" || host == "twitter.com" || host == "www.twitter.com" || host == "mobile.twitter.com"
        return isX && url.path.lowercased().contains("/status/")
    }

    private static func partitionLinks(_ urls: [URL], excludeXStatus: Bool) -> (github: [URL], other: [URL]) {
        var seen: Set<String> = []
        var github: [URL] = []
        var other: [URL] = []

        for url in urls {
            let key = url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            if isGitHubURL(url) {
                github.append(url)
            } else if excludeXStatus && isXStatusURL(url) {
                continue
            } else {
                other.append(url)
            }
        }
        return (github, other)
    }
}
