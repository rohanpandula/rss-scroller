import RSSScrollerCore
import Foundation
import Observation
import SwiftUI

struct UndoBannerState: Equatable, Identifiable {
    let id = UUID()
    let message: String
    let entryIDs: [Int]
    let previousStatuses: [Int: EntryStatus]
}

@MainActor
@Observable
final class ScrollerStore {
    // Configuration & Auth
    var accountConfig: ServerAccountConfig?
    var isDemoMode: Bool = false
    var preferences: ReaderPreferences {
        didSet { persistPreferences() }
    }

    // Navigation & UI
    var currentDestination: StreamDestination
    var isDrawerOpen: Bool = false
    var isShowingServerSetup: Bool = false
    var isPairingInProgress: Bool = false
    var pairingError: String?
    var isShowingAddFeed: Bool = false
    var isShowingOrganize: Bool = false
    var isShowingSettings: Bool = false
    var isShowingTriage: Bool = false
    var isShowingFollowing: Bool = false
    var isShowingAlerts: Bool = false
    var isShowingXFeedTuning: Bool = false
    var deepDiveEntry: RSSEntry?
    var similarFeedsTarget: RSSFeed?
    var pendingAskEntryID: Int?
    var pendingAskQuestion: String?
    var pendingSubscribeURL: String?
    var prefsSyncStatus: String = "Local"
    var searchQuery: String = ""
    var isSearchActive: Bool = false
    var collapsedCategoryIDs: Set<Int> = []
    var expandedClusterIDs: Set<String> = []
    var activeReaderEntryID: Int?
    var activeReaderEntries: [RSSEntry] = []
    var directBrowserURL: URL?

    // RSS Data
    var categories: [RSSCategory] = []
    var feeds: [RSSFeed] = []
    var counters: FeedCounters = FeedCounters()
    var entries: [RSSEntry] = []
    var allCachedEntriesByID: [Int: RSSEntry] = [:]
    var favicons: [Int: PlatformImage] = [:]
    var sessionVisibleIDs: Set<Int> = []

    // Intelligence Data (all 7 AI features)
    var clusters: [StoryCluster] = []
    var triageScores: [Int: TriagePrediction] = [:]
    var youtubeSummaries: [String: YouTubeSummary] = [:]
    var followedStories: [FollowedStory] = []
    var unreadStoryUpdatesCount: Int = 0
    var watchQueries: [WatchQuery] = []
    var watchHits: [WatchHit] = []
    var unreadWatchHitsCount: Int = 0
    var serverHeroImages: [Int: URL] = [:]
    var aiConnected: Bool = false
    var aiLastIndexedAt: String = ""
    private var localCannotLinkPairs: Set<String> = []
    private var localTriageOverrides: [Int: TriageBucket] = [:]
    private var localFeedBias: [Int: Double] = [:]

    // Status
    var isSyncing: Bool = false
    var isLoadingStream: Bool = false
    var isFetchingFullText: Bool = false
    var isConnected: Bool = true
    var lastSyncDate: Date?
    var errorBanner: String?
    var undoBanner: UndoBannerState?
    var pendingMutationCount: Int = 0

    private let cacheStore = LocalCacheStore()
    private let preferencesKey = "rss_scroller_preferences_v1"
    private let accountKey = "rss_scroller_account_v1"
    private let collapsedKey = "rss_scroller_collapsed_cats_v1"
    private let demoModeKey = "rss_scroller_demo_mode_v1"
    private var activeBackend: (any FeedBackend)?
    private var undoDismissTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?
    private var prefsPushTask: Task<Void, Never>?
    private var isApplyingRemotePrefs = false
    private var lastKnownStoryUpdateIDs: Set<Int> = []
    private var lastKnownWatchHitIDs: Set<Int> = []
    private var discussionCache: [String: DiscussionThread] = [:]

    #if DEBUG
    var debugInitialPage: Int? = nil

    func seedDiscussionCache(_ thread: DiscussionThread, for target: DiscussionTarget) {
        let key = "\(target.kind.rawValue)-\(target.itemID)"
        discussionCache[key] = thread
    }
    #endif

    init() {
        let loadedPrefs: ReaderPreferences
        if let data = UserDefaults.standard.data(forKey: "rss_scroller_preferences_v1"),
           let decoded = try? JSONDecoder().decode(ReaderPreferences.self, from: data) {
            loadedPrefs = decoded
        } else {
            loadedPrefs = ReaderPreferences()
        }
        self.preferences = loadedPrefs
        self.currentDestination = loadedPrefs.startPage.destination

        if let data = UserDefaults.standard.data(forKey: "rss_scroller_collapsed_cats_v1"),
           let ids = try? JSONDecoder().decode([Int].self, from: data) {
            self.collapsedCategoryIDs = Set(ids)
        }

        if let data = UserDefaults.standard.data(forKey: "rss_scroller_account_v1"),
           let cfg = try? JSONDecoder().decode(ServerAccountConfig.self, from: data) {
            self.accountConfig = cfg
        }

        self.isDemoMode = UserDefaults.standard.bool(forKey: "rss_scroller_demo_mode_v1")
        if self.accountConfig == nil && !self.isDemoMode {
            self.isShowingServerSetup = true
        }
    }

    // MARK: - Clients

    private func ensureBackend() -> (any FeedBackend)? {
        guard !isDemoMode,
              let config = accountConfig,
              let baseURL = config.normalizedBaseURL,
              let secret = KeychainService.loadSecret(),
              !secret.isEmpty else {
            return nil
        }
        if let activeBackend { return activeBackend }
        let created: any FeedBackend
        switch config.provider {
        case .miniflux:
            let auth: MinifluxAuth = config.authMethod == .apiKey
                ? .apiKey(secret)
                : .basic(username: config.username, password: secret)
            created = MinifluxClient(baseURL: baseURL, auth: auth)
        case .feedly:
            created = FeedlyCloudClient(baseURL: baseURL, bearerToken: secret)
        case .inoreader:
            created = InoreaderClient(baseURL: baseURL, bearerToken: secret)
        }
        activeBackend = created
        return created
    }

    private func makeAIClient() -> IntelligenceClient? {
        guard !isDemoMode,
              let config = accountConfig,
              let url = config.normalizedAIServerURL,
              let token = KeychainService.loadAIToken(),
              !token.isEmpty else {
            return nil
        }
        return IntelligenceClient(baseURL: url, token: token)
    }

    var hasAIConnection: Bool { makeAIClient() != nil }

    // MARK: - Bootstrap

    func bootstrap() async {
        if isDemoMode {
            loadDemoData()
            return
        }

        if let snapshot = await cacheStore.loadSnapshot() {
            categories = snapshot.categories
            feeds = snapshot.feeds
            counters = snapshot.counters
            allCachedEntriesByID = snapshot.entriesByID
            lastSyncDate = snapshot.lastSyncedAt
            rebuildVisibleEntriesFromCache()
            await loadCachedFavicons()
        }
        if let cachedBundle = await cacheStore.loadIntelligenceBundle() {
            applyIntelligenceBundle(cachedBundle)
        } else {
            recomputeLocalIntelligence()
        }
        pendingMutationCount = await cacheStore.loadPendingMutations().count

        guard accountConfig != nil else {
            isShowingServerSetup = true
            return
        }
        await pullRemotePreferences()
        await syncAll(triggerServerRefresh: false)
    }

