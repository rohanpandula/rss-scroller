import Foundation
import XCTest
@testable import RSSScrollerCore

private final class StubHTTPTransport: HTTPTransport, @unchecked Sendable {
    let handler: (URLRequest) throws -> (Data, Int)
    init(_ handler: @escaping (URLRequest) throws -> (Data, Int)) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, code) = try handler(request)
        return (data, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}

final class IntelligenceTests: XCTestCase {
    func testYouTubeURLParser() {
        XCTAssertEqual(YouTubeURLParser.extractVideoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"), "dQw4w9WgXcQ")
        XCTAssertEqual(YouTubeURLParser.extractVideoID(from: "https://youtu.be/dQw4w9WgXcQ?t=10"), "dQw4w9WgXcQ")
        XCTAssertEqual(YouTubeURLParser.extractVideoID(from: "https://www.youtube.com/shorts/abc123DEF45"), "abc123DEF45")
        XCTAssertNil(YouTubeURLParser.extractVideoID(from: "https://daringfireball.net/linked/2026"))
        XCTAssertTrue(YouTubeURLParser.looksLikeYouTubeInput("@mkbhd"))
        XCTAssertTrue(YouTubeURLParser.looksLikeYouTubeInput("UCBJycsmduvYEL83R_U4JriQ"))
        XCTAssertFalse(YouTubeURLParser.looksLikeYouTubeInput("https://sixcolors.com/feed/"))
    }

    func testLocalIntelligenceClusterAndTriage() {
        let now = Date()
        let e1 = RSSEntry(id: 1, feedId: 10, title: "Apple Launches M5 MacBook Air Laptop", url: "https://a.com/1", content: String(repeating: "Detailed review analysis. ", count: 350), publishedAt: now)
        let e2 = RSSEntry(id: 2, feedId: 20, title: "Apple Launches M5 MacBook Air Today", url: "https://b.com/2", content: "Short blurb.", publishedAt: now.addingTimeInterval(-600))
        let e3 = RSSEntry(id: 3, feedId: 30, title: "Film Scanning With Macro Lenses", url: "https://c.com/3", content: "Camera notes.", publishedAt: now)

        let clusters = LocalIntelligenceEngine.cluster(entries: [e1, e2, e3])
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].primaryArticleId, 1)
        XCTAssertEqual(Set(clusters[0].memberIds), Set([1, 2]))

        let afterSplit = LocalIntelligenceEngine.cluster(entries: [e1, e2, e3], cannotLink: [LocalIntelligenceEngine.pairIdentifier(1, 2)])
        XCTAssertTrue(afterSplit.isEmpty)

