import Foundation

// MARK: - Reader Block Models

public enum InlineTextRun: Hashable, Sendable {
    case plain(String)
    case bold(String)
    case italic(String)
    case code(String)
    case link(text: String, url: URL)
}

public enum ArticleBlock: Identifiable, Hashable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, runs: [InlineTextRun])
    case blockquote(id: Int, text: String)
    case listItem(id: Int, ordered: Bool, index: Int, runs: [InlineTextRun])
    case codeBlock(id: Int, text: String)
    case image(id: Int, url: URL, alt: String?)
    case divider(id: Int)

    public var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .blockquote(let id, _),
             .listItem(let id, _, _, _),
             .codeBlock(let id, _),
             .image(let id, _, _),
             .divider(let id):
            id
        }
    }
}

// MARK: - Pure Swift HTML Parser & Extractor

public enum HTMLContentParser {
    private static let trackingSubstrings = [
        "feedburner.com",
        "feedsportal.com",
        "doubleclick.net",
        "googlesyndication.com",
        "analytics",
        "pixel",
        "spacer.gif",
        "1x1",
        "tracking",
        "gravatar.com/avatar",
        "s.w.org/images/core/emoji",
        "statcounter",
        "beacon"
    ]

    private final class BlocksBox: NSObject {
        let blocks: [ArticleBlock]
        init(_ blocks: [ArticleBlock]) { self.blocks = blocks }
    }

    private final class ParserCache: @unchecked Sendable {
        let snippets = NSCache<NSString, NSString>()
        let heroURLs = NSCache<NSString, NSString>()
        let parsedBlocks = NSCache<NSString, BlocksBox>()
        static let nilSentinel = "__NONE__"

        init() {
            snippets.countLimit = 800
            heroURLs.countLimit = 800
            parsedBlocks.countLimit = 200
        }
    }

    private static let cache = ParserCache()

