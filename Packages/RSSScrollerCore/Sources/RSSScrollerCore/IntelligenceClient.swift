import Foundation

public struct IntelligenceClient: Sendable {
    public let baseURL: URL
    public let token: String
    private let transport: any HTTPTransport

    public init(baseURL: URL, token: String, transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.baseURL = baseURL
        self.token = token
        self.transport = transport
    }

    public func health() async throws -> AIHealthStatus {
        try await sendJSON(path: "/health", method: "GET", authenticated: false)
    }

    public func fetchBundle() async throws -> IntelligenceBundle {
        try await sendJSON(path: "/api/v1/intelligence/bundle", method: "GET")
    }

    public func syncNow() async throws {
        _ = try await sendRaw(path: "/api/v1/sync-now", method: "POST")
    }

    public func ingest(entries: [RSSEntry], provider: BackendProvider) async throws {
        struct Item: Encodable {
            let id: Int
            let source_provider: String
            let feed_id: Int
            let feed_title: String
            let category_title: String
            let title: String
            let url: String
            let author: String
            let content_html: String
            let published_at: String
            let status: String
            let starred: Bool
            let reading_time: Int
            let hero_image_url: String
        }
        struct Payload: Encodable { let articles: [Item] }
        let iso = ISO8601DateFormatter()
        let items = entries.prefix(120).map { e in
            Item(
                id: e.id,
                source_provider: provider.rawValue,
                feed_id: e.feedId,
                feed_title: e.sourceTitle,
                category_title: e.feed?.categoryTitle ?? "",
                title: e.title,
                url: e.url,
                author: e.author,
                content_html: e.content,
                published_at: iso.string(from: e.publishedAt),
                status: e.status.rawValue,
                starred: e.starred,
                reading_time: e.effectiveReadingTimeMinutes,
                hero_image_url: e.heroImageURL?.absoluteString ?? ""
            )
        }
        _ = try await sendRaw(path: "/api/v1/ingest", method: "POST", body: Payload(articles: items))
    }

    // Feature 1: Dedupe feedback
    public func submitDedupeFeedback(articleId: Int, otherArticleId: Int, action: String) async throws -> [StoryCluster] {
        struct Payload: Encodable {
            let article_id: Int
            let other_article_id: Int
            let action: String
        }
        struct Resp: Decodable { let clusters: [StoryCluster] }
        let resp: Resp = try await sendJSON(
            path: "/api/v1/dedupe/feedback",
            method: "POST",
            body: Payload(article_id: articleId, other_article_id: otherArticleId, action: action)
        )
        return resp.clusters
    }

    // Feature 2: Triage feedback
    public func submitTriageFeedback(
        articleId: Int,
        feedId: Int,
        eventType: FeedFeedbackEvent,
        value: Double = 1.0,
        overrideBucket: TriageBucket? = nil
    ) async throws -> [TriagePrediction] {
        struct Payload: Encodable {
            let article_id: Int
            let feed_id: Int
            let event_type: String
            let value: Double
            let override_bucket: String?
        }
        struct Resp: Decodable { let triage_scores: [TriagePrediction] }
        let resp: Resp = try await sendJSON(
            path: "/api/v1/triage/feedback",
            method: "POST",
            body: Payload(
                article_id: articleId,
                feed_id: feedId,
                event_type: eventType.rawValue,
                value: value,
                override_bucket: overrideBucket?.rawValue
            )
        )
        return resp.triage_scores
    }

    // Feature 3: Story Following
    public func listStories() async throws -> [FollowedStory] {
        try await sendJSON(path: "/api/v1/stories", method: "GET")
    }

    public func followStory(articleId: Int, trackWeb: Bool) async throws -> FollowedStory {
        struct Payload: Encodable {
            let article_id: Int
            let track_web: Bool
        }
        return try await sendJSON(path: "/api/v1/stories/follow", method: "POST", body: Payload(article_id: articleId, track_web: trackWeb))
    }

