import Foundation

// MARK: - Story Deduplication (Feature 1)

public struct StoryCluster: Codable, Identifiable, Hashable, Sendable {
    public let clusterId: String
    public let primaryArticleId: Int
    public let memberIds: [Int]
    public let divergenceNote: String
    public let reason: String

    public var id: String { clusterId }

    public init(
        clusterId: String,
        primaryArticleId: Int,
        memberIds: [Int],
        divergenceNote: String = "",
        reason: String = ""
    ) {
        self.clusterId = clusterId
        self.primaryArticleId = primaryArticleId
        self.memberIds = memberIds
        self.divergenceNote = divergenceNote
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey {
        case clusterId = "cluster_id"
        case primaryArticleId = "primary_article_id"
        case memberIds = "member_ids"
        case divergenceNote = "divergence_note"
        case reason
    }
}

// MARK: - Triage Mode (Feature 2)

public enum TriageBucket: String, Codable, CaseIterable, Identifiable, Sendable {
    case mustRead = "must_read"
    case skim
    case skip

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .mustRead: "Must Read"
        case .skim: "Skim"
        case .skip: "Skip"
        }
    }

    public var shortLabel: String {
        switch self {
        case .mustRead: "MUST READ"
        case .skim: "SKIM"
        case .skip: "SKIP"
        }
    }
}

public struct TriagePrediction: Codable, Identifiable, Hashable, Sendable {
    public let articleId: Int
    public let bucket: TriageBucket
    public let score: Double
    public let reason: String
    public let userOverride: Bool

    public var id: Int { articleId }

    public init(
        articleId: Int,
        bucket: TriageBucket,
        score: Double,
        reason: String,
        userOverride: Bool = false
    ) {
        self.articleId = articleId
        self.bucket = bucket
        self.score = score
        self.reason = reason
        self.userOverride = userOverride
    }

    enum CodingKeys: String, CodingKey {
        case articleId = "article_id"
        case bucket
        case score
        case reason
        case userOverride = "user_override"
    }
}

public enum FeedFeedbackEvent: String, Codable, Sendable {
    case open
    case finish
    case dwell
    case scrollDepth = "scroll_depth"
    case paragraphDwell = "paragraph_dwell"
    case highlight
    case linkClick = "link_click"
    case ask
    case bounce
    case save
    case skip
    case triageMustRead = "triage_must_read"
    case triageSkim = "triage_skim"
    case triageSkip = "triage_skip"
}

// MARK: - Story Following (Feature 3)

public struct StoryUpdate: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let storyId: Int
    public let articleId: Int?
    public let articleTitle: String
    public let articleURL: String
    public let sourceTitle: String
    public let summaryOneLine: String
    public var isRead: Bool
    public var feedback: String
    public let createdAt: String

    public init(
        id: Int,
        storyId: Int,
        articleId: Int? = nil,
        articleTitle: String,
        articleURL: String,
        sourceTitle: String,
        summaryOneLine: String,
        isRead: Bool = false,
        feedback: String = "",
        createdAt: String = ""
    ) {
        self.id = id
        self.storyId = storyId
        self.articleId = articleId
        self.articleTitle = articleTitle
        self.articleURL = articleURL
        self.sourceTitle = sourceTitle
        self.summaryOneLine = summaryOneLine
        self.isRead = isRead
        self.feedback = feedback
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case storyId = "story_id"
        case articleId = "article_id"
        case articleTitle = "article_title"
        case articleURL = "article_url"
        case sourceTitle = "source_title"
        case summaryOneLine = "summary_one_line"
        case isRead = "is_read"
        case feedback
        case createdAt = "created_at"
    }
}

