import Foundation

public enum MinifluxError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL(String)
    case unauthorized
    case httpStatus(Int, String)
    case decodingFailed(String)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            "Invalid server URL: \(raw)"
        case .unauthorized:
            "Authentication failed. Check your API key or credentials."
        case .httpStatus(let code, let message):
            message.isEmpty ? "Server returned HTTP \(code)." : "HTTP \(code): \(message)"
        case .decodingFailed(let detail):
            "Could not parse server response: \(detail)"
        case .network(let detail):
            detail
        }
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: config)
        }
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MinifluxError.network("Received non-HTTP response.")
            }
            return (data, http)
        } catch let err as MinifluxError {
            throw err
        } catch {
            throw MinifluxError.network(error.localizedDescription)
        }
    }
}

public enum MinifluxAuth: Sendable, Equatable {
    case apiKey(String)
    case basic(username: String, password: String)
}

public struct MinifluxClient: Sendable {
    public let baseURL: URL
    public let auth: MinifluxAuth
    private let transport: any HTTPTransport

    public init(
        baseURL: URL,
        auth: MinifluxAuth,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.baseURL = baseURL
        self.auth = auth
        self.transport = transport
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = MinifluxDateParser.parse(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unrecognized RFC3339 date: \(string)"
            )
        }
        return decoder
    }

    // MARK: - Health & User

    public func checkHealth() async throws -> Bool {
        let request = try makeRequest(path: "/healthcheck", method: "GET", authenticated: false)
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else { return false }
        let body = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return body.uppercased() == "OK" || response.statusCode == 200
    }

    public func me() async throws -> MinifluxUser {
        try await sendJSON(path: "/v1/me", method: "GET")
    }

    // MARK: - Categories

    public func categories() async throws -> [RSSCategory] {
        try await sendJSON(path: "/v1/categories", method: "GET")
    }

    public func createCategory(title: String) async throws -> RSSCategory {
        try await sendJSON(path: "/v1/categories", method: "POST", body: ["title": title])
    }

    public func updateCategory(id: Int, title: String) async throws -> RSSCategory {
        try await sendJSON(path: "/v1/categories/\(id)", method: "PUT", body: ["title": title])
    }

    public func deleteCategory(id: Int) async throws {
        _ = try await sendRaw(path: "/v1/categories/\(id)", method: "DELETE")
    }

    // MARK: - Feeds

    public func feeds() async throws -> [RSSFeed] {
        try await sendJSON(path: "/v1/feeds", method: "GET")
    }

    public func createFeed(feedURL: String, categoryId: Int, crawler: Bool = false) async throws -> Int {
        struct Payload: Encodable {
            let feed_url: String
            let category_id: Int
            let crawler: Bool
        }
        struct CreateResponse: Decodable {
            let feed_id: Int
        }
        let resp: CreateResponse = try await sendJSON(
            path: "/v1/feeds",
            method: "POST",
            body: Payload(feed_url: feedURL, category_id: categoryId, crawler: crawler)
        )
        return resp.feed_id
    }

    public func updateFeed(
        id: Int,
        title: String? = nil,
        categoryId: Int? = nil,
        crawler: Bool? = nil
    ) async throws -> RSSFeed {
        struct Payload: Encodable {
            let title: String?
            let category_id: Int?
            let crawler: Bool?
        }
        return try await sendJSON(
            path: "/v1/feeds/\(id)",
            method: "PUT",
            body: Payload(title: title, category_id: categoryId, crawler: crawler)
        )
    }

    public func deleteFeed(id: Int) async throws {
        _ = try await sendRaw(path: "/v1/feeds/\(id)", method: "DELETE")
    }

    public func refreshFeed(id: Int) async throws {
        _ = try await sendRaw(path: "/v1/feeds/\(id)/refresh", method: "PUT")
    }

    public func refreshAllFeeds() async throws {
        _ = try await sendRaw(path: "/v1/feeds/refresh", method: "PUT")
    }

    public func feedCounters() async throws -> FeedCounters {
        try await sendJSON(path: "/v1/feeds/counters", method: "GET")
    }

    public func feedIconData(feedId: Int) async throws -> Data? {
        struct IconResponse: Decodable {
            let data: String?
        }
        do {
            let response: IconResponse = try await sendJSON(path: "/v1/feeds/\(feedId)/icon", method: "GET")
            guard let raw = response.data, !raw.isEmpty else { return nil }
            let base64Part: String
            if let range = raw.range(of: ";base64,") {
                base64Part = String(raw[range.upperBound...])
            } else {
                base64Part = raw
            }
            return Data(base64Encoded: base64Part)
        } catch MinifluxError.httpStatus(404, _) {
            return nil
        }
    }

    // MARK: - Entries

    public func entries(
        destination: StreamDestination,
        status: EntryStatus? = nil,
        starredOnly: Bool = false,
        sort: SortOrder = .latest,
        limit: Int = 100,
        offset: Int = 0,
        search: String? = nil,
        publishedAfter: Date? = nil,
        publishedBefore: Date? = nil
    ) async throws -> EntryListResponse {
        let path: String
        switch destination {
        case .feed(let feedId, _):
            path = "/v1/feeds/\(feedId)/entries"
        case .category(let categoryId, _):
            path = "/v1/categories/\(categoryId)/entries"
        case .today, .readLater, .all:
            path = "/v1/entries"
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "order", value: "published_at"),
            URLQueryItem(name: "direction", value: sort.apiDirection),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        if let status {
            items.append(URLQueryItem(name: "status", value: status.rawValue))
        }
        if starredOnly || destination == .readLater {
            items.append(URLQueryItem(name: "starred", value: "true"))
        }
        if let search, !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "search", value: search.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if let publishedAfter {
            items.append(URLQueryItem(name: "published_after", value: String(Int(publishedAfter.timeIntervalSince1970))))
        }
        if let publishedBefore {
            items.append(URLQueryItem(name: "published_before", value: String(Int(publishedBefore.timeIntervalSince1970))))
        }

        return try await sendJSON(path: path, method: "GET", queryItems: items)
    }

    public func updateEntriesStatus(ids: [Int], status: EntryStatus) async throws {
        guard !ids.isEmpty else { return }
        struct Payload: Encodable {
            let entry_ids: [Int]
            let status: String
        }
        _ = try await sendRaw(
            path: "/v1/entries",
            method: "PUT",
            body: Payload(entry_ids: ids, status: status.rawValue)
        )
    }

    public func toggleBookmark(entryId: Int) async throws {
        _ = try await sendRaw(path: "/v1/entries/\(entryId)/bookmark", method: "PUT")
    }

    public func markAllAsRead(
        destination: StreamDestination,
        userId: Int,
        olderThan: Date? = nil
    ) async throws {
        guard destination != .today else { throw MinifluxError.network("Mark Today stories by entry ID.") }
        if let olderThan {
            var offset = 0
            var idsToMark: [Int] = []
            while true {
                let page = try await entries(
                    destination: destination,
                    status: .unread,
                    sort: .oldest,
                    limit: 200,
                    offset: offset,
                    publishedBefore: olderThan
                )
                let pageIDs = page.entries.map(\.id)
                idsToMark.append(contentsOf: pageIDs)
                if pageIDs.count < 200 || idsToMark.count >= page.total {
                    break
                }
                offset += pageIDs.count
            }
            if !idsToMark.isEmpty {
                try await updateEntriesStatus(ids: idsToMark, status: .read)
            }
            return
        }

        switch destination {
        case .feed(let feedId, _):
            _ = try await sendRaw(path: "/v1/feeds/\(feedId)/mark-all-as-read", method: "PUT")
        case .category(let categoryId, _):
            _ = try await sendRaw(path: "/v1/categories/\(categoryId)/mark-all-as-read", method: "PUT")
        case .all, .today:
            _ = try await sendRaw(path: "/v1/users/\(userId)/mark-all-as-read", method: "PUT")
        case .readLater:
            break
        }
    }

    public func fetchOriginalContent(entryId: Int, updateContent: Bool = true) async throws -> String {
        struct ContentResponse: Decodable {
            let content: String
        }
        let items = [URLQueryItem(name: "update_content", value: updateContent ? "true" : "false")]
        let resp: ContentResponse = try await sendJSON(
            path: "/v1/entries/\(entryId)/fetch-content",
            method: "GET",
            queryItems: items
        )
        return resp.content
    }

    // MARK: - Discovery & OPML

    public func discover(url: String) async throws -> [DiscoveredFeed] {
        try await sendJSON(path: "/v1/discover", method: "POST", body: ["url": url])
    }

    public func exportOPML() async throws -> String {
        let data = try await sendRaw(path: "/v1/export", method: "GET")
        guard let xml = String(data: data, encoding: .utf8) else {
            throw MinifluxError.decodingFailed("OPML payload was not valid UTF-8.")
        }
        return xml
    }

    public func importOPML(_ xmlData: Data) async throws {
        var request = try makeRequest(path: "/v1/import", method: "POST")
        request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = xmlData
        let (data, response) = try await transport.send(request)
        try validate(response: response, data: data)
    }

    // MARK: - Request Plumbing

    private func sendJSON<T: Decodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> T {
        let data = try await sendRaw(path: path, method: method, queryItems: queryItems)
        do {
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            throw MinifluxError.decodingFailed(error.localizedDescription)
        }
    }

    private func sendJSON<T: Decodable, B: Encodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        body: B
    ) async throws -> T {
        let data = try await sendRaw(path: path, method: method, queryItems: queryItems, body: body)
        do {
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            throw MinifluxError.decodingFailed(error.localizedDescription)
        }
    }

    private func sendRaw(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> Data {
        let request = try makeRequest(path: path, method: method, queryItems: queryItems)
        let (data, response) = try await transport.send(request)
        try validate(response: response, data: data)
        return data
    }

    private func sendRaw<B: Encodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        body: B
    ) async throws -> Data {
        var request = try makeRequest(path: path, method: method, queryItems: queryItems)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await transport.send(request)
        try validate(response: response, data: data)
        return data
    }

    private func makeRequest(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        authenticated: Bool = true
    ) throws -> URLRequest {
        var baseString = baseURL.absoluteString
        while baseString.hasSuffix("/") { baseString.removeLast() }
        let fullString = baseString + path
        guard var components = URLComponents(string: fullString) else {
            throw MinifluxError.invalidURL(fullString)
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw MinifluxError.invalidURL(fullString)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated {
            switch auth {
            case .apiKey(let token):
                request.setValue(token, forHTTPHeaderField: "X-Auth-Token")
            case .basic(let username, let password):
                let encoded = Data("\(username):\(password)".utf8).base64EncodedString()
                request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
            }
        }
        return request
    }

    private func validate(response: HTTPURLResponse, data: Data) throws {
        if response.statusCode == 401 || response.statusCode == 403 {
            throw MinifluxError.unauthorized
        }
        guard (200..<300).contains(response.statusCode) else {
            var message = ""
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errMsg = obj["error_message"] as? String {
                message = errMsg
            } else if let text = String(data: data, encoding: .utf8) {
                message = String(text.prefix(180))
            }
            throw MinifluxError.httpStatus(response.statusCode, message)
        }
    }
}

public enum MinifluxDateParser {
    public static func parse(_ string: String) -> Date? {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFrac.date(from: string) {
            return date
        }
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        if let date = isoPlain.date(from: string) {
            return date
        }
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX"
        if let date = fallback.date(from: string) {
            return date
        }
        return nil
    }
}