    public func checkStoriesNow() async throws -> ([StoryUpdate], [FollowedStory]) {
        struct Resp: Decodable {
            let new_updates: [StoryUpdate]
            let stories: [FollowedStory]
        }
        let resp: Resp = try await sendJSON(path: "/api/v1/stories/check", method: "POST")
        return (resp.new_updates, resp.stories)
    }

    public func unfollowStory(id: Int) async throws {
        _ = try await sendRaw(path: "/api/v1/stories/\(id)", method: "DELETE")
    }

    public func sendStoryUpdateFeedback(updateId: Int, notMaterial: Bool) async throws {
        struct Payload: Encodable { let feedback: String }
        _ = try await sendRaw(
            path: "/api/v1/stories/updates/\(updateId)/feedback",
            method: "POST",
            body: Payload(feedback: notMaterial ? "not_material" : "material")
        )
    }

    // Feature 4: Ask the article / video
    public func ask(
        entryId: Int?,
        question: String,
        highlightedPassage: String = "",
        videoId: String = "",
        fallbackTitle: String = "",
        fallbackText: String = ""
    ) async throws -> AskResponse {
        struct Payload: Encodable {
            let entry_id: Int?
            let question: String
            let highlighted_passage: String
            let video_id: String
            let fallback_title: String
            let fallback_text: String
        }
        return try await sendJSON(
            path: "/api/v1/ask",
            method: "POST",
            body: Payload(
                entry_id: entryId,
                question: question,
                highlighted_passage: highlightedPassage,
                video_id: videoId,
                fallback_title: fallbackTitle,
                fallback_text: fallbackText
            )
        )
    }

    // Feature 5: Discovery
    public func discoverSimilarFeeds(feedId: Int?, feedTitle: String, siteURL: String) async throws -> [FeedRecommendation] {
        struct Payload: Encodable {
            let feed_id: Int?
            let feed_title: String
            let site_url: String
        }
        return try await sendJSON(
            path: "/api/v1/discover/similar",
            method: "POST",
            body: Payload(feed_id: feedId, feed_title: feedTitle, site_url: siteURL)
        )
    }

    public func discoverFeedsByTopic(_ topic: String) async throws -> [FeedRecommendation] {
        struct Payload: Encodable { let topic: String }
        return try await sendJSON(path: "/api/v1/discover/topic", method: "POST", body: Payload(topic: topic))
    }

    // Feature 6: YouTube as feeds
    public func resolveYouTube(input: String) async throws -> YouTubeResolvedChannel {
        struct Payload: Encodable { let input: String }
        return try await sendJSON(path: "/api/v1/youtube/resolve", method: "POST", body: Payload(input: input))
    }

