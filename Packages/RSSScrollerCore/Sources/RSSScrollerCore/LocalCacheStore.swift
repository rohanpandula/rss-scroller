import Foundation

public enum PendingMutation: Codable, Equatable, Sendable {
    case setStatus(entryIDs: [Int], status: EntryStatus)
    case toggleBookmark(entryId: Int)
    case setBookmark(entryId: Int, starred: Bool)

    public var entryIDs: [Int] {
        switch self {
        case .setStatus(let ids, _): ids
        case .toggleBookmark(let id), .setBookmark(let id, _): [id]
        }
    }
}

public struct CachedSnapshot: Codable, Sendable {
    public var categories: [RSSCategory]
    public var feeds: [RSSFeed]
    public var counters: FeedCounters
    public var entriesByID: [Int: RSSEntry]
    public var lastSyncedAt: Date?

    public init(
        categories: [RSSCategory] = [],
        feeds: [RSSFeed] = [],
        counters: FeedCounters = FeedCounters(),
        entriesByID: [Int: RSSEntry] = [:],
        lastSyncedAt: Date? = nil
    ) {
        self.categories = categories
        self.feeds = feeds
        self.counters = counters
        self.entriesByID = entriesByID
        self.lastSyncedAt = lastSyncedAt
    }
}

public actor LocalCacheStore {
    private let baseDirectory: URL
    private let snapshotURL: URL
    private let mutationsURL: URL
    private let intelligenceURL: URL
    private let faviconsDirectory: URL

    public init(baseDirectory: URL? = nil) {
        let dir: URL
        if let baseDirectory {
            dir = baseDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            dir = caches.appendingPathComponent("RSSScrollerCache", isDirectory: true)
        }
        self.baseDirectory = dir
        self.snapshotURL = dir.appendingPathComponent("snapshot.json")
        self.mutationsURL = dir.appendingPathComponent("pending_mutations.json")
        self.intelligenceURL = dir.appendingPathComponent("intelligence_bundle.json")
        self.faviconsDirectory = dir.appendingPathComponent("favicons", isDirectory: true)
    }

    private func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: faviconsDirectory, withIntermediateDirectories: true)
    }

    public func loadSnapshot() -> CachedSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? MinifluxClient.makeDecoder().decode(CachedSnapshot.self, from: data)
    }

    public func saveSnapshot(_ snapshot: CachedSnapshot) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: snapshotURL, options: .atomic)
    }

    public func loadPendingMutations() -> [PendingMutation] {
        guard let data = try? Data(contentsOf: mutationsURL) else { return [] }
        return (try? JSONDecoder().decode([PendingMutation].self, from: data)) ?? []
    }

    public func enqueueMutation(_ mutation: PendingMutation) throws {
        var queue = loadPendingMutations()
        queue.append(mutation)
        try savePendingMutations(queue)
    }

    /// A replay may have suspended while another action was queued.
    public func acknowledge(_ mutation: PendingMutation) throws {
        var queue = loadPendingMutations()
        guard queue.first == mutation else { return }
        queue.removeFirst()
        try savePendingMutations(queue)
    }

    public func replacePendingMutations(_ mutations: [PendingMutation]) throws {
        try savePendingMutations(mutations)
    }

    private func savePendingMutations(_ mutations: [PendingMutation]) throws {
        try ensureDirectories()
        let data = try JSONEncoder().encode(mutations)
        try data.write(to: mutationsURL, options: .atomic)
    }

    public func loadFavicon(feedId: Int) -> Data? {
        let url = faviconsDirectory.appendingPathComponent("\(feedId).img")
        return try? Data(contentsOf: url)
    }

    public func saveFavicon(_ data: Data, feedId: Int) throws {
        try ensureDirectories()
        let url = faviconsDirectory.appendingPathComponent("\(feedId).img")
        try data.write(to: url, options: .atomic)
    }

    public func loadIntelligenceBundle() -> IntelligenceBundle? {
        guard let data = try? Data(contentsOf: intelligenceURL) else { return nil }
        return try? JSONDecoder().decode(IntelligenceBundle.self, from: data)
    }

    public func saveIntelligenceBundle(_ bundle: IntelligenceBundle) throws {
        try ensureDirectories()
        let data = try JSONEncoder().encode(bundle)
        try data.write(to: intelligenceURL, options: .atomic)
    }

    public func clearAll() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: baseDirectory.path) {
            try fm.removeItem(at: baseDirectory)
        }
    }
}
