import Foundation

// MARK: - Miniflux Domain Models

public struct RSSCategory: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let userId: Int?
    public let title: String
    public let hideGlobally: Bool

    public init(id: Int, userId: Int? = nil, title: String, hideGlobally: Bool = false) {
        self.id = id
        self.userId = userId
        self.title = title
        self.hideGlobally = hideGlobally
    }

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case title
        case hideGlobally = "hide_globally"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        userId = try container.decodeIfPresent(Int.self, forKey: .userId)
        title = try container.decode(String.self, forKey: .title)
        hideGlobally = try container.decodeIfPresent(Bool.self, forKey: .hideGlobally) ?? false
    }
}

public struct FeedIconRef: Codable, Hashable, Sendable {
    public let feedId: Int?
    public let iconId: Int?

    public init(feedId: Int? = nil, iconId: Int? = nil) {
        self.feedId = feedId
        self.iconId = iconId
    }

    enum CodingKeys: String, CodingKey {
        case feedId = "feed_id"
        case iconId = "icon_id"
    }
}

public struct RSSFeed: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let categoryId: Int
    public let categoryTitle: String?
    public let title: String
    public let siteURL: String
    public let feedURL: String
    public let checkedAt: Date?
    public let crawler: Bool
    public let iconId: Int?
    public let parsingErrorCount: Int
    public let parsingErrorMessage: String?

    public init(
        id: Int,
        categoryId: Int,
        categoryTitle: String? = nil,
        title: String,
        siteURL: String,
        feedURL: String,
        checkedAt: Date? = nil,
        crawler: Bool = false,
        iconId: Int? = nil,
        parsingErrorCount: Int = 0,
        parsingErrorMessage: String? = nil
    ) {
        self.id = id
        self.categoryId = categoryId
        self.categoryTitle = categoryTitle
        self.title = title
        self.siteURL = siteURL
        self.feedURL = feedURL
        self.checkedAt = checkedAt
        self.crawler = crawler
        self.iconId = iconId
        self.parsingErrorCount = parsingErrorCount
        self.parsingErrorMessage = parsingErrorMessage
    }

    enum CodingKeys: String, CodingKey {
        case id
        case category
        case categoryId = "category_id"
        case title
        case siteURL = "site_url"
        case feedURL = "feed_url"
        case checkedAt = "checked_at"
        case crawler
        case icon
        case parsingErrorCount = "parsing_error_count"
        case parsingErrorMessage = "parsing_error_message"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        if let nestedCategory = try container.decodeIfPresent(RSSCategory.self, forKey: .category) {
            categoryId = nestedCategory.id
            categoryTitle = nestedCategory.title
        } else {
            categoryId = try container.decodeIfPresent(Int.self, forKey: .categoryId) ?? 0
            categoryTitle = nil
        }
        title = try container.decode(String.self, forKey: .title)
        siteURL = try container.decodeIfPresent(String.self, forKey: .siteURL) ?? ""
        feedURL = try container.decodeIfPresent(String.self, forKey: .feedURL) ?? ""
        checkedAt = try container.decodeIfPresent(Date.self, forKey: .checkedAt)
        crawler = try container.decodeIfPresent(Bool.self, forKey: .crawler) ?? false
        let iconRef = try container.decodeIfPresent(FeedIconRef.self, forKey: .icon)
        iconId = iconRef?.iconId
        parsingErrorCount = try container.decodeIfPresent(Int.self, forKey: .parsingErrorCount) ?? 0
        parsingErrorMessage = try container.decodeIfPresent(String.self, forKey: .parsingErrorMessage)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if let categoryTitle {
            try container.encode(RSSCategory(id: categoryId, title: categoryTitle), forKey: .category)
        }
        try container.encode(categoryId, forKey: .categoryId)
        try container.encode(title, forKey: .title)
        try container.encode(siteURL, forKey: .siteURL)
        try container.encode(feedURL, forKey: .feedURL)
        try container.encodeIfPresent(checkedAt, forKey: .checkedAt)
        try container.encode(crawler, forKey: .crawler)
        if let iconId {
            try container.encode(FeedIconRef(feedId: id, iconId: iconId), forKey: .icon)
        }
        try container.encode(parsingErrorCount, forKey: .parsingErrorCount)
        try container.encodeIfPresent(parsingErrorMessage, forKey: .parsingErrorMessage)
    }
}

