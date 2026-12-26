import Foundation

public struct QuotedXPost: Identifiable, Hashable, Sendable {
    public let id: String
    public let handle: String?
    public let url: URL

    public init(id: String, handle: String?, url: URL) {
        self.id = id
        self.handle = handle
        self.url = url
    }
}

public struct XExternalLink: Identifiable, Hashable, Sendable {
    public let id: String
    public let display: String
    public let url: URL

    public init(id: String, display: String, url: URL) {
        self.id = id
        self.display = display
        self.url = url
    }
}

public struct XPostMetrics: Hashable, Sendable {
    public let likes: String?
    public let reposts: String?
    public let bookmarks: String?

    public init(likes: String? = nil, reposts: String? = nil, bookmarks: String? = nil) {
        self.likes = likes
        self.reposts = reposts
        self.bookmarks = bookmarks
    }

    public var isEmpty: Bool {
        likes == nil && reposts == nil && bookmarks == nil
    }
}

public struct ParsedXPost: Hashable, Sendable {
    public let handle: String
    public let reason: String?
    public let metrics: XPostMetrics?
    public let paragraphs: [[InlineTextRun]]
    public let quotedPosts: [QuotedXPost]
    public let externalLinks: [XExternalLink]

    public init(
        handle: String,
        reason: String?,
        metrics: XPostMetrics?,
        paragraphs: [[InlineTextRun]],
        quotedPosts: [QuotedXPost],
        externalLinks: [XExternalLink]
    ) {
        self.handle = handle
        self.reason = reason
        self.metrics = metrics
        self.paragraphs = paragraphs
        self.quotedPosts = quotedPosts
        self.externalLinks = externalLinks
    }
}

/// Normalizes X posts and multi-voice X clusters — both cleanly formatted sidecar HTML
/// and legacy/flattened plain-text entries cached before formatting fixes deployed.
public enum XPostFormatter {
    private static let selfMediaRegex = try? NSRegularExpression(
        pattern: #"https?://(?:(?:www|mobile)\.)?(?:(?:x|twitter)\.com/[^/\s<>"]+/status/\d+/(?:photo|video)/\d+|pic\.(?:twitter|x)\.com/\S+)(?:\?[^\s<>"]*)?"#,
        options: [.caseInsensitive]
    )

    private static let statusURLRegex = try? NSRegularExpression(
        pattern: #"https?://(?:(?:www|mobile)\.)?(?:x|twitter)\.com/([A-Za-z0-9_]+)/status/(\d+)(?:\?[^\s<>"]*)?"#,
        options: [.caseInsensitive]
    )

    private static let bareURLRegex = try? NSRegularExpression(
        pattern: #"https?://[^\s<>"'\)]+"#,
        options: [.caseInsensitive]
    )

    private static let leadingMetaRegex = try? NSRegularExpression(
        pattern: #"^\s*((?:Your X circle|Breakout radar(?:\s*\([^)]*\))?)(?:\s*·\s*Matches topics you save)?)(?:\s*·\s*([\d.]+k?)\s+likes?\s*·\s*([\d.]+k?)\s+reposts?\s*·\s*([\d.]+k?)\s+bookmarks?)?\s*(?:[—–-]\s*)?"#,
        options: [.caseInsensitive]
    )

    private static let standaloneMetricsRegex = try? NSRegularExpression(
        pattern: #"^\s*([\d.]+k?)\s+likes?\s*·\s*([\d.]+k?)\s+reposts?\s*·\s*([\d.]+k?)\s+bookmarks?\s*"#,
        options: [.caseInsensitive]
    )

    private static let inlineTokenRegex = try? NSRegularExpression(
        pattern: #"(https?://[^\s<>"'\)]+|(?<![A-Za-z0-9._%+-])@[A-Za-z0-9_]{1,15})"#,
        options: [.caseInsensitive]
    )