public struct FollowedStory: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let seedArticleId: Int?
    public let baselineFacts: [String]
    public let entities: [String]
    public let trackWeb: Bool
    public let muted: Bool
    public let createdAt: String
    public let lastCheckedAt: String?
    public var updates: [StoryUpdate]
    public var unreadCount: Int

    public init(
        id: Int,
        title: String,
        seedArticleId: Int? = nil,
        baselineFacts: [String] = [],
        entities: [String] = [],
        trackWeb: Bool = true,
        muted: Bool = false,
        createdAt: String = "",
        lastCheckedAt: String? = nil,
        updates: [StoryUpdate] = [],
        unreadCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.seedArticleId = seedArticleId
        self.baselineFacts = baselineFacts
        self.entities = entities
        self.trackWeb = trackWeb
        self.muted = muted
        self.createdAt = createdAt
        self.lastCheckedAt = lastCheckedAt
        self.updates = updates
        self.unreadCount = unreadCount
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case seedArticleId = "seed_article_id"
        case baselineFacts = "baseline_facts"
        case entities
        case trackWeb = "track_web"
        case muted
        case createdAt = "created_at"
        case lastCheckedAt = "last_checked_at"
        case updates
        case unreadCount = "unread_count"
    }
}

// MARK: - Ask the Article / Video (Feature 4)

public struct ArticleCitation: Codable, Hashable, Sendable {
    public let quote: String
    public let context: String

    public init(quote: String, context: String) {
        self.quote = quote
        self.context = context
    }
}

public struct CorpusCitation: Codable, Identifiable, Hashable, Sendable {
    public let entryId: Int
    public let feedTitle: String
    public let title: String
    public let relevance: String

    public var id: Int { entryId }

    public init(entryId: Int, feedTitle: String, title: String, relevance: String) {
        self.entryId = entryId
        self.feedTitle = feedTitle
        self.title = title
        self.relevance = relevance
    }

    enum CodingKeys: String, CodingKey {
        case entryId = "entry_id"
        case feedTitle = "feed_title"
        case title
        case relevance
    }
}

public struct AskResponse: Codable, Hashable, Sendable {
    public let answer: String
    public let articleCitations: [ArticleCitation]
    public let corpusCitations: [CorpusCitation]

    public init(
        answer: String,
        articleCitations: [ArticleCitation] = [],
        corpusCitations: [CorpusCitation] = []
    ) {
        self.answer = answer
        self.articleCitations = articleCitations
        self.corpusCitations = corpusCitations
    }

    enum CodingKeys: String, CodingKey {
        case answer
        case articleCitations = "article_citations"
        case corpusCitations = "corpus_citations"
    }
}

// MARK: - Feed Discovery (Feature 5)

public struct FeedRecommendation: Codable, Identifiable, Hashable, Sendable {
    public var id: String { feedURL }
    public let title: String
    public let feedURL: String
    public let siteURL: String
    public let reason: String
    public let verified: Bool

    public init(title: String, feedURL: String, siteURL: String, reason: String, verified: Bool = true) {
        self.title = title
        self.feedURL = feedURL
        self.siteURL = siteURL
        self.reason = reason
        self.verified = verified
    }

    enum CodingKeys: String, CodingKey {
        case title
        case feedURL = "feed_url"
        case siteURL = "site_url"
        case reason
        case verified
    }
}

// MARK: - YouTube as Feeds (Feature 6)

public struct TranscriptSegment: Codable, Identifiable, Hashable, Sendable {
    public var id: Double { start }
    public let start: Double
    public let duration: Double
    public let text: String

    public init(start: Double, duration: Double, text: String) {
        self.start = start
        self.duration = duration
        self.text = text
    }

    public var timestampString: String {
        let total = max(0, Int(start))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

public struct YouTubeSummary: Codable, Identifiable, Hashable, Sendable {
    public var id: String { videoId }
    public let videoId: String
    public let channelTitle: String
    public let durationSeconds: Int
    public let summary: String
    public let transcriptSegments: [TranscriptSegment]
    public let isShort: Bool
    public let updatedAt: String

    public init(
        videoId: String,
        channelTitle: String = "",
        durationSeconds: Int = 0,
        summary: String = "",
        transcriptSegments: [TranscriptSegment] = [],
        isShort: Bool = false,
        updatedAt: String = ""
    ) {
        self.videoId = videoId
        self.channelTitle = channelTitle
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.transcriptSegments = transcriptSegments
        self.isShort = isShort
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoId = try c.decode(String.self, forKey: .videoId)
        channelTitle = try c.decodeIfPresent(String.self, forKey: .channelTitle) ?? ""
        durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds) ?? 0
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        transcriptSegments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .transcriptSegments) ?? []
        isShort = try c.decodeIfPresent(Bool.self, forKey: .isShort) ?? false
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case videoId = "video_id"
        case channelTitle = "channel_title"
        case durationSeconds = "duration_seconds"
        case summary
        case transcriptSegments = "transcript_segments"
        case isShort = "is_short"
        case updatedAt = "updated_at"
    }