    func connect(
        config: ServerAccountConfig,
        secret: String,
        aiToken: String
    ) async throws -> BackendAccountInfo {
        guard let url = config.normalizedBaseURL else {
            throw MinifluxError.invalidURL(config.baseURLString)
        }
        let backend: any FeedBackend
        switch config.provider {
        case .miniflux:
            let auth: MinifluxAuth = config.authMethod == .apiKey
                ? .apiKey(secret)
                : .basic(username: config.username, password: secret)
            backend = MinifluxClient(baseURL: url, auth: auth)
        case .feedly:
            backend = FeedlyCloudClient(baseURL: url, bearerToken: secret)
        case .inoreader:
            backend = InoreaderClient(baseURL: url, bearerToken: secret)
        }
        let account = try await backend.verifyAccount()

        var updated = config
        updated.userId = account.userId
        updated.externalUserID = account.externalUserID
        updated.username = account.username
        accountConfig = updated
        activeBackend = backend
        isDemoMode = false
        UserDefaults.standard.set(false, forKey: demoModeKey)
        KeychainService.saveSecret(secret)
        if !aiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            KeychainService.saveAIToken(aiToken.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        persistAccount()
        isShowingServerSetup = false
        errorBanner = nil

        await syncAll(triggerServerRefresh: false)
        return account
    }

    func saveAIConfig(urlString: String, token: String) async {
        guard var cfg = accountConfig else { return }
        cfg.aiServerURLString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        accountConfig = cfg
        persistAccount()
        KeychainService.saveAIToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
        await refreshIntelligenceBundle()
    }

    func redeemPairingLink(_ raw: String, fallbackServerURL: String? = nil) async throws {
        guard let parsed = PairingLinkParser.parse(raw, fallbackServerURL: fallbackServerURL ?? AppDefaults.rssServerURL) else {
            throw MinifluxError.network("That doesn’t look like a valid RSS Scroller pairing QR code or link.")
        }
        isPairingInProgress = true
        pairingError = nil
        defer { isPairingInProgress = false }
        do {
            let creds = try await IntelligenceClient.redeemPairingCode(
                serverURL: parsed.serverURL,
                code: parsed.code
            )
            let cfg = ServerAccountConfig(
                provider: creds.provider,
                baseURLString: creds.serverURL,
                authMethod: creds.authMethod,
                username: "",
                aiServerURLString: creds.aiURL
            )
            _ = try await connect(config: cfg, secret: creds.apiKey, aiToken: creds.aiToken)
        } catch {
            pairingError = error.localizedDescription
            throw error
        }
    }

    func createPairingCode(ttlSeconds: Int = 600) async throws -> PairingCodeResponse {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect your Intelligence Server first.")
        }
        return try await ai.createPairingCode(ttlSeconds: ttlSeconds)
    }

    func enterDemoMode() {
        isDemoMode = true
        activeBackend = nil
        UserDefaults.standard.set(true, forKey: demoModeKey)
        isShowingServerSetup = false
        errorBanner = nil
        loadDemoData()
    }

    func disconnectServer() async {
        accountConfig = nil
        activeBackend = nil
        isDemoMode = false
        aiConnected = false
        UserDefaults.standard.removeObject(forKey: accountKey)
        UserDefaults.standard.set(false, forKey: demoModeKey)
        KeychainService.deleteSecret()
        KeychainService.deleteAIToken()
        categories = []
        feeds = []
        counters = FeedCounters()
        entries = []
        allCachedEntriesByID = [:]
        favicons = [:]
        clusters = []
        triageScores = [:]
        youtubeSummaries = [:]
        followedStories = []
        watchQueries = []
        watchHits = []
        serverHeroImages = [:]
        sessionVisibleIDs = []
        try? await cacheStore.clearAll()
        ImageDiskCache.shared.clear()
        isShowingServerSetup = true
    }

    // MARK: - Sync & Stream Loading