public struct RSSEnclosure: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let url: String
    public let mimeType: String
    public let size: Int

    public init(id: Int, url: String, mimeType: String, size: Int = 0) {
        self.id = id
        self.url = url
        self.mimeType = mimeType
        self.size = size
    }

    enum CodingKeys: String, CodingKey {
        case id
        case url
        case mimeType = "mime_type"
        case size
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        mimeType = try container.decodeIfPresent(String.self, forKey: .mimeType) ?? ""
        size = try container.decodeIfPresent(Int.self, forKey: .size) ?? 0
    }
}

public enum EntryStatus: String, Codable, Hashable, Sendable {
    case unread
    case read
    case removed
}

public struct EntryFeedRef: Codable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let siteURL: String
    public let categoryTitle: String?
    public let iconId: Int?

    public init(
        id: Int,
        title: String,
        siteURL: String = "",
        categoryTitle: String? = nil,
        iconId: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.siteURL = siteURL
        self.categoryTitle = categoryTitle
        self.iconId = iconId
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case siteURL = "site_url"
        case category
        case icon
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        siteURL = try container.decodeIfPresent(String.self, forKey: .siteURL) ?? ""
        categoryTitle = try container.decodeIfPresent(RSSCategory.self, forKey: .category)?.title
        iconId = try container.decodeIfPresent(FeedIconRef.self, forKey: .icon)?.iconId
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(siteURL, forKey: .siteURL)
        if let categoryTitle {
            try container.encode(RSSCategory(id: 0, title: categoryTitle), forKey: .category)
        }
        if let iconId {
            try container.encode(FeedIconRef(feedId: id, iconId: iconId), forKey: .icon)
        }
    }
}

public struct RSSEntry: Codable, Identifiable, Hashable, Sendable {
    /// Cloud providers use string IDs. Keep them available for offline replay after launch.
    public var providerEntryID: String?
    public let id: Int
    public let feedId: Int
    public let title: String
    public let url: String
    public let commentsURL: String
    public let author: String
    public var content: String
    public let publishedAt: Date
    public let createdAt: Date?
    public var status: EntryStatus
    public var starred: Bool
    public let readingTime: Int
    public let feed: EntryFeedRef?
    public let enclosures: [RSSEnclosure]

    public init(
        id: Int,
        feedId: Int,
        title: String,
        url: String,
        commentsURL: String = "",
        author: String = "",
        content: String,
        publishedAt: Date,
        createdAt: Date? = nil,
        status: EntryStatus = .unread,
        starred: Bool = false,
        readingTime: Int = 0,
        feed: EntryFeedRef? = nil,
        enclosures: [RSSEnclosure] = []
    ) {
        self.id = id
        self.feedId = feedId
        self.title = title
        self.url = url
        self.commentsURL = commentsURL
        self.author = author
        self.content = content
        self.publishedAt = publishedAt
        self.createdAt = createdAt
        self.status = status
        self.starred = starred
        self.readingTime = readingTime
        self.feed = feed
        self.enclosures = enclosures
    }

    enum CodingKeys: String, CodingKey {
        case id
        case feedId = "feed_id"
        case title
        case url
        case providerEntryID
        case commentsURL = "comments_url"
        case author
        case content
        case publishedAt = "published_at"
        case createdAt = "created_at"
        case status
        case starred
        case readingTime = "reading_time"
        case feed
        case enclosures
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        feedId = try container.decodeIfPresent(Int.self, forKey: .feedId) ?? 0
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        providerEntryID = try container.decodeIfPresent(String.self, forKey: .providerEntryID)
        commentsURL = try container.decodeIfPresent(String.self, forKey: .commentsURL) ?? ""
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        publishedAt = try container.decodeIfPresent(Date.self, forKey: .publishedAt) ?? Date.distantPast
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        status = try container.decodeIfPresent(EntryStatus.self, forKey: .status) ?? .unread
        starred = try container.decodeIfPresent(Bool.self, forKey: .starred) ?? false
        readingTime = try container.decodeIfPresent(Int.self, forKey: .readingTime) ?? 0
        feed = try container.decodeIfPresent(EntryFeedRef.self, forKey: .feed)
        enclosures = try container.decodeIfPresent([RSSEnclosure].self, forKey: .enclosures) ?? []
    }

    public var isUnread: Bool { status == .unread }

    public var sourceTitle: String {
        if let feedTitle = feed?.title, !feedTitle.isEmpty {
            return feedTitle
        }
        if let host = displayHost {
            return host
        }
        return "Feed"
    }