    public var durationLabel: String? {
        guard durationSeconds > 0 else { return nil }
        let h = durationSeconds / 3600
        let m = (durationSeconds % 3600) / 60
        let s = durationSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

public struct YouTubeResolvedChannel: Codable, Hashable, Sendable {
    public let channelId: String
    public let title: String
    public let feedURL: String

    public init(channelId: String, title: String, feedURL: String) {
        self.channelId = channelId
        self.title = title
        self.feedURL = feedURL
    }

    enum CodingKeys: String, CodingKey {
        case channelId = "channel_id"
        case title
        case feedURL = "feed_url"
    }
}

public enum YouTubeURLParser {
    private static func components(_ input: String) -> URLComponents? {
        let raw = input.contains("://") ? input : "https://" + input
        guard let parts = URLComponents(string: raw), let host = parts.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com") ||
              host == "youtu.be" || host == "www.youtu.be" else { return nil }
        return parts
    }

    public static func extractVideoID(from urlString: String) -> String? {
        guard let parts = components(urlString) else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        let id: String?
        if parts.host?.lowercased().hasSuffix("youtu.be") == true {
            id = path.first
        } else if path.count == 2 && ["embed", "shorts", "live"].contains(path[0]) {
            id = path[1]
        } else {
            id = parts.queryItems?.first(where: { $0.name == "v" })?.value
        }
        guard let id, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return id
    }

    public static func looksLikeYouTubeInput(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") { return true }
        if components(trimmed) != nil { return true }
        if trimmed.hasPrefix("UC") && trimmed.count == 24 { return true }
        return false
    }

    public static func thumbnailURL(videoID: String) -> URL? {
        URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
    }
}

extension RSSEntry {
    public var youtubeVideoID: String? {
        YouTubeURLParser.extractVideoID(from: url)
    }

    public var isYouTubeVideo: Bool {
        youtubeVideoID != nil
    }
}

// MARK: - Watch Queries / Semantic Alerts (Feature 7)

public enum WatchSensitivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case strict
    case balanced
    case broad

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .strict: "Strict"
        case .balanced: "Balanced"
        case .broad: "Broad"
        }
    }
}

public struct WatchQuery: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let queryText: String
    public var sensitivity: WatchSensitivity
    public var includeWeb: Bool
    public var muted: Bool
    public let thresholdOffset: Double
    public let createdAt: String
    public let lastCheckedAt: String?
    public var hitCount: Int
    public var unreadCount: Int

    public init(
        id: Int,
        queryText: String,
        sensitivity: WatchSensitivity = .balanced,
        includeWeb: Bool = false,
        muted: Bool = false,
        thresholdOffset: Double = 0,
        createdAt: String = "",
        lastCheckedAt: String? = nil,
        hitCount: Int = 0,
        unreadCount: Int = 0
    ) {
        self.id = id
        self.queryText = queryText
        self.sensitivity = sensitivity
        self.includeWeb = includeWeb
        self.muted = muted
        self.thresholdOffset = thresholdOffset
        self.createdAt = createdAt
        self.lastCheckedAt = lastCheckedAt
        self.hitCount = hitCount
        self.unreadCount = unreadCount
    }

    enum CodingKeys: String, CodingKey {
        case id
        case queryText = "query_text"
        case sensitivity
        case includeWeb = "include_web"
        case muted
        case thresholdOffset = "threshold_offset"
        case createdAt = "created_at"
        case lastCheckedAt = "last_checked_at"
        case hitCount = "hit_count"
        case unreadCount = "unread_count"
    }
}