    func syncAll(triggerServerRefresh: Bool = true) async {
        if isDemoMode {
            lastSyncDate = Date()
            recomputeLocalIntelligence()
            return
        }
        guard let backend = ensureBackend() else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            await replayPendingMutations(using: backend)
            if triggerServerRefresh {
                try? await backend.refreshAllFeeds()
            }
            async let catsTask = backend.categories()
            async let feedsTask = backend.feeds()
            async let countersTask = backend.feedCounters()

            let (fetchedCats, fetchedFeeds, fetchedCounters) = try await (catsTask, feedsTask, countersTask)
            categories = fetchedCats.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            feeds = fetchedFeeds.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            counters = fetchedCounters
            isConnected = true
            lastSyncDate = Date()
            errorBanner = nil

            await loadStream(destination: currentDestination, resetSession: true)
            await persistSnapshot()
            Task { await fetchMissingFavicons(using: backend) }
            Task {
                if let ai = makeAIClient(), accountConfig?.provider != .miniflux {
                    try? await ai.ingest(entries: entries, provider: accountConfig?.provider ?? .feedly)
                }
                await refreshIntelligenceBundle()
            }
        } catch let err as MinifluxError {
            isConnected = false
            errorBanner = err.localizedDescription
            if case .unauthorized = err {
                isShowingServerSetup = true
            }
        } catch {
            isConnected = false
            errorBanner = error.localizedDescription
        }
    }

    func refreshIntelligenceBundle(notifyNew: Bool = true) async {
        guard let ai = makeAIClient() else {
            aiConnected = false
            recomputeLocalIntelligence()
            return
        }
        do {
            let bundle = try await ai.fetchBundle()
            let prevStoryIDs = lastKnownStoryUpdateIDs
            let prevWatchIDs = lastKnownWatchHitIDs
            applyIntelligenceBundle(bundle)
            aiConnected = true
            try? await cacheStore.saveIntelligenceBundle(bundle)

            if notifyNew && !prevStoryIDs.isEmpty {
                for story in bundle.followedStories {
                    for u in story.updates where !u.isRead && !prevStoryIDs.contains(u.id) {
                        NotificationService.postLocalNotification(
                            id: "story-\(u.id)",
                            title: story.title,
                            body: u.summaryOneLine
                        )
                    }
                }
            }
            if notifyNew && !prevWatchIDs.isEmpty {
                for h in bundle.watchHits where !h.isRead && !prevWatchIDs.contains(h.id) {
                    NotificationService.postLocalNotification(
                        id: "watch-\(h.id)",
                        title: h.articleTitle,
                        body: h.reasonOneLine
                    )
                }
            }
        } catch {
            aiConnected = false
            if clusters.isEmpty || triageScores.isEmpty {
                recomputeLocalIntelligence()
            }
        }
    }

    func triggerAISyncNow() async {
        guard let ai = makeAIClient() else { return }
        if accountConfig?.provider != .miniflux {
            try? await ai.ingest(entries: entries, provider: accountConfig?.provider ?? .feedly)
        }
        try? await ai.syncNow()
        await refreshIntelligenceBundle()
    }

    private func applyIntelligenceBundle(_ bundle: IntelligenceBundle) {
        clusters = bundle.clusters
        triageScores = Dictionary(uniqueKeysWithValues: bundle.triageScores.map { ($0.articleId, $0) })
        var ytMap = youtubeSummaries
        for s in bundle.youtubeSummaries { ytMap[s.videoId] = s }
        youtubeSummaries = ytMap
        followedStories = bundle.followedStories
        unreadStoryUpdatesCount = bundle.unreadStoryUpdates
        watchQueries = bundle.watchQueries
        watchHits = bundle.watchHits
        unreadWatchHitsCount = bundle.unreadWatchHits
        var heroMap: [Int: URL] = [:]
        for (id, raw) in bundle.heroImages {
            if let u = URL(string: raw) { heroMap[id] = u }
        }
        serverHeroImages = heroMap
        aiLastIndexedAt = bundle.lastIndexedAt

        lastKnownStoryUpdateIDs = Set(bundle.followedStories.flatMap { $0.updates.map(\.id) })
        lastKnownWatchHitIDs = Set(bundle.watchHits.map(\.id))

        if preferences.sortOrder == .topRanked && !entries.isEmpty {
            entries = sortedEntries(entries)
        }
    }

    private func recomputeLocalIntelligence() {
        let allList = Array(allCachedEntriesByID.values)
        guard !allList.isEmpty else { return }
        let localClusters = LocalIntelligenceEngine.cluster(entries: allList, cannotLink: localCannotLinkPairs)
        clusters = localClusters
        let preds = LocalIntelligenceEngine.scoreTriage(
            entries: allList,
            clusters: localClusters,
            feedBias: localFeedBias,
            overrides: localTriageOverrides
        )
        triageScores = Dictionary(uniqueKeysWithValues: preds.map { ($0.articleId, $0) })
    }

    // MARK: - Feature 1: Dedupe Helpers

    func cluster(forPrimaryID entryID: Int) -> StoryCluster? {
        clusters.first { $0.primaryArticleId == entryID && $0.memberIds.count >= 2 }
    }

    func cluster(containing entryID: Int) -> StoryCluster? {
        clusters.first { $0.memberIds.count >= 2 && $0.memberIds.contains(entryID) }
    }

    // MARK: - For You on X Feed Helpers

    func isXFeed(_ feedId: Int) -> Bool {
        feeds.first(where: { $0.id == feedId })?.feedURL.lowercased().contains("/x/feed.xml") == true
    }

    func fetchXConfig() async throws -> XFeedConfig {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect your Intelligence Server to tune your X feed.")
        }
        return try await ai.fetchXConfig()
    }

    func saveXConfig(_ config: XFeedConfig) async throws -> XFeedConfig {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect your Intelligence Server to tune your X feed.")
        }
        return try await ai.saveXConfig(config)
    }

    func fetchXLearnedState() async throws -> XLearnedState {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect your Intelligence Server to view learned X signals.")
        }
        return try await ai.fetchXLearnedState()
    }

    func refreshXFeedNow() async throws {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect your Intelligence Server to refresh your X feed.")
        }
        try await ai.refreshXFeed()
        await syncAll(triggerServerRefresh: true)
    }

    func sortedEntries(_ list: [RSSEntry]) -> [RSSEntry] {
        switch preferences.sortOrder {
        case .latest:
            list.sorted { $0.publishedAt > $1.publishedAt }
        case .oldest:
            list.sorted { $0.publishedAt < $1.publishedAt }
        case .topRanked:
            list.sorted { lhs, rhs in
                let s1 = triageScores[lhs.id]?.score ?? 50.0
                let s2 = triageScores[rhs.id]?.score ?? 50.0
                if s1 != s2 { return s1 > s2 }
                return lhs.publishedAt > rhs.publishedAt
            }
        }
    }

    func clusterMembers(for cluster: StoryCluster) -> [RSSEntry] {
        cluster.memberIds.compactMap { id in
            allCachedEntriesByID[id] ?? entries.first { $0.id == id }
        }
    }

    func collapsedEntries(from list: [RSSEntry]) -> [RSSEntry] {
        var filtered = list
        if preferences.hideYouTubeShorts {
            filtered = filtered.filter { entry in
                if entry.url.lowercased().contains("/shorts/") { return false }
                if let vid = entry.youtubeVideoID, youtubeSummaries[vid]?.isShort == true { return false }
                return true
            }
        }
        guard preferences.dedupeEnabled, !clusters.isEmpty else { return filtered }
        var hiddenIDs: Set<Int> = []
        let present = Set(filtered.map(\.id))
        for c in clusters where c.memberIds.count >= 2 && present.contains(c.primaryArticleId) {
            for mid in c.memberIds where mid != c.primaryArticleId {
                hiddenIDs.insert(mid)
            }
        }
        return filtered.filter { !hiddenIDs.contains($0.id) }
    }

    func toggleClusterExpanded(_ clusterId: String) {
        if expandedClusterIDs.contains(clusterId) {
            expandedClusterIDs.remove(clusterId)
        } else {
            expandedClusterIDs.insert(clusterId)
        }
    }

    func splitFromCluster(cluster: StoryCluster, articleId: Int) {
        let other = articleId == cluster.primaryArticleId
            ? cluster.memberIds.first(where: { $0 != articleId }) ?? articleId
            : cluster.primaryArticleId
        localCannotLinkPairs.insert(LocalIntelligenceEngine.pairIdentifier(articleId, other))
        Haptics.subtleSelection()
        if let ai = makeAIClient() {
            Task {
                if let updated = try? await ai.submitDedupeFeedback(articleId: articleId, otherArticleId: other, action: "split") {
                    clusters = updated
                    await refreshIntelligenceBundle(notifyNew: false)
                }
            }
        } else {
            recomputeLocalIntelligence()
        }
    }

    // MARK: - Feature 2: Triage Helpers & Online Learning

    func triageQueue(bucket: TriageBucket?) -> [RSSEntry] {
        let unread = allCachedEntriesByID.values.filter(\.isUnread)
        let collapsed = collapsedEntries(from: unread)
        let filtered = collapsed.filter { entry in
            guard let bucket else { return true }
            let pred = triageScores[entry.id]?.bucket ?? .skim
            return pred == bucket
        }
        return filtered.sorted { lhs, rhs in
            let s1 = triageScores[lhs.id]?.score ?? 50
            let s2 = triageScores[rhs.id]?.score ?? 50
            if s1 != s2 { return s1 > s2 }
            return lhs.publishedAt > rhs.publishedAt
        }
    }

    func clearAllSkipBucket() {
        let ids = triageQueue(bucket: .skip).map(\.id)
        guard !ids.isEmpty else { return }
        setEntriesStatus(ids, status: .read, showUndo: true, label: "Cleared \(ids.count) skipped stories")
        for id in ids {
            recordBehavior(entryId: id, eventType: .triageSkip)
        }
        Haptics.markAllSuccess()
    }

    func overrideTriage(entryId: Int, bucket: TriageBucket) {
        localTriageOverrides[entryId] = bucket
        let score: Double = bucket == .mustRead ? 92 : (bucket == .skim ? 55 : 18)
        triageScores[entryId] = TriagePrediction(
            articleId: entryId,
            bucket: bucket,
            score: score,
            reason: "Adjusted by you · retraining rankings",
            userOverride: true
        )
        let event: FeedFeedbackEvent = switch bucket {
        case .mustRead: .triageMustRead
        case .skim: .triageSkim
        case .skip: .triageSkip
        }
        Haptics.subtleSelection()
        recordBehavior(entryId: entryId, eventType: event, overrideBucket: bucket)
    }

    func recordBehavior(
        entryId: Int,
        eventType: FeedFeedbackEvent,
        value: Double = 1.0,
        overrideBucket: TriageBucket? = nil
    ) {
        let feedId = allCachedEntriesByID[entryId]?.feedId ?? 0
        switch eventType {
        case .save, .triageMustRead, .highlight, .ask: localFeedBias[feedId, default: 0] += 5
        case .linkClick: localFeedBias[feedId, default: 0] += 3
        case .finish, .open: localFeedBias[feedId, default: 0] += 2
        case .scrollDepth:
            if value >= 0.5 { localFeedBias[feedId, default: 0] += 3 * value }
        case .paragraphDwell:
            if value >= 10 { localFeedBias[feedId, default: 0] += 2 }
        case .bounce: localFeedBias[feedId, default: 0] -= 2
        case .skip, .triageSkip: localFeedBias[feedId, default: 0] -= 4
        default: break
        }

        if let ai = makeAIClient() {
            Task {
                if let updated = try? await ai.submitTriageFeedback(
                    articleId: entryId,
                    feedId: feedId,
                    eventType: eventType,
                    value: value,
                    overrideBucket: overrideBucket
                ) {
                    triageScores = Dictionary(uniqueKeysWithValues: updated.map { ($0.articleId, $0) })
                }
            }
        } else {
            recomputeLocalIntelligence()
        }
    }

    // MARK: - Feature 3: Story Following

    func followStory(from entry: RSSEntry, trackWeb: Bool = true) async throws {
        await NotificationService.requestAuthorizationIfNeeded()
        if let ai = makeAIClient() {
            let story = try await ai.followStory(articleId: entry.id, trackWeb: trackWeb)
            followedStories.insert(story, at: 0)
            Haptics.markAllSuccess()
            return
        }
        let demo = FollowedStory(
            id: Int.random(in: 1000...9999),
            title: String(entry.title.prefix(56)),
            seedArticleId: entry.id,
            baselineFacts: [entry.title],
            trackWeb: trackWeb,
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
        followedStories.insert(demo, at: 0)
        Haptics.markAllSuccess()
    }

    func unfollowStory(id: Int) async {
        followedStories.removeAll { $0.id == id }
        if let ai = makeAIClient() {
            try? await ai.unfollowStory(id: id)
        }
    }

    func checkFollowedStoriesNow() async {
        guard let ai = makeAIClient() else { return }
        if let (newUpdates, stories) = try? await ai.checkStoriesNow() {
            followedStories = stories
            unreadStoryUpdatesCount = stories.reduce(0) { $0 + $1.unreadCount }
            for u in newUpdates {
                NotificationService.postLocalNotification(id: "story-\(u.id)", title: "Story update", body: u.summaryOneLine)
            }
        }
    }

    func markStoryUpdateFeedback(updateId: Int, notMaterial: Bool) async {
        if let ai = makeAIClient() {
            try? await ai.sendStoryUpdateFeedback(updateId: updateId, notMaterial: notMaterial)
            await refreshIntelligenceBundle(notifyNew: false)
        }
    }

    // MARK: - Feature 4: Ask the Article / Video

    func askArticle(entry: RSSEntry, question: String, highlightedPassage: String = "") async throws -> AskResponse {
        if let ai = makeAIClient() {
            return try await ai.ask(
                entryId: entry.id,
                question: question,
                highlightedPassage: highlightedPassage,
                videoId: entry.youtubeVideoID ?? "",
                fallbackTitle: entry.title,
                fallbackText: entry.snippet
            )
        }
        return AskResponse(
            answer: "Connect an intelligence server (such as your self-hosted rss-scroller-ai instance) in Settings to ask grounded questions citing this article and your feed corpus.",
            articleCitations: [],
            corpusCitations: []
        )
    }

    // MARK: - Feature 5: Discovery

    func fetchSimilarFeeds(for feed: RSSFeed) async throws -> [FeedRecommendation] {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect Tower Intelligence (port 8196) to discover similar feeds.")
        }
        return try await ai.discoverSimilarFeeds(feedId: feed.id, feedTitle: feed.title, siteURL: feed.siteURL)
    }

    func discoverFeedsByTopic(_ topic: String) async throws -> [FeedRecommendation] {
        guard let ai = makeAIClient() else {
            throw MinifluxError.network("Connect Tower Intelligence (port 8196) for topic discovery.")
        }
        return try await ai.discoverFeedsByTopic(topic)
    }

    // MARK: - Feature 6: YouTube as Feeds

    func resolveYouTube(input: String) async throws -> YouTubeResolvedChannel {
        if let ai = makeAIClient() {
            return try await ai.resolveYouTube(input: input)
        }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("UC") && trimmed.count == 24 {
            return YouTubeResolvedChannel(
                channelId: trimmed,
                title: trimmed,
                feedURL: "https://www.youtube.com/feeds/videos.xml?channel_id=\(trimmed)"
            )
        }
        throw MinifluxError.network("Connect Tower Intelligence to resolve @handle or YouTube video URLs automatically.")
    }

    func loadYouTubeDetail(entry: RSSEntry) async -> YouTubeSummary? {
        guard let vid = entry.youtubeVideoID else { return nil }
        if let cached = youtubeSummaries[vid], !cached.transcriptSegments.isEmpty {
            return cached
        }
        guard let ai = makeAIClient() else { return youtubeSummaries[vid] }
        if let fetched = try? await ai.youtubeDetail(videoId: vid, title: entry.title, channelTitle: entry.sourceTitle) {
            youtubeSummaries[vid] = fetched
            return fetched
        }
        return youtubeSummaries[vid]
    }

    // MARK: - Discussions (Hacker News & Reddit Comments-First)

    func loadDiscussion(for target: DiscussionTarget, entry: RSSEntry) async -> DiscussionThread {
        let key = "\(target.kind.rawValue)-\(target.itemID)"
        if let cached = discussionCache[key], (!cached.comments.isEmpty || cached.fallbackWeb) {
            return cached
        }
        if let ai = makeAIClient(),
           let fetched = try? await ai.fetchDiscussion(url: entry.url, commentsURL: target.commentsURL.absoluteString) {
            if fetched.kind == .reddit || !fetched.comments.isEmpty {
                discussionCache[key] = fetched
            }
            return fetched
        }
        if target.kind == .hackernews,
           let direct = try? await IntelligenceClient.fetchHNDiscussionDirect(itemID: target.itemID) {
            discussionCache[key] = direct
            return direct
        }
        return DiscussionThread(
            kind: target.kind,
            itemID: target.itemID,
            title: entry.title,
            articleURL: target.articleURL?.absoluteString ?? "",
            commentsURL: target.commentsURL.absoluteString,
            fallbackWeb: true
        )
    }

    // MARK: - Feature 7: Watch Queries

    func createWatchQuery(text: String, sensitivity: WatchSensitivity, includeWeb: Bool) async throws {
        await NotificationService.requestAuthorizationIfNeeded()
        if let ai = makeAIClient() {
            let q = try await ai.createWatchQuery(text: text, sensitivity: sensitivity, includeWeb: includeWeb)
            watchQueries.insert(q, at: 0)
            Task { await evaluateWatchQueriesNow() }
            return
        }
        watchQueries.insert(
            WatchQuery(id: Int.random(in: 1000...9999), queryText: text, sensitivity: sensitivity, includeWeb: includeWeb),
            at: 0
        )
    }

    func updateWatchQuery(id: Int, sensitivity: WatchSensitivity? = nil, includeWeb: Bool? = nil, muted: Bool? = nil) async {
        if let idx = watchQueries.firstIndex(where: { $0.id == id }) {
            if let sensitivity { watchQueries[idx].sensitivity = sensitivity }
            if let includeWeb { watchQueries[idx].includeWeb = includeWeb }
            if let muted { watchQueries[idx].muted = muted }
        }
        if let ai = makeAIClient() {
            try? await ai.updateWatchQuery(id: id, sensitivity: sensitivity, includeWeb: includeWeb, muted: muted)
        }
    }

    func deleteWatchQuery(id: Int) async {
        watchQueries.removeAll { $0.id == id }
        watchHits.removeAll { $0.queryId == id }
        if let ai = makeAIClient() {
            try? await ai.deleteWatchQuery(id: id)
        }
    }

    func evaluateWatchQueriesNow() async {
        guard let ai = makeAIClient() else { return }
        if let (newHits, allHits) = try? await ai.evaluateWatchQueriesNow() {
            watchHits = allHits
            unreadWatchHitsCount = allHits.filter { !$0.isRead }.count
            for h in newHits {
                NotificationService.postLocalNotification(id: "watch-\(h.id)", title: h.articleTitle, body: h.reasonOneLine)
            }
        }
    }

    func sendWatchHitFeedback(hitId: Int, good: Bool) async {
        if !good { watchHits.removeAll { $0.id == hitId } }
        if let ai = makeAIClient() {
            try? await ai.sendWatchHitFeedback(hitId: hitId, good: good)
            await refreshIntelligenceBundle(notifyNew: false)
        }
    }

    // MARK: - Stream Loading

    func selectDestination(_ destination: StreamDestination) {
        currentDestination = destination
        searchQuery = ""
        isSearchActive = false
        isDrawerOpen = false
        Task {
            await loadStream(destination: destination, resetSession: true)
        }
    }

    func scheduleSearchReload() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            await loadStream(destination: currentDestination, resetSession: true)
        }
    }

    func loadStream(destination: StreamDestination? = nil, resetSession: Bool = true) async {
        let target = destination ?? currentDestination
        if isDemoMode {
            rebuildVisibleEntriesFromCache(destination: target, resetSession: resetSession)
            return
        }
        guard let backend = ensureBackend() else {
            rebuildVisibleEntriesFromCache(destination: target, resetSession: resetSession)
            return
        }

        isLoadingStream = true
        defer { isLoadingStream = false }

        let statusFilter: EntryStatus? = target == .readLater ? nil : (preferences.unreadOnly ? .unread : nil)
        let publishedAfter: Date? = target == .today ? Date().addingTimeInterval(-36 * 3600) : nil

        do {
            let response = try await backend.entries(
                destination: target,
                status: statusFilter,
                starredOnly: target == .readLater,
                sort: preferences.sortOrder,
                limit: 120,
                offset: 0,
                search: searchQuery.isEmpty ? nil : searchQuery,
                publishedAfter: publishedAfter,
                publishedBefore: nil
            )
            entries = sortedEntries(response.entries)
            for entry in response.entries {
                allCachedEntriesByID[entry.id] = entry
            }
            if resetSession {
                sessionVisibleIDs = Set(entries.map(\.id))
            }
            isConnected = true
            await persistSnapshot()
        } catch {
            isConnected = false
            rebuildVisibleEntriesFromCache(destination: target, resetSession: resetSession)
        }
    }

    private func rebuildVisibleEntriesFromCache(destination: StreamDestination? = nil, resetSession: Bool = true) {
        let target = destination ?? currentDestination
        let feedIDsInCategory: Set<Int>
        if case .category(let catId, _) = target {
            feedIDsInCategory = Set(feeds.filter { $0.categoryId == catId }.map(\.id))
        } else {
            feedIDsInCategory = []
        }

        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cutoff = Date().addingTimeInterval(-36 * 3600)

        let filtered = allCachedEntriesByID.values.filter { entry in
            switch target {
            case .today:
                if entry.publishedAt < cutoff { return false }
            case .readLater:
                if !entry.starred { return false }
            case .all:
                break
            case .category:
                if !feedIDsInCategory.contains(entry.feedId) { return false }
            case .feed(let fid, _):
                if entry.feedId != fid { return false }
            }

            if target != .readLater && preferences.unreadOnly {
                if !entry.isUnread && !(!resetSession && sessionVisibleIDs.contains(entry.id)) {
                    return false
                }
            }

            if !trimmedSearch.isEmpty {
                let hay = (entry.title + " " + entry.sourceTitle + " " + entry.snippet).lowercased()
                if !hay.contains(trimmedSearch) { return false }
            }
            return true
        }

        entries = sortedEntries(filtered)
        if resetSession {
            sessionVisibleIDs = Set(entries.map(\.id))
        }
    }

    // MARK: - Reading Actions

    func toggleReadStatus(for entryID: Int) {
        guard let existing = allCachedEntriesByID[entryID] ?? entries.first(where: { $0.id == entryID }) else { return }
        let targetStatus: EntryStatus = existing.isUnread ? .read : .unread
        setEntriesStatus([entryID], status: targetStatus, showUndo: targetStatus == .read, label: "Marked as read")
    }

    func setEntriesStatus(
        _ entryIDs: [Int],
        status: EntryStatus,
        showUndo: Bool = false,
        label: String? = nil
    ) {
        let unique = Array(Set(entryIDs))
        guard !unique.isEmpty else { return }

        var previousStatuses: [Int: EntryStatus] = [:]
        for id in unique {
            guard let existing = allCachedEntriesByID[id] ?? entries.first(where: { $0.id == id }) else { continue }
            guard existing.status != status else { continue }
            previousStatuses[id] = existing.status

            var updated = existing
            updated.status = status
            allCachedEntriesByID[id] = updated

            if let idx = entries.firstIndex(where: { $0.id == id }) { entries[idx].status = status }
            if let rIdx = activeReaderEntries.firstIndex(where: { $0.id == id }) { activeReaderEntries[rIdx].status = status }
            adjustCounter(feedId: existing.feedId, from: existing.status, to: status)
        }

        guard !previousStatuses.isEmpty else { return }

        if showUndo {
            let count = previousStatuses.count
            let msg = label ?? (count == 1 ? "Marked 1 story as read" : "Marked \(count) stories as read")
            presentUndo(UndoBannerState(message: msg, entryIDs: Array(previousStatuses.keys), previousStatuses: previousStatuses))
        }

        let affectedIDs = Array(previousStatuses.keys)
        Task {
            await persistSnapshot()
            await syncMutation(.setStatus(entryIDs: affectedIDs, status: status))
        }
    }

    func markAllAsRead(olderThan: Date? = nil) {
        let target = currentDestination
        let matching = entries.filter { entry in
            guard entry.isUnread else { return false }
            if let olderThan { return entry.publishedAt < olderThan }
            return true
        }
        let ids = matching.map(\.id)
        if !ids.isEmpty {
            let label = olderThan == nil ? "Marked all read" : "Marked \(ids.count) older stories read"
            setEntriesStatus(ids, status: .read, showUndo: true, label: label)
        }
        Haptics.markAllSuccess()

        if !isDemoMode, let backend = ensureBackend(), let userId = accountConfig?.userId, target != .readLater {
            Task {
                try? await backend.markAllAsRead(destination: target, userId: userId, olderThan: olderThan)
                if let refreshed = try? await backend.feedCounters() {
                    counters = refreshed
                }
                await persistSnapshot()
            }
        }
    }

    func toggleBookmark(for entryID: Int) {
        guard let existing = allCachedEntriesByID[entryID] ?? entries.first(where: { $0.id == entryID }) else { return }
        var updated = existing
        updated.starred.toggle()
        allCachedEntriesByID[entryID] = updated
        if let idx = entries.firstIndex(where: { $0.id == entryID }) { entries[idx].starred = updated.starred }
        if let rIdx = activeReaderEntries.firstIndex(where: { $0.id == entryID }) { activeReaderEntries[rIdx].starred = updated.starred }
        Haptics.subtleSelection()
        if updated.starred {
            recordBehavior(entryId: entryID, eventType: .save)
        }

        Task {
            await persistSnapshot()
            await syncMutation(.toggleBookmark(entryId: entryID))
        }
    }

    func fetchFullContent(for entryID: Int) async -> String? {
        if isDemoMode { return allCachedEntriesByID[entryID]?.content }
        isFetchingFullText = true
        defer { isFetchingFullText = false }

        var extracted: String?
        if let backend = ensureBackend() {
            do {
                let html = try await backend.fetchOriginalContent(entryId: entryID, updateContent: true)
                let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { extracted = trimmed }
            } catch {
                // Fall through to sidecar trafilatura extraction below
            }
        }

        if (extracted?.count ?? 0) < 400, let ai = makeAIClient() {
            if let serverText = try? await ai.fetchExtractedFullText(entryId: entryID),
               serverText.count > (extracted?.count ?? 0) {
                extracted = serverText
            }
        }

        guard let finalText = extracted, !finalText.isEmpty else {
            errorBanner = "Could not extract full article text."
            return nil
        }
        if var existing = allCachedEntriesByID[entryID] {
            existing.content = finalText
            allCachedEntriesByID[entryID] = existing
        }
        if let idx = entries.firstIndex(where: { $0.id == entryID }) { entries[idx].content = finalText }
        if let rIdx = activeReaderEntries.firstIndex(where: { $0.id == entryID }) { activeReaderEntries[rIdx].content = finalText }
        await persistSnapshot()
        return finalText
    }

    func performUndo() {
        guard let banner = undoBanner else { return }
        undoDismissTask?.cancel()
        undoBanner = nil

        var restoredUnread: [Int] = []
        for (id, prev) in banner.previousStatuses {
            guard var entry = allCachedEntriesByID[id] else { continue }
            adjustCounter(feedId: entry.feedId, from: entry.status, to: prev)
            entry.status = prev
            allCachedEntriesByID[id] = entry
            if let idx = entries.firstIndex(where: { $0.id == id }) { entries[idx].status = prev }
            if prev == .unread { restoredUnread.append(id) }
        }
        Haptics.subtleSelection()
        Task {
            await persistSnapshot()
            if !restoredUnread.isEmpty {
                await syncMutation(.setStatus(entryIDs: restoredUnread, status: .unread))
            }
        }
    }

    private func presentUndo(_ banner: UndoBannerState) {
        undoDismissTask?.cancel()
        undoBanner = banner
        undoDismissTask = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled && undoBanner?.id == banner.id { undoBanner = nil }
        }
    }

    private func adjustCounter(feedId: Int, from old: EntryStatus, to new: EntryStatus) {
        if old == .unread && new == .read {
            counters.unreads[feedId] = max(0, (counters.unreads[feedId] ?? 0) - 1)
            counters.reads[feedId] = (counters.reads[feedId] ?? 0) + 1
        } else if old == .read && new == .unread {
            counters.unreads[feedId] = (counters.unreads[feedId] ?? 0) + 1
            counters.reads[feedId] = max(0, (counters.reads[feedId] ?? 0) - 1)
        }
    }

    private func syncMutation(_ mutation: PendingMutation) async {
        guard !isDemoMode else { return }
        guard let backend = ensureBackend() else {
            try? await cacheStore.enqueueMutation(mutation)
            pendingMutationCount = await cacheStore.loadPendingMutations().count
            return
        }
        do {
            switch mutation {
            case .setStatus(let ids, let status):
                try await backend.updateEntriesStatus(ids: ids, status: status)
            case .toggleBookmark(let entryId):
                try await backend.toggleBookmark(entryId: entryId)
            }
            isConnected = true
        } catch {
            isConnected = false
            try? await cacheStore.enqueueMutation(mutation)
            pendingMutationCount = await cacheStore.loadPendingMutations().count
        }
    }

    private func replayPendingMutations(using backend: any FeedBackend) async {
        let queue = await cacheStore.loadPendingMutations()
        guard !queue.isEmpty else {
            pendingMutationCount = 0
            return
        }
        var remaining: [PendingMutation] = []
        for (idx, mutation) in queue.enumerated() {
            do {
                switch mutation {
                case .setStatus(let ids, let status):
                    try await backend.updateEntriesStatus(ids: ids, status: status)
                case .toggleBookmark(let entryId):
                    try await backend.toggleBookmark(entryId: entryId)
                }
            } catch {
                remaining = Array(queue[idx...])
                break
            }
        }
        try? await cacheStore.replacePendingMutations(remaining)
        pendingMutationCount = remaining.count
    }

    // MARK: - Navigation Helpers

    func openArticle(_ entry: RSSEntry, within list: [RSSEntry]) {
        recordBehavior(entryId: entry.id, eventType: .open)
        if !entry.isYouTubeVideo,
           preferences.perFeedDirectBrowser.contains(entry.feedId),
           let url = URL(string: entry.url) {
            if entry.isUnread { setEntriesStatus([entry.id], status: .read) }
            directBrowserURL = url
            return
        }
        activeReaderEntries = list
        activeReaderEntryID = entry.id
        if entry.isUnread { setEntriesStatus([entry.id], status: .read) }
    }

    func openArticleByID(_ id: Int) {
        if let existing = allCachedEntriesByID[id] {
            openArticle(existing, within: [existing])
        }
    }

    func openAsk(for entryID: Int, question: String? = nil) {
        pendingAskQuestion = question
        pendingAskEntryID = entryID
    }

    func handleDeepLink(_ url: URL) {
        let raw = url.absoluteString
        let scheme = url.scheme?.lowercased() ?? ""
        if (scheme == "http" || scheme == "https"),
           url.path.lowercased().hasSuffix("/open/pair"),
           PairingLinkParser.parse(raw) != nil {
            handlePairingURL(raw)
            return
        }
        guard scheme == "rssscroller" else { return }
        let action = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = Dictionary(
            uniqueKeysWithValues: (comps?.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let v = item.value else { return nil }
                return (item.name, v)
            }
        )
        switch action {
        case "pair":
            handlePairingURL(raw)
        case "ask":
            if let rawID = params["entry_id"], let id = Int(rawID) {
                openAsk(for: id, question: params["q"])
            }
        case "article":
            if let rawID = params["entry_id"], let id = Int(rawID) {
                openArticleByID(id)
            }
        case "story":
            isShowingFollowing = true
        case "watch":
            isShowingAlerts = true
        case "subscribe":
            if let feedURL = params["url"], feedURL.hasPrefix("http") {
                pendingSubscribeURL = feedURL
                isShowingAddFeed = true
            }
        default:
            break
        }
    }

    private func handlePairingURL(_ raw: String) {
        Task {
            do {
                try await redeemPairingLink(raw)
                Haptics.markAllSuccess()
            } catch {
                pairingError = error.localizedDescription
                errorBanner = error.localizedDescription
                if accountConfig == nil {
                    isShowingServerSetup = true
                }
            }
        }
    }

    func nextUnreadDestination() -> StreamDestination? {
        for feed in feeds where counters.unreadCount(forFeedId: feed.id) > 0 {
            let candidate = StreamDestination.feed(id: feed.id, title: feed.title)
            if candidate != currentDestination { return candidate }
        }
        for category in categories where counters.unreadCount(forCategoryId: category.id, feeds: feeds) > 0 {
            let candidate = StreamDestination.category(id: category.id, title: category.title)
            if candidate != currentDestination { return candidate }
        }
        return nil
    }

    func heroImageURL(for entry: RSSEntry) -> URL? {
        if let vid = entry.youtubeVideoID, let thumb = YouTubeURLParser.thumbnailURL(videoID: vid) {
            return thumb
        }
        if let direct = entry.heroImageURL {
            return direct
        }
        return serverHeroImages[entry.id]
    }

    func feeds(in categoryId: Int) -> [RSSFeed] { feeds.filter { $0.categoryId == categoryId } }

    func isAggregatedTopic(_ categoryId: Int) -> Bool {
        preferences.aggregatedTopicCategoryIDs.contains(categoryId)
    }

    func toggleAggregatedTopic(_ categoryId: Int) {
        if preferences.aggregatedTopicCategoryIDs.contains(categoryId) {
            preferences.aggregatedTopicCategoryIDs.remove(categoryId)
        } else {
            preferences.aggregatedTopicCategoryIDs.insert(categoryId)
        }
    }

    var aggregatedTopicCategories: [RSSCategory] {
        categories.filter { preferences.aggregatedTopicCategoryIDs.contains($0.id) }
    }

    var topLevelNewsSourceFeeds: [RSSFeed] {
        feeds
            .filter { !preferences.aggregatedTopicCategoryIDs.contains($0.categoryId) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func toggleCategoryCollapsed(_ categoryId: Int) {
        if collapsedCategoryIDs.contains(categoryId) {
            collapsedCategoryIDs.remove(categoryId)
        } else {
            collapsedCategoryIDs.insert(categoryId)
        }
        if let data = try? JSONEncoder().encode(Array(collapsedCategoryIDs)) {
            UserDefaults.standard.set(data, forKey: collapsedKey)
        }
    }

    var savedCount: Int { allCachedEntriesByID.values.filter(\.starred).count }

    var todayUnreadCount: Int {
        let cutoff = Date().addingTimeInterval(-36 * 3600)
        return allCachedEntriesByID.values.filter { $0.isUnread && $0.publishedAt >= cutoff }.count
    }

    var displayedUnreadCount: Int { entries.filter(\.isUnread).count }

    func unreadCount(for destination: StreamDestination) -> Int {
        switch destination {
        case .today: max(todayUnreadCount, currentDestination == .today ? displayedUnreadCount : 0)
        case .readLater: savedCount
        case .all: counters.totalUnread
        case .category(let id, _): counters.unreadCount(forCategoryId: id, feeds: feeds)
        case .feed(let id, _): counters.unreadCount(forFeedId: id)
        }
    }

    // MARK: - Feed & Category Management + OPML

    func discoverFeeds(url: String) async throws -> [DiscoveredFeed] {
        guard let backend = ensureBackend() else {
            throw MinifluxError.network("Connect an account first.")
        }
        return try await backend.discover(url: url)
    }

    func subscribe(feedURL: String, categoryId: Int, crawler: Bool = false) async throws {
        guard let backend = ensureBackend() else {
            throw MinifluxError.network("Connect an account first.")
        }
        _ = try await backend.createFeed(feedURL: feedURL, categoryId: categoryId, crawler: crawler)
        await syncAll(triggerServerRefresh: false)
    }

    func createCategory(title: String) async throws -> RSSCategory {
        guard let miniflux = ensureBackend() as? MinifluxClient else {
            throw MinifluxError.network("Category creation is supported on Miniflux accounts.")
        }
        let created = try await miniflux.createCategory(title: title)
        await syncAll(triggerServerRefresh: false)
        return created
    }

    func deleteCategory(id: Int) async throws {
        guard let miniflux = ensureBackend() as? MinifluxClient else { return }
        try await miniflux.deleteCategory(id: id)
        if currentDestination.categoryId == id { currentDestination = .all }
        await syncAll(triggerServerRefresh: false)
    }

    func updateFeed(id: Int, title: String?, categoryId: Int?, crawler: Bool?) async throws {
        guard let miniflux = ensureBackend() as? MinifluxClient else { return }
        _ = try await miniflux.updateFeed(id: id, title: title, categoryId: categoryId, crawler: crawler)
        await syncAll(triggerServerRefresh: false)
    }

    func deleteFeed(id: Int) async throws {
        guard let backend = ensureBackend() else { return }
        try await backend.deleteFeed(id: id)
        if currentDestination.feedId == id { currentDestination = .all }
        await syncAll(triggerServerRefresh: false)
    }

    func exportOPML() async throws -> String {
        if isDemoMode { return demoOPML() }
        guard let backend = ensureBackend() else { throw MinifluxError.network("Connect an account first.") }
        return try await backend.exportOPML()
    }

    func importOPML(data: Data) async throws {
        guard let backend = ensureBackend() else { throw MinifluxError.network("Connect an account first.") }
        try await backend.importOPML(data)
        await syncAll(triggerServerRefresh: false)
    }

    // MARK: - Persistence & Favicons

    private func persistPreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: preferencesKey)
        }
        guard !isApplyingRemotePrefs, !isDemoMode, makeAIClient() != nil else { return }
        prefsPushTask?.cancel()
        prefsPushTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let ai = makeAIClient() else { return }
            do {
                try await ai.savePreferences(preferences)
                prefsSyncStatus = "Synced"
            } catch {
                prefsSyncStatus = "Local (offline)"
            }
        }
    }

    private func pullRemotePreferences() async {
        guard let ai = makeAIClient() else { return }
        do {
            if let remote = try await ai.fetchPreferences() {
                isApplyingRemotePrefs = true
                preferences = remote
                isApplyingRemotePrefs = false
                if let data = try? JSONEncoder().encode(remote) {
                    UserDefaults.standard.set(data, forKey: preferencesKey)
                }
            } else {
                try await ai.savePreferences(preferences)
            }
            prefsSyncStatus = "Synced"
        } catch {
            prefsSyncStatus = "Local (offline)"
        }
    }

    private func persistAccount() {
        if let accountConfig, let data = try? JSONEncoder().encode(accountConfig) {
            UserDefaults.standard.set(data, forKey: accountKey)
        }
    }

    private func persistSnapshot() async {
        let sorted = allCachedEntriesByID.values.sorted { $0.publishedAt > $1.publishedAt }
        let kept = Dictionary(uniqueKeysWithValues: sorted.prefix(350).map { ($0.id, $0) })
        try? await cacheStore.saveSnapshot(
            CachedSnapshot(categories: categories, feeds: feeds, counters: counters, entriesByID: kept, lastSyncedAt: lastSyncDate)
        )
    }

    private func loadCachedFavicons() async {
        for feed in feeds where favicons[feed.id] == nil {
            if let data = await cacheStore.loadFavicon(feedId: feed.id), let image = PlatformImage(data: data) {
                favicons[feed.id] = image
            }
        }
    }

    private func fetchMissingFavicons(using backend: any FeedBackend) async {
        for feed in feeds where favicons[feed.id] == nil && feed.iconId != nil {
            if let data = try? await backend.feedIconData(feedId: feed.id), let image = PlatformImage(data: data) {
                favicons[feed.id] = image
                try? await cacheStore.saveFavicon(data, feedId: feed.id)
            }
        }
    }

    // MARK: - Demo Mode

    private func loadDemoData() {
        let now = Date()
        categories = [RSSCategory(id: 1, title: "Tech"), RSSCategory(id: 2, title: "Photography")]
        feeds = [
            RSSFeed(id: 1, categoryId: 1, categoryTitle: "Tech", title: "Daring Fireball", siteURL: "https://daringfireball.net", feedURL: "https://daringfireball.net/feeds/main"),
            RSSFeed(id: 2, categoryId: 1, categoryTitle: "Tech", title: "Six Colors", siteURL: "https://sixcolors.com", feedURL: "https://sixcolors.com/feed/"),
            RSSFeed(id: 3, categoryId: 2, categoryTitle: "Photography", title: "PetaPixel", siteURL: "https://petapixel.com", feedURL: "https://petapixel.com/feed/")
        ]
        let demoEntries: [RSSEntry] = [
            RSSEntry(
                id: 1001, feedId: 1,
                title: "Why Paged RSS Readers Beat Infinite Scroll",
                url: "https://daringfireball.net",
                author: "John Gruber",
                content: "<p>A page boundary gives your eyes a resting point and your brain a clear finish line.</p><blockquote>Calm software earns trust by shutting up once you are caught up.</blockquote><p>Paired with cross-feed deduplication and fast triage, you can clear 200 unread stories in two minutes without missing the five that matter.</p>",
                publishedAt: now.addingTimeInterval(-900),
                status: .unread, starred: false, readingTime: 5,
                feed: EntryFeedRef(id: 1, title: "Daring Fireball", siteURL: "https://daringfireball.net")
            ),
            RSSEntry(
                id: 1002, feedId: 2,
                title: "Why Paged RSS Readers Still Beat Infinite Scroll Today",
                url: "https://sixcolors.com",
                author: "Jason Snell",
                content: "<p>Short link pointing to the same story with a different take on mobile swipe gestures.</p>",
                publishedAt: now.addingTimeInterval(-1800),
                status: .unread, starred: true, readingTime: 2,
                feed: EntryFeedRef(id: 2, title: "Six Colors", siteURL: "https://sixcolors.com")
            ),
            RSSEntry(
                id: 1003, feedId: 3,
                title: "High-Resolution Film Scanning: Notes from the Darkroom",
                url: "https://petapixel.com",
                author: "Editorial Staff",
                content: "<p>Backlight uniformity and infrared dust calibration matter far more than chasing megapixel counts alone.</p>",
                publishedAt: now.addingTimeInterval(-5400),
                status: .unread, starred: false, readingTime: 6,
                feed: EntryFeedRef(id: 3, title: "PetaPixel", siteURL: "https://petapixel.com")
            ),
            RSSEntry(
                id: 1004, feedId: 2,
                title: "OLED True Black and Late-Night Reading Ergonomics",
                url: "https://sixcolors.com",
                author: "Dan Moren",
                content: "<p>Pure black backgrounds with carefully softened off-white headlines cut glare dramatically.</p>",
                publishedAt: now.addingTimeInterval(-10800),
                status: .unread, starred: false, readingTime: 3,
                feed: EntryFeedRef(id: 2, title: "Six Colors", siteURL: "https://sixcolors.com")
            )
        ]
        allCachedEntriesByID = Dictionary(uniqueKeysWithValues: demoEntries.map { ($0.id, $0) })
        counters = FeedCounters(reads: [:], unreads: [1: 1, 2: 2, 3: 1])
        lastSyncDate = now
        recomputeLocalIntelligence()
        rebuildVisibleEntriesFromCache(destination: currentDestination, resetSession: true)
    }

    private func demoOPML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0"><head><title>RSS Scroller</title></head><body>
          <outline text="Tech" title="Tech">
            <outline text="Daring Fireball" type="rss" xmlUrl="https://daringfireball.net/feeds/main" htmlUrl="https://daringfireball.net"/>
          </outline>
        </body></opml>
        """
    }
}