        let scores = LocalIntelligenceEngine.scoreTriage(entries: [e1, e2, e3], clusters: clusters, overrides: [3: .mustRead])
        let byID = Dictionary(uniqueKeysWithValues: scores.map { ($0.articleId, $0) })
        XCTAssertEqual(byID[3]?.bucket, .mustRead)
        XCTAssertTrue(byID[3]?.userOverride == true)
        XCTAssertGreaterThan(byID[1]?.score ?? 0, 60)
    }

    func testIntelligenceClientBundleAndAsk() async throws {
        let transport = StubHTTPTransport { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok123")
            switch req.url?.path {
            case "/api/v1/intelligence/bundle":
                let json = """
                {
                  "clusters": [{"cluster_id":"c1","primary_article_id":10,"member_ids":[10,11],"divergence_note":"Price differs","reason":"2 sources"}],
                  "triage_scores": [{"article_id":10,"bucket":"must_read","score":88.5,"reason":"Matches saved stories","user_override":false}],
                  "youtube_summaries": [{"video_id":"dQw4w9WgXcQ","channel_title":"Chan","duration_seconds":305,"summary":"Summary text","transcript_segments":[],"updated_at":""}],
                  "followed_stories": [],
                  "unread_story_updates": 0,
                  "watch_queries": [],
                  "watch_hits": [],
                  "unread_watch_hits": 0,
                  "last_indexed_at": "2026-12-25T18:00:00Z"
                }
                """
                return (Data(json.utf8), 200)
            case "/api/v1/ask":
                let json = """
                {
                  "answer": "Grounded reply.",
                  "article_citations": [{"quote": "exact text", "context": "supports claim"}],
                  "corpus_citations": [{"entry_id": 11, "feed_title": "Other", "title": "Related", "relevance": "corroborates"}]
                }
                """
                return (Data(json.utf8), 200)
            default:
                return (Data(), 404)
            }
        }
        let client = IntelligenceClient(baseURL: URL(string: "http://localhost:8196")!, token: "tok123", transport: transport)
        let bundle = try await client.fetchBundle()
        XCTAssertEqual(bundle.clusters.count, 1)
        XCTAssertEqual(bundle.triageScores.first?.bucket, .mustRead)
        XCTAssertEqual(bundle.youtubeSummaries.first?.durationLabel, "5:05")

        let ask = try await client.ask(entryId: 10, question: "Is this sourced?")
        XCTAssertEqual(ask.answer, "Grounded reply.")
        XCTAssertEqual(ask.articleCitations.count, 1)
        XCTAssertEqual(ask.corpusCitations.first?.entryId, 11)
    }

    func testFeedlyAndInoreaderClientsDecodeStreams() async throws {
        let feedlyTransport = StubHTTPTransport { req in
            switch req.url?.path {
            case "/v3/profile":
                return (Data(#"{"id":"u1","email":"r@example.com"}"#.utf8), 200)
            case "/v3/streams/contents":
                let json = #"{"items":[{"id":"e1","title":"Feedly Story","unread":true,"published":1700000000000,"alternate":[{"href":"https://example.com"}],"origin":{"streamId":"feed/https://a.com/rss","title":"A"},"summary":{"content":"<p>Hi</p>"}}]}"#
                return (Data(json.utf8), 200)
            default:
                return (Data("[]".utf8), 200)
            }
        }
        let feedly = FeedlyCloudClient(bearerToken: "ftok", transport: feedlyTransport)
        let fUser = try await feedly.verifyAccount()
        XCTAssertEqual(fUser.username, "r@example.com")
        let fEntries = try await feedly.entries(destination: .all, status: .unread, starredOnly: false, sort: .latest, limit: 10, offset: 0, search: nil, publishedAfter: nil, publishedBefore: nil)
        XCTAssertEqual(fEntries.entries.first?.title, "Feedly Story")

        let inoTransport = StubHTTPTransport { req in
            if req.url?.path == "/reader/api/0/user-info" {
                return (Data(#"{"userId":"99","userName":"rohan"}"#.utf8), 200)
            }
            let json = #"{"items":[{"id":"tag:google.com,2005:reader/item/1","title":"Ino Story","published":1700000000,"categories":[],"canonical":[{"href":"https://ino.example"}],"origin":{"streamId":"feed/http://b.com/rss","title":"B"},"summary":{"content":"<p>Body</p>"}}]}"#
            return (Data(json.utf8), 200)
        }
        let ino = InoreaderClient(bearerToken: "itok", transport: inoTransport)
        let iUser = try await ino.verifyAccount()
        XCTAssertEqual(iUser.username, "rohan")
        let iEntries = try await ino.entries(destination: .all, status: .unread, starredOnly: false, sort: .latest, limit: 10, offset: 0, search: nil, publishedAfter: nil, publishedBefore: nil)
        XCTAssertEqual(iEntries.entries.first?.title, "Ino Story")
    }

    func testBackwardCompatibleServerConfigDecoding() throws {
        let oldJSON = #"{"baseURLString":"http://localhost:8195","authMethod":"apiKey","username":"reader"}"#
        let cfg = try JSONDecoder().decode(ServerAccountConfig.self, from: Data(oldJSON.utf8))
        XCTAssertEqual(cfg.provider, .miniflux)
        XCTAssertEqual(cfg.aiServerURLString, "http://localhost:8196")
    }

    func testShortsAndPreferencesBackwardCompat() throws {
        let legacyYT = #"{"video_id":"abc12345678","channel_title":"C","duration_seconds":45,"summary":"Short","transcript_segments":[],"updated_at":""}"#
        let yt = try JSONDecoder().decode(YouTubeSummary.self, from: Data(legacyYT.utf8))
        XCTAssertFalse(yt.isShort)

        let shortYT = #"{"video_id":"abc12345678","channel_title":"C","duration_seconds":45,"summary":"Short","is_short":true,"transcript_segments":[],"updated_at":""}"#
        let yt2 = try JSONDecoder().decode(YouTubeSummary.self, from: Data(shortYT.utf8))
        XCTAssertTrue(yt2.isShort)

        let prefs = try JSONDecoder().decode(ReaderPreferences.self, from: Data("{}".utf8))
        XCTAssertTrue(prefs.hideYouTubeShorts)
        XCTAssertEqual(prefs.themeMode, .dark)
        XCTAssertTrue(prefs.autoFetchFullTextWhenShort)
        XCTAssertFalse(prefs.autoMarkReadOnPageFlip)
        XCTAssertFalse(prefs.autoMarkReadOnScroll)
        XCTAssertTrue(prefs.groupStreamBySource)
        XCTAssertTrue(prefs.aggregatedTopicCategoryIDs.isEmpty)
        XCTAssertEqual(SortOrder.topRanked.apiDirection, "desc")
        XCTAssertEqual(FeedFeedbackEvent.scrollDepth.rawValue, "scroll_depth")
        XCTAssertEqual(FeedFeedbackEvent.paragraphDwell.rawValue, "paragraph_dwell")
        XCTAssertEqual(FeedFeedbackEvent.highlight.rawValue, "highlight")
        XCTAssertEqual(FeedFeedbackEvent.linkClick.rawValue, "link_click")
        XCTAssertEqual(FeedFeedbackEvent.ask.rawValue, "ask")
        XCTAssertEqual(FeedFeedbackEvent.bounce.rawValue, "bounce")
    }

    func testYouTubeTimestampParserAndXFeedClient() async throws {
        XCTAssertEqual(YouTubeTimestampParser.parseFirstTimestampSeconds(in: "Battery lasted 18h [12:05]"), 725)
        XCTAssertEqual(YouTubeTimestampParser.parseFirstTimestampSeconds(in: "Wrap-up at 1:02:03 in the video"), 3723)
        XCTAssertNil(YouTubeTimestampParser.parseFirstTimestampSeconds(in: "No timestamp here 99:99"))
        XCTAssertEqual(YouTubeTimestampParser.formatSeconds(725), "12:05")
        XCTAssertEqual(YouTubeTimestampParser.formatSeconds(3723), "1:02:03")

        let transport = StubHTTPTransport { req in
            switch (req.httpMethod, req.url?.path) {
            case ("GET", "/api/v1/x/config"):
                return (Data(#"{"list_id":"","follow_username":"","handles":["karpathy","simonw"],"refresh_minutes":60}"#.utf8), 200)
            case ("PUT", "/api/v1/x/config"):
                return (req.httpBody ?? Data("{}".utf8), 200)
            case ("GET", "/api/v1/x/learned"):
                return (Data(#"{"promoted_handles":["karpathy"],"muted_handles":["spammer"],"handle_affinity":{"karpathy":3.5},"breakout_topics":["AI Coding"],"seed_handles_count":2}"#.utf8), 200)
            case ("POST", "/api/v1/x/refresh"):
                return (Data(#"{"count":10}"#.utf8), 200)
            default:
                return (Data(), 404)
            }
        }
        let client = IntelligenceClient(baseURL: URL(string: "https://rss.example.com")!, token: "tok", transport: transport)
        var cfg = try await client.fetchXConfig()
        XCTAssertEqual(cfg.handles, ["karpathy", "simonw"])
        cfg.handles.append("swyx")
        let saved = try await client.saveXConfig(cfg)
        XCTAssertEqual(saved.handles.count, 3)
        let learned = try await client.fetchXLearnedState()
        XCTAssertEqual(learned.promotedHandles, ["karpathy"])
        XCTAssertEqual(learned.mutedHandles, ["spammer"])
        try await client.refreshXFeed()
    }

    func testDiscussionDetectorAndClient() async throws {
        let now = Date()
        let hnLink = RSSEntry(
            id: 1, feedId: 1, title: "How Perplexity made sessions faster",
            url: "https://www.perplexity.ai/hub/blog/how-perplexity-made-sessions-faster",
            content: #"<p>Comments URL: <a href="https://news.ycombinator.com/item?id=51049398">https://news.ycombinator.com/item?id=51049398</a></p>"#,
            publishedAt: now
        )
        let hnTarget = DiscussionDetector.detect(entry: hnLink)
        XCTAssertEqual(hnTarget?.kind, .hackernews)
        XCTAssertEqual(hnTarget?.itemID, "51049398")
        XCTAssertEqual(hnTarget?.commentsURL.absoluteString, "https://news.ycombinator.com/item?id=51049398")
        XCTAssertEqual(hnTarget?.articleURL?.absoluteString, "https://www.perplexity.ai/hub/blog/how-perplexity-made-sessions-faster")

        let hnSelf = RSSEntry(
            id: 2, feedId: 1, title: "Tell HN: Bitbucket deleted my repos",
            url: "https://news.ycombinator.com/item?id=51048950",
            content: "<p>My repos vanished.</p>",
            publishedAt: now
        )
        let hnSelfTarget = DiscussionDetector.detect(entry: hnSelf)
        XCTAssertEqual(hnSelfTarget?.kind, .hackernews)
        XCTAssertNil(hnSelfTarget?.articleURL)

        let redditLink = RSSEntry(
            id: 3, feedId: 2, title: "Cool Swift Post",
            url: "https://www.reddit.com/r/swift/comments/abc123/cool_swift_post/",
            content: #"<a href="https://example.com/swift-article">[link]</a> <a href="https://www.reddit.com/r/swift/comments/abc123/cool_swift_post/">[comments]</a>"#,
            publishedAt: now
        )
        let redditTarget = DiscussionDetector.detect(entry: redditLink)
        XCTAssertEqual(redditTarget?.kind, .reddit)
        XCTAssertEqual(redditTarget?.itemID, "abc123")
        XCTAssertEqual(redditTarget?.articleURL?.absoluteString, "https://example.com/swift-article")

        let redditSelf = RSSEntry(
            id: 4, feedId: 2, title: "Question for r/swift",
            url: "https://old.reddit.com/r/swift/comments/xyz789/question/",
            content: #"<a href="https://www.reddit.com/r/swift/comments/xyz789/question/">[link]</a>"#,
            publishedAt: now
        )
        let redditSelfTarget = DiscussionDetector.detect(entry: redditSelf)
        XCTAssertEqual(redditSelfTarget?.kind, .reddit)
        XCTAssertNil(redditSelfTarget?.articleURL)

        let plainBlog = RSSEntry(
            id: 5, feedId: 3, title: "Normal Blog",
            url: "https://daringfireball.net/linked/1",
            content: "<p>Just a blog post.</p>",
            publishedAt: now
        )
        XCTAssertNil(DiscussionDetector.detect(entry: plainBlog))

        let transport = StubHTTPTransport { req in
            XCTAssertEqual(req.url?.path, "/api/v1/discussions")
            let json = """
            {
              "kind": "hackernews",
              "item_id": "51049398",
              "title": "Test",
              "author": "pg",
              "points": 120,
              "num_comments": 1,
              "article_url": "https://example.com/a",
              "comments_url": "https://news.ycombinator.com/item?id=51049398",
              "self_text": "",
              "comments": [{"id":"c1","author":"pg","is_op":true,"text":"Hello","created_at":"2026-12-25T10:00:00Z","depth":0,"points":5,"child_count":0}],
              "fallback_web": false
            }
            """
            return (Data(json.utf8), 200)
        }
        let client = IntelligenceClient(baseURL: URL(string: "https://rss.example.com")!, token: "tok", transport: transport)
        let thread = try await client.fetchDiscussion(url: hnLink.url, commentsURL: hnTarget!.commentsURL.absoluteString)
        XCTAssertEqual(thread.kind, .hackernews)
        XCTAssertEqual(thread.comments.first?.isOP, true)
    }

    func testIntelligenceBundleHeroImagesDecoding() throws {
        let withHero = #"{"hero_images":{"49":"https://example.com/og.jpg"}}"#
        let decoded = try JSONDecoder().decode(IntelligenceBundle.self, from: Data(withHero.utf8))
        XCTAssertEqual(decoded.heroImages[49], "https://example.com/og.jpg")

        let legacy = #"{}"#
        let decodedLegacy = try JSONDecoder().decode(IntelligenceBundle.self, from: Data(legacy.utf8))
        XCTAssertTrue(decodedLegacy.heroImages.isEmpty)
    }

    func testPairingLinkParserAndClient() async throws {
        let custom = PairingLinkParser.parse("rssscroller://pair?server=https%3A%2F%2Fexample.com&code=AbCdEfGh12345678")
        XCTAssertEqual(custom?.serverURL.absoluteString, "https://example.com")
        XCTAssertEqual(custom?.code, "AbCdEfGh12345678")

        let webWithServer = PairingLinkParser.parse("https://proxy.example.com/open/pair?server=https%3A%2F%2Frss.example.com&code=AbCdEfGh12345678")
        XCTAssertEqual(webWithServer?.serverURL.absoluteString, "https://rss.example.com")
        XCTAssertEqual(webWithServer?.code, "AbCdEfGh12345678")

        let webWithoutServer = PairingLinkParser.parse("https://rss.example.com:8443/open/pair?code=AbCdEfGh12345678")
        XCTAssertEqual(webWithoutServer?.serverURL.absoluteString, "https://rss.example.com:8443")
        XCTAssertEqual(webWithoutServer?.code, "AbCdEfGh12345678")

        let bare = PairingLinkParser.parse("AbCdEfGh1234567890", fallbackServerURL: "https://rss.example.com")
        XCTAssertEqual(bare?.serverURL.absoluteString, "https://rss.example.com")
        XCTAssertEqual(bare?.code, "AbCdEfGh1234567890")

        XCTAssertNil(PairingLinkParser.parse("rssscroller://pair?server=javascript:alert(1)&code=AbCdEfGh12345678"))
        XCTAssertNil(PairingLinkParser.parse("rssscroller://pair?server=https://example.com&code=short"))
        XCTAssertNil(PairingLinkParser.parse("https://example.com/not-pair?code=AbCdEfGh12345678"))

        let createTransport = StubHTTPTransport { req in
            XCTAssertEqual(req.url?.path, "/api/v1/pair/create")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok123")
            let json = """
            {
              "code": "AbCdEfGh12345678",
              "expires_at": "2026-12-25T20:00:00Z",
              "ttl_seconds": 600,
              "server_url": "https://rss.example.com",
              "deep_link": "rssscroller://pair?server=https%3A%2F%2Frss.example.com&code=AbCdEfGh12345678",
              "web_link": "https://rss.example.com/open/pair?server=https%3A%2F%2Frss.example.com&code=AbCdEfGh12345678"
            }
            """
            return (Data(json.utf8), 200)
        }
        let client = IntelligenceClient(baseURL: URL(string: "https://rss.example.com")!, token: "tok123", transport: createTransport)
        let created = try await client.createPairingCode(ttlSeconds: 600)
        XCTAssertEqual(created.code, "AbCdEfGh12345678")
        XCTAssertEqual(created.ttlSeconds, 600)

        let redeemTransport = StubHTTPTransport { req in
            XCTAssertEqual(req.url?.path, "/api/v1/pair/redeem")
            XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
            let json = """
            {
              "provider": "miniflux",
              "auth_method": "apiKey",
              "server_url": "https://rss.example.com",
              "api_key": "mf_secret",
              "ai_url": "https://rss.example.com",
              "ai_token": "ai_secret"
            }
            """
            return (Data(json.utf8), 200)
        }
        let creds = try await IntelligenceClient.redeemPairingCode(
            serverURL: URL(string: "https://rss.example.com")!,
            code: "AbCdEfGh12345678",
            transport: redeemTransport
        )
        XCTAssertEqual(creds.provider, .miniflux)
        XCTAssertEqual(creds.authMethod, .apiKey)
        XCTAssertEqual(creds.apiKey, "mf_secret")
        XCTAssertEqual(creds.aiToken, "ai_secret")
    }
}

extension IntelligenceTests {
    func testAppLinkFormEncodingAndDuplicateParameters() throws {
        let query = try XCTUnwrap(URLComponents(string: "rssscroller://ask?q=Why+now%3F+%2B+how"))
        XCTAssertEqual(AppLinkQuery.parameters(in: query)?["q"], "Why now? + how")
        XCTAssertNil(PairingLinkParser.parse("rssscroller://pair?server=https://example.org&code=abcdefgh&code=ijklmnop"))
    }

    func testSplitPairCannotRejoinViaThirdStory() {
        let entries = [3, 1, 2].map {
            RSSEntry(id: $0, feedId: $0, title: "Satellite launch coverage", url: "", content: "", publishedAt: Date())
        }
        let groups = LocalIntelligenceEngine.cluster(entries: entries, cannotLink: ["1:2"])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.memberIds.count, 2)
        XCTAssertFalse(groups.contains { Set([1, 2]).isSubset(of: $0.memberIds) })
    }

    func testVideoHostBoundariesAndMinutes() {
        XCTAssertNil(YouTubeURLParser.extractVideoID(from: "https://example.org/?url=youtu.be/abc12345678"))
        XCTAssertFalse(YouTubeURLParser.looksLikeYouTubeInput("https://notyoutube.com/feed"))
        XCTAssertNil(YouTubeURLParser.extractVideoID(from: "https://youtube.com/watch?v=abc123456789"))
        XCTAssertEqual(YouTubeURLParser.extractVideoID(from: "https://M.YouTube.com/live/abc12345678"), "abc12345678")
        XCTAssertNil(YouTubeTimestampParser.parseFirstTimestampSeconds(in: "0:65:12"))
        XCTAssertEqual(YouTubeTimestampParser.parseFirstTimestampSeconds(in: "65:12"), 3912)
    }

    func testSkippedRefreshIsNotSuccess() async {
        for response in [#"{"skipped":"no_token"}"#, #"{"fetched":0,"count":4}"#] {
            let client = IntelligenceClient(baseURL: URL(string: "https://example.org")!, token: "",
                                            transport: StubHTTPTransport { _ in (Data(response.utf8), 200) })
            do {
                try await client.refreshXFeed()
                XCTFail("Unexpected success")
            } catch {}
        }
    }

    func testCloudSearchRestoredIdentityAndUnsave() async throws {
        let transport = StubHTTPTransport { request in
            if request.httpMethod == "POST" {
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                XCTAssertTrue(body.contains("markAsUnsaved") || body.contains("r=user%2F-%2Fstate%2Fcom.google%2Fstarred"))
                return (Data(), 200)
            }
            if request.url?.path == "/v3/streams/contents" {
                XCTAssertTrue(request.url!.absoluteString.contains("user/reader/"))
            }
            return (Data(#"{"items":[{"id":"a","title":"Keep","categories":["state/starred"],"tags":[{"id":"global.saved"}]},{"id":"b","title":"Drop"}]}"#.utf8), 200)
        }
        let clients: [any FeedBackend] = [
            FeedlyCloudClient(bearerToken: "", userID: "reader", transport: transport),
            InoreaderClient(bearerToken: "", transport: transport)
        ]
        for client in clients {
            let result = try await client.entries(destination: .all, status: nil, starredOnly: false, sort: .latest,
                                                  limit: 10, offset: 0, search: "keep", publishedAfter: nil, publishedBefore: nil)
            XCTAssertEqual(result.entries.map(\.title), ["Keep"])
            let entry = try XCTUnwrap(result.entries.first)
            XCTAssertEqual(entry.providerEntryID, "a")
            try await client.toggleBookmark(entryId: entry.id)
            let links = try await client.discover(url: "https://example.org/rss")
            XCTAssertEqual(links.first?.url, "https://example.org/rss")
            do {
                try await client.updateEntriesStatus(ids: [-1], status: .read)
                XCTFail("Missing IDs should not be acknowledged")
            } catch {}
        }
    }
}

extension IntelligenceTests {
    func testMissingCategoryAndTodayNeverSendGlobalMarks() async {
        let transport = StubHTTPTransport { _ in
            XCTFail("Unexpected unscoped request")
            return (Data(), 200)
        }
        let providers: [any FeedBackend] = [
            FeedlyCloudClient(bearerToken: "", transport: transport),
            InoreaderClient(bearerToken: "", transport: transport),
            MinifluxClient(baseURL: URL(string: "https://example.org")!, auth: .apiKey(""), transport: transport)
        ]
        for backend in providers {
            do {
                try await backend.markAllAsRead(destination: .today, userId: 1, olderThan: nil)
                XCTFail("Today needs explicit IDs")
            } catch {}
        }
        for backend in providers.prefix(2) {
            do {
                try await backend.markAllAsRead(destination: .category(id: 99, title: "Missing"), userId: 1, olderThan: nil)
                XCTFail("Unknown category")
            } catch {}
        }
    }

    func testSubscriptionFormEscapesEmbeddedQuery() async throws {
        let transport = StubHTTPTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            XCTAssertTrue(body.contains("one%26b%3Dtwo%2Bthree"))
            return (Data(), 200)
        }
        let client = InoreaderClient(bearerToken: "", transport: transport)
        _ = try await client.createFeed(feedURL: "https://example.org/rss?a=one&b=two+three", categoryId: 0, crawler: false)
    }
}