public struct WatchHit: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let queryId: Int
    public let articleId: Int?
    public let articleTitle: String
    public let articleURL: String
    public let sourceTitle: String
    public let reasonOneLine: String
    public let confidence: Double
    public var isRead: Bool
    public var feedback: String
    public let createdAt: String

    public init(
        id: Int,
        queryId: Int,
        articleId: Int? = nil,
        articleTitle: String,
        articleURL: String,
        sourceTitle: String,
        reasonOneLine: String,
        confidence: Double = 0.8,
        isRead: Bool = false,
        feedback: String = "",
        createdAt: String = ""
    ) {
        self.id = id
        self.queryId = queryId
        self.articleId = articleId
        self.articleTitle = articleTitle
        self.articleURL = articleURL
        self.sourceTitle = sourceTitle
        self.reasonOneLine = reasonOneLine
        self.confidence = confidence
        self.isRead = isRead
        self.feedback = feedback
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case queryId = "query_id"
        case articleId = "article_id"
        case articleTitle = "article_title"
        case articleURL = "article_url"
        case sourceTitle = "source_title"
        case reasonOneLine = "reason_one_line"
        case confidence
        case isRead = "is_read"
        case feedback
        case createdAt = "created_at"
    }
}

// MARK: - Unified Bundle

public struct IntelligenceBundle: Codable, Sendable {
    public var clusters: [StoryCluster]
    public var triageScores: [TriagePrediction]
    public var youtubeSummaries: [YouTubeSummary]
    public var followedStories: [FollowedStory]
    public var unreadStoryUpdates: Int
    public var watchQueries: [WatchQuery]
    public var watchHits: [WatchHit]
    public var unreadWatchHits: Int
    public var heroImages: [Int: String]
    public var lastIndexedAt: String

    public init(
        clusters: [StoryCluster] = [],
        triageScores: [TriagePrediction] = [],
        youtubeSummaries: [YouTubeSummary] = [],
        followedStories: [FollowedStory] = [],
        unreadStoryUpdates: Int = 0,
        watchQueries: [WatchQuery] = [],
        watchHits: [WatchHit] = [],
        unreadWatchHits: Int = 0,
        heroImages: [Int: String] = [:],
        lastIndexedAt: String = ""
    ) {
        self.clusters = clusters
        self.triageScores = triageScores
        self.youtubeSummaries = youtubeSummaries
        self.followedStories = followedStories
        self.unreadStoryUpdates = unreadStoryUpdates
        self.watchQueries = watchQueries
        self.watchHits = watchHits
        self.unreadWatchHits = unreadWatchHits
        self.heroImages = heroImages
        self.lastIndexedAt = lastIndexedAt
    }

    enum CodingKeys: String, CodingKey {
        case clusters
        case triageScores = "triage_scores"
        case youtubeSummaries = "youtube_summaries"
        case followedStories = "followed_stories"
        case unreadStoryUpdates = "unread_story_updates"
        case watchQueries = "watch_queries"
        case watchHits = "watch_hits"
        case unreadWatchHits = "unread_watch_hits"
        case heroImages = "hero_images"
        case lastIndexedAt = "last_indexed_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clusters = try c.decodeIfPresent([StoryCluster].self, forKey: .clusters) ?? []
        triageScores = try c.decodeIfPresent([TriagePrediction].self, forKey: .triageScores) ?? []
        youtubeSummaries = try c.decodeIfPresent([YouTubeSummary].self, forKey: .youtubeSummaries) ?? []
        followedStories = try c.decodeIfPresent([FollowedStory].self, forKey: .followedStories) ?? []
        unreadStoryUpdates = try c.decodeIfPresent(Int.self, forKey: .unreadStoryUpdates) ?? 0
        watchQueries = try c.decodeIfPresent([WatchQuery].self, forKey: .watchQueries) ?? []
        watchHits = try c.decodeIfPresent([WatchHit].self, forKey: .watchHits) ?? []
        unreadWatchHits = try c.decodeIfPresent(Int.self, forKey: .unreadWatchHits) ?? 0
        let rawHero = try c.decodeIfPresent([String: String].self, forKey: .heroImages) ?? [:]
        var parsedHero: [Int: String] = [:]
        for (k, v) in rawHero {
            if let id = Int(k), !v.isEmpty { parsedHero[id] = v }
        }
        heroImages = parsedHero
        lastIndexedAt = try c.decodeIfPresent(String.self, forKey: .lastIndexedAt) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clusters, forKey: .clusters)
        try c.encode(triageScores, forKey: .triageScores)
        try c.encode(youtubeSummaries, forKey: .youtubeSummaries)
        try c.encode(followedStories, forKey: .followedStories)
        try c.encode(unreadStoryUpdates, forKey: .unreadStoryUpdates)
        try c.encode(watchQueries, forKey: .watchQueries)
        try c.encode(watchHits, forKey: .watchHits)
        try c.encode(unreadWatchHits, forKey: .unreadWatchHits)
        let stringHero = Dictionary(uniqueKeysWithValues: heroImages.map { (String($0.key), $0.value) })
        try c.encode(stringHero, forKey: .heroImages)
        try c.encode(lastIndexedAt, forKey: .lastIndexedAt)
    }
}