    public var displayHost: String? {
        guard let rawHost = URL(string: url)?.host(percentEncoded: false), !rawHost.isEmpty else {
            return nil
        }
        let lower = rawHost.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    public var feedHost: String? {
        guard let siteURL = feed?.siteURL, !siteURL.isEmpty,
              let rawHost = URL(string: siteURL)?.host(percentEncoded: false), !rawHost.isEmpty else {
            return nil
        }
        let lower = rawHost.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    public var isExternalAggregatorLink: Bool {
        guard let host = displayHost else { return false }
        if let feedHost {
            return host != feedHost && !host.hasSuffix("." + feedHost)
        }
        let titleLower = (feed?.title ?? "").lowercased()
        return titleLower.contains("hacker news") || titleLower.contains("reddit")
    }

    public var isXPost: Bool {
        if let host = displayHost, host == "x.com" || host == "twitter.com" || host.hasSuffix(".x.com") || host.hasSuffix(".twitter.com") {
            return true
        }
        if let feedHost, feedHost == "x.com" || feedHost == "twitter.com" {
            return true
        }
        let titleLower = (feed?.title ?? "").lowercased()
        return titleLower == "for you on x" || titleLower.hasPrefix("for you on x ")
    }

    public var isXCluster: Bool {
        guard isXPost else { return false }
        if author.contains(",") { return true }
        return title.range(of: #"^\d+\s+voices:"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public var isSponsoredAd: Bool {
        SponsorFilter.isSponsoredAd(title: title, url: url, contentHTML: content)
    }

    public var snippet: String {
        HTMLContentParser.extractPlainTextSnippet(html: content, maxLength: 220)
    }

    public var heroImageURL: URL? {
        let baseURL = URL(string: url) ?? feed.flatMap { URL(string: $0.siteURL) }
        return HTMLContentParser.extractHeroImageURL(html: content, enclosures: enclosures, baseURL: baseURL)
    }

    public var effectiveReadingTimeMinutes: Int {
        if readingTime > 0 { return readingTime }
        let plain = HTMLContentParser.extractPlainTextSnippet(html: content, maxLength: 100_000)
        let wordCount = plain.split(whereSeparator: { $0.isWhitespace }).count
        return max(1, Int((Double(wordCount) / 220.0).rounded(.up)))
    }

    public func relativeAgeString(now: Date = Date()) -> String {
        let delta = max(0, now.timeIntervalSince(publishedAt))
        let minutes = Int(delta / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 7 { return "\(days)d" }
        let weeks = days / 7
        if weeks < 5 { return "\(weeks)w" }
        let months = max(1, days / 30)
        if months < 12 { return "\(months)mo" }
        return "\(max(1, days / 365))y"
    }
}

public struct EntryListResponse: Codable, Sendable {
    public let total: Int
    public let entries: [RSSEntry]

    public init(total: Int, entries: [RSSEntry]) {
        self.total = total
        self.entries = entries
    }
}

public struct FeedCounters: Codable, Equatable, Sendable {
    public var reads: [Int: Int]
    public var unreads: [Int: Int]

    public init(reads: [Int: Int] = [:], unreads: [Int: Int] = [:]) {
        self.reads = reads
        self.unreads = unreads
    }

    private struct RawCounters: Codable {
        let reads: [String: Int]?
        let unreads: [String: Int]?
    }

    public init(from decoder: Decoder) throws {
        let raw = try RawCounters(from: decoder)
        var parsedReads: [Int: Int] = [:]
        for (key, value) in raw.reads ?? [:] {
            if let id = Int(key) { parsedReads[id] = value }
        }
        var parsedUnreads: [Int: Int] = [:]
        for (key, value) in raw.unreads ?? [:] {
            if let id = Int(key) { parsedUnreads[id] = value }
        }
        self.reads = parsedReads
        self.unreads = parsedUnreads
    }

    public func encode(to encoder: Encoder) throws {
        let rawReads = Dictionary(uniqueKeysWithValues: reads.map { (String($0.key), $0.value) })
        let rawUnreads = Dictionary(uniqueKeysWithValues: unreads.map { (String($0.key), $0.value) })
        try RawCounters(reads: rawReads, unreads: rawUnreads).encode(to: encoder)
    }

    public func unreadCount(forFeedId feedId: Int) -> Int {
        max(0, unreads[feedId] ?? 0)
    }

    public func unreadCount(forCategoryId categoryId: Int, feeds: [RSSFeed]) -> Int {
        feeds
            .filter { $0.categoryId == categoryId }
            .reduce(0) { $0 + unreadCount(forFeedId: $1.id) }
    }

    public var totalUnread: Int {
        unreads.values.reduce(0) { $0 + max(0, $1) }
    }
}

public struct DiscoveredFeed: Codable, Identifiable, Hashable, Sendable {
    public var id: String { url }
    public let url: String
    public let title: String
    public let type: String

    public init(url: String, title: String, type: String) {
        self.url = url
        self.title = title
        self.type = type
    }
}

public struct MinifluxUser: Codable, Equatable, Sendable {
    public let id: Int
    public let username: String
    public let isAdmin: Bool

    public init(id: Int, username: String, isAdmin: Bool = false) {
        self.id = id
        self.username = username
        self.isAdmin = isAdmin
    }

    enum CodingKeys: String, CodingKey {
        case id
        case username
        case isAdmin = "is_admin"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        username = try container.decode(String.self, forKey: .username)
        isAdmin = try container.decodeIfPresent(Bool.self, forKey: .isAdmin) ?? false
    }
}

// MARK: - Navigation & Preferences

public enum StreamDestination: Hashable, Codable, Sendable {
    case today
    case readLater
    case all
    case category(id: Int, title: String)
    case feed(id: Int, title: String)

    public var title: String {
        switch self {
        case .today: "Today"
        case .readLater: "Read Later"
        case .all: "All"
        case .category(_, let title): title
        case .feed(_, let title): title
        }
    }

    public var feedId: Int? {
        if case .feed(let id, _) = self { return id }
        return nil
    }

    public var categoryId: Int? {
        if case .category(let id, _) = self { return id }
        return nil
    }
}

public enum FeedViewMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case titleOnly
    case magazine
    case cards
    case fullArticles

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .titleOnly: "Title-Only"
        case .magazine: "Magazine"
        case .cards: "Cards"
        case .fullArticles: "Full Articles"
        }
    }

    public var systemImage: String {
        switch self {
        case .titleOnly: "list.bullet"
        case .magazine: "list.bullet.rectangle"
        case .cards: "rectangle.grid.1x2"
        case .fullArticles: "doc.plaintext"
        }
    }
}

public enum ViewDensity: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case comfortable

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: "Compact"
        case .comfortable: "Comfortable"
        }
    }
}

