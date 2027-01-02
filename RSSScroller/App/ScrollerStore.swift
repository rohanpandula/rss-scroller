import RSSScrollerCore
import Foundation
import Observation
import SwiftUI

struct MarkReadRequest {
    let destination: StreamDestination
    let query: String
    let cutoff: Date?

    var title: String {
        let scope = query.isEmpty ? destination.title : "these search results"
        if let cutoff { return "Mark stories in \(scope) older than \(cutoff.formatted()) as read?" }
        return "Mark all stories in \(scope) as read?"
    }
}

struct UndoBannerState: Equatable, Identifiable {
    let id = UUID()
    let message: String
    let entryIDs: [Int]
    let previousStatuses: [Int: EntryStatus]
    let createdAt: Date = Date()
    let duration: TimeInterval = 5.0
}

private struct PendingBulkMarkRead {
    let bannerID: UUID
    let destination: StreamDestination
    let userId: Int
    let olderThan: Date?
    let session: UUID
}

private enum ActivityOutcome {
    case succeeded
    case staleSession
    case failed(String)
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
    var fetchingFullTextEntryIDs: Set<Int> = []
    var isFetchingFullText: Bool { !fetchingFullTextEntryIDs.isEmpty }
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
    private var sessionID = UUID()
    private var aiGeneration = UUID()
    private var streamRequestID = UUID()
    private var syncRequestID = UUID()
    private var bundleRequestID = UUID()
    private var syncCoalescer = SyncRefreshCoalescer()
    private var mutationGate = InFlightMutationGate()
    private var inFlightFullTextTasks: [Int: Task<String?, Never>] = [:]
    private var pendingDeletedStoryIDs: Set<Int> = []
    private var pendingDeletedWatchQueryIDs: Set<Int> = []
    private var pendingStoryUpdateRemovals: Set<Int> = []
    private var pendingWatchHitRemovals: Set<Int> = []
    private var watchQueryFieldRevisions: [Int: [String: Int]] = [:]
    private var watchQueryConfirmedSensitivity: [Int: WatchSensitivity] = [:]
    private var watchQueryConfirmedIncludeWeb: [Int: Bool] = [:]
    private var watchQueryConfirmedMuted: [Int: Bool] = [:]
    private var aiMutationRevision: UInt64 = 0
    private var lastSyncedBundleRevision: UInt64 = 0
    private var pendingBulkMarkRead: PendingBulkMarkRead?
    private var replaying = false
    private var pendingArticleID: Int?
    private var hasNotificationBaseline = false
    var isIndexing = false
    var indexMessage: String?
    var activityError: String?
    var streamLoadFailed = false
    var pendingMarkRead: MarkReadRequest?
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
    var debugShowShareSheet: Bool = false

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
            created = FeedlyCloudClient(baseURL: baseURL, bearerToken: secret, userID: config.externalUserID ?? "")
        case .inoreader:
            created = InoreaderClient(baseURL: baseURL, bearerToken: secret)
        }
        created.restoreEntryIDs(Array(allCachedEntriesByID.values))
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
            resolvePendingArticle()
            return
        }

        let session = sessionID
        guard accountConfig != nil else { isShowingServerSetup = true; return }
        let snapshot = await cacheStore.loadSnapshot()
        guard session == sessionID else { return }
        if let snapshot {
            categories = snapshot.categories
            feeds = snapshot.feeds
            counters = snapshot.counters
            allCachedEntriesByID = snapshot.entriesByID
            lastSyncDate = snapshot.lastSyncedAt
            rebuildVisibleEntriesFromCache()
            await loadCachedFavicons()
        }
        let cachedBundle = await cacheStore.loadIntelligenceBundle()
        guard session == sessionID else { return }
        if let cachedBundle {
            applyIntelligenceBundle(cachedBundle)
        } else {
            recomputeLocalIntelligence()
        }
        let mutations = await cacheStore.loadPendingMutations()
        guard session == sessionID else { return }
        pendingMutationCount = mutations.count
        resolvePendingArticle()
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
        let session = sessionID
        let account = try await backend.verifyAccount()
        guard session == sessionID else { throw CancellationError() }
        let switching = accountConfig.map {
            $0.provider != config.provider || $0.normalizedBaseURL != url || $0.userId != account.userId
        } ?? false
        if switching {
            let pending = await cacheStore.loadPendingMutations()
            guard session == sessionID else { throw CancellationError() }
            guard pending.isEmpty && !replaying else {
                throw MinifluxError.network("Sync pending changes before switching accounts.")
            }
            try await cacheStore.clearAll()
            ImageDiskCache.shared.clear()
        }
        if switching || isDemoMode {
            resetLibrary()
        } else {
            backend.restoreEntryIDs(Array(allCachedEntriesByID.values))
        }

        var updated = config
        updated.userId = account.userId
        updated.externalUserID = account.externalUserID
        updated.username = account.username
        accountConfig = updated
        activeBackend = backend
        isDemoMode = false
        UserDefaults.standard.set(false, forKey: demoModeKey)
        KeychainService.saveSecret(secret)
        KeychainService.saveAIToken(aiToken.trimmingCharacters(in: .whitespacesAndNewlines))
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
        rotateAIGeneration()
        await refreshIntelligenceBundle()
    }

    private func rotateAIGeneration() {
        aiGeneration = UUID()
        bundleRequestID = UUID()
        aiMutationRevision = 0
        lastSyncedBundleRevision = 0
        pendingDeletedStoryIDs.removeAll()
        pendingDeletedWatchQueryIDs.removeAll()
        pendingStoryUpdateRemovals.removeAll()
        pendingWatchHitRemovals.removeAll()
        watchQueryFieldRevisions.removeAll()
        watchQueryConfirmedSensitivity.removeAll()
        watchQueryConfirmedIncludeWeb.removeAll()
        watchQueryConfirmedMuted.removeAll()
        activityError = nil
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
        resetLibrary()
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
        resetLibrary()
        try? await cacheStore.clearAll()
        ImageDiskCache.shared.clear()
        isShowingServerSetup = true
    }

    private func resetLibrary() {
        sessionID = UUID()
        rotateAIGeneration()
        streamRequestID = UUID()
        syncRequestID = UUID()
        syncCoalescer.reset()
        mutationGate.reset()
        for task in inFlightFullTextTasks.values { task.cancel() }
        inFlightFullTextTasks.removeAll()
        fetchingFullTextEntryIDs.removeAll()
        pendingBulkMarkRead = nil
        searchDebounceTask?.cancel()
        prefsPushTask?.cancel()
        undoDismissTask?.cancel()
        undoBanner = nil
        pendingMarkRead = nil
        activeReaderEntryID = nil
        activeReaderEntries = []
        pendingArticleID = nil
        pendingAskEntryID = nil
        pendingAskQuestion = nil
        pendingSubscribeURL = nil
        directBrowserURL = nil
        deepDiveEntry = nil
        similarFeedsTarget = nil
        isDrawerOpen = false
        isSearchActive = false
        searchQuery = ""
        currentDestination = preferences.startPage.destination
        lastSyncDate = nil
        aiConnected = false
        aiLastIndexedAt = ""
        prefsSyncStatus = "Local"
        errorBanner = nil
        indexMessage = nil
        activityError = nil
        streamLoadFailed = false
        replaying = false
        isIndexing = false
        isSyncing = false
        isLoadingStream = false
        pendingMutationCount = 0
        unreadStoryUpdatesCount = 0
        unreadWatchHitsCount = 0
        lastKnownStoryUpdateIDs = []
        lastKnownWatchHitIDs = []
        hasNotificationBaseline = false
        discussionCache = [:]
        localCannotLinkPairs = []
        localTriageOverrides = [:]
        localFeedBias = [:]
        expandedClusterIDs = []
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
    }

    // MARK: - Sync & Stream Loading

    func syncAll(triggerServerRefresh: Bool = true) async {
        if isDemoMode {
            lastSyncDate = Date()
            recomputeLocalIntelligence()
            return
        }
        guard ensureBackend() != nil else { return }
        switch syncCoalescer.request(triggerServerRefresh: triggerServerRefresh) {
        case .coalesce, .queuedTrailingRefresh:
            return
        case .startNow:
            break
        }

        let session = sessionID
        var runServerRefresh = triggerServerRefresh
        isSyncing = true
        defer {
            if session == sessionID {
                syncCoalescer.reset()
                isSyncing = false
            }
        }

        while session == sessionID {
            guard let backend = ensureBackend() else { break }
            let request = UUID()
            syncRequestID = request
            do {
                await replayPendingMutations(using: backend)
                guard session == sessionID, request == syncRequestID else { break }
                if runServerRefresh {
                    try await backend.refreshAllFeeds()
                }
                async let catsTask = backend.categories()
                async let feedsTask = backend.feeds()
                async let countersTask = backend.feedCounters()

                let (fetchedCats, fetchedFeeds, fetchedCounters) = try await (catsTask, feedsTask, countersTask)
                guard session == sessionID, request == syncRequestID else { break }
                categories = fetchedCats.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                feeds = fetchedFeeds.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                counters = fetchedCounters
                isConnected = true
                errorBanner = pendingMutationCount > 0 ? "Changes pending. Refresh to retry." : nil

                if await loadStream(destination: currentDestination, resetSession: true),
                   session == sessionID, request == syncRequestID {
                    lastSyncDate = Date()
                    await persistSnapshot()
                    Task {
                        guard session == sessionID, request == syncRequestID else { return }
                        await fetchMissingFavicons(using: backend)
                    }
                    Task {
                        guard session == sessionID, request == syncRequestID else { return }
                        if let ai = makeAIClient(), accountConfig?.provider != .miniflux {
                            try? await ai.ingest(entries: entries, provider: accountConfig?.provider ?? .feedly)
                        }
                        await refreshIntelligenceBundle()
                    }
                }
            } catch let err as MinifluxError {
                guard session == sessionID, request == syncRequestID else { break }
                streamLoadFailed = true
                isConnected = false
                errorBanner = err.localizedDescription
                if case .unauthorized = err {
                    isShowingServerSetup = true
                }
            } catch {
                guard session == sessionID, request == syncRequestID else { break }
                streamLoadFailed = true
                isConnected = false
                errorBanner = error.localizedDescription
            }

            guard session == sessionID else { break }
            if let nextMode = syncCoalescer.finishNextMode() {
                runServerRefresh = nextMode
                continue
            }
            return
        }
    }

    func refreshIntelligenceBundle(notifyNew: Bool = true) async {
        guard let ai = makeAIClient() else {
            aiConnected = false
            recomputeLocalIntelligence()
            return
        }
        let request = UUID()
        let capturedRevision = aiMutationRevision
        let aiGen = aiGeneration
        bundleRequestID = request
        do {
            let bundle = try await ai.fetchBundle()
            guard request == bundleRequestID, aiGen == aiGeneration else { return }
            let shouldNotify = notifyNew && hasNotificationBaseline
            let prevStoryIDs = lastKnownStoryUpdateIDs
            let prevWatchIDs = lastKnownWatchHitIDs
            let reconciled = applyIntelligenceBundle(bundle, capturedRevision: capturedRevision)
            aiConnected = true
            try? await cacheStore.saveIntelligenceBundle(reconciled)

            guard request == bundleRequestID, aiGen == aiGeneration else { return }
            if shouldNotify {
                for story in reconciled.followedStories {
                    for u in story.updates where !u.isRead && !prevStoryIDs.contains(u.id) {
                        NotificationService.postLocalNotification(
                            id: "story-\(u.id)",
                            title: story.title,
                            body: u.summaryOneLine
                        )
                    }
                }
            }
            if shouldNotify {
                for h in reconciled.watchHits where !h.isRead && !prevWatchIDs.contains(h.id) {
                    NotificationService.postLocalNotification(
                        id: "watch-\(h.id)",
                        title: h.articleTitle,
                        body: h.reasonOneLine
                    )
                }
            }
        } catch {
            guard request == bundleRequestID, aiGen == aiGeneration else { return }
            aiConnected = false
            if clusters.isEmpty || triageScores.isEmpty {
                recomputeLocalIntelligence()
            }
        }
    }

    func triggerAISyncNow() async {
        guard !isIndexing, let ai = makeAIClient(), let provider = accountConfig?.provider else { return }
        let session = sessionID
        isIndexing = true
        indexMessage = nil
        defer { if session == sessionID { isIndexing = false } }
        do {
            if provider != .miniflux { try await ai.ingest(entries: entries, provider: provider) }
            try await ai.syncNow()
            guard session == sessionID else { return }
            await refreshIntelligenceBundle()
            guard session == sessionID else { return }
            indexMessage = aiConnected ? "Index updated." : "Indexing finished. Could not reload results."
        } catch {
            if session == sessionID { indexMessage = error.localizedDescription }
        }
    }

    @discardableResult
    private func applyIntelligenceBundle(_ bundle: IntelligenceBundle, capturedRevision: UInt64 = 0) -> IntelligenceBundle {
        let isAuthoritativeAfterMutations = capturedRevision >= aiMutationRevision
        if isAuthoritativeAfterMutations {
            lastSyncedBundleRevision = capturedRevision
            // Only retire tombstones once an authoritative post-mutation bundle confirms absence.
            let incomingStoryIDs = Set(bundle.followedStories.map(\.id))
            let incomingQueryIDs = Set(bundle.watchQueries.map(\.id))
            pendingDeletedStoryIDs = pendingDeletedStoryIDs.filter { incomingStoryIDs.contains($0) }
            pendingDeletedWatchQueryIDs = pendingDeletedWatchQueryIDs.filter { incomingQueryIDs.contains($0) }
        }

        clusters = bundle.clusters
        triageScores = Dictionary(uniqueKeysWithValues: bundle.triageScores.map { ($0.articleId, $0) })
        var ytMap = youtubeSummaries
        for s in bundle.youtubeSummaries { ytMap[s.videoId] = s }
        youtubeSummaries = ytMap

        let reconciledStories: [FollowedStory] = bundle.followedStories
            .filter { !pendingDeletedStoryIDs.contains($0.id) }
            .map { story in
                var copy = story
                if !pendingStoryUpdateRemovals.isEmpty {
                    copy.updates.removeAll { pendingStoryUpdateRemovals.contains($0.id) }
                    copy.unreadCount = copy.updates.filter { !$0.isRead }.count
                }
                return copy
            }
        followedStories = reconciledStories
        unreadStoryUpdatesCount = reconciledStories.reduce(0) { $0 + $1.unreadCount }

        let reconciledQueries = bundle.watchQueries.filter { !pendingDeletedWatchQueryIDs.contains($0.id) }
        watchQueries = reconciledQueries
        watchHits = bundle.watchHits.filter {
            !pendingDeletedWatchQueryIDs.contains($0.queryId) && !pendingWatchHitRemovals.contains($0.id)
        }
        updateWatchCounts()

        var heroMap: [Int: URL] = [:]
        for (id, raw) in bundle.heroImages {
            if let u = URL(string: raw) { heroMap[id] = u }
        }
        serverHeroImages = heroMap
        aiLastIndexedAt = bundle.lastIndexedAt

        hasNotificationBaseline = true
        lastKnownStoryUpdateIDs = Set(reconciledStories.flatMap { $0.updates.map(\.id) })
        lastKnownWatchHitIDs = Set(watchHits.map(\.id))

        if preferences.sortOrder == .topRanked && !entries.isEmpty {
            entries = sortedEntries(entries)
        }

        var reconciledBundle = bundle
        reconciledBundle.followedStories = reconciledStories
        reconciledBundle.unreadStoryUpdates = unreadStoryUpdatesCount
        reconciledBundle.watchQueries = reconciledQueries
        reconciledBundle.watchHits = watchHits
        reconciledBundle.unreadWatchHits = unreadWatchHitsCount
        return reconciledBundle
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
        if preferences.hideSponsoredPosts {
            filtered = filtered.filter { !$0.isSponsoredAd }
        }
        if preferences.hideYouTubeShorts {
            filtered = filtered.filter { entry in
                if entry.isYouTubeVideo, URL(string: entry.url)?.path.lowercased().hasPrefix("/shorts/") == true { return false }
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

    /// Fast O(n) count for the drawer badge without sorting the entire unread corpus.
    var triageMustReadCount: Int {
        var count = 0
        for entry in allCachedEntriesByID.values where entry.isUnread {
            if preferences.hideSponsoredPosts && entry.isSponsoredAd { continue }
            if preferences.hideYouTubeShorts {
                if entry.isYouTubeVideo, URL(string: entry.url)?.path.lowercased().hasPrefix("/shorts/") == true { continue }
                if let vid = entry.youtubeVideoID, youtubeSummaries[vid]?.isShort == true { continue }
            }
            if triageScores[entry.id]?.bucket == .mustRead {
                count += 1
            }
        }
        return count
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
            let session = sessionID
            Task {
                if let updated = try? await ai.submitDedupeFeedback(articleId: articleId, otherArticleId: other, action: "split") {
                    guard session == sessionID else { return }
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
            let session = sessionID
            Task {
                if let updated = try? await ai.submitTriageFeedback(
                    articleId: entryId,
                    feedId: feedId,
                    eventType: eventType,
                    value: value,
                    overrideBucket: overrideBucket
                ) {
                    guard session == sessionID else { return }
                    triageScores = Dictionary(uniqueKeysWithValues: updated.map { ($0.articleId, $0) })
                }
            }
        } else {
            recomputeLocalIntelligence()
        }
    }

    // MARK: - Feature 3: Story Following

    func followStory(from entry: RSSEntry, trackWeb: Bool = true) async throws {
        guard isDemoMode || hasAIConnection else {
            throw MinifluxError.network("Connect an intelligence server in Settings first.")
        }
        if followedStories.contains(where: { $0.seedArticleId == entry.id && !pendingDeletedStoryIDs.contains($0.id) }) {
            return
        }
        let gateKey = "follow:\(entry.id)"
        guard let token = mutationGate.begin(key: gateKey) else {
            return
        }
        defer { mutationGate.finish(key: gateKey, token: token) }

        let session = sessionID
        let aiGen = aiGeneration
        if !isDemoMode { await NotificationService.requestAuthorizationIfNeeded() }
        guard session == sessionID, aiGen == aiGeneration else { throw CancellationError() }
        if let ai = makeAIClient() {
            let story = try await ai.followStory(articleId: entry.id, trackWeb: trackWeb)
            guard session == sessionID, aiGen == aiGeneration else { throw CancellationError() }
            if !followedStories.contains(where: { $0.id == story.id }) {
                followedStories.insert(story, at: 0)
            }
            Haptics.markAllSuccess()
            return
        }
        guard isDemoMode else { throw MinifluxError.unauthorized }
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

    private func performActivity(_ operation: (IntelligenceClient) async throws -> Void) async -> ActivityOutcome {
        activityError = nil
        guard let ai = makeAIClient() else {
            if !isDemoMode {
                let msg = "Connect an intelligence server in Settings first."
                activityError = msg
                return .failed(msg)
            }
            return .succeeded
        }
        let session = sessionID
        let aiGen = aiGeneration
        do {
            try await operation(ai)
            guard session == sessionID, aiGen == aiGeneration else { return .staleSession }
            return .succeeded
        } catch {
            guard session == sessionID, aiGen == aiGeneration else { return .staleSession }
            let msg = error.localizedDescription
            activityError = msg
            return .failed(msg)
        }
    }

    func unfollowStory(id: Int) async {
        let gateKey = "unfollow:\(aiGeneration.uuidString):\(id)"
        guard let token = mutationGate.begin(key: gateKey) else { return }
        defer { mutationGate.finish(key: gateKey, token: token) }

        guard let removed = followedStories.first(where: { $0.id == id }) else { return }
        let session = sessionID
        let aiGen = aiGeneration
        aiMutationRevision &+= 1
        pendingDeletedStoryIDs.insert(id)
        followedStories.removeAll { $0.id == id }
        unreadStoryUpdatesCount = followedStories.reduce(0) { $0 + $1.unreadCount }

        let outcome = await performActivity { try await $0.unfollowStory(id: id) }
        guard session == sessionID, aiGen == aiGeneration else { return }
        switch outcome {
        case .succeeded:
            aiMutationRevision &+= 1
        case .staleSession:
            return
        case .failed:
            if pendingDeletedStoryIDs.remove(id) != nil,
               !followedStories.contains(where: { $0.id == id }) {
                followedStories.insert(removed, at: 0)
                unreadStoryUpdatesCount = followedStories.reduce(0) { $0 + $1.unreadCount }
            }
        }
    }

    func checkFollowedStoriesNow() async {
        let session = sessionID
        let aiGen = aiGeneration
        _ = await performActivity { ai in
            let (newUpdates, stories) = try await ai.checkStoriesNow()
            guard session == sessionID, aiGen == aiGeneration else { return }
            let reconciled = stories
                .filter { !pendingDeletedStoryIDs.contains($0.id) }
                .map { story -> FollowedStory in
                    var copy = story
                    if !pendingStoryUpdateRemovals.isEmpty {
                        copy.updates.removeAll { pendingStoryUpdateRemovals.contains($0.id) }
                        copy.unreadCount = copy.updates.filter { !$0.isRead }.count
                    }
                    return copy
                }
            followedStories = reconciled
            unreadStoryUpdatesCount = reconciled.reduce(0) { $0 + $1.unreadCount }
            for u in newUpdates where !lastKnownStoryUpdateIDs.contains(u.id) && !pendingStoryUpdateRemovals.contains(u.id) {
                NotificationService.postLocalNotification(id: "story-\(u.id)", title: "Story update", body: u.summaryOneLine)
            }
            lastKnownStoryUpdateIDs = Set(reconciled.flatMap { $0.updates.map(\.id) })
        }
    }

    func markStoryUpdateFeedback(updateId: Int, notMaterial: Bool) async {
        let gateKey = "story-update:\(updateId)"
        guard let token = mutationGate.begin(key: gateKey) else { return }
        defer { mutationGate.finish(key: gateKey, token: token) }

        var owningStoryID: Int?
        var previousUpdate: StoryUpdate?
        var previousWasRemoved = false
        for sIdx in followedStories.indices {
            if let uIdx = followedStories[sIdx].updates.firstIndex(where: { $0.id == updateId }) {
                owningStoryID = followedStories[sIdx].id
                previousUpdate = followedStories[sIdx].updates[uIdx]
                if notMaterial {
                    followedStories[sIdx].updates.remove(at: uIdx)
                    pendingStoryUpdateRemovals.insert(updateId)
                    previousWasRemoved = true
                } else {
                    followedStories[sIdx].updates[uIdx].isRead = true
                }
                followedStories[sIdx].unreadCount = followedStories[sIdx].updates.filter { !$0.isRead }.count
                break
            }
        }
        unreadStoryUpdatesCount = followedStories.reduce(0) { $0 + $1.unreadCount }

        let session = sessionID
        let aiGen = aiGeneration
        let outcome = await performActivity { try await $0.sendStoryUpdateFeedback(updateId: updateId, notMaterial: notMaterial) }
        guard session == sessionID, aiGen == aiGeneration else { return }
        if case .succeeded = outcome {
            pendingStoryUpdateRemovals.remove(updateId)
            return
        }
        if case .failed = outcome {
            pendingStoryUpdateRemovals.remove(updateId)
            guard let owningStoryID,
                  !pendingDeletedStoryIDs.contains(owningStoryID),
                  let previousUpdate,
                  let sIdx = followedStories.firstIndex(where: { $0.id == owningStoryID }) else { return }
            if previousWasRemoved {
                if !followedStories[sIdx].updates.contains(where: { $0.id == updateId }) {
                    followedStories[sIdx].updates.insert(previousUpdate, at: 0)
                }
            } else if let uIdx = followedStories[sIdx].updates.firstIndex(where: { $0.id == updateId }) {
                followedStories[sIdx].updates[uIdx] = previousUpdate
            }
            followedStories[sIdx].unreadCount = followedStories[sIdx].updates.filter { !$0.isRead }.count
            unreadStoryUpdatesCount = followedStories.reduce(0) { $0 + $1.unreadCount }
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
        let session = sessionID
        if let fetched = try? await ai.youtubeDetail(videoId: vid, title: entry.title, channelTitle: entry.sourceTitle) {
            guard session == sessionID else { return nil }
            youtubeSummaries[vid] = fetched
            return fetched
        }
        return youtubeSummaries[vid]
    }

    // MARK: - Discussions (Hacker News & Reddit Comments-First)

    func cachedDiscussion(for target: DiscussionTarget) -> DiscussionThread? {
        let key = "\(target.kind.rawValue)-\(target.itemID)"
        guard let cached = discussionCache[key], (!cached.comments.isEmpty || cached.fallbackWeb) else {
            return nil
        }
        return cached
    }

    func loadDiscussion(for target: DiscussionTarget, entry: RSSEntry) async -> DiscussionThread {
        let session = sessionID
        let key = "\(target.kind.rawValue)-\(target.itemID)"
        if let cached = discussionCache[key], (!cached.comments.isEmpty || cached.fallbackWeb) {
            return cached
        }
        if let ai = makeAIClient(),
           let fetched = try? await ai.fetchDiscussion(url: entry.url, commentsURL: target.commentsURL.absoluteString) {
            guard session == sessionID else { return fetched }
            if fetched.kind == .reddit || !fetched.comments.isEmpty {
                discussionCache[key] = fetched
            }
            return fetched
        }
        if target.kind == .hackernews,
           let direct = try? await IntelligenceClient.fetchHNDiscussionDirect(itemID: target.itemID) {
            guard session == sessionID else { return direct }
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
        guard isDemoMode || hasAIConnection else {
            throw MinifluxError.network("Connect an intelligence server in Settings first.")
        }
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let gateKey = "watch-create:\(normalized)"
        guard let token = mutationGate.begin(key: gateKey) else { return }
        defer { mutationGate.finish(key: gateKey, token: token) }

        let session = sessionID
        let aiGen = aiGeneration
        if !isDemoMode { await NotificationService.requestAuthorizationIfNeeded() }
        guard session == sessionID, aiGen == aiGeneration else { throw CancellationError() }
        if let ai = makeAIClient() {
            let q = try await ai.createWatchQuery(text: text, sensitivity: sensitivity, includeWeb: includeWeb)
            guard session == sessionID, aiGen == aiGeneration else { throw CancellationError() }
            if !watchQueries.contains(where: { $0.id == q.id }) {
                watchQueries.insert(q, at: 0)
            }
            Task { await evaluateWatchQueriesNow() }
            return
        }
        guard isDemoMode else { throw MinifluxError.unauthorized }
        watchQueries.insert(
            WatchQuery(id: Int.random(in: 1000...9999), queryText: text, sensitivity: sensitivity, includeWeb: includeWeb),
            at: 0
        )
    }

    func updateWatchQuery(id: Int, sensitivity: WatchSensitivity? = nil, includeWeb: Bool? = nil, muted: Bool? = nil) async {
        guard !pendingDeletedWatchQueryIDs.contains(id),
              let idx = watchQueries.firstIndex(where: { $0.id == id }) else { return }

        var revMap = watchQueryFieldRevisions[id] ?? [:]
        var sensitivityRev: Int?
        var includeWebRev: Int?
        var mutedRev: Int?

        if let sensitivity {
            if watchQueryConfirmedSensitivity[id] == nil {
                watchQueryConfirmedSensitivity[id] = watchQueries[idx].sensitivity
            }
            let next = (revMap["sensitivity"] ?? 0) + 1
            revMap["sensitivity"] = next
            sensitivityRev = next
            watchQueries[idx].sensitivity = sensitivity
        }
        if let includeWeb {
            if watchQueryConfirmedIncludeWeb[id] == nil {
                watchQueryConfirmedIncludeWeb[id] = watchQueries[idx].includeWeb
            }
            let next = (revMap["includeWeb"] ?? 0) + 1
            revMap["includeWeb"] = next
            includeWebRev = next
            watchQueries[idx].includeWeb = includeWeb
        }
        if let muted {
            if watchQueryConfirmedMuted[id] == nil {
                watchQueryConfirmedMuted[id] = watchQueries[idx].muted
            }
            let next = (revMap["muted"] ?? 0) + 1
            revMap["muted"] = next
            mutedRev = next
            watchQueries[idx].muted = muted
        }
        watchQueryFieldRevisions[id] = revMap

        let session = sessionID
        let aiGen = aiGeneration
        let outcome = await performActivity {
            try await $0.updateWatchQuery(id: id, sensitivity: sensitivity, includeWeb: includeWeb, muted: muted)
        }
        guard session == sessionID, aiGen == aiGeneration else { return }
        let currentRevs = watchQueryFieldRevisions[id] ?? [:]
        switch outcome {
        case .succeeded:
            if let sensitivity, let sensitivityRev, currentRevs["sensitivity"] == sensitivityRev {
                watchQueryConfirmedSensitivity.removeValue(forKey: id)
            } else if let sensitivity {
                watchQueryConfirmedSensitivity[id] = sensitivity
            }
            if let includeWeb, let includeWebRev, currentRevs["includeWeb"] == includeWebRev {
                watchQueryConfirmedIncludeWeb.removeValue(forKey: id)
            } else if let includeWeb {
                watchQueryConfirmedIncludeWeb[id] = includeWeb
            }
            if let muted, let mutedRev, currentRevs["muted"] == mutedRev {
                watchQueryConfirmedMuted.removeValue(forKey: id)
            } else if let muted {
                watchQueryConfirmedMuted[id] = muted
            }
        case .staleSession:
            return
        case .failed:
            // Deletion always supersedes a failing edit; rollback to last confirmed server value.
            guard !pendingDeletedWatchQueryIDs.contains(id),
                  let currentIdx = watchQueries.firstIndex(where: { $0.id == id }) else { return }
            if let sensitivityRev, currentRevs["sensitivity"] == sensitivityRev,
               let confirmed = watchQueryConfirmedSensitivity.removeValue(forKey: id) {
                watchQueries[currentIdx].sensitivity = confirmed
            }
            if let includeWebRev, currentRevs["includeWeb"] == includeWebRev,
               let confirmed = watchQueryConfirmedIncludeWeb.removeValue(forKey: id) {
                watchQueries[currentIdx].includeWeb = confirmed
            }
            if let mutedRev, currentRevs["muted"] == mutedRev,
               let confirmed = watchQueryConfirmedMuted.removeValue(forKey: id) {
                watchQueries[currentIdx].muted = confirmed
            }
        }
    }

    func deleteWatchQuery(id: Int) async {
        let gateKey = "watch-delete:\(aiGeneration.uuidString):\(id)"
        guard let token = mutationGate.begin(key: gateKey) else { return }
        defer { mutationGate.finish(key: gateKey, token: token) }

        guard let removedQuery = watchQueries.first(where: { $0.id == id }) else { return }
        let removedHits = watchHits.filter { $0.queryId == id }
        let session = sessionID
        let aiGen = aiGeneration

        aiMutationRevision &+= 1
        pendingDeletedWatchQueryIDs.insert(id)
        // Bump revisions so any in-flight updateWatchQuery failure cannot revert or resurrect.
        var revs = watchQueryFieldRevisions[id] ?? [:]
        revs["sensitivity"] = (revs["sensitivity"] ?? 0) + 1
        revs["includeWeb"] = (revs["includeWeb"] ?? 0) + 1
        revs["muted"] = (revs["muted"] ?? 0) + 1
        watchQueryFieldRevisions[id] = revs
        watchQueryConfirmedSensitivity.removeValue(forKey: id)
        watchQueryConfirmedIncludeWeb.removeValue(forKey: id)
        watchQueryConfirmedMuted.removeValue(forKey: id)

        watchQueries.removeAll { $0.id == id }
        watchHits.removeAll { $0.queryId == id }
        updateWatchCounts()

        let outcome = await performActivity { try await $0.deleteWatchQuery(id: id) }
        guard session == sessionID, aiGen == aiGeneration else { return }
        switch outcome {
        case .succeeded:
            aiMutationRevision &+= 1
        case .staleSession:
            return
        case .failed:
            if pendingDeletedWatchQueryIDs.remove(id) != nil,
               !watchQueries.contains(where: { $0.id == id }) {
                watchQueries.insert(removedQuery, at: 0)
                let existingHitIDs = Set(watchHits.map(\.id))
                watchHits.append(contentsOf: removedHits.filter { !existingHitIDs.contains($0.id) })
                updateWatchCounts()
            }
        }
    }

    private func updateWatchCounts() {
        let grouped = Dictionary(grouping: watchHits, by: \.queryId)
        unreadWatchHitsCount = watchHits.filter { !$0.isRead }.count
        for index in watchQueries.indices {
            let hits = grouped[watchQueries[index].id] ?? []
            watchQueries[index].hitCount = hits.count
            watchQueries[index].unreadCount = hits.filter { !$0.isRead }.count
        }
    }

    func evaluateWatchQueriesNow() async {
        let session = sessionID
        let aiGen = aiGeneration
        _ = await performActivity { ai in
            let (newHits, allHits) = try await ai.evaluateWatchQueriesNow()
            guard session == sessionID, aiGen == aiGeneration else { return }
            let reconciled = allHits.filter {
                !pendingDeletedWatchQueryIDs.contains($0.queryId) && !pendingWatchHitRemovals.contains($0.id)
            }
            watchHits = reconciled
            updateWatchCounts()
            for h in newHits where !lastKnownWatchHitIDs.contains(h.id) && !pendingDeletedWatchQueryIDs.contains(h.queryId) && !pendingWatchHitRemovals.contains(h.id) {
                NotificationService.postLocalNotification(id: "watch-\(h.id)", title: h.articleTitle, body: h.reasonOneLine)
            }
            lastKnownWatchHitIDs = Set(reconciled.map(\.id))
        }
    }

    func sendWatchHitFeedback(hitId: Int, good: Bool) async {
        let gateKey = "watch-hit-feedback:\(hitId)"
        guard let token = mutationGate.begin(key: gateKey) else { return }
        defer { mutationGate.finish(key: gateKey, token: token) }

        guard let existingIdx = watchHits.firstIndex(where: { $0.id == hitId }) else { return }
        let previousHit = watchHits[existingIdx]
        if !good {
            pendingWatchHitRemovals.insert(hitId)
            watchHits.remove(at: existingIdx)
        } else {
            watchHits[existingIdx].isRead = true
            watchHits[existingIdx].feedback = "good"
        }
        updateWatchCounts()

        let session = sessionID
        let aiGen = aiGeneration
        let outcome = await performActivity { try await $0.sendWatchHitFeedback(hitId: hitId, good: good) }
        guard session == sessionID, aiGen == aiGeneration else { return }
        switch outcome {
        case .succeeded:
            pendingWatchHitRemovals.remove(hitId)
        case .staleSession:
            return
        case .failed:
            pendingWatchHitRemovals.remove(hitId)
            // Require the owning watch query to still exist so deleted-query hits never resurrect as orphans.
            guard !pendingDeletedWatchQueryIDs.contains(previousHit.queryId),
                  watchQueries.contains(where: { $0.id == previousHit.queryId }) else { return }
            if !good {
                if !watchHits.contains(where: { $0.id == hitId }) {
                    watchHits.insert(previousHit, at: 0)
                }
            } else if let idx = watchHits.firstIndex(where: { $0.id == hitId }) {
                watchHits[idx] = previousHit
            }
            updateWatchCounts()
        }
    }

    // MARK: - Stream Loading

    func toggleSearch() {
        isSearchActive.toggle()
        if !isSearchActive {
            searchQuery = ""
            scheduleSearchReload()
        }
    }

    func selectDestination(_ destination: StreamDestination) {
        searchDebounceTask?.cancel()
        streamRequestID = UUID()
        pendingMarkRead = nil
        currentDestination = destination
        searchQuery = ""
        isSearchActive = false
        isDrawerOpen = false
        rebuildVisibleEntriesFromCache()
        Task {
            await loadStream(destination: destination, resetSession: true)
        }
    }

    func scheduleSearchReload() {
        searchDebounceTask?.cancel()
        rebuildVisibleEntriesFromCache()
        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            await loadStream(destination: currentDestination, resetSession: true)
        }
    }

    @discardableResult
    func loadStream(destination: StreamDestination? = nil, resetSession: Bool = true) async -> Bool {
        let target = destination ?? currentDestination
        guard target == currentDestination, !Task.isCancelled else { return false }
        let query = searchQuery
        let request = UUID()
        streamRequestID = request
        streamLoadFailed = false
        isLoadingStream = false
        if isDemoMode {
            rebuildVisibleEntriesFromCache(destination: target, resetSession: resetSession)
            return true
        }
        guard let backend = ensureBackend() else {
            rebuildVisibleEntriesFromCache(destination: target, resetSession: resetSession)
            streamLoadFailed = true
            return false
        }

        isLoadingStream = true
        defer { if request == streamRequestID { isLoadingStream = false } }

        let statusFilter: EntryStatus? = target == .readLater ? nil : (preferences.unreadOnly ? .unread : nil)
        let publishedAfter: Date? = target == .today ? Date().addingTimeInterval(-36 * 3600) : nil

        do {
            let original = allCachedEntriesByID
            let pending = await cacheStore.loadPendingMutations()
            guard request == streamRequestID, query == searchQuery, !Task.isCancelled else { return false }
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
            guard request == streamRequestID, query == searchQuery, !Task.isCancelled else { return false }
            let protected = Set(pending.flatMap(\.entryIDs))
            let merged = response.entries.compactMap { incoming -> RSSEntry? in
                guard let local = allCachedEntriesByID[incoming.id] else { return incoming }
                var result = incoming
                if protected.contains(local.id) || original[local.id]?.status != local.status { result.status = local.status }
                if protected.contains(local.id) || original[local.id]?.starred != local.starred { result.starred = local.starred }
                if original[local.id]?.content != local.content { result.content = local.content }
                return target == .readLater && !result.starred ? nil : result
            }
            entries = sortedEntries(merged)
            for entry in entries {
                allCachedEntriesByID[entry.id] = entry
            }
            if resetSession {
                sessionVisibleIDs = Set(entries.map(\.id))
            }
            isConnected = true
            resolvePendingArticle()
            await persistSnapshot()
            return true
        } catch {
            guard request == streamRequestID, query == searchQuery, !Task.isCancelled else { return false }
            isConnected = false
            streamLoadFailed = true
            rebuildVisibleEntriesFromCache(destination: target, resetSession: resetSession)
            return false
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
        queueMutation(.setStatus(entryIDs: affectedIDs, status: status))
    }

    func requestMarkAllRead(olderThan: Date? = nil) {
        let request = MarkReadRequest(destination: currentDestination, query: searchQuery, cutoff: olderThan)
        if preferences.confirmMarkAllRead {
            pendingMarkRead = request
        } else {
            markAllAsRead(request)
        }
    }

    func markAllAsRead(_ request: MarkReadRequest) {
        guard request.destination == currentDestination, request.query == searchQuery else { return }
        let target = request.destination
        let effectiveCutoff = request.cutoff ?? Date()
        // Never let a repeated Mark All bypass an active Undo window for the same scope.
        if let pending = pendingBulkMarkRead,
           pending.destination == target,
           pending.session == sessionID,
           request.query.isEmpty {
            return
        }
        let matching = entries.filter { entry in
            guard entry.isUnread else { return false }
            if let olderThan = request.cutoff { return entry.publishedAt < olderThan }
            return true
        }
        let ids = matching.map(\.id)
        if !ids.isEmpty {
            let label = request.cutoff == nil ? "Marked all read" : "Marked \(ids.count) older stories read"
            setEntriesStatus(ids, status: .read, showUndo: true, label: label)
        }
        Haptics.markAllSuccess()

        // Today and searches are filters on a larger provider stream. Only send their explicit IDs.
        guard target != .readLater, target != .today, request.query.isEmpty,
              let userId = accountConfig?.userId, ensureBackend() != nil else { return }

        // Delay the irreversible server-side bulk call until the Undo window closes, capturing
        // effectiveCutoff at action time so newly arriving stories are never swept up later.
        if let banner = undoBanner, !ids.isEmpty {
            pendingBulkMarkRead = PendingBulkMarkRead(
                bannerID: banner.id,
                destination: target,
                userId: userId,
                olderThan: effectiveCutoff,
                session: sessionID
            )
        } else {
            executeBulkMarkRead(destination: target, userId: userId, olderThan: effectiveCutoff, session: sessionID)
        }
    }

    private func executeBulkMarkRead(destination: StreamDestination, userId: Int, olderThan: Date?, session: UUID) {
        guard session == sessionID, let backend = ensureBackend() else { return }
        Task {
            do {
                try await backend.markAllAsRead(destination: destination, userId: userId, olderThan: olderThan)
                let refreshed = try await backend.feedCounters()
                guard session == sessionID else { return }
                counters = refreshed
                await persistSnapshot()
            } catch {
                if session == sessionID { errorBanner = "Could not mark the full feed read. Refresh to retry." }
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

        if !updated.starred && currentDestination == .readLater {
            entries.removeAll { $0.id == entryID }
        }
        queueMutation(.setBookmark(entryId: entryID, starred: updated.starred))
    }

    func fetchFullContent(for entryID: Int) async -> String? {
        if isDemoMode { return allCachedEntriesByID[entryID]?.content }
        if let existing = allCachedEntriesByID[entryID] ?? entries.first(where: { $0.id == entryID }),
           existing.isXPost || existing.isYouTubeVideo || DiscussionDetector.detect(entry: existing) != nil {
            return existing.content
        }
        if let activeTask = inFlightFullTextTasks[entryID] {
            return await activeTask.value
        }

        let session = sessionID
        fetchingFullTextEntryIDs.insert(entryID)
        let task = Task<String?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.performFetchFullContent(for: entryID, session: session)
        }
        inFlightFullTextTasks[entryID] = task
        let result = await task.value
        if session == sessionID {
            inFlightFullTextTasks.removeValue(forKey: entryID)
            fetchingFullTextEntryIDs.remove(entryID)
        }
        return result
    }

    private func performFetchFullContent(for entryID: Int, session: UUID) async -> String? {
        let existingHTML = allCachedEntriesByID[entryID]?.content ?? ""
        let existingPlainCount = HTMLContentParser.extractPlainTextSnippet(html: existingHTML, maxLength: 100_000).count

        var extracted: String?
        if let backend = ensureBackend() {
            do {
                // Non-destructive: never overwrite Miniflux's original RSS HTML + hero image with a failed scrape.
                let html = try await backend.fetchOriginalContent(entryId: entryID, updateContent: false)
                let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { extracted = trimmed }
            } catch {
                // Fall through to sidecar trafilatura extraction below
            }
        }

        guard session == sessionID else { return nil }
        if (extracted?.count ?? 0) < 400, let ai = makeAIClient() {
            if let serverText = try? await ai.fetchExtractedFullText(entryId: entryID),
               !serverText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               serverText.count > (extracted?.count ?? 0) {
                extracted = serverText
            }
        }

        guard session == sessionID else { return nil }
        guard var finalText = extracted?.trimmingCharacters(in: .whitespacesAndNewlines), !finalText.isEmpty else {
            errorBanner = "Could not extract full article text."
            return nil
        }

        let extractedPlain = HTMLContentParser.extractPlainTextSnippet(html: finalText, maxLength: 100_000)
        let extractedPlainLower = extractedPlain.lowercased()
        let isShortStubBoilerplate = extractedPlain.count < 350 && (
            extractedPlainLower.contains("add as a preferred source") ||
            extractedPlainLower.contains("all rights reserved.")
        )
        let existingHasImg = existingHTML.range(of: "<img", options: .caseInsensitive) != nil
        let extractedHasImg = finalText.range(of: "<img", options: .caseInsensitive) != nil

        if isShortStubBoilerplate {
            return existingHTML
        }
        if !existingHTML.isEmpty && extractedPlain.count <= existingPlainCount + 160 {
            return existingHTML
        }
        if existingHasImg && !extractedHasImg && extractedPlain.count < existingPlainCount + 320 {
            return existingHTML
        }

        // Convert plain-text extraction into paragraph HTML so structure is preserved.
        if !finalText.contains("<") {
            finalText = Self.wrapPlainTextAsHTML(finalText)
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

    private static func wrapPlainTextAsHTML(_ plainText: String) -> String {
        let escaped = plainText
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let paragraphs = escaped
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if paragraphs.isEmpty { return escaped }
        return paragraphs.map { "<p>" + $0.replacingOccurrences(of: "\n", with: "<br/>") + "</p>" }.joined(separator: "\n")
    }

    func performUndo() {
        guard let banner = undoBanner else { return }
        undoDismissTask?.cancel()
        undoBanner = nil
        if pendingBulkMarkRead?.bannerID == banner.id {
            pendingBulkMarkRead = nil
        }

        var restoredUnread: [Int] = []
        for (id, prev) in banner.previousStatuses {
            guard var entry = allCachedEntriesByID[id] else { continue }
            adjustCounter(feedId: entry.feedId, from: entry.status, to: prev)
            entry.status = prev
            allCachedEntriesByID[id] = entry
            if let idx = entries.firstIndex(where: { $0.id == id }) { entries[idx].status = prev }
            if let idx = activeReaderEntries.firstIndex(where: { $0.id == id }) { activeReaderEntries[idx].status = prev }
            if prev == .unread { restoredUnread.append(id) }
        }
        Haptics.subtleSelection()
        if !restoredUnread.isEmpty {
            queueMutation(.setStatus(entryIDs: restoredUnread, status: .unread))
        }
    }

    func dismissUndoBanner() {
        guard let banner = undoBanner else { return }
        undoDismissTask?.cancel()
        undoBanner = nil
        flushPendingBulkMarkRead(for: banner.id)
    }

    private func flushPendingBulkMarkRead(for bannerID: UUID) {
        guard let pending = pendingBulkMarkRead, pending.bannerID == bannerID else { return }
        pendingBulkMarkRead = nil
        executeBulkMarkRead(
            destination: pending.destination,
            userId: pending.userId,
            olderThan: pending.olderThan,
            session: pending.session
        )
    }

    private func presentUndo(_ banner: UndoBannerState) {
        undoDismissTask?.cancel()
        if let previous = undoBanner {
            flushPendingBulkMarkRead(for: previous.id)
        }
        undoBanner = banner
        let duration = banner.duration
        let bannerID = banner.id
        undoDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, self.undoBanner?.id == bannerID else { return }
            self.undoBanner = nil
            self.flushPendingBulkMarkRead(for: bannerID)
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

    private func queueMutation(_ mutation: PendingMutation) {
        guard !isDemoMode, accountConfig != nil else { return }
        let session = sessionID
        Task {
            guard session == sessionID else { return }
            do {
                try await cacheStore.enqueueMutation(mutation)
                guard session == sessionID else { return }
                pendingMutationCount += 1
                await persistSnapshot()
                guard session == sessionID, let backend = ensureBackend() else { return }
                await replayPendingMutations(using: backend)
            } catch {
                if session == sessionID { errorBanner = error.localizedDescription }
            }
        }
    }

    private func replayPendingMutations(using backend: any FeedBackend) async {
        guard !replaying else { return }
        let session = sessionID
        replaying = true
        defer { if session == sessionID { replaying = false } }
        while session == sessionID {
            let queue = await cacheStore.loadPendingMutations()
            guard session == sessionID else { return }
            pendingMutationCount = queue.count
            guard let mutation = queue.first else { return }
            do {
                switch mutation {
                case .setStatus(let ids, let status):
                    try await backend.updateEntriesStatus(ids: ids, status: status)
                case .toggleBookmark(let entryId):
                    try await backend.toggleBookmark(entryId: entryId)
                case .setBookmark(let entryId, let starred):
                    try await backend.setBookmark(entryId: entryId, starred: starred)
                }
                guard session == sessionID else { return }
                try await cacheStore.acknowledge(mutation)
            } catch {
                guard session == sessionID else { return }
                isConnected = false
                errorBanner = "Changes pending. Refresh to retry."
                return
            }
        }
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

    private func resolvePendingArticle() {
        guard let id = pendingArticleID, allCachedEntriesByID[id] != nil else { return }
        pendingArticleID = nil
        openArticleByID(id)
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
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let params = AppLinkQuery.parameters(in: comps) else { return }
        switch action {
        case "pair":
            handlePairingURL(raw)
        case "ask":
            if let rawID = params["entry_id"], let id = Int(rawID) {
                openAsk(for: id, question: params["q"])
            }
        case "article":
            if let rawID = params["entry_id"], let id = Int(rawID) {
                pendingArticleID = id
                resolvePendingArticle()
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
        // Normalize scheme & host only so case-sensitive feed paths remain distinct.
        let normalizedKey: String = {
            let trimmed = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard var comps = URLComponents(string: trimmed) else { return trimmed }
            comps.scheme = comps.scheme?.lowercased()
            comps.host = comps.host?.lowercased()
            return comps.string ?? trimmed
        }()
        let gateKey = "subscribe:\(normalizedKey)"
        guard let token = mutationGate.begin(key: gateKey) else { return }
        defer { mutationGate.finish(key: gateKey, token: token) }

        let session = sessionID
        _ = try await backend.createFeed(feedURL: feedURL, categoryId: categoryId, crawler: crawler)
        guard session == sessionID else { return }
        syncCoalescer.markMetadataDirty()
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
        guard let miniflux = ensureBackend() as? MinifluxClient else {
            throw MinifluxError.network("This change requires a Miniflux account.")
        }
        try await miniflux.deleteCategory(id: id)
        if currentDestination.categoryId == id { currentDestination = .all }
        await syncAll(triggerServerRefresh: false)
    }

    func updateFeed(id: Int, title: String?, categoryId: Int?, crawler: Bool?) async throws {
        guard let miniflux = ensureBackend() as? MinifluxClient else {
            throw MinifluxError.network("This change requires a Miniflux account.")
        }
        _ = try await miniflux.updateFeed(id: id, title: title, categoryId: categoryId, crawler: crawler)
        await syncAll(triggerServerRefresh: false)
    }

    func deleteFeed(id: Int) async throws {
        guard let backend = ensureBackend() else { throw MinifluxError.network("Connect an account first.") }
        let session = sessionID
        try await backend.deleteFeed(id: id)
        guard session == sessionID else { return }
        allCachedEntriesByID = allCachedEntriesByID.filter { $0.value.feedId != id }
        entries.removeAll { $0.feedId == id }
        activeReaderEntries.removeAll { $0.feedId == id }
        if let selected = activeReaderEntryID, allCachedEntriesByID[selected] == nil { activeReaderEntryID = nil }
        feeds.removeAll { $0.id == id }
        counters.reads[id] = nil
        counters.unreads[id] = nil
        favicons[id] = nil
        await persistSnapshot()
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
                guard !Task.isCancelled else { return }
                prefsSyncStatus = "Synced"
            } catch {
                guard !Task.isCancelled else { return }
                prefsSyncStatus = "Local (offline)"
            }
        }
    }

    private func pullRemotePreferences() async {
        guard let ai = makeAIClient() else { return }
        do {
            let original = preferences
            let session = sessionID
            let remote = try await ai.fetchPreferences()
            guard session == sessionID, preferences == original else { return }
            if let remote {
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
        guard !isDemoMode, accountConfig != nil else { return }
        let session = sessionID
        let pending = await cacheStore.loadPendingMutations()
        guard session == sessionID else { return }
        let sorted = allCachedEntriesByID.values.sorted { $0.publishedAt > $1.publishedAt }
        var kept = Dictionary(uniqueKeysWithValues: sorted.prefix(350).map { ($0.id, $0) })
        for id in pending.flatMap(\.entryIDs) { kept[id] = allCachedEntriesByID[id] }
        try? await cacheStore.saveSnapshot(
            CachedSnapshot(categories: categories, feeds: feeds, counters: counters, entriesByID: kept, lastSyncedAt: lastSyncDate)
        )
    }

    private func loadCachedFavicons() async {
        let session = sessionID
        for feed in feeds where favicons[feed.id] == nil {
            if let data = await cacheStore.loadFavicon(feedId: feed.id), let image = PlatformImage(data: data) {
                guard session == sessionID else { return }
                favicons[feed.id] = image
            }
        }
    }

    private func fetchMissingFavicons(using backend: any FeedBackend) async {
        let session = sessionID
        for feed in feeds where favicons[feed.id] == nil && feed.iconId != nil {
            if let data = try? await backend.feedIconData(feedId: feed.id), let image = PlatformImage(data: data) {
                guard session == sessionID else { return }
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