public struct AIHealthStatus: Codable, Sendable {
    public let status: String
    public let llmModel: String
    public let embedModel: String
    public let lastIndexedAt: String
    public let articlesIndexed: Int

    enum CodingKeys: String, CodingKey {
        case status
        case llmModel = "llm_model"
        case embedModel = "embed_model"
        case lastIndexedAt = "last_indexed_at"
        case articlesIndexed = "articles_indexed"
    }
}

// MARK: - QR Code Pairing

public struct PairingCodeResponse: Codable, Hashable, Sendable {
    public let code: String
    public let expiresAt: String
    public let ttlSeconds: Int
    public let serverURL: String
    public let deepLink: String
    public let webLink: String

    public init(
        code: String,
        expiresAt: String,
        ttlSeconds: Int,
        serverURL: String,
        deepLink: String,
        webLink: String
    ) {
        self.code = code
        self.expiresAt = expiresAt
        self.ttlSeconds = ttlSeconds
        self.serverURL = serverURL
        self.deepLink = deepLink
        self.webLink = webLink
    }

    enum CodingKeys: String, CodingKey {
        case code
        case expiresAt = "expires_at"
        case ttlSeconds = "ttl_seconds"
        case serverURL = "server_url"
        case deepLink = "deep_link"
        case webLink = "web_link"
    }
}

public struct PairingCredentials: Codable, Hashable, Sendable {
    public let provider: BackendProvider
    public let authMethod: AuthMethod
    public let serverURL: String
    public let apiKey: String
    public let aiURL: String
    public let aiToken: String

    public init(
        provider: BackendProvider,
        authMethod: AuthMethod,
        serverURL: String,
        apiKey: String,
        aiURL: String,
        aiToken: String
    ) {
        self.provider = provider
        self.authMethod = authMethod
        self.serverURL = serverURL
        self.apiKey = apiKey
        self.aiURL = aiURL
        self.aiToken = aiToken
    }

    enum CodingKeys: String, CodingKey {
        case provider
        case authMethod = "auth_method"
        case serverURL = "server_url"
        case apiKey = "api_key"
        case aiURL = "ai_url"
        case aiToken = "ai_token"
    }
}

public struct ParsedPairingLink: Equatable, Sendable {
    public let serverURL: URL
    public let code: String

    public init(serverURL: URL, code: String) {
        self.serverURL = serverURL
        self.code = code
    }
}

public enum AppLinkQuery {
    // The sidecar uses form encoding. Decode literal plus signs only after handling spaces.
    public static func parameters(in components: URLComponents) -> [String: String]? {
        var form = components
        form.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        var params: [String: String] = [:]
        for item in form.queryItems ?? [] {
            guard let value = item.value else { continue }
            guard params.updateValue(value, forKey: item.name) == nil else { return nil }
        }
        return params
    }
}

public enum PairingLinkParser {
    private static let codeRegex = try? NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{8,128}$"#)
    private static let bareCodeRegex = try? NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{16,128}$"#)

    private static func isValidCode(_ raw: String, regex: NSRegularExpression?) -> Bool {
        guard let regex else { return false }
        let range = NSRange(raw.startIndex..., in: raw)
        return regex.firstMatch(in: raw, range: range) != nil
    }