public enum SortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case latest
    case topRanked
    case oldest

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .latest: "Latest"
        case .topRanked: "Top (AI Ranked)"
        case .oldest: "Oldest"
        }
    }

    public var apiDirection: String {
        switch self {
        case .latest, .topRanked: "desc"
        case .oldest: "asc"
        }
    }
}

public enum ScrollMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case pagedStack
    case smooth

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pagedStack: "Paged Stack"
        case .smooth: "Smooth Scroll"
        }
    }
}

public enum ClassicThemeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case light
    case dark
    case oledBlack
    case system

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .oledBlack: "OLED Black"
        case .system: "System"
        }
    }
}

public enum ReaderFontFamily: String, Codable, CaseIterable, Identifiable, Sendable {
    case sanFrancisco
    case newYork
    case georgia
    case palatino
    case avenir

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sanFrancisco: "San Francisco"
        case .newYork: "New York"
        case .georgia: "Georgia"
        case .palatino: "Palatino"
        case .avenir: "Avenir Next"
        }
    }
}

public enum LineSpacingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case comfortable
    case relaxed

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: "Tight"
        case .comfortable: "Balanced"
        case .relaxed: "Relaxed"
        }
    }

    public var lineSpacingPoints: Double {
        switch self {
        case .compact: 3.5
        case .comfortable: 6.5
        case .relaxed: 10.0
        }
    }
}

public enum SwipeActionType: String, Codable, CaseIterable, Identifiable, Sendable {
    case toggleRead
    case markPageRead
    case toggleSaveForLater
    case none

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .toggleRead: "Mark Read / Unread"
        case .markPageRead: "Mark Page as Read"
        case .toggleSaveForLater: "Save for Later"
        case .none: "Off"
        }
    }
}

public enum StartPageOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case today
    case all
    case readLater

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .today: "Today"
        case .all: "All"
        case .readLater: "Read Later"
        }
    }

    public var destination: StreamDestination {
        switch self {
        case .today: .today
        case .all: .all
        case .readLater: .readLater
        }
    }
}