    private static let imgRegex = try? NSRegularExpression(
        pattern: "<img\\b[^>]*>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let tokenizerRegex = try? NSRegularExpression(
        pattern: "(<!--.*?-->|<[^>]+>)",
        options: [.dotMatchesLineSeparators]
    )
    private static let numericEntityRegex = try? NSRegularExpression(
        pattern: "&#(x?[0-9A-Fa-f]+);"
    )
    private static let attrRegex = try? NSRegularExpression(
        pattern: "([a-zA-Z0-9_-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
    )
    private static let nonContentBlockRegexes: [NSRegularExpression] = ["script", "style", "noscript", "svg", "iframe"].compactMap { tag in
        try? NSRegularExpression(
            pattern: "<\(tag)\\b[^>]*>.*?</\(tag)>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
    }
    private static let blockBreakRegex = try? NSRegularExpression(
        pattern: "<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>|</blockquote>",
        options: [.caseInsensitive]
    )
    private static let stripTagRegex = try? NSRegularExpression(
        pattern: "<[^>]+>",
        options: [.caseInsensitive]
    )
    private static let boilerplateRegexes: [NSRegularExpression] = [
        "\\bArticle URL:\\s*https?://\\S+",
        "\\bComments URL:\\s*https?://\\S+",
        "\\bPoints:\\s*\\d+",
        "#\\s*Comments:\\s*\\d+",
        "\\bsubmitted by\\s+/u/\\S+",
        "\\[(?:link|comments)\\]"
    ].compactMap { pattern in
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func cacheKey(prefix: String, html: String) -> NSString {
        "\(prefix):\(html.count):\(html.hashValue):\(html.prefix(48))" as NSString
    }

    public static func extractHeroImageURL(
        html: String,
        enclosures: [RSSEnclosure] = [],
        baseURL: URL? = nil
    ) -> URL? {
        for enclosure in enclosures {
            let mime = enclosure.mimeType.lowercased()
            if mime.hasPrefix("image/"),
               let resolved = resolveURL(enclosure.url, baseURL: baseURL),
               !isTrackingImage(url: resolved, attributes: [:]) {
                return resolved
            }
        }

        let key = cacheKey(prefix: baseURL?.absoluteString ?? "", html: html)
        if enclosures.isEmpty, let cached = cache.heroURLs.object(forKey: key) as String? {
            return cached == ParserCache.nilSentinel ? nil : URL(string: cached)
        }

        let nsHTML = html as NSString
        let matches = imgRegex?.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) ?? []

        for match in matches {
            let tag = nsHTML.substring(with: match.range)
            let attrs = parseAttributes(in: tag)
            let candidates = [
                attrs["src"],
                attrs["data-src"],
                attrs["data-original"],
                firstURLFromSrcset(attrs["srcset"])
            ]
            for raw in candidates {
                guard let raw, !raw.isEmpty,
                      !raw.lowercased().hasPrefix("data:image/"),
                      let resolved = resolveURL(raw, baseURL: baseURL),
                      !isTrackingImage(url: resolved, attributes: attrs) else {
                    continue
                }
                if enclosures.isEmpty {
                    cache.heroURLs.setObject(resolved.absoluteString as NSString, forKey: key)
                }
                return resolved
            }
        }
        if enclosures.isEmpty {
            cache.heroURLs.setObject(ParserCache.nilSentinel as NSString, forKey: key)
        }
        return nil
    }

    public static func extractPlainTextSnippet(html: String, maxLength: Int = 220) -> String {
        guard !html.isEmpty else { return "" }
        let key = cacheKey(prefix: "\(maxLength)", html: html)
        if let cached = cache.snippets.object(forKey: key) {
            return cached as String
        }

        var cleaned = stripNonContentBlocks(html)
        cleaned = applyRegex(blockBreakRegex, in: cleaned, with: " ")
        cleaned = applyRegex(stripTagRegex, in: cleaned, with: "")
        cleaned = decodeHTMLEntities(cleaned)

        // Strip common aggregator RSS boilerplate (Hacker News, Reddit, X)
        for rx in boilerplateRegexes {
            cleaned = applyRegex(rx, in: cleaned, with: "")
        }
        cleaned = XPostFormatter.stripXBoilerplate(in: cleaned)

        let collapsed = cleaned
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // If only punctuation or bare URLs remain after stripping boilerplate, drop snippet
        if collapsed.isEmpty || collapsed.range(of: "^[\\p{P}\\s]+$", options: .regularExpression) != nil {
            cache.snippets.setObject("" as NSString, forKey: key)
            return ""
        }
        if collapsed.range(of: "^https?://\\S+$", options: [.regularExpression, .caseInsensitive]) != nil {
            cache.snippets.setObject("" as NSString, forKey: key)
            return ""
        }

        let result: String
        if maxLength > 0, collapsed.count > maxLength {
            let cutoff = collapsed.index(collapsed.startIndex, offsetBy: maxLength)
            let prefix = String(collapsed[..<cutoff])
            if let lastSpace = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: lastSpace) > maxLength / 2 {
                result = String(prefix[..<lastSpace]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
            } else {
                result = prefix.trimmingCharacters(in: .whitespaces) + "…"
            }
        } else {
            result = collapsed
        }
        cache.snippets.setObject(result as NSString, forKey: key)
        return result
    }

    /// Extracts a richer multi-sentence editorial summary for large overview panels (1–6 stories).
    /// Strips redundant leading title repetition and prefers clean sentence boundaries.
    public static func extractEditorialSummary(
        html: String,
        title: String = "",
        maxLength: Int = 360
    ) -> String {
        var cleaned = extractPlainTextSnippet(html: html, maxLength: max(maxLength + 120, 600))
        if cleaned.isEmpty { return "" }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            // Strip leading emoji/handle prefix (e.g. "🔥 @petapixel: ") and trailing ellipsis
            var candidateTitle = trimmedTitle
            if let rx = try? NSRegularExpression(pattern: #"^(?:[^\p{L}\p{N}@#]+\s*)?@[A-Za-z0-9_]{1,20}:\s*"#) {
                let ns = candidateTitle as NSString
                candidateTitle = rx.stringByReplacingMatches(in: candidateTitle, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            }
            candidateTitle = candidateTitle
                .trimmingCharacters(in: CharacterSet(charactersIn: ".…\"'“”‘’ ").union(.whitespacesAndNewlines))
            let normTitle = candidateTitle
                .trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
                .lowercased()
            let lowerCleaned = cleaned
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ ").union(.whitespacesAndNewlines))
                .lowercased()

            if !normTitle.isEmpty {
                let strippedStart = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ ").union(.whitespacesAndNewlines))
                if lowerCleaned.hasPrefix(normTitle) {
                    let startIdx = strippedStart.index(strippedStart.startIndex, offsetBy: min(candidateTitle.count, strippedStart.count))
                    let after = strippedStart[startIdx...]
                        .trimmingCharacters(in: CharacterSet(charactersIn: ":—–-·|.…\"'“”‘’ ").union(.whitespacesAndNewlines))
                    if after.count < 32 {
                        return ""
                    }
                    cleaned = after
                } else if normTitle.count >= 28 && lowerCleaned.count >= 28 {
                    let sharedPrefixLen = min(normTitle.count, 32)
                    let titlePrefix = normTitle.prefix(sharedPrefixLen)
                    if lowerCleaned.hasPrefix(titlePrefix) {
                        // Tweet body repeats the headline virtually verbatim — keep summary blank for breathing room.
                        if strippedStart.count <= candidateTitle.count + 24 {
                            return ""
                        }
                    }
                }
            }
        }

        if maxLength <= 0 || cleaned.count <= maxLength {
            return cleaned
        }

        let cutoff = cleaned.index(cleaned.startIndex, offsetBy: maxLength)
        let prefix = String(cleaned[..<cutoff])

        // Prefer ending cleanly on a sentence boundary in the second half of the budget.
        let minBoundaryOffset = maxLength / 2
        var bestSentenceEnd: String.Index?
        for marker in [". ", "! ", "? "] {
            if let range = prefix.range(of: marker, options: .backwards) {
                let dist = prefix.distance(from: prefix.startIndex, to: range.lowerBound)
                if dist >= minBoundaryOffset {
                    if let existing = bestSentenceEnd {
                        if range.lowerBound > existing { bestSentenceEnd = range.lowerBound }
                    } else {
                        bestSentenceEnd = range.lowerBound
                    }
                }
            }
        }
        if let end = bestSentenceEnd {
            let endInclusive = prefix.index(after: end)
            return String(prefix[..<endInclusive]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let lastSpace = prefix.lastIndex(of: " "),
           prefix.distance(from: prefix.startIndex, to: lastSpace) > minBoundaryOffset {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
        }
        return prefix.trimmingCharacters(in: .whitespaces) + "…"
    }

    public static func parseArticleBlocks(html: String, baseURL: URL? = nil) -> [ArticleBlock] {
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let key = cacheKey(prefix: baseURL?.absoluteString ?? "", html: html)
        if let cached = cache.parsedBlocks.object(forKey: key) {
            return cached.blocks
        }
        let cleaned = stripNonContentBlocks(html)

        // Plain text fallback when no block HTML tags exist
        if !cleaned.contains("<") {
            let result = plainTextParagraphs(from: cleaned)
            cache.parsedBlocks.setObject(BlocksBox(result), forKey: key)
            return result
        }

        let tokenizer = tokenizerRegex
        let ns = cleaned as NSString
        let matches = tokenizer?.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)) ?? []

        var blocks: [ArticleBlock] = []
        var nextID = 1
        func emit(_ make: (Int) -> ArticleBlock) {
            blocks.append(make(nextID))
            nextID += 1
        }

        enum BlockMode {
            case none
            case heading(Int)
            case paragraph
            case blockquote
            case listItem(ordered: Bool, index: Int)
            case pre
        }

        var mode: BlockMode = .none
        var orderedStack: [Bool] = []
        var orderedCounters: [Int] = []
        var currentRuns: [InlineTextRun] = []
        var plainBuffer = ""
        var boldDepth = 0
        var italicDepth = 0
        var codeDepth = 0
        var linkStack: [URL] = []
        var preBuffer = ""

        func flushInlineText() {
            guard !plainBuffer.isEmpty else { return }
            let decoded: String
            if case .pre = mode {
                decoded = decodeHTMLEntities(plainBuffer)
            } else {
                decoded = normalizeInlineWhitespace(decodeHTMLEntities(plainBuffer))
            }
            plainBuffer = ""
            guard !decoded.isEmpty else { return }

            if case .pre = mode {
                preBuffer += decoded
                return
            }

            if let url = linkStack.last {
                currentRuns.append(.link(text: decoded, url: url))
            } else if codeDepth > 0 {
                currentRuns.append(.code(decoded))
            } else if boldDepth > 0 {
                currentRuns.append(.bold(decoded))
            } else if italicDepth > 0 {
                currentRuns.append(.italic(decoded))
            } else {
                currentRuns.append(contentsOf: linkifyPlainRuns(decoded))
            }
        }

        func trimmedRuns(_ runs: [InlineTextRun]) -> [InlineTextRun] {
            var copy = runs
            while let first = copy.first {
                if case .plain(let s) = first {
                    let t = s.drop(while: { $0.isWhitespace })
                    if t.isEmpty { copy.removeFirst() } else { copy[0] = .plain(String(t)); break }
                } else {
                    break
                }
            }
            while let last = copy.last {
                if case .plain(let s) = last {
                    var t = s
                    while let ch = t.last, ch.isWhitespace { t.removeLast() }
                    if t.isEmpty { copy.removeLast() } else { copy[copy.count - 1] = .plain(t); break }
                } else {
                    break
                }
            }
            return copy
        }

        func textFromRuns(_ runs: [InlineTextRun]) -> String {
            runs.map { run in
                switch run {
                case .plain(let s), .bold(let s), .italic(let s), .code(let s): s
                case .link(let text, _): text
                }
            }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func flushBlock() {
            flushInlineText()
            switch mode {
            case .heading(let level):
                let text = textFromRuns(currentRuns)
                if !text.isEmpty {
                    emit { .heading(id: $0, level: level, text: text) }
                }
            case .blockquote:
                let text = textFromRuns(currentRuns)
                if !text.isEmpty {
                    emit { .blockquote(id: $0, text: text) }
                }
            case .listItem(let ordered, let index):
                let runs = trimmedRuns(currentRuns)
                if !textFromRuns(runs).isEmpty {
                    emit { .listItem(id: $0, ordered: ordered, index: index, runs: runs) }
                }
            case .pre:
                let trimmed = preBuffer.trimmingCharacters(in: .newlines)
                if !trimmed.isEmpty {
                    emit { .codeBlock(id: $0, text: trimmed) }
                }
                preBuffer = ""
            case .paragraph, .none:
                let runs = trimmedRuns(currentRuns)
                if !textFromRuns(runs).isEmpty {
                    emit { .paragraph(id: $0, runs: runs) }
                }
            }
            currentRuns.removeAll(keepingCapacity: true)
            mode = .none
        }

        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                let textRange = NSRange(location: cursor, length: match.range.location - cursor)
                plainBuffer += ns.substring(with: textRange)
            }
            let rawTag = ns.substring(with: match.range)
            cursor = match.range.location + match.range.length

            if rawTag.hasPrefix("<!--") { continue }

            let isClosing = rawTag.hasPrefix("</")
            let tagName = extractTagName(from: rawTag)
            if tagName.isEmpty { continue }

            switch tagName {
            case "br":
                flushInlineText()
                if case .pre = mode {
                    preBuffer += "\n"
                } else {
                    plainBuffer += "\n"
                }
            case "hr":
                flushBlock()
                emit { .divider(id: $0) }
            case "img":
                let attrs = parseAttributes(in: rawTag)
                let src = attrs["src"] ?? attrs["data-src"] ?? firstURLFromSrcset(attrs["srcset"])
                if let src,
                   !src.lowercased().hasPrefix("data:image/"),
                   let resolved = resolveURL(src, baseURL: baseURL),
                   !isTrackingImage(url: resolved, attributes: attrs) {
                    let alt = attrs["alt"].map(decodeHTMLEntities)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanedAlt = (alt?.isEmpty == false) ? alt : nil
                    flushBlock()
                    emit { .image(id: $0, url: resolved, alt: cleanedAlt) }
                }
            case "h1", "h2", "h3", "h4", "h5", "h6":
                if isClosing {
                    flushBlock()
                } else {
                    flushBlock()
                    let level = Int(tagName.dropFirst()) ?? 2
                    mode = .heading(level)
                }
            case "p", "div", "section", "article", "figure":
                if isClosing {
                    if case .paragraph = mode { flushBlock() }
                } else {
                    if !currentRuns.isEmpty || !plainBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        flushBlock()
                    }
                    mode = .paragraph
                }
            case "blockquote":
                if isClosing {
                    flushBlock()
                } else {
                    flushBlock()
                    mode = .blockquote
                }
            case "pre":
                if isClosing {
                    flushBlock()
                } else {
                    flushBlock()
                    mode = .pre
                    preBuffer = ""
                }
            case "ul":
                if isClosing {
                    flushBlock()
                    if !orderedStack.isEmpty { orderedStack.removeLast() }
                    if !orderedCounters.isEmpty { orderedCounters.removeLast() }
                } else {
                    flushBlock()
                    orderedStack.append(false)
                    orderedCounters.append(0)
                }
            case "ol":
                if isClosing {
                    flushBlock()
                    if !orderedStack.isEmpty { orderedStack.removeLast() }
                    if !orderedCounters.isEmpty { orderedCounters.removeLast() }
                } else {
                    flushBlock()
                    orderedStack.append(true)
                    orderedCounters.append(0)
                }
            case "li":
                if isClosing {
                    flushBlock()
                } else {
                    flushBlock()
                    let isOrdered = orderedStack.last ?? false
                    var index = 1
                    if !orderedCounters.isEmpty {
                        orderedCounters[orderedCounters.count - 1] += 1
                        index = orderedCounters[orderedCounters.count - 1]
                    }
                    mode = .listItem(ordered: isOrdered, index: index)
                }
            case "strong", "b":
                flushInlineText()
                boldDepth = isClosing ? max(0, boldDepth - 1) : boldDepth + 1
            case "em", "i":
                flushInlineText()
                italicDepth = isClosing ? max(0, italicDepth - 1) : italicDepth + 1
            case "code":
                if case .pre = mode { continue }
                flushInlineText()
                codeDepth = isClosing ? max(0, codeDepth - 1) : codeDepth + 1
            case "a":
                flushInlineText()
                if isClosing {
                    if !linkStack.isEmpty { linkStack.removeLast() }
                } else {
                    let attrs = parseAttributes(in: rawTag)
                    if let href = attrs["href"], let resolved = resolveURL(href, baseURL: baseURL) {
                        linkStack.append(resolved)
                    }
                }
            default:
                break
            }
        }