    private static func normalizedHTTPURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
    }

    private static func originURL(from url: URL) -> URL? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host else {
            return nil
        }
        var out = URLComponents()
        out.scheme = scheme
        out.host = host
        out.port = comps.port
        return out.url
    }

    public static func parse(_ raw: String, fallbackServerURL: String? = nil) -> ParsedPairingLink? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let comps = URLComponents(string: trimmed), let scheme = comps.scheme?.lowercased() {
            guard let params = AppLinkQuery.parameters(in: comps) else { return nil }

            // Case A: rssscroller://pair?server=...&code=...
            if scheme == "rssscroller", comps.host?.lowercased() == "pair" {
                guard let code = params["code"], isValidCode(code, regex: codeRegex) else { return nil }
                guard let server = normalizedHTTPURL(params["server"]) ?? normalizedHTTPURL(fallbackServerURL) else {
                    return nil
                }
                return ParsedPairingLink(serverURL: server, code: code)
            }

            // Case B: http(s)://<host>/open/pair?code=... (optional server=...)
            if (scheme == "http" || scheme == "https"),
               comps.path.lowercased().hasSuffix("/open/pair"),
               let fullURL = comps.url {
                guard let code = params["code"], isValidCode(code, regex: codeRegex) else { return nil }
                guard let server = normalizedHTTPURL(params["server"]) ?? originURL(from: fullURL) else {
                    return nil
                }
                return ParsedPairingLink(serverURL: server, code: code)
            }
        }

        // Case C: bare pairing code paired with fallback server URL
        if isValidCode(trimmed, regex: bareCodeRegex),
           let server = normalizedHTTPURL(fallbackServerURL) {
            return ParsedPairingLink(serverURL: server, code: trimmed)
        }

        return nil
    }
}

// MARK: - For You on X Tuning

public struct XFeedConfig: Codable, Hashable, Sendable {
    public var listId: String
    public var followUsername: String
    public var handles: [String]
    public var refreshMinutes: Int

    public init(
        listId: String = "",
        followUsername: String = "",
        handles: [String] = [],
        refreshMinutes: Int = 60
    ) {
        self.listId = listId
        self.followUsername = followUsername
        self.handles = handles
        self.refreshMinutes = refreshMinutes
    }

    enum CodingKeys: String, CodingKey {
        case listId = "list_id"
        case followUsername = "follow_username"
        case handles
        case refreshMinutes = "refresh_minutes"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        listId = try c.decodeIfPresent(String.self, forKey: .listId) ?? ""
        followUsername = try c.decodeIfPresent(String.self, forKey: .followUsername) ?? ""
        handles = try c.decodeIfPresent([String].self, forKey: .handles) ?? []
        refreshMinutes = try c.decodeIfPresent(Int.self, forKey: .refreshMinutes) ?? 60
    }
}

public struct XLearnedState: Codable, Hashable, Sendable {
    public let promotedHandles: [String]
    public let mutedHandles: [String]
    public let handleAffinity: [String: Double]
    public let breakoutTopics: [String]
    public let seedHandlesCount: Int

    public init(
        promotedHandles: [String] = [],
        mutedHandles: [String] = [],
        handleAffinity: [String: Double] = [:],
        breakoutTopics: [String] = [],
        seedHandlesCount: Int = 0
    ) {
        self.promotedHandles = promotedHandles
        self.mutedHandles = mutedHandles
        self.handleAffinity = handleAffinity
        self.breakoutTopics = breakoutTopics
        self.seedHandlesCount = seedHandlesCount
    }

    enum CodingKeys: String, CodingKey {
        case promotedHandles = "promoted_handles"
        case mutedHandles = "muted_handles"
        case handleAffinity = "handle_affinity"
        case breakoutTopics = "breakout_topics"
        case seedHandlesCount = "seed_handles_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        promotedHandles = try c.decodeIfPresent([String].self, forKey: .promotedHandles) ?? []
        mutedHandles = try c.decodeIfPresent([String].self, forKey: .mutedHandles) ?? []
        handleAffinity = try c.decodeIfPresent([String: Double].self, forKey: .handleAffinity) ?? [:]
        breakoutTopics = try c.decodeIfPresent([String].self, forKey: .breakoutTopics) ?? []
        seedHandlesCount = try c.decodeIfPresent(Int.self, forKey: .seedHandlesCount) ?? 0
    }
}

// MARK: - YouTube Timestamp Parser

