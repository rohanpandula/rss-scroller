import Foundation

public enum BackendProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case miniflux
    case feedly
    case inoreader

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .miniflux: "Miniflux (Tower)"
        case .feedly: "Feedly"
        case .inoreader: "Inoreader"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .miniflux: "http://localhost:8195"
        case .feedly: "https://cloud.feedly.com"
        case .inoreader: "https://www.inoreader.com"
        }
    }
}

public struct BackendAccountInfo: Sendable, Equatable {
    public let userId: Int
    public let externalUserID: String
    public let username: String

    public init(userId: Int, externalUserID: String, username: String) {
        self.userId = userId
        self.externalUserID = externalUserID
        self.username = username
    }
}

public protocol FeedBackend: Sendable {
    func checkHealth() async throws -> Bool
    func verifyAccount() async throws -> BackendAccountInfo
    func categories() async throws -> [RSSCategory]
    func feeds() async throws -> [RSSFeed]
    func feedCounters() async throws -> FeedCounters
    func entries(
        destination: StreamDestination,
        status: EntryStatus?,
        starredOnly: Bool,
        sort: SortOrder,
        limit: Int,
        offset: Int,
        search: String?,
        publishedAfter: Date?,
        publishedBefore: Date?
    ) async throws -> EntryListResponse
    func updateEntriesStatus(ids: [Int], status: EntryStatus) async throws
    func toggleBookmark(entryId: Int) async throws
    func setBookmark(entryId: Int, starred: Bool) async throws
    func restoreEntryIDs(_ entries: [RSSEntry])
    func markAllAsRead(destination: StreamDestination, userId: Int, olderThan: Date?) async throws
    func refreshAllFeeds() async throws
    func feedIconData(feedId: Int) async throws -> Data?
    func createFeed(feedURL: String, categoryId: Int, crawler: Bool) async throws -> Int
    func deleteFeed(id: Int) async throws
    func fetchOriginalContent(entryId: Int, updateContent: Bool) async throws -> String
    func discover(url: String) async throws -> [DiscoveredFeed]
    func exportOPML() async throws -> String
    func importOPML(_ xmlData: Data) async throws
}

extension FeedBackend {
    public func restoreEntryIDs(_ entries: [RSSEntry]) {}
    public func setBookmark(entryId: Int, starred: Bool) async throws {
        try await toggleBookmark(entryId: entryId)
    }
}

private func requireStreamID(_ id: String?) throws -> String {
    guard let id, !id.isEmpty else { throw MinifluxError.network("Refresh feeds to load this stream.") }
    return id
}

private func matchingEntries(_ entries: [RSSEntry], search: String?) -> EntryListResponse {
    let query = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let matches = query.isEmpty ? entries : entries.filter {
        ($0.title + " " + $0.sourceTitle + " " + $0.snippet).localizedCaseInsensitiveContains(query)
    }
    return EntryListResponse(total: matches.count, entries: matches)
}

extension MinifluxClient: FeedBackend {
    public func verifyAccount() async throws -> BackendAccountInfo {
        let user = try await me()
        return BackendAccountInfo(userId: user.id, externalUserID: String(user.id), username: user.username)
    }
}

// MARK: - Feedly Cloud v3 Client

public final class FeedlyCloudClient: FeedBackend, @unchecked Sendable {
    public let baseURL: URL
    public let bearerToken: String
    private let transport: any HTTPTransport
    private let lock = NSLock()
    private var entryIDMap: [Int: String] = [:]
    private var savedIDs: Set<Int> = []

    public func restoreEntryIDs(_ entries: [RSSEntry]) {
        lock.withLock {
            for entry in entries {
                guard let raw = entry.providerEntryID else { continue }
                entryIDMap[entry.id] = raw
                if entry.starred { savedIDs.insert(entry.id) } else { savedIDs.remove(entry.id) }
            }
        }
    }
    private var feedIDMap: [Int: String] = [:]
    private var categoryIDMap: [Int: String] = [:]
    private var userID: String

    public init(baseURL: URL = URL(string: "https://cloud.feedly.com")!, bearerToken: String, userID: String = "", transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.userID = userID
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        self.transport = transport
    }

    private func stableIntID(_ raw: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for b in raw.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return Int(hash & 0x7FFF_FFFF)
    }