        if cursor < ns.length {
            plainBuffer += ns.substring(from: cursor)
        }
        flushBlock()

        cache.parsedBlocks.setObject(BlocksBox(blocks), forKey: key)
        return blocks
    }

    public static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var result = input

        let named: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&apos;", "'"),
            ("&#39;", "'"),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&hellip;", "…"),
            ("&rsquo;", "’"),
            ("&lsquo;", "‘"),
            ("&rdquo;", "”"),
            ("&ldquo;", "“"),
            ("&middot;", "·"),
            ("&bull;", "•"),
            ("&copy;", "©"),
            ("&reg;", "®"),
            ("&trade;", "™"),
            ("&times;", "×")
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }

        // Numeric entities: decimal &#123; and hex &#x1F600;
        if let regex = numericEntityRegex {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            var mutable = result
            for match in matches.reversed() {
                let codeString = ns.substring(with: match.range(at: 1))
                let value: UInt32?
                if codeString.lowercased().hasPrefix("x") {
                    value = UInt32(codeString.dropFirst(), radix: 16)
                } else {
                    value = UInt32(codeString, radix: 10)
                }
                if let value, let scalar = Unicode.Scalar(value),
                   let swiftRange = Range(match.range, in: mutable) {
                    mutable.replaceSubrange(swiftRange, with: String(scalar))
                }
            }
            result = mutable
        }

        return result
    }

    // MARK: - Private Helpers

    private static func plainTextParagraphs(from text: String) -> [ArticleBlock] {
        let decoded = decodeHTMLEntities(text)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var chunks = decoded
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if chunks.count == 1, chunks[0].contains("\n") {
            let lineChunks = chunks[0]
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if lineChunks.count > 1 {
                chunks = lineChunks
            }
        }
        return chunks.enumerated().map { idx, chunk in
            .paragraph(id: idx + 1, runs: linkifyPlainRuns(chunk))
        }
    }

    private static let bareURLRegex = try? NSRegularExpression(
        pattern: #"https?://[^\s<>"'\)]+"#,
        options: [.caseInsensitive]
    )

    static func linkifyPlainRuns(_ text: String) -> [InlineTextRun] {
        guard !text.isEmpty, text.lowercased().contains("http"), let regex = bareURLRegex else {
            return text.isEmpty ? [] : [.plain(text)]
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [.plain(text)] }

        var runs: [InlineTextRun] = []
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                runs.append(.plain(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            let rawToken = ns.substring(with: match.range)
            let (cleanStr, trailingPunct) = XPostFormatter.splitTrailingPunctuation(rawToken)
            if let url = URL(string: cleanStr) {
                runs.append(.link(text: XPostFormatter.cleanDisplayURL(url), url: url))
                if !trailingPunct.isEmpty {
                    runs.append(.plain(trailingPunct))
                }
            } else {
                runs.append(.plain(rawToken))
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            runs.append(.plain(ns.substring(from: cursor)))
        }
        return runs
    }

    private static func stripNonContentBlocks(_ html: String) -> String {
        guard html.contains("<") else { return html }
        var output = html
        for rx in nonContentBlockRegexes {
            output = applyRegex(rx, in: output, with: "")
        }
        return output
    }

    private static func applyRegex(_ regex: NSRegularExpression?, in input: String, with replacement: String) -> String {
        guard let regex, !input.isEmpty else { return input }
        return regex.stringByReplacingMatches(
            in: input,
            range: NSRange(location: 0, length: (input as NSString).length),
            withTemplate: replacement
        )
    }

    private static func extractTagName(from rawTag: String) -> String {
        var s = rawTag.dropFirst()
        if s.first == "/" { s = s.dropFirst() }
        let name = s.prefix { $0.isLetter || $0.isNumber }
        return name.lowercased()
    }

    private static func parseAttributes(in tag: String) -> [String: String] {
        guard let regex = attrRegex else { return [:] }
        let ns = tag as NSString
        var attrs: [String: String] = [:]
        for match in regex.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: match.range(at: 1)).lowercased()
            let valRange = [2, 3, 4].map { match.range(at: $0) }.first { $0.location != NSNotFound }
            if let valRange {
                attrs[key] = decodeHTMLEntities(ns.substring(with: valRange))
            }
        }
        return attrs
    }

    private static func firstURLFromSrcset(_ srcset: String?) -> String? {
        guard let srcset else { return nil }
        let candidates = srcset.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = candidates.last else { return nil }
        return last.split(separator: " ").first.map(String.init)
    }

    private static func resolveURL(_ raw: String, baseURL: URL?) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") {
            return URL(string: "https:" + trimmed)
        }
        if let absolute = URL(string: trimmed), absolute.scheme != nil {
            let scheme = absolute.scheme?.lowercased() ?? ""
            if scheme == "http" || scheme == "https" {
                return absolute
            }
            return nil
        }
        if let baseURL, let relative = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL {
            return relative
        }
        return nil
    }

    private static func isTrackingImage(url: URL, attributes: [String: String]) -> Bool {
        if let w = attributes["width"], let width = Int(w.filter(\.isNumber)), width <= 3 {
            return true
        }
        if let h = attributes["height"], let height = Int(h.filter(\.isNumber)), height <= 3 {
            return true
        }
        let lowered = url.absoluteString.lowercased()
        return trackingSubstrings.contains { lowered.contains($0) }
    }

    private static func normalizeInlineWhitespace(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let hadLeadingSpace = text.first?.isWhitespace == true
        let hadTrailingSpace = text.last?.isWhitespace == true
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
        if parts.isEmpty {
            return text.contains("\n") ? "\n" : " "
        }
        var joined = parts.joined(separator: " ")
        if hadLeadingSpace && !joined.hasPrefix("\n") { joined = " " + joined }
        if hadTrailingSpace && !joined.hasSuffix("\n") { joined += " " }
        return joined
    }
}