public struct ReaderPreferences: Codable, Equatable, Sendable {
    public var scrollMode: ScrollMode
    public var defaultView: FeedViewMode
    public var density: ViewDensity
    public var sortOrder: SortOrder
    public var unreadOnly: Bool
    public var startPage: StartPageOption
    public var autoMarkReadOnPageFlip: Bool
    public var autoMarkReadOnScroll: Bool
    public var pullUpToMarkAllRead: Bool
    public var confirmMarkAllRead: Bool
    public var themeMode: ClassicThemeMode
    public var fontFamily: ReaderFontFamily
    public var fontSize: Double
    public var lineSpacing: LineSpacingMode
    public var swipeLeftShort: SwipeActionType
    public var swipeLeftLong: SwipeActionType
    public var swipeRight: SwipeActionType
    public var safariReaderMode: Bool
    public var autoFetchFullTextWhenShort: Bool
    public var dedupeEnabled: Bool
    public var hideYouTubeShorts: Bool
    public var hideSponsoredPosts: Bool
    public var aggregatedTopicCategoryIDs: Set<Int>
    public var groupStreamBySource: Bool
    public var perFeedViewOverrides: [Int: FeedViewMode]
    public var perFeedDirectBrowser: Set<Int>

    public init(
        scrollMode: ScrollMode = .pagedStack,
        defaultView: FeedViewMode = .magazine,
        density: ViewDensity = .compact,
        sortOrder: SortOrder = .latest,
        unreadOnly: Bool = true,
        startPage: StartPageOption = .today,
        autoMarkReadOnPageFlip: Bool = false,
        autoMarkReadOnScroll: Bool = false,
        pullUpToMarkAllRead: Bool = true,
        confirmMarkAllRead: Bool = false,
        themeMode: ClassicThemeMode = .dark,
        fontFamily: ReaderFontFamily = .sanFrancisco,
        fontSize: Double = 17.5,
        lineSpacing: LineSpacingMode = .comfortable,
        swipeLeftShort: SwipeActionType = .toggleRead,
        swipeLeftLong: SwipeActionType = .markPageRead,
        swipeRight: SwipeActionType = .toggleSaveForLater,
        safariReaderMode: Bool = false,
        autoFetchFullTextWhenShort: Bool = true,
        dedupeEnabled: Bool = true,
        hideYouTubeShorts: Bool = true,
        hideSponsoredPosts: Bool = true,
        aggregatedTopicCategoryIDs: Set<Int> = [],
        groupStreamBySource: Bool = true,
        perFeedViewOverrides: [Int: FeedViewMode] = [:],
        perFeedDirectBrowser: Set<Int> = []
    ) {
        self.scrollMode = scrollMode
        self.defaultView = defaultView
        self.density = density
        self.sortOrder = sortOrder
        self.unreadOnly = unreadOnly
        self.startPage = startPage
        self.autoMarkReadOnPageFlip = autoMarkReadOnPageFlip
        self.autoMarkReadOnScroll = autoMarkReadOnScroll
        self.pullUpToMarkAllRead = pullUpToMarkAllRead
        self.confirmMarkAllRead = confirmMarkAllRead
        self.themeMode = themeMode
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.swipeLeftShort = swipeLeftShort
        self.swipeLeftLong = swipeLeftLong
        self.swipeRight = swipeRight
        self.safariReaderMode = safariReaderMode
        self.autoFetchFullTextWhenShort = autoFetchFullTextWhenShort
        self.dedupeEnabled = dedupeEnabled
        self.hideYouTubeShorts = hideYouTubeShorts
        self.hideSponsoredPosts = hideSponsoredPosts
        self.aggregatedTopicCategoryIDs = aggregatedTopicCategoryIDs
        self.groupStreamBySource = groupStreamBySource
        self.perFeedViewOverrides = perFeedViewOverrides
        self.perFeedDirectBrowser = perFeedDirectBrowser
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scrollMode = try c.decodeIfPresent(ScrollMode.self, forKey: .scrollMode) ?? .pagedStack
        defaultView = try c.decodeIfPresent(FeedViewMode.self, forKey: .defaultView) ?? .magazine
        density = try c.decodeIfPresent(ViewDensity.self, forKey: .density) ?? .compact
        sortOrder = try c.decodeIfPresent(SortOrder.self, forKey: .sortOrder) ?? .latest
        unreadOnly = try c.decodeIfPresent(Bool.self, forKey: .unreadOnly) ?? true
        startPage = try c.decodeIfPresent(StartPageOption.self, forKey: .startPage) ?? .today
        autoMarkReadOnPageFlip = try c.decodeIfPresent(Bool.self, forKey: .autoMarkReadOnPageFlip) ?? false
        autoMarkReadOnScroll = try c.decodeIfPresent(Bool.self, forKey: .autoMarkReadOnScroll) ?? false
        pullUpToMarkAllRead = try c.decodeIfPresent(Bool.self, forKey: .pullUpToMarkAllRead) ?? true
        confirmMarkAllRead = try c.decodeIfPresent(Bool.self, forKey: .confirmMarkAllRead) ?? false
        themeMode = try c.decodeIfPresent(ClassicThemeMode.self, forKey: .themeMode) ?? .dark
        fontFamily = try c.decodeIfPresent(ReaderFontFamily.self, forKey: .fontFamily) ?? .sanFrancisco
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 17.5
        lineSpacing = try c.decodeIfPresent(LineSpacingMode.self, forKey: .lineSpacing) ?? .comfortable
        swipeLeftShort = try c.decodeIfPresent(SwipeActionType.self, forKey: .swipeLeftShort) ?? .toggleRead
        swipeLeftLong = try c.decodeIfPresent(SwipeActionType.self, forKey: .swipeLeftLong) ?? .markPageRead
        swipeRight = try c.decodeIfPresent(SwipeActionType.self, forKey: .swipeRight) ?? .toggleSaveForLater
        safariReaderMode = try c.decodeIfPresent(Bool.self, forKey: .safariReaderMode) ?? false
        autoFetchFullTextWhenShort = try c.decodeIfPresent(Bool.self, forKey: .autoFetchFullTextWhenShort) ?? true
        dedupeEnabled = try c.decodeIfPresent(Bool.self, forKey: .dedupeEnabled) ?? true
        hideYouTubeShorts = try c.decodeIfPresent(Bool.self, forKey: .hideYouTubeShorts) ?? true
        hideSponsoredPosts = try c.decodeIfPresent(Bool.self, forKey: .hideSponsoredPosts) ?? true
        aggregatedTopicCategoryIDs = try c.decodeIfPresent(Set<Int>.self, forKey: .aggregatedTopicCategoryIDs) ?? []
        groupStreamBySource = try c.decodeIfPresent(Bool.self, forKey: .groupStreamBySource) ?? true
        perFeedViewOverrides = try c.decodeIfPresent([Int: FeedViewMode].self, forKey: .perFeedViewOverrides) ?? [:]
        perFeedDirectBrowser = try c.decodeIfPresent(Set<Int>.self, forKey: .perFeedDirectBrowser) ?? []
    }