public enum YouTubeTimestampParser {
    private static let regex = try? NSRegularExpression(pattern: #"\b(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\b"#)

    public static func parseFirstTimestampSeconds(in text: String) -> Int? {
        guard let regex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        let hours: Int
        if let hRange = Range(match.range(at: 1), in: text), let h = Int(text[hRange]) {
            hours = h
        } else {
            hours = 0
        }
        guard let mRange = Range(match.range(at: 2), in: text), let minutes = Int(text[mRange]),
              let sRange = Range(match.range(at: 3), in: text), let seconds = Int(text[sRange]),
              seconds < 60, (match.range(at: 1).location == NSNotFound || minutes < 60) else {
            return nil
        }
        return hours * 3600 + minutes * 60 + seconds
    }

    public static func formatSeconds(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Discussions (Hacker News & Reddit Comments-First)

public enum DiscussionKind: String, Codable, Hashable, Sendable {
    case hackernews
    case reddit

    public var label: String {
        switch self {
        case .hackernews: "Hacker News"
        case .reddit: "Reddit"
        }
    }
}

public struct DiscussionTarget: Equatable, Hashable, Sendable {
    public let kind: DiscussionKind
    public let itemID: String
    public let commentsURL: URL
    public let articleURL: URL?

    public init(kind: DiscussionKind, itemID: String, commentsURL: URL, articleURL: URL?) {
        self.kind = kind
        self.itemID = itemID
        self.commentsURL = commentsURL
        self.articleURL = articleURL
    }
}

public struct DiscussionComment: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let author: String
    public let isOP: Bool
    public let text: String
    public let createdAt: String
    public let depth: Int
    public let points: Int?
    public let childCount: Int

    public init(
        id: String,
        author: String,
        isOP: Bool = false,
        text: String,
        createdAt: String = "",
        depth: Int = 0,
        points: Int? = nil,
        childCount: Int = 0
    ) {
        self.id = id
        self.author = author
        self.isOP = isOP
        self.text = text
        self.createdAt = createdAt
        self.depth = depth
        self.points = points
        self.childCount = childCount
    }

    enum CodingKeys: String, CodingKey {
        case id
        case author
        case isOP = "is_op"
        case text
        case createdAt = "created_at"
        case depth
        case points
        case childCount = "child_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? "unknown"
        isOP = try c.decodeIfPresent(Bool.self, forKey: .isOP) ?? false
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        depth = try c.decodeIfPresent(Int.self, forKey: .depth) ?? 0
        points = try c.decodeIfPresent(Int.self, forKey: .points)
        childCount = try c.decodeIfPresent(Int.self, forKey: .childCount) ?? 0
    }
}

public struct DiscussionThread: Codable, Hashable, Sendable {
    public let kind: DiscussionKind
    public let itemID: String
    public let title: String
    public let author: String
    public let points: Int
    public let numComments: Int
    public let articleURL: String
    public let commentsURL: String
    public let selfText: String
    public let comments: [DiscussionComment]
    public let fallbackWeb: Bool

    public init(
        kind: DiscussionKind,
        itemID: String,
        title: String = "",
        author: String = "",
        points: Int = 0,
        numComments: Int = 0,
        articleURL: String = "",
        commentsURL: String = "",
        selfText: String = "",
        comments: [DiscussionComment] = [],
        fallbackWeb: Bool = false
    ) {
        self.kind = kind
        self.itemID = itemID
        self.title = title
        self.author = author
        self.points = points
        self.numComments = numComments
        self.articleURL = articleURL
        self.commentsURL = commentsURL
        self.selfText = selfText
        self.comments = comments
        self.fallbackWeb = fallbackWeb
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case itemID = "item_id"
        case title
        case author
        case points
        case numComments = "num_comments"
        case articleURL = "article_url"
        case commentsURL = "comments_url"
        case selfText = "self_text"
        case comments
        case fallbackWeb = "fallback_web"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(DiscussionKind.self, forKey: .kind) ?? .hackernews
        itemID = try c.decodeIfPresent(String.self, forKey: .itemID) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        points = try c.decodeIfPresent(Int.self, forKey: .points) ?? 0
        numComments = try c.decodeIfPresent(Int.self, forKey: .numComments) ?? 0
        articleURL = try c.decodeIfPresent(String.self, forKey: .articleURL) ?? ""
        commentsURL = try c.decodeIfPresent(String.self, forKey: .commentsURL) ?? ""
        selfText = try c.decodeIfPresent(String.self, forKey: .selfText) ?? ""
        comments = try c.decodeIfPresent([DiscussionComment].self, forKey: .comments) ?? []
        fallbackWeb = try c.decodeIfPresent(Bool.self, forKey: .fallbackWeb) ?? false
    }
}

public enum DiscussionDetector {
    private static let hnRegex = try? NSRegularExpression(pattern: #"news\.ycombinator\.com/item\?id=(\d+)"#, options: [.caseInsensitive])
    private static let redditRegex = try? NSRegularExpression(pattern: #"(https?://(?:(?:www|old|np|m)\.)?reddit\.com/r/[A-Za-z0-9_]+/comments/([A-Za-z0-9]+)(?:/[^?#\s"'<>]*)?)"#, options: [.caseInsensitive])
    private static let redditLinkAnchorRegex = try? NSRegularExpression(pattern: #"<a\s+[^>]*href="([^"]+)"[^>]*>\s*\[link\]\s*</a>"#, options: [.caseInsensitive])

    public static func detect(entry: RSSEntry) -> DiscussionTarget? {
        // 1. Hacker News
        for candidate in [entry.commentsURL, entry.url, entry.content] where !candidate.isEmpty {
            if let regex = hnRegex,
               let match = regex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)),
               let idRange = Range(match.range(at: 1), in: candidate) {
                let id = String(candidate[idRange])
                guard let commentsURL = URL(string: "https://news.ycombinator.com/item?id=\(id)") else { return nil }
                let lowerEntryURL = entry.url.lowercased()
                let isSelf = lowerEntryURL.isEmpty || lowerEntryURL.contains("news.ycombinator.com/item")
                let articleURL = isSelf ? nil : URL(string: entry.url)
                return DiscussionTarget(kind: .hackernews, itemID: id, commentsURL: commentsURL, articleURL: articleURL)
            }
        }

        // 2. Reddit
        for candidate in [entry.commentsURL, entry.url, entry.content] where !candidate.isEmpty {
            if let regex = redditRegex,
               let match = regex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)),
               let urlRange = Range(match.range(at: 1), in: candidate),
               let idRange = Range(match.range(at: 2), in: candidate) {
                var rawComments = String(candidate[urlRange])
                while rawComments.hasSuffix("/") { rawComments.removeLast() }
                rawComments = rawComments
                    .replacingOccurrences(of: "://old.reddit.com", with: "://www.reddit.com", options: .caseInsensitive)
                    .replacingOccurrences(of: "://np.reddit.com", with: "://www.reddit.com", options: .caseInsensitive)
                    .replacingOccurrences(of: "://m.reddit.com", with: "://www.reddit.com", options: .caseInsensitive)
                    .replacingOccurrences(of: "http://", with: "https://", options: .caseInsensitive)
                guard let commentsURL = URL(string: rawComments) else { return nil }
                let itemID = String(candidate[idRange])

                var articleURL: URL? = nil
                let lowerEntryURL = entry.url.lowercased()
                if !lowerEntryURL.isEmpty && !lowerEntryURL.contains("reddit.com") && !lowerEntryURL.contains("redd.it") {
                    articleURL = URL(string: entry.url)
                } else if let anchorRegex = redditLinkAnchorRegex,
                          let m = anchorRegex.firstMatch(in: entry.content, range: NSRange(entry.content.startIndex..., in: entry.content)),
                          let hrefRange = Range(m.range(at: 1), in: entry.content) {
                    let href = String(entry.content[hrefRange])
                        .replacingOccurrences(of: "&amp;", with: "&")
                    let lowerHref = href.lowercased()
                    if lowerHref.hasPrefix("http") && !lowerHref.contains("reddit.com") {
                        articleURL = URL(string: href)
                    }
                }
                return DiscussionTarget(kind: .reddit, itemID: itemID, commentsURL: commentsURL, articleURL: articleURL)
            }
        }

        return nil
    }
}
