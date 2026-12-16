//
//  OpenVKTests.swift
//  OpenVK for iOS
//
//  Created by nika on 11.07.2026.
//

import XCTest
@testable import OpenVK

class OpenVKTests: XCTestCase {

    func testFeedMappingOwnWallPost() throws {
        let json = """
        {
          "items": [
            {
              "id": 100,
              "from_id": 2,
              "owner_id": 2,
              "date": 1700000000,
              "text": "свой пост",
              "post_source": {"type": "api", "platform": "iphone"},
              "likes": {"count": 5, "user_likes": 0},
              "comments": {"count": 1},
              "reposts": {"count": 0}
            }
          ],
          "profiles": [
            {"id": 2, "first_name": "Иван", "last_name": "Петров", "screen_name": "ivan", "photo_100": "https://example.com/i.png"}
          ],
          "groups": []
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(VKFeedResponse.self, from: json)
        let posts = FeedService.shared.mapVKFeed(response)

        XCTAssertEqual(posts.count, 1)
        let post = posts[0]
        XCTAssertEqual(post.author.uid, 2)
        XCTAssertEqual(post.ownerID, 2)
        XCTAssertNil(post.wallOwner)
        XCTAssertFalse(post.isOnAlienWall)
        XCTAssertEqual(post.platform, "iphone")
        XCTAssertEqual(post.timeAgo, OpenVKDateFormatter.formatRelative(Date(timeIntervalSince1970: 1700000000)))
    }

    func testFeedMappingAlienWallPost() throws {
        let json = """
        {
          "items": [
            {
              "id": 101,
              "from_id": 2,
              "owner_id": 3,
              "date": 1700000000,
              "text": "привет на чужой стене",
              "post_source": {"type": "api", "platform": "android"},
              "likes": 0,
              "comments": 0,
              "reposts": 0
            }
          ],
          "profiles": [
            {"id": 2, "first_name": "Иван", "last_name": "Петров", "screen_name": "ivan", "photo_100": "https://example.com/i.png"},
            {"id": 3, "first_name": "Мария", "last_name": "Смирнова", "screen_name": "maria", "photo_100": "https://example.com/m.png"}
          ],
          "groups": []
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(VKFeedResponse.self, from: json)
        let posts = FeedService.shared.mapVKFeed(response)

        XCTAssertEqual(posts.count, 1)
        let post = posts[0]
        XCTAssertEqual(post.author.uid, 2)
        XCTAssertEqual(post.author.displayName, "Иван Петров")
        XCTAssertEqual(post.ownerID, 3)
        XCTAssertEqual(post.wallOwner?.uid, 3)
        XCTAssertEqual(post.wallOwner?.displayName, "Мария Смирнова")
        XCTAssertTrue(post.isOnAlienWall)
        XCTAssertEqual(post.platform, "android")
    }

    func testFeedMappingGroupAuthorAndPlatformIcon() throws {
        let json = """
        {
          "items": [
            {
              "id": 102,
              "from_id": -5,
              "owner_id": -5,
              "date": 1700000000,
              "text": "пост от сообщества",
              "post_source": {"type": "api", "platform": "wphone"},
              "likes": 1,
              "comments": 0,
              "reposts": 0
            }
          ],
          "profiles": [],
          "groups": [
            {"id": 5, "name": "OpenVK", "screen_name": "openvk", "photo_100": "https://example.com/o.png"}
          ]
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(VKFeedResponse.self, from: json)
        let posts = FeedService.shared.mapVKFeed(response)

        XCTAssertEqual(posts.count, 1)
        let post = posts[0]
        XCTAssertEqual(post.author.uid, -5)
        XCTAssertEqual(post.author.isGroup, true)
        XCTAssertNil(post.wallOwner)
        XCTAssertEqual(post.platform, "wphone")
        XCTAssertEqual(PostPlatform(rawValue: "android")?.iconName, "phone.fill")
        XCTAssertEqual(PostPlatform(rawValue: "wphone")?.iconName, "ipad")
        XCTAssertEqual(PostPlatform(rawValue: "wphone")?.assetName, "wphone")
        XCTAssertEqual(PostPlatform(rawValue: "api")?.iconName, "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(PostPlatform(rawValue: "iphone")?.iconName, "applelogo")
        XCTAssertEqual(PostPlatform(rawValue: "web")?.iconName, "globe")
    }

    func testFeedMappingRepostPlatform() throws {
        let json = """
        {
          "items": [
            {
              "id": 103,
              "from_id": 2,
              "owner_id": 2,
              "date": 1700000000,
              "text": "репост",
              "post_source": {"type": "api", "platform": "android"},
              "copy_history": [
                {
                  "id": 7,
                  "from_id": 3,
                  "owner_id": 3,
                  "date": 1699999000,
                  "text": "оригинал",
                  "post_source": {"type": "api", "platform": "iphone"}
                }
              ]
            }
          ],
          "profiles": [
            {"id": 2, "first_name": "Иван", "last_name": "Петров", "screen_name": "ivan", "photo_100": "https://example.com/i.png"},
            {"id": 3, "first_name": "Мария", "last_name": "Смирнова", "screen_name": "maria", "photo_100": "https://example.com/m.png"}
          ],
          "groups": []
        }
        """.data(using: .utf8)!
        let response = try JSONDecoder().decode(VKFeedResponse.self, from: json)
        let posts = FeedService.shared.mapVKFeed(response)

        XCTAssertEqual(posts.count, 1)
        let post = posts[0]
        XCTAssertEqual(post.platform, "android")
        XCTAssertEqual(post.copyHistory.count, 1)
        XCTAssertEqual(post.copyHistory[0].platform, "iphone")
    }

    func testLastSeenPlatformMapping() throws {
        let json = """
        [
          {"id": 1, "first_name": "А", "last_name": "Б", "online": 1, "last_seen": {"time": 1700000000, "platform": 2}},
          {"id": 2, "first_name": "В", "last_name": "Г", "online": 1, "last_seen": {"time": 1700000000, "platform": 4}},
          {"id": 3, "first_name": "Д", "last_name": "Е", "online": 1, "last_seen": {"time": 1700000000, "platform": 7}},
          {"id": 4, "first_name": "Ж", "last_name": "З", "online": 1, "last_seen": {"time": 1700000000, "platform": 1}}
        ]
        """.data(using: .utf8)!
        let users = try JSONDecoder().decode([VKUserProfile].self, from: json)

        XCTAssertEqual(users[0].lastSeen?.platformName, "iphone")
        XCTAssertEqual(users[1].lastSeen?.platformName, "android")
        XCTAssertNil(users[2].lastSeen?.platformName)
        XCTAssertNil(users[3].lastSeen?.platformName)
    }

    private func offlineMessages(_ ids: ClosedRange<Int>) throws -> [ChatMessage] {
        try ids.map { id in
            let data = Data("{\"id\":\(id),\"from_id\":2,\"date\":1700000000,\"text\":\"message \(id)\"}".utf8)
            return ChatMessage(message: try JSONDecoder().decode(VKHistoryMessage.self, from: data), profiles: [])
        }
    }

    func testOfflineHistoryRestoresAroundAnUncachedAnchor() throws {
        let messages = try offlineMessages(1...100)
        let page = try XCTUnwrap(OfflineMessageHistory.page(messages: messages, offset: -20, count: 40, startMessageID: 50, reverse: false))
        XCTAssertEqual(page.messages.map(\.id), Array(31...70))
        XCTAssertEqual(page.count, 70)
    }

    func testOfflineHistoryStopsAtBothLocalBoundaries() throws {
        let messages = try offlineMessages(1...100)
        let older = try XCTUnwrap(OfflineMessageHistory.page(messages: messages, offset: 1, count: 40, startMessageID: 10, reverse: false))
        XCTAssertEqual(older.messages.map(\.id), Array(1...9))
        XCTAssertEqual(older.count, older.messages.count + 1)
        let newer = try XCTUnwrap(OfflineMessageHistory.page(messages: messages, offset: 1, count: 40, startMessageID: 90, reverse: true))
        XCTAssertEqual(newer.messages.map(\.id), Array(91...100))
        XCTAssertEqual(newer.count, newer.messages.count + 1)
        let end = try XCTUnwrap(OfflineMessageHistory.page(messages: messages, offset: 1, count: 40, startMessageID: 100, reverse: true))
        XCTAssertTrue(end.messages.isEmpty)
        XCTAssertEqual(end.count, 1)
    }

    func testOfflineHistoryDoesNotInventMissingAnchor() throws {
        let messages = try offlineMessages(1...10)
        XCTAssertNil(OfflineMessageHistory.page(messages: messages, offset: -20, count: 40, startMessageID: 500, reverse: false))
        let page = try XCTUnwrap(OfflineMessageHistory.page(messages: messages, offset: 0, count: 40, startMessageID: nil, reverse: false))
        XCTAssertEqual(page.messages.map(\.id), Array(1...10))
    }

    func testOfflineFallbackDoesNotHideAuthorizationErrors() {
        XCTAssertTrue(MessagesService.isConnectionFailure(APIError.transport(URLError(.notConnectedToInternet))))
        XCTAssertTrue(MessagesService.isConnectionFailure(APIError.http(503)))
        XCTAssertFalse(MessagesService.isConnectionFailure(APIError.vk(code: 5, message: "Expired token")))
        XCTAssertFalse(MessagesService.isConnectionFailure(APIError.vk(code: 15, message: "Access denied")))
        XCTAssertFalse(MessagesService.isConnectionFailure(APIError.http(403)))
    }

    func testLongPollConnectionTitles() {
        XCTAssertEqual(LongPollConnectionState.connecting.title, "Обновление…")
        XCTAssertEqual(LongPollConnectionState.offline.title, "Подключение…")
        XCTAssertEqual(LongPollConnectionState.connected.title, "Сообщения")
        XCTAssertNil(LongPollConnectionState.connected.chatSubtitle)
    }

    func testPerformanceExample() throws {
        self.measure {
        }
    }
}

final class IncomingFriendRequestsTests: XCTestCase {
    func testZeroPendingWithRejectedFollowers() async throws {
        let service = api { method, query, _ in
            switch method {
            case "account.getCounters":
                XCTAssertEqual(query["filter"], "friends")
                return ["response": ["friends": 0]]
            case "friends.getRequests":
                XCTAssertEqual(query["v"], "5.131")
                XCTAssertEqual(query["out"], "0")
                return ["response": ["count": 1, "items": [42]]]
            default:
                throw URLError(.unsupportedURL)
            }
        }
        let count = try await service.count()
        let requests = try await service.requests(expectedCount: count)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(requests.isEmpty)
    }

    func testHydratesIncomingIDAndKeepsRealMutualCount() async throws {
        let service = api { method, query, _ in
            switch method {
            case "friends.getRequests":
                return ["response": ["count": 1, "items": [["user_id": 42, "mutual": ["count": 3]]]]]
            case "users.get":
                XCTAssertEqual(query["user_ids"], "42")
                return ["response": [["id": 42, "first_name": "Test", "last_name": "User", "photo_100": "https://example.test/a", "friend_status": 2]]]
            default:
                throw URLError(.unsupportedURL)
            }
        }
        let requests = try await service.requests(expectedCount: 1)
        XCTAssertEqual(requests.map(\.id), [42])
        XCTAssertEqual(requests.first?.profile.firstName, "Test")
        XCTAssertEqual(requests.first?.profile.photo100, "https://example.test/a")
        XCTAssertEqual(requests.first?.mutualCount, 3)
    }

    func testAllPagesWithServerPageOffsets() async throws {
        let service = api { method, query, _ in
            guard method == "friends.getRequests", let offset = query["offset"] else { throw URLError(.unsupportedURL) }
            XCTAssertEqual(query["count"], "100")
            let range = offset == "0" ? (1...100) : (101...105)
            if offset != "0" { XCTAssertEqual(offset, "1") }
            let profiles: [[String: Any]] = range.map { ["id": $0, "first_name": "Synthetic", "friend_status": 2] }
            return ["response": ["count": 105, "items": profiles]]
        }
        let requests = try await service.requests(expectedCount: 105)
        XCTAssertEqual(requests.map(\.id), Array(1...105))
    }

    func testMismatchedPendingListAndMalformedResponseAreErrors() async throws {
        let service = api { _, _, _ in ["response": ["count": 2, "items": [41, 42]]] }
        do {
            _ = try await service.requests(expectedCount: 1)
            XCTFail("Expected mismatch")
        } catch IncomingFriendRequestsAPI.Failure.inconsistentList {
        }
        let malformed = api { _, _, _ in ["response": ["count": 0]] }
        do {
            _ = try await malformed.requests(expectedCount: 0)
            XCTFail("Expected decoding error")
        } catch APIError.decoding {
        }
    }

    func testAcceptAndDeclineUseWritesAndRequireIncomingStatus() async throws {
        let service = api { method, query, httpMethod in
            switch method {
            case "friends.areFriends":
                XCTAssertEqual(httpMethod, "GET")
                XCTAssertEqual(query["user_ids"], "42")
                return ["response": [["user_id": 42, "friend_status": 2]]]
            case "friends.add", "friends.delete":
                XCTAssertEqual(httpMethod, "POST")
                XCTAssertEqual(query["user_id"], "42")
                return method == "friends.add" ? ["response": 2] : ["response": ["success": 1, "in_request_deleted": 1]]
            default:
                throw URLError(.unsupportedURL)
            }
        }
        try await service.resolve(42, action: .accept)
        try await service.resolve(42, action: .decline)

        let alreadyFriend = api { method, _, _ in
            XCTAssertEqual(method, "friends.areFriends")
            return ["response": [["user_id": 42, "friend_status": 3]]]
        }
        do {
            try await alreadyFriend.resolve(42, action: .decline)
            XCTFail("Must not delete a confirmed friend")
        } catch IncomingFriendRequestsAPI.Failure.requestChanged {
        }
    }

    func testDeclineReportsServerRejection() async throws {
        let service = api { method, _, _ in
            if method == "friends.areFriends" { return ["response": [["user_id": 42, "friend_status": 2]]] }
            return ["error": ["error_code": 15, "error_msg": "No friend or friend request found"]]
        }
        do {
            try await service.resolve(42, action: .decline)
            XCTFail("Decline returned a server error")
        } catch IncomingFriendRequestsAPI.Failure.declineUnavailable {
        }
    }

    private func api(_ handler: @escaping RequestMock.Handler) -> IncomingFriendRequestsAPI {
        RequestMock.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RequestMock.self]
        let context = APIClient.AccountContext(baseURL: URL(string: "https://example.test/")!, token: "mock")
        return IncomingFriendRequestsAPI(client: APIClient(session: URLSession(configuration: configuration), accountContext: context))
    }
}

private final class RequestMock: URLProtocol {
    typealias Handler = (String, [String: String], String) throws -> [String: Any]
    static var handler: Handler?

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "example.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ?? []
            let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            let handler = try XCTUnwrap(Self.handler)
            let payload = try handler(url.lastPathComponent, query, request.httpMethod ?? "")
            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}