    public func effectiveView(for destination: StreamDestination) -> FeedViewMode {
        if let feedId = destination.feedId, let override = perFeedViewOverrides[feedId] {
            return override
        }
        return defaultView
    }
}

public enum AuthMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case apiKey
    case basic

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .apiKey: "API Key"
        case .basic: "Username & Password"
        }
    }
}

public struct ServerAccountConfig: Codable, Equatable, Sendable {
    public var provider: BackendProvider
    public var baseURLString: String
    public var authMethod: AuthMethod
    public var username: String
    public var userId: Int?
    public var aiServerURLString: String
    public var externalUserID: String?

    public init(
        provider: BackendProvider = .miniflux,
        baseURLString: String = "http://localhost:8195",
        authMethod: AuthMethod = .apiKey,
        username: String = "",
        userId: Int? = nil,
        aiServerURLString: String = "http://localhost:8196",
        externalUserID: String? = nil
    ) {
        self.provider = provider
        self.baseURLString = baseURLString
        self.authMethod = authMethod
        self.username = username
        self.userId = userId
        self.aiServerURLString = aiServerURLString
        self.externalUserID = externalUserID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decodeIfPresent(BackendProvider.self, forKey: .provider) ?? .miniflux
        baseURLString = try c.decodeIfPresent(String.self, forKey: .baseURLString) ?? "http://localhost:8195"
        authMethod = try c.decodeIfPresent(AuthMethod.self, forKey: .authMethod) ?? .apiKey
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        userId = try c.decodeIfPresent(Int.self, forKey: .userId)
        aiServerURLString = try c.decodeIfPresent(String.self, forKey: .aiServerURLString) ?? "http://localhost:8196"
        externalUserID = try c.decodeIfPresent(String.self, forKey: .externalUserID)
    }

    public var normalizedBaseURL: URL? {
        Self.normalizeURL(baseURLString)
    }

    public var normalizedAIServerURL: URL? {
        Self.normalizeURL(aiServerURLString)
    }

    private static func normalizeURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        return URL(string: trimmed)
    }
}