    private func request(path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        guard var comps = URLComponents(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw MinifluxError.invalidURL(path)
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw MinifluxError.invalidURL(path) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await transport.send(req)
        if resp.statusCode == 401 || resp.statusCode == 403 { throw MinifluxError.unauthorized }
        guard (200..<300).contains(resp.statusCode) else {
            throw MinifluxError.httpStatus(resp.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    public func checkHealth() async throws -> Bool {
        _ = try await verifyAccount()
        return true
    }

    public func verifyAccount() async throws -> BackendAccountInfo {
        let data = try await send(request(path: "/v3/profile"))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? String else {
            throw MinifluxError.decodingFailed("Invalid Feedly profile JSON")
        }
        let name = (obj["email"] as? String) ?? (obj["fullName"] as? String) ?? "feedly"
        lock.withLock { userID = id }
        return BackendAccountInfo(userId: stableIntID(id), externalUserID: id, username: name)
    }

    public func categories() async throws -> [RSSCategory] {
        let data = try await send(request(path: "/v3/categories"))
        let arr = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return arr.compactMap { obj in
            guard let rawId = obj["id"] as? String, let label = obj["label"] as? String else { return nil }
            let cid = stableIntID(rawId)
            lock.withLock { categoryIDMap[cid] = rawId }
            return RSSCategory(id: cid, title: label)
        }
    }

    public func feeds() async throws -> [RSSFeed] {
        let data = try await send(request(path: "/v3/subscriptions"))
        let arr = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return arr.compactMap { obj in
            guard let rawId = obj["id"] as? String, let title = obj["title"] as? String else { return nil }
            let fid = stableIntID(rawId)
            lock.withLock { feedIDMap[fid] = rawId }
            let cats = (obj["categories"] as? [[String: Any]]) ?? []
            let firstCat = cats.first
            let catRaw = (firstCat?["id"] as? String) ?? ""
            let catId = catRaw.isEmpty ? 0 : stableIntID(catRaw)
            if !catRaw.isEmpty { lock.withLock { categoryIDMap[catId] = catRaw } }
            let feedURL = rawId.hasPrefix("feed/") ? String(rawId.dropFirst(5)) : rawId
            return RSSFeed(
                id: fid,
                categoryId: catId,
                categoryTitle: firstCat?["label"] as? String,
                title: title,
                siteURL: (obj["website"] as? String) ?? "",
                feedURL: feedURL
            )
        }
    }

    public func feedCounters() async throws -> FeedCounters {
        let data = try await send(request(path: "/v3/markers/counts"))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let counts = obj["unreadcounts"] as? [[String: Any]] else {
            return FeedCounters()
        }
        var unreads: [Int: Int] = [:]
        for row in counts {
            guard let rawId = row["id"] as? String, rawId.hasPrefix("feed/"), let c = row["count"] as? Int else { continue }
            unreads[stableIntID(rawId)] = c
        }
        return FeedCounters(reads: [:], unreads: unreads)
    }

    public func entries(
        destination: StreamDestination,
        status: EntryStatus?,
        starredOnly: Bool,
        sort: SortOrder,
        limit: Int,
        offset: Int,
        search: String?,
        publishedAfter: Date?,
        publishedBefore: Date?
    ) async throws -> EntryListResponse {
        let uid = lock.withLock { userID }
        let streamId: String
        switch destination {
        case .feed(let fid, _):
            streamId = try requireStreamID(lock.withLock { feedIDMap[fid] })
        case .category(let cid, _):
            streamId = try requireStreamID(lock.withLock { categoryIDMap[cid] })
        case .readLater:
            streamId = "user/\(uid)/tag/global.saved"
        case .all, .today:
            streamId = "user/\(uid)/category/global.all"
        }
        var query: [URLQueryItem] = [
            URLQueryItem(name: "streamId", value: streamId),
            URLQueryItem(name: "count", value: String(min(limit, 100))),
            URLQueryItem(name: "ranked", value: sort == .oldest ? "oldest" : "newest")
        ]
        if status == .unread && !starredOnly && destination != .readLater {
            query.append(URLQueryItem(name: "unreadOnly", value: "true"))
        }
        if let publishedAfter {
            query.append(URLQueryItem(name: "newerThan", value: String(Int(publishedAfter.timeIntervalSince1970 * 1000))))
        }
        let data = try await send(request(path: "/v3/streams/contents", query: query))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else {
            return EntryListResponse(total: 0, entries: [])
        }
        var result: [RSSEntry] = []
        for item in items {
            guard let rawId = item["id"] as? String else { continue }
            let eid = stableIntID(rawId)
            let origin = item["origin"] as? [String: Any]
            let feedRaw = (origin?["streamId"] as? String) ?? ""
            let fid = stableIntID(feedRaw)
            lock.withLock { entryIDMap[eid] = rawId; feedIDMap[fid] = feedRaw }
            let html = ((item["content"] as? [String: Any])?["content"] as? String)
                ?? ((item["summary"] as? [String: Any])?["content"] as? String)
                ?? ""
            let altURL = ((item["alternate"] as? [[String: Any]])?.first?["href"] as? String) ?? ""
            let pubMs = (item["published"] as? Double) ?? 0
            let isUnread = (item["unread"] as? Bool) ?? true
            let tags = (item["tags"] as? [[String: Any]]) ?? []
            let starred = tags.contains { (($0["id"] as? String) ?? "").hasSuffix("global.saved") }
            result.append(
                RSSEntry(
                    id: eid,
                    feedId: fid,
                    title: (item["title"] as? String) ?? "Untitled",
                    url: altURL,
                    author: (item["author"] as? String) ?? "",
                    content: html,
                    publishedAt: Date(timeIntervalSince1970: pubMs / 1000.0),
                    status: isUnread ? .unread : .read,
                    starred: starred,
                    feed: EntryFeedRef(id: fid, title: (origin?["title"] as? String) ?? "Feed", siteURL: (origin?["htmlUrl"] as? String) ?? "")
                )
            )
            result[result.count - 1].providerEntryID = rawId
        }
        restoreEntryIDs(result)
        return matchingEntries(result, search: search)
    }

    public func updateEntriesStatus(ids: [Int], status: EntryStatus) async throws {
        let rawIDs = lock.withLock { ids.compactMap { entryIDMap[$0] } }
        guard rawIDs.count == ids.count else { throw MinifluxError.network("Refresh missing stories before syncing edits.") }
        guard !rawIDs.isEmpty else { return }
        let payload: [String: Any] = [
            "action": status == .read ? "markAsRead" : "keepUnread",
            "type": "entries",
            "entryIds": rawIDs
        ]
        _ = try await send(request(path: "/v3/markers", method: "POST", body: JSONSerialization.data(withJSONObject: payload)))
    }

    public func toggleBookmark(entryId: Int) async throws {
        try await setBookmark(entryId: entryId, starred: !lock.withLock { savedIDs.contains(entryId) })
    }

    public func setBookmark(entryId: Int, starred: Bool) async throws {
        guard let rawId = lock.withLock({ entryIDMap[entryId] }) else { throw MinifluxError.network("Refresh the story before syncing its bookmark.") }
        let uid = lock.withLock { userID }
        let payload: [String: Any] = [
            "action": starred ? "markAsSaved" : "markAsUnsaved",
            "type": "entries",
            "entryIds": [rawId],
            "tagIds": ["user/\(uid)/tag/global.saved"]
        ]
        _ = try await send(request(path: "/v3/markers", method: "POST", body: JSONSerialization.data(withJSONObject: payload)))
        lock.withLock {
            if starred { savedIDs.insert(entryId) } else { savedIDs.remove(entryId) }
        }
    }

    public func markAllAsRead(destination: StreamDestination, userId: Int, olderThan: Date?) async throws {
        guard destination != .today else { throw MinifluxError.network("Mark Today stories by entry ID.") }
        let uid = lock.withLock { userID }
        let streamId: String
        switch destination {
        case .feed(let fid, _): streamId = try requireStreamID(lock.withLock { feedIDMap[fid] })
        case .category(let cid, _): streamId = try requireStreamID(lock.withLock { categoryIDMap[cid] })
        case .all, .today: streamId = "user/\(uid)/category/global.all"
        case .readLater: return
        }
        let cutoffMs = Int((olderThan ?? Date()).timeIntervalSince1970 * 1000)
        let payload: [String: Any] = [
            "action": "markAsRead",
            "type": "feeds",
            "feedIds": [streamId],
            "asOf": cutoffMs
        ]
        _ = try await send(request(path: "/v3/markers", method: "POST", body: JSONSerialization.data(withJSONObject: payload)))
    }

    public func refreshAllFeeds() async throws {}
    public func feedIconData(feedId: Int) async throws -> Data? { nil }
    public func createFeed(feedURL: String, categoryId: Int, crawler: Bool) async throws -> Int {
        let rawCat = lock.withLock { categoryIDMap[categoryId] }
        var payload: [String: Any] = ["id": "feed/\(feedURL)"]
        if let rawCat { payload["categories"] = [["id": rawCat]] }
        _ = try await send(request(path: "/v3/subscriptions", method: "POST", body: JSONSerialization.data(withJSONObject: payload)))
        return stableIntID("feed/\(feedURL)")
    }
    public func deleteFeed(id: Int) async throws {
        let rawId = try requireStreamID(lock.withLock { feedIDMap[id] })
        let encoded = rawId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawId
        _ = try await send(request(path: "/v3/subscriptions/\(encoded)", method: "DELETE"))
    }
    public func fetchOriginalContent(entryId: Int, updateContent: Bool) async throws -> String { "" }
    public func discover(url: String) async throws -> [DiscoveredFeed] {
        guard let link = URL(string: url), let host = link.host, ["http", "https"].contains(link.scheme) else {
            throw MinifluxError.invalidURL(url)
        }
        return [DiscoveredFeed(url: url, title: host, type: "Direct URL")]
    }
    public func exportOPML() async throws -> String {
        let data = try await send(request(path: "/v3/opml"))
        return String(data: data, encoding: .utf8) ?? ""
    }
    public func importOPML(_ xmlData: Data) async throws {
        var req = try request(path: "/v3/opml", method: "POST", body: xmlData)
        req.setValue("text/xml", forHTTPHeaderField: "Content-Type")
        _ = try await send(req)
    }
}

// MARK: - Inoreader (Google Reader API) Client

public final class InoreaderClient: FeedBackend, @unchecked Sendable {
    public let baseURL: URL
    public let authHeader: String
    private let transport: any HTTPTransport
    private let lock = NSLock()
    private var entryIDMap: [Int: String] = [:]
    private var savedIDs: Set<Int> = []

    public func restoreEntryIDs(_ entries: [RSSEntry]) {
        lock.withLock {
            for entry in entries {
                guard let raw = entry.providerEntryID else { continue }
                entryIDMap[entry.id] = raw
                if entry.starred { savedIDs.insert(entry.id) } else { savedIDs.remove(entry.id) }
            }
        }
    }
    private var feedIDMap: [Int: String] = [:]
    private var categoryIDMap: [Int: String] = [:]

    public init(baseURL: URL = URL(string: "https://www.inoreader.com")!, bearerToken: String, transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.baseURL = baseURL
        self.authHeader = "Bearer \(bearerToken)"
        self.transport = transport
    }

    private func stableIntID(_ raw: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for b in raw.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return Int(hash & 0x7FFF_FFFF)
    }

    private func makeRequest(path: String, method: String = "GET", query: [URLQueryItem] = [], form: [String: String]? = nil) throws -> URLRequest {
        guard var comps = URLComponents(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw MinifluxError.invalidURL(path)
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw MinifluxError.invalidURL(path) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let form {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            let bodyStr = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
            req.httpBody = Data(bodyStr.utf8)
        }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await transport.send(req)
        if resp.statusCode == 401 || resp.statusCode == 403 { throw MinifluxError.unauthorized }
        guard (200..<300).contains(resp.statusCode) else {
            throw MinifluxError.httpStatus(resp.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    public func checkHealth() async throws -> Bool {
        _ = try await verifyAccount()
        return true
    }

    public func verifyAccount() async throws -> BackendAccountInfo {
        let data = try await send(makeRequest(path: "/reader/api/0/user-info"))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uid = obj["userId"] as? String else {
            throw MinifluxError.decodingFailed("Invalid Inoreader user-info JSON")
        }
        let name = (obj["userName"] as? String) ?? "inoreader"
        return BackendAccountInfo(userId: stableIntID(uid), externalUserID: uid, username: name)
    }

    public func categories() async throws -> [RSSCategory] {
        let data = try await send(makeRequest(path: "/reader/api/0/tag/list", query: [URLQueryItem(name: "output", value: "json")]))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tags = obj["tags"] as? [[String: Any]] else { return [] }
        return tags.compactMap { row in
            guard let rawId = row["id"] as? String, rawId.contains("/label/") else { return nil }
            let title = rawId.components(separatedBy: "/label/").last ?? rawId
            let cid = stableIntID(rawId)
            lock.withLock { categoryIDMap[cid] = rawId }
            return RSSCategory(id: cid, title: title)
        }
    }

    public func feeds() async throws -> [RSSFeed] {
        let data = try await send(makeRequest(path: "/reader/api/0/subscription/list", query: [URLQueryItem(name: "output", value: "json")]))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let subs = obj["subscriptions"] as? [[String: Any]] else { return [] }
        return subs.compactMap { row in
            guard let rawId = row["id"] as? String, let title = row["title"] as? String else { return nil }
            let fid = stableIntID(rawId)
            lock.withLock { feedIDMap[fid] = rawId }
            let firstCat = (row["categories"] as? [[String: Any]])?.first
            let catRaw = (firstCat?["id"] as? String) ?? ""
            let cid = catRaw.isEmpty ? 0 : stableIntID(catRaw)
            if !catRaw.isEmpty { lock.withLock { categoryIDMap[cid] = catRaw } }
            return RSSFeed(
                id: fid,
                categoryId: cid,
                categoryTitle: firstCat?["label"] as? String,
                title: title,
                siteURL: (row["htmlUrl"] as? String) ?? "",
                feedURL: (row["url"] as? String) ?? rawId.replacingOccurrences(of: "feed/", with: "")
            )
        }
    }

    public func feedCounters() async throws -> FeedCounters {
        let data = try await send(makeRequest(path: "/reader/api/0/unread-count", query: [URLQueryItem(name: "output", value: "json")]))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["unreadcounts"] as? [[String: Any]] else { return FeedCounters() }
        var unreads: [Int: Int] = [:]
        for row in rows {
            guard let rawId = row["id"] as? String, rawId.hasPrefix("feed/"), let c = row["count"] as? Int else { continue }
            unreads[stableIntID(rawId)] = c
        }
        return FeedCounters(reads: [:], unreads: unreads)
    }

    public func entries(
        destination: StreamDestination,
        status: EntryStatus?,
        starredOnly: Bool,
        sort: SortOrder,
        limit: Int,
        offset: Int,
        search: String?,
        publishedAfter: Date?,
        publishedBefore: Date?
    ) async throws -> EntryListResponse {
        let stream: String
        switch destination {
        case .feed(let fid, _): stream = try requireStreamID(lock.withLock { feedIDMap[fid] })
        case .category(let cid, _): stream = try requireStreamID(lock.withLock { categoryIDMap[cid] })
        case .readLater: stream = "user/-/state/com.google/starred"
        case .all, .today: stream = "user/-/state/com.google/reading-list"
        }
        let encoded = stream.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? stream
        var query = [
            URLQueryItem(name: "output", value: "json"),
            URLQueryItem(name: "n", value: String(min(limit, 100))),
            URLQueryItem(name: "r", value: sort == .oldest ? "o" : "d")
        ]
        if status == .unread && !starredOnly && destination != .readLater {
            query.append(URLQueryItem(name: "xt", value: "user/-/state/com.google/read"))
        }
        if let publishedAfter {
            query.append(URLQueryItem(name: "ot", value: String(Int(publishedAfter.timeIntervalSince1970))))
        }
        let data = try await send(makeRequest(path: "/reader/api/0/stream/contents/\(encoded)", query: query))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else {
            return EntryListResponse(total: 0, entries: [])
        }
        var out: [RSSEntry] = []
        for item in items {
            guard let rawId = item["id"] as? String else { continue }
            let eid = stableIntID(rawId)
            let origin = item["origin"] as? [String: Any]
            let feedRaw = (origin?["streamId"] as? String) ?? ""
            let fid = stableIntID(feedRaw)
            lock.withLock { entryIDMap[eid] = rawId; feedIDMap[fid] = feedRaw }
            let cats = (item["categories"] as? [String]) ?? []
            let isRead = cats.contains { $0.hasSuffix("/read") }
            let starred = cats.contains { $0.hasSuffix("/starred") }
            let html = ((item["summary"] as? [String: Any])?["content"] as? String) ?? ""
            let link = ((item["canonical"] as? [[String: Any]])?.first?["href"] as? String) ?? ""
            let pubSec = (item["published"] as? Double) ?? 0
            out.append(
                RSSEntry(
                    id: eid,
                    feedId: fid,
                    title: (item["title"] as? String) ?? "Untitled",
                    url: link,
                    author: (item["author"] as? String) ?? "",
                    content: html,
                    publishedAt: Date(timeIntervalSince1970: pubSec),
                    status: isRead ? .read : .unread,
                    starred: starred,
                    feed: EntryFeedRef(id: fid, title: (origin?["title"] as? String) ?? "Feed", siteURL: (origin?["htmlUrl"] as? String) ?? "")
                )
            )
            out[out.count - 1].providerEntryID = rawId
        }
        restoreEntryIDs(out)
        return matchingEntries(out, search: search)
    }

    public func updateEntriesStatus(ids: [Int], status: EntryStatus) async throws {
        let rawIDs = lock.withLock { ids.compactMap { entryIDMap[$0] } }
        guard rawIDs.count == ids.count else { throw MinifluxError.network("Refresh missing stories before syncing edits.") }
        for rid in rawIDs {
            let key = status == .read ? "a" : "r"
            _ = try await send(makeRequest(path: "/reader/api/0/edit-tag", method: "POST", form: ["i": rid, key: "user/-/state/com.google/read"]))
        }
    }

    public func toggleBookmark(entryId: Int) async throws {
        try await setBookmark(entryId: entryId, starred: !lock.withLock { savedIDs.contains(entryId) })
    }

    public func setBookmark(entryId: Int, starred: Bool) async throws {
        guard let rid = lock.withLock({ entryIDMap[entryId] }) else { throw MinifluxError.network("Refresh the story before syncing its bookmark.") }
        _ = try await send(makeRequest(path: "/reader/api/0/edit-tag", method: "POST", form: ["i": rid, starred ? "a" : "r": "user/-/state/com.google/starred"]))
        lock.withLock {
            if starred { savedIDs.insert(entryId) } else { savedIDs.remove(entryId) }
        }
    }

    public func markAllAsRead(destination: StreamDestination, userId: Int, olderThan: Date?) async throws {
        guard destination != .today else { throw MinifluxError.network("Mark Today stories by entry ID.") }
        let stream: String
        switch destination {
        case .feed(let fid, _): stream = try requireStreamID(lock.withLock { feedIDMap[fid] })
        case .category(let cid, _): stream = try requireStreamID(lock.withLock { categoryIDMap[cid] })
        case .all, .today: stream = "user/-/state/com.google/reading-list"
        case .readLater: return
        }
        let ts = String(Int((olderThan ?? Date()).timeIntervalSince1970 * 1_000_000))
        _ = try await send(makeRequest(path: "/reader/api/0/mark-all-as-read", method: "POST", form: ["s": stream, "ts": ts]))
    }

    public func refreshAllFeeds() async throws {}
    public func feedIconData(feedId: Int) async throws -> Data? { nil }
    public func createFeed(feedURL: String, categoryId: Int, crawler: Bool) async throws -> Int {
        _ = try await send(makeRequest(path: "/reader/api/0/subscription/quickadd", method: "POST", form: ["quickadd": feedURL]))
        return stableIntID("feed/\(feedURL)")
    }
    public func deleteFeed(id: Int) async throws {
        let rawId = try requireStreamID(lock.withLock { feedIDMap[id] })
        _ = try await send(makeRequest(path: "/reader/api/0/subscription/edit", method: "POST", form: ["ac": "unsubscribe", "s": rawId]))
    }
    public func fetchOriginalContent(entryId: Int, updateContent: Bool) async throws -> String { "" }
    public func discover(url: String) async throws -> [DiscoveredFeed] {
        guard let link = URL(string: url), let host = link.host, ["http", "https"].contains(link.scheme) else {
            throw MinifluxError.invalidURL(url)
        }
        return [DiscoveredFeed(url: url, title: host, type: "Direct URL")]
    }
    public func exportOPML() async throws -> String {
        let data = try await send(makeRequest(path: "/reader/api/0/subscription/export"))
        return String(data: data, encoding: .utf8) ?? ""
    }
    public func importOPML(_ xmlData: Data) async throws {
        var req = try makeRequest(path: "/reader/api/0/subscription/import", method: "POST")
        req.setValue("text/xml", forHTTPHeaderField: "Content-Type")
        req.httpBody = xmlData
        _ = try await send(req)
    }
}