    public func youtubeDetail(videoId: String, title: String = "", channelTitle: String = "") async throws -> YouTubeSummary {
        let items = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "channel_title", value: channelTitle)
        ]
        return try await sendJSON(path: "/api/v1/youtube/\(videoId)", method: "GET", queryItems: items)
    }

    // Feature 7: Watch queries
    public func createWatchQuery(text: String, sensitivity: WatchSensitivity, includeWeb: Bool) async throws -> WatchQuery {
        struct Payload: Encodable {
            let query_text: String
            let sensitivity: String
            let include_web: Bool
        }
        return try await sendJSON(
            path: "/api/v1/watch-queries",
            method: "POST",
            body: Payload(query_text: text, sensitivity: sensitivity.rawValue, include_web: includeWeb)
        )
    }

    public func updateWatchQuery(id: Int, sensitivity: WatchSensitivity? = nil, includeWeb: Bool? = nil, muted: Bool? = nil) async throws {
        struct Payload: Encodable {
            let sensitivity: String?
            let include_web: Bool?
            let muted: Bool?
        }
        _ = try await sendRaw(
            path: "/api/v1/watch-queries/\(id)",
            method: "PATCH",
            body: Payload(sensitivity: sensitivity?.rawValue, include_web: includeWeb, muted: muted)
        )
    }

    public func deleteWatchQuery(id: Int) async throws {
        _ = try await sendRaw(path: "/api/v1/watch-queries/\(id)", method: "DELETE")
    }

    public func evaluateWatchQueriesNow() async throws -> ([WatchHit], [WatchHit]) {
        struct Resp: Decodable {
            let new_hits: [WatchHit]
            let hits: [WatchHit]
        }
        let resp: Resp = try await sendJSON(path: "/api/v1/watch-queries/evaluate", method: "POST")
        return (resp.new_hits, resp.hits)
    }

    public func sendWatchHitFeedback(hitId: Int, good: Bool) async throws {
        struct Payload: Encodable { let feedback: String }
        _ = try await sendRaw(
            path: "/api/v1/watch-queries/hits/\(hitId)/feedback",
            method: "POST",
            body: Payload(feedback: good ? "good" : "not_a_match")
        )
    }

    // Feature 3+: Cross-device preference sync & server full-text extraction
    public func fetchPreferences() async throws -> ReaderPreferences? {
        struct Resp: Decodable { let preferences: ReaderPreferences? }
        let resp: Resp = try await sendJSON(path: "/api/v1/preferences", method: "GET")
        return resp.preferences
    }

    public func savePreferences(_ prefs: ReaderPreferences) async throws {
        struct Payload: Encodable { let preferences: ReaderPreferences }
        _ = try await sendRaw(path: "/api/v1/preferences", method: "PUT", body: Payload(preferences: prefs))
    }

    public func fetchExtractedFullText(entryId: Int) async throws -> String? {
        struct Resp: Decodable { let plain_text: String }
        let resp: Resp = try await sendJSON(path: "/api/v1/articles/\(entryId)/full-text", method: "GET")
        let trimmed = resp.plain_text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // QR Code Pairing
    public func createPairingCode(ttlSeconds: Int = 600) async throws -> PairingCodeResponse {
        struct Payload: Encodable { let ttl_seconds: Int }
        return try await sendJSON(
            path: "/api/v1/pair/create",
            method: "POST",
            body: Payload(ttl_seconds: ttlSeconds)
        )
    }

    public static func redeemPairingCode(
        serverURL: URL,
        code: String,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) async throws -> PairingCredentials {
        struct Payload: Encodable { let code: String }
        let client = IntelligenceClient(baseURL: serverURL, token: "", transport: transport)
        return try await client.sendJSON(
            path: "/api/v1/pair/redeem",
            method: "POST",
            body: Payload(code: code),
            authenticated: false
        )
    }

    // For You on X Feed Tuning
    public func fetchXConfig() async throws -> XFeedConfig {
        try await sendJSON(path: "/api/v1/x/config", method: "GET")
    }

    public func saveXConfig(_ config: XFeedConfig) async throws -> XFeedConfig {
        try await sendJSON(path: "/api/v1/x/config", method: "PUT", body: config)
    }

    public func fetchXLearnedState() async throws -> XLearnedState {
        try await sendJSON(path: "/api/v1/x/learned", method: "GET")
    }

    public func refreshXFeed() async throws {
        struct Result: Decodable {
            let skipped: String?
            let fetched: Int?
        }
        let result: Result = try await sendJSON(path: "/api/v1/x/refresh", method: "POST")
        if result.skipped != nil { throw MinifluxError.network("X refresh skipped. Check the server configuration.") }
        if result.fetched == 0 { throw MinifluxError.network("No posts fetched. The cached X feed is unchanged.") }
    }

    // Discussions (Hacker News & Reddit)
    public func fetchDiscussion(url: String, commentsURL: String) async throws -> DiscussionThread {
        let items = [
            URLQueryItem(name: "url", value: url),
            URLQueryItem(name: "comments_url", value: commentsURL)
        ]
        return try await sendJSON(path: "/api/v1/discussions", method: "GET", queryItems: items)
    }

    public static func fetchHNDiscussionDirect(
        itemID: String,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) async throws -> DiscussionThread {
        guard let url = URL(string: "https://hn.algolia.com/api/v1/items/\(itemID)") else {
            throw MinifluxError.invalidURL(itemID)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw MinifluxError.httpStatus(resp.statusCode, "Failed to load HN comments")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MinifluxError.decodingFailed("Invalid HN JSON")
        }
        let opAuthor = (obj["author"] as? String) ?? ""
        let rawTitle = (obj["title"] as? String) ?? ""
        let rawURL = (obj["url"] as? String) ?? ""
        let points = (obj["points"] as? Int) ?? 0
        let rawText = (obj["text"] as? String) ?? ""
        let cleanArticleURL = rawURL.lowercased().contains("news.ycombinator.com/item") ? "" : rawURL

        var flattened: [DiscussionComment] = []
        func walk(_ nodes: [[String: Any]], depth: Int) {
            guard depth <= 5, flattened.count < 120 else { return }
            for node in nodes {
                guard flattened.count < 120 else { return }
                let author = (node["author"] as? String) ?? ""
                let html = (node["text"] as? String) ?? ""
                let children = (node["children"] as? [[String: Any]]) ?? []
                let plain = HTMLContentParser.extractPlainTextSnippet(html: html, maxLength: 4000)
                if !plain.isEmpty && !author.isEmpty {
                    flattened.append(
                        DiscussionComment(
                            id: String(describing: node["id"] ?? UUID().uuidString),
                            author: author,
                            isOP: !opAuthor.isEmpty && author.lowercased() == opAuthor.lowercased(),
                            text: plain,
                            createdAt: (node["created_at"] as? String) ?? "",
                            depth: depth,
                            points: node["points"] as? Int,
                            childCount: children.count
                        )
                    )
                    walk(children, depth: depth + 1)
                } else if !children.isEmpty {
                    walk(children, depth: depth)
                }
            }
        }
        walk((obj["children"] as? [[String: Any]]) ?? [], depth: 0)

        return DiscussionThread(
            kind: .hackernews,
            itemID: itemID,
            title: rawTitle,
            author: opAuthor,
            points: points,
            numComments: flattened.count,
            articleURL: cleanArticleURL,
            commentsURL: "https://news.ycombinator.com/item?id=\(itemID)",
            selfText: HTMLContentParser.extractPlainTextSnippet(html: rawText, maxLength: 4000),
            comments: flattened,
            fallbackWeb: false
        )
    }

    // MARK: - HTTP Helpers

    private func sendJSON<T: Decodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        authenticated: Bool = true
    ) async throws -> T {
        let data = try await sendRaw(path: path, method: method, queryItems: queryItems, authenticated: authenticated)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MinifluxError.decodingFailed(error.localizedDescription)
        }
    }

    private func sendJSON<T: Decodable, B: Encodable>(
        path: String,
        method: String,
        body: B,
        authenticated: Bool = true
    ) async throws -> T {
        let data = try await sendRaw(path: path, method: method, body: body, authenticated: authenticated)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MinifluxError.decodingFailed(error.localizedDescription)
        }
    }

    private func sendRaw(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        authenticated: Bool = true
    ) async throws -> Data {
        let req = try makeRequest(path: path, method: method, queryItems: queryItems, authenticated: authenticated)
        let (data, resp) = try await transport.send(req)
        try validate(resp: resp, data: data)
        return data
    }

    private func sendRaw<B: Encodable>(
        path: String,
        method: String,
        body: B,
        authenticated: Bool = true
    ) async throws -> Data {
        var req = try makeRequest(path: path, method: method, authenticated: authenticated)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        let (data, resp) = try await transport.send(req)
        try validate(resp: resp, data: data)
        return data
    }

    private func makeRequest(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        authenticated: Bool = true
    ) throws -> URLRequest {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard var comps = URLComponents(string: base + path) else {
            throw MinifluxError.invalidURL(base + path)
        }
        if !queryItems.isEmpty { comps.queryItems = queryItems }
        guard let url = comps.url else {
            throw MinifluxError.invalidURL(base + path)
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated && !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func validate(resp: HTTPURLResponse, data: Data) throws {
        if resp.statusCode == 401 || resp.statusCode == 403 {
            throw MinifluxError.unauthorized
        }
        guard (200..<300).contains(resp.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw MinifluxError.httpStatus(resp.statusCode, String(msg.prefix(180)))
        }
    }
}