    private static let anchorTagRegex = try? NSRegularExpression(
        pattern: #"<a\b[^>]*href\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let viewOnXAnchorRegex = try? NSRegularExpression(
        pattern: #"<p>\s*<a\b[^>]*>\s*View on X\s*</a>\s*</p>|<a\b[^>]*>\s*View on X\s*</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let liBlockRegex = try? NSRegularExpression(
        pattern: #"(<li\b[^>]*>)(.*?)(</li>)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let duplicateTrailingLinkRegex = try? NSRegularExpression(
        pattern: #"<br\s*/?>\s*<a\b[^>]*href\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>.*?</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    // MARK: - Shared Helpers

    public static func cleanDisplayURL(_ url: URL, maxLength: Int = 38) -> String {
        var text = url.absoluteString
        for prefix in ["https://", "http://"] {
            if text.lowercased().hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        if text.lowercased().hasPrefix("www.") {
            text = String(text.dropFirst(4))
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        if maxLength > 8, text.count > maxLength {
            return String(text.prefix(maxLength - 1)) + "…"
        }
        return text
    }

    public static func pluralize(_ countStr: String, singular: String, plural: String) -> String {
        let trimmed = countStr.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "1" ? "1 \(singular)" : "\(trimmed) \(plural)"
    }

    public static func fixMetricGrammar(in text: String) -> String {
        var out = text
        for (pattern, replacement) in [
            (#"\b1\s+likes\b"#, "1 like"),
            (#"\b1\s+reposts\b"#, "1 repost"),
            (#"\b1\s+bookmarks\b"#, "1 bookmark")
        ] {
            out = replacing(pattern: pattern, in: out, with: replacement, options: [.caseInsensitive])
        }
        return out
    }

    public static func isSelfMediaURL(_ urlString: String) -> Bool {
        let ns = urlString as NSString
        guard let regex = selfMediaRegex else { return false }
        return regex.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)) != nil
    }

    public static func extractXStatusHandle(_ urlString: String) -> String? {
        if isSelfMediaURL(urlString) { return nil }
        guard let regex = statusURLRegex else { return nil }
        let ns = urlString as NSString
        guard let match = regex.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)),
              match.range.location == 0,
              match.range.length == ns.length else {
            return nil
        }
        let handle = ns.substring(with: match.range(at: 1))
        let lower = handle.lowercased()
        if lower == "i" || lower == "web" || lower == "intent" {
            return nil
        }
        return "@\(handle)"
    }

    public static func normalizeCanonicalXStatusURL(_ urlString: String) -> (url: URL, handle: String?, statusID: String)? {
        if isSelfMediaURL(urlString) { return nil }
        guard let regex = statusURLRegex else { return nil }
        let ns = urlString as NSString
        guard let match = regex.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let rawHandle = ns.substring(with: match.range(at: 1))
        let statusID = ns.substring(with: match.range(at: 2))
        guard let canonical = URL(string: "https://x.com/\(rawHandle)/status/\(statusID)") else {
            return nil
        }
        let lower = rawHandle.lowercased()
        let displayHandle = (lower == "i" || lower == "web" || lower == "intent") ? nil : "@\(rawHandle)"
        return (canonical, displayHandle, statusID)
    }

    public static func stripXBoilerplate(in plainText: String) -> String {
        var out = fixMetricGrammar(in: plainText)
        if let meta = leadingMetaRegex {
            let ns = out as NSString
            out = meta.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        if let metrics = standaloneMetricsRegex {
            let ns = out as NSString
            out = metrics.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        out = stripSelfMediaURLs(in: out)
        if let status = statusURLRegex {
            let ns = out as NSString
            out = status.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        out = replacing(pattern: #"\s+View on X\s*$"#, in: out, with: "", options: [.caseInsensitive])
        out = replacing(pattern: #"^View on X\s*$"#, in: out, with: "", options: [.caseInsensitive])
        return out
    }

    // MARK: - Single X Post Parsing

    public static func parseSinglePost(entry: RSSEntry) -> ParsedXPost {
        let handle = resolveHandle(for: entry)
        let ownStatusID = statusID(from: entry.url)

        var html = entry.content
        // Remove <img> tags and redundant View on X anchors
        html = replacing(pattern: #"<img\b[^>]*>"#, in: html, with: "", options: [.caseInsensitive, .dotMatchesLineSeparators])
        if let viewOnXAnchorRegex {
            html = viewOnXAnchorRegex.stringByReplacingMatches(
                in: html,
                range: NSRange(location: 0, length: (html as NSString).length),
                withTemplate: ""
            )
        }

        // Collect all href URLs from anchors before stripping tags so nothing important is lost
        var anchorHrefs: [String] = []
        if let anchorTagRegex {
            let ns = html as NSString
            for match in anchorTagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let rawHref = (match.range(at: 1).location != NSNotFound
                               ? ns.substring(with: match.range(at: 1))
                               : (match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)) : ""))
                let decoded = HTMLContentParser.decodeHTMLEntities(rawHref).trimmingCharacters(in: .whitespacesAndNewlines)
                if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") {
                    anchorHrefs.append(decoded)
                }
                let inner = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : ""
                let innerPlain = HTMLContentParser.decodeHTMLEntities(
                    replacing(pattern: #"<[^>]+>"#, in: inner, with: "")
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                // If an anchor has a real link whose visible text is just "Quoted ..." or a label,
                // keep the href for quotedPosts / externalLinks without leaving ugly raw URLs.
                _ = innerPlain
            }
        }

        // Convert block/line tags into clean newline boundaries
        var text = replacing(pattern: #"<br\s*/?>"#, in: html, with: "\n", options: [.caseInsensitive])
        text = replacing(pattern: #"</(?:p|div|li|blockquote|h[1-6])>"#, in: text, with: "\n\n", options: [.caseInsensitive])
        text = replacing(pattern: #"<[^>]+>"#, in: text, with: "", options: [.dotMatchesLineSeparators])
        text = HTMLContentParser.decodeHTMLEntities(text)
        if text.contains("&gt;") || text.contains("&lt;") || text.contains("&amp;") {
            text = HTMLContentParser.decodeHTMLEntities(text)
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing dead "View on X"
        text = replacing(pattern: #"(?:\s+|\n+)View on X\s*$"#, in: text, with: "", options: [.caseInsensitive])
        text = replacing(pattern: #"^Quoted\s+(?:@[A-Za-z0-9_]+|post)\s*$"#, in: text, with: "", options: [.caseInsensitive])

        // Extract leading metadata reason & metrics (works for both <p>-separated and smashed plain text!)
        var reason: String?
        var metrics: XPostMetrics?

        if let metaRegex = leadingMetaRegex {
            let ns = text as NSString
            if let match = metaRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                let rawReason = ns.substring(with: match.range(at: 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawReason.isEmpty {
                    reason = rawReason
                }
                if match.range(at: 2).location != NSNotFound,
                   match.range(at: 3).location != NSNotFound,
                   match.range(at: 4).location != NSNotFound {
                    metrics = XPostMetrics(
                        likes: ns.substring(with: match.range(at: 2)),
                        reposts: ns.substring(with: match.range(at: 3)),
                        bookmarks: ns.substring(with: match.range(at: 4))
                    )
                }
                text = ns.replacingCharacters(in: match.range, with: "")
            }
        }

        if metrics == nil, let mRegex = standaloneMetricsRegex {
            let ns = text as NSString
            if let match = mRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                metrics = XPostMetrics(
                    likes: ns.substring(with: match.range(at: 1)),
                    reposts: ns.substring(with: match.range(at: 2)),
                    bookmarks: ns.substring(with: match.range(at: 3))
                )
                text = ns.replacingCharacters(in: match.range, with: "")
            }
        }

        // Strip self-media URLs (.../video/1, .../photo/1, pic.twitter.com/...)
        text = stripSelfMediaURLs(in: text)

        // Extract quoted/referenced X status URLs from text + anchor hrefs
        var quotedPosts: [QuotedXPost] = []
        var seenQuoted = Set<String>()
        func addQuoted(_ rawURL: String) {
            guard let info = normalizeCanonicalXStatusURL(rawURL) else { return }
            if let ownStatusID, info.statusID == ownStatusID { return }
            let key = info.url.absoluteString.lowercased()
            if seenQuoted.insert(key).inserted {
                quotedPosts.append(QuotedXPost(id: info.statusID, handle: info.handle, url: info.url))
            }
        }

        if let sRegex = statusURLRegex {
            let ns = text as NSString
            let matches = sRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                addQuoted(ns.substring(with: match.range))
            }
            text = sRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
        }
        for href in anchorHrefs where !isSelfMediaURL(href) {
            if normalizeCanonicalXStatusURL(href) != nil {
                addQuoted(href)
            }
        }

        // Strip orphan "Quoted @user" / "Quoted post" lines left by pre-formatted anchors
        text = replacing(
            pattern: #"(?:^|\n)\s*Quoted\s+(?:@[A-Za-z0-9_]+|post)\s*(?=\n|$)"#,
            in: text,
            with: "\n",
            options: [.caseInsensitive]
        )

        // Normalize spaces while keeping intentional paragraph breaks
        let normalizedParagraphStrings = splitAndDedupeParagraphs(text)

        // Track inline external URLs already present in the body
        var inlineExternalURLKeys = Set<String>()
        for para in normalizedParagraphStrings {
            for url in extractBareURLs(in: para) {
                inlineExternalURLKeys.insert(normalizedURLKey(url))
            }
        }

        // Collect external links from anchor hrefs that are NOT already inline in the body
        var externalLinks: [XExternalLink] = []
        var seenExternal = inlineExternalURLKeys
        for href in anchorHrefs {
            if isSelfMediaURL(href) { continue }
            if normalizeCanonicalXStatusURL(href) != nil { continue }
            guard let url = URL(string: href) else { continue }
            let key = normalizedURLKey(url)
            if key == normalizedURLKey(URL(string: entry.url) ?? url) { continue }
            if seenExternal.insert(key).inserted {
                externalLinks.append(XExternalLink(id: key, display: cleanDisplayURL(url), url: url))
            }
        }

        var paragraphs = normalizedParagraphStrings.map { tokenizeTweetParagraph($0) }.filter { !$0.isEmpty }
        if paragraphs.isEmpty {
            let fallback = cleanTitleFallback(entry.title)
            if !fallback.isEmpty {
                paragraphs = [tokenizeTweetParagraph(fallback)]
            }
        }

        return ParsedXPost(
            handle: handle,
            reason: reason,
            metrics: metrics,
            paragraphs: paragraphs,
            quotedPosts: quotedPosts,
            externalLinks: externalLinks
        )
    }

    // MARK: - Cluster HTML Cleaning

    public static func cleanClusterHTML(_ html: String) -> String {
        guard !html.isEmpty else { return html }
        var out = fixMetricGrammar(in: html)

        // Remove raw self-media links (.../video/1, .../photo/1, pic.twitter.com/...)
        out = stripSelfMediaURLs(in: out)

        // Format <li> blocks individually for line breaks, quoted links, and duplicate trailing links
        if let liRegex = liBlockRegex {
            let ns = out as NSString
            let matches = liRegex.matches(in: out, range: NSRange(location: 0, length: ns.length))
            var mutable = out
            for match in matches.reversed() {
                let openTag = ns.substring(with: match.range(at: 1))
                let body = ns.substring(with: match.range(at: 2))
                let closeTag = ns.substring(with: match.range(at: 3))
                let cleanedBody = cleanClusterListItem(body)
                if let range = Range(match.range, in: mutable) {
                    mutable.replaceSubrange(range, with: openTag + cleanedBody + closeTag)
                }
            }
            out = mutable
        }

        return out
    }

    private static func cleanClusterListItem(_ body: String) -> String {
        var out = body

        // Remove duplicate trailing <br/><a href="URL">...</a> if URL already appears earlier in body
        if let dupRegex = duplicateTrailingLinkRegex {
            let ns = out as NSString
            let matches = dupRegex.matches(in: out, range: NSRange(location: 0, length: ns.length))
            var mutable = out
            for match in matches.reversed() {
                let href = (match.range(at: 1).location != NSNotFound
                            ? ns.substring(with: match.range(at: 1))
                            : (match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)) : ""))
                let prefix = ns.substring(to: match.range.location)
                let cleanHref = href.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
                if !cleanHref.isEmpty && prefix.lowercased().contains(cleanHref) {
                    if let range = Range(match.range, in: mutable) {
                        mutable.replaceSubrange(range, with: "")
                    }
                }
            }
            out = mutable
        }

        // Convert bare quoted status URLs (outside href="...") into clean "Quoted @handle" anchors
        if let sRegex = statusURLRegex {
            let ns = out as NSString
            let matches = sRegex.matches(in: out, range: NSRange(location: 0, length: ns.length))
            var mutable = out
            for match in matches.reversed() {
                let start = match.range.location
                if start >= 6 {
                    let preceding = ns.substring(with: NSRange(location: max(0, start - 8), length: min(8, start))).lowercased()
                    if preceding.contains("href=") || preceding.contains("src=") || preceding.hasSuffix("\"") || preceding.hasSuffix("'") {
                        continue
                    }
                }
                let rawHandle = ns.substring(with: match.range(at: 1))
                let statusID = ns.substring(with: match.range(at: 2))
                let lower = rawHandle.lowercased()
                let label = (lower == "i" || lower == "web" || lower == "intent") ? "Quoted post" : "Quoted @\(rawHandle)"
                let replacement = "<a href=\"https://x.com/\(rawHandle)/status/\(statusID)\">\(label)</a>"
                if let range = Range(match.range, in: mutable) {
                    mutable.replaceSubrange(range, with: replacement)
                }
            }
            out = mutable
        }

        // Preserve paragraph breaks inside <li>
        out = out.replacingOccurrences(of: "\r\n", with: "\n")
        out = replacing(pattern: #"\n{2,}"#, in: out, with: "<br/><br/>")
        out = out.replacingOccurrences(of: "\n", with: "<br/>")
        out = replacing(pattern: #"[ \t]{2,}"#, in: out, with: " ")
        return out
    }

    // MARK: - Private Helpers

    public static func tokenizeTweetParagraph(_ paragraph: String) -> [InlineTextRun] {
        guard let regex = inlineTokenRegex else {
            return paragraph.isEmpty ? [] : [.plain(paragraph)]
        }
        let ns = paragraph as NSString
        let matches = regex.matches(in: paragraph, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return paragraph.isEmpty ? [] : [.plain(paragraph)]
        }

        var runs: [InlineTextRun] = []
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                runs.append(.plain(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            let token = ns.substring(with: match.range)
            if token.lowercased().hasPrefix("http://") || token.lowercased().hasPrefix("https://") {
                let (cleanStr, trailingPunct) = splitTrailingPunctuation(token)
                if let url = URL(string: cleanStr) {
                    runs.append(.link(text: cleanDisplayURL(url), url: url))
                    if !trailingPunct.isEmpty {
                        runs.append(.plain(trailingPunct))
                    }
                } else {
                    runs.append(.plain(token))
                }
            } else if token.hasPrefix("@") {
                runs.append(.bold(token))
            } else {
                runs.append(.plain(token))
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            runs.append(.plain(ns.substring(from: cursor)))
        }
        return runs
    }

    public static func splitTrailingPunctuation(_ raw: String) -> (url: String, trailing: String) {
        var url = raw
        var trailing = ""
        let punct = CharacterSet(charactersIn: ".,!?;:")
        while let last = url.unicodeScalars.last, punct.contains(last) {
            trailing = String(url.removeLast()) + trailing
        }
        return (url, trailing)
    }

    private static func splitAndDedupeParagraphs(_ text: String) -> [String] {
        var seenTrailingURLs = Set<String>()
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Collapse duplicate bare URLs inside the body (e.g. "fly.pieter.com ... https://fly.pieter.com")
        if let urlRegex = bareURLRegex {
            let ns = cleaned as NSString
            let matches = urlRegex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
            var seenURLs = Set<String>()
            var rangesToDrop: [NSRange] = []
            for match in matches {
                let raw = splitTrailingPunctuation(ns.substring(with: match.range)).url
                guard let url = URL(string: raw) else { continue }
                let key = normalizedURLKey(url)
                if seenURLs.contains(key) {
                    rangesToDrop.append(match.range)
                    seenTrailingURLs.insert(key)
                } else {
                    seenURLs.insert(key)
                }
            }
            var mutable = cleaned
            for r in rangesToDrop.reversed() {
                if let swiftRange = Range(r, in: mutable) {
                    mutable.replaceSubrange(swiftRange, with: "")
                }
            }
            cleaned = mutable
        }

        _ = seenTrailingURLs
        cleaned = replacing(pattern: #"[ \t]{2,}"#, in: cleaned, with: " ")
        cleaned = replacing(pattern: #" *\n *"#, in: cleaned, with: "\n")
        cleaned = replacing(pattern: #"\n{3,}"#, in: cleaned, with: "\n\n")

        let rawChunks = cleaned
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return rawChunks.map { chunk in
            replacing(pattern: #"[ \t]{2,}"#, in: chunk, with: " ")
        }
    }

    private static func extractBareURLs(in text: String) -> [URL] {
        guard let regex = bareURLRegex else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let raw = splitTrailingPunctuation(ns.substring(with: match.range)).url
            return URL(string: raw)
        }
    }

    private static func stripSelfMediaURLs(in text: String) -> String {
        guard let regex = selfMediaRegex else { return text }
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    private static func normalizedURLKey(_ url: URL) -> String {
        cleanDisplayURL(url, maxLength: 1000).lowercased()
    }

    private static func resolveHandle(for entry: RSSEntry) -> String {
        let trimmedAuthor = entry.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAuthor.isEmpty, !trimmedAuthor.contains(",") {
            return trimmedAuthor.hasPrefix("@") ? trimmedAuthor : "@\(trimmedAuthor)"
        }
        if let extracted = extractXStatusHandle(entry.url) {
            return extracted
        }
        return "@x"
    }

    private static func statusID(from urlString: String) -> String? {
        normalizeCanonicalXStatusURL(urlString)?.statusID
    }

    private static func cleanTitleFallback(_ title: String) -> String {
        var out = replacing(pattern: #"^(?:🔥\s*)?@[A-Za-z0-9_]+:\s*"#, in: title, with: "")
        out = stripSelfMediaURLs(in: out)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replacing(
        pattern: String,
        in input: String,
        with replacement: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return input }
        return regex.stringByReplacingMatches(
            in: input,
            range: NSRange(location: 0, length: (input as NSString).length),
            withTemplate: replacement
        )
    }
}
