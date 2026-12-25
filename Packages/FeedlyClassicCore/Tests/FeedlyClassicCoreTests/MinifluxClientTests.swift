import Foundation
import XCTest
@testable import FeedlyClassicCore

private final class MockTransport: HTTPTransport, @unchecked Sendable {
    var handler: (URLRequest) throws -> (Data, Int)
    var lastRequest: URLRequest?

    init(_ handler: @escaping (URLRequest) throws -> (Data, Int)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastRequest = request
        let (data, code) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: code,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}

final class MinifluxClientTests: XCTestCase {
    private let baseURL = URL(string: "http://localhost:8195")!

    func testAPIKeyHeaderAndMeDecoding() async throws {
        let transport = MockTransport { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "X-Auth-Token"), "secret-token")
            XCTAssertEqual(req.url?.path, "/v1/me")
            let json = #"{"id":1,"username":"rohan","is_admin":true}"#
            return (Data(json.utf8), 200)
        }
        let client = MinifluxClient(baseURL: baseURL, auth: .apiKey("secret-token"), transport: transport)
        let user = try await client.me()
        XCTAssertEqual(user, MinifluxUser(id: 1, username: "rohan", isAdmin: true))
    }

    func testBasicAuthHeader() async throws {
        let transport = MockTransport { req in
            let expected = "Basic " + Data("rohan:pw".utf8).base64EncodedString()
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), expected)
            return (Data(#"{"id":1,"username":"rohan","is_admin":true}"#.utf8), 200)
        }
        let client = MinifluxClient(baseURL: baseURL, auth: .basic(username: "rohan", password: "pw"), transport: transport)
        _ = try await client.me()
    }

    func testCountersDecodeStringKeys() async throws {
        let json = #"{"reads":{"1":12,"4":3},"unreads":{"1":5,"4":9}}"#
        let transport = MockTransport { _ in (Data(json.utf8), 200) }
        let client = MinifluxClient(baseURL: baseURL, auth: .apiKey("k"), transport: transport)
        let counters = try await client.feedCounters()
        XCTAssertEqual(counters.unreadCount(forFeedId: 1), 5)
        XCTAssertEqual(counters.unreadCount(forFeedId: 4), 9)
        XCTAssertEqual(counters.totalUnread, 14)
    }

    func testEntriesDecodeFractionalAndPlainRFC3339() async throws {
        let json = """
        {
          "total": 2,
          "entries": [
            {
              "id": 101,
              "feed_id": 7,
              "title": "Swift 6 Story",
              "url": "https://example.com/101",
              "author": "Rohan",
              "content": "<p>Hello world</p>",
              "published_at": "2026-12-25T10:15:30.123456Z",
              "created_at": "2026-12-25T10:16:00Z",
              "status": "unread",
              "starred": true,
              "reading_time": 4,
              "feed": {"id": 7, "title": "Example Blog", "site_url": "https://example.com", "category": {"id": 2, "title": "Tech"}}
            },
            {
              "id": 102,
              "feed_id": 7,
              "title": "Second Story",
              "url": "https://example.com/102",
              "content": "<p>Body</p>",
              "published_at": "2026-12-25T08:00:00-08:00",
              "status": "read",
              "starred": false,
              "reading_time": 2
            }
          ]
        }
        """
        let transport = MockTransport { req in
            XCTAssertEqual(req.url?.path, "/v1/categories/2/entries")
            XCTAssertTrue(req.url?.query?.contains("status=unread") == true)
            XCTAssertTrue(req.url?.query?.contains("direction=desc") == true)
            return (Data(json.utf8), 200)
        }
        let client = MinifluxClient(baseURL: baseURL, auth: .apiKey("k"), transport: transport)
        let resp = try await client.entries(destination: .category(id: 2, title: "Tech"), status: .unread, sort: .latest)
        XCTAssertEqual(resp.total, 2)
        XCTAssertEqual(resp.entries.count, 2)
        XCTAssertTrue(resp.entries[0].starred)
        XCTAssertEqual(resp.entries[0].sourceTitle, "Example Blog")
        XCTAssertEqual(resp.entries[1].status, .read)
    }

    func testIconBase64PrefixStripped() async throws {
        let payload = Data([0x89, 0x50, 0x4E, 0x47])
        let json = "{\"id\":3,\"mime_type\":\"image/png\",\"data\":\"image/png;base64,\(payload.base64EncodedString())\"}"
        let transport = MockTransport { _ in (Data(json.utf8), 200) }
        let client = MinifluxClient(baseURL: baseURL, auth: .apiKey("k"), transport: transport)
        let icon = try await client.feedIconData(feedId: 3)
        XCTAssertEqual(icon, payload)
    }

    func testBatchUpdateAndFetchContentAndDiscover() async throws {
        let transport = MockTransport { req in
            switch (req.httpMethod, req.url?.path) {
            case ("PUT", "/v1/entries"):
                let obj = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
                XCTAssertEqual(obj["entry_ids"] as? [Int], [1, 2, 3])
                XCTAssertEqual(obj["status"] as? String, "read")
                return (Data(), 204)
            case ("GET", "/v1/entries/55/fetch-content"):
                XCTAssertTrue(req.url?.query?.contains("update_content=true") == true)
                return (Data(#"{"content":"<p>Full article</p>"}"#.utf8), 200)
            case ("POST", "/v1/discover"):
                return (Data(#"[{"url":"https://a.com/rss","title":"A","type":"rss"}]"#.utf8), 200)
            default:
                return (Data(), 404)
            }
        }
        let client = MinifluxClient(baseURL: baseURL, auth: .apiKey("k"), transport: transport)
        try await client.updateEntriesStatus(ids: [1, 2, 3], status: .read)
        let full = try await client.fetchOriginalContent(entryId: 55, updateContent: true)
        XCTAssertEqual(full, "<p>Full article</p>")
        let found = try await client.discover(url: "https://a.com")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].url, "https://a.com/rss")
    }

    func testUnauthorizedErrorMapping() async {
        let transport = MockTransport { _ in (Data(), 401) }
        let client = MinifluxClient(baseURL: baseURL, auth: .apiKey("bad"), transport: transport)
        do {
            _ = try await client.me()
            XCTFail("Expected unauthorized error")
        } catch let err as MinifluxError {
            XCTAssertEqual(err, .unauthorized)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
