//
//  AuthService.swift
//  OpenVK for iOS
//
//  Управление сессией пользователя.
//

import Foundation
import UIKit
import Combine
import OSLog

private let authLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "openvk", category: "AuthService")

extension Notification.Name {
    static let openvkAccountDidChange = Notification.Name("openvk.accountDidChange")
}

final class AuthService: ObservableObject {

    static let shared = AuthService()

    @Published private(set) var isAuthenticated: Bool = false
    var isAuthorized: Bool { isAuthenticated }
    @Published var requiresTwoFactor: Bool = false
    @Published private(set) var currentUser: User?
    @Published private(set) var accounts: [AuthAccount] = []

    @Published private(set) var friendRequests = IncomingFriendRequestsState() {
        didSet {
            if oldValue.count != friendRequests.count { updateAppIconBadge() }
        }
    }
    var friendsCount: Int { friendRequests.count ?? 0 }
    private var friendRequestTask: Task<Void, Never>?
    @Published var notificationsCount: Int = 0 {
        didSet { updateAppIconBadge() }
    }
    @Published var balanceVotes: Int = 0
    @Published var isBalanceLoading: Bool = false

    private(set) var token: String?
    private var pendingToken: String?

    private var emailDraft: String?
    private var passwordDraft: String?

    private let tokenKey = "openvk.token"

    init() {
        var loadedAccounts: [AuthAccount] = []
        if let data = UserDefaults.standard.data(forKey: "openvk.accounts"),
           let decoded = try? JSONDecoder().decode([AuthAccount].self, from: data) {
            loadedAccounts = decoded
        }

        if loadedAccounts.isEmpty,
           let storedToken = UserDefaults.standard.string(forKey: tokenKey),
           !storedToken.isEmpty {
            let userObj: User
            if let userData = UserDefaults.standard.data(forKey: "openvk.current_user"),
               let decodedUser = try? JSONDecoder().decode(User.self, from: userData) {
                userObj = decodedUser
            } else {
                userObj = .current
            }

            let legacyAccount = AuthAccount(
                user: userObj,
                token: storedToken,
                instanceOption: AppConfig.currentInstanceOption,
                customInstanceHost: AppConfig.customInstanceHost
            )
            loadedAccounts = [legacyAccount]
            if let encoded = try? JSONEncoder().encode(loadedAccounts) {
                UserDefaults.standard.set(encoded, forKey: "openvk.accounts")
            }
        }

        self.accounts = loadedAccounts

        if let activeToken = UserDefaults.standard.string(forKey: tokenKey), !activeToken.isEmpty {
            self.token = activeToken
            self.isAuthenticated = true

            if let activeAccount = loadedAccounts.first(where: { $0.token == activeToken }) {
                AppConfig.currentInstanceOption = activeAccount.instanceOption
                AppConfig.customInstanceHost = activeAccount.customInstanceHost
            }

            DispatchQueue.main.async {
                self.fetchCounters()
            }

            if let userData = UserDefaults.standard.data(forKey: "openvk.current_user"),
               let decodedUser = try? JSONDecoder().decode(User.self, from: userData) {
                self.currentUser = decodedUser
            } else {
                self.currentUser = .current
            }

        }
    }

    func signIn(email: String,
                password: String,
                completion: @escaping (Result<Void, AuthError>) -> Void) {
        requestToken(email: email, password: password, code: nil, completion: completion)
    }

    func verifyTwoFactor(code: String, completion: @escaping (Result<Void, AuthError>) -> Void) {
        guard let email = emailDraft, let password = passwordDraft else {
            completion(.failure(.invalidCredentials))
            return
        }
        requestToken(email: email, password: password, code: code, completion: completion)
    }

    func changeCurrentUser(to user: User) {
        if let targetAccount = accounts.first(where: { $0.user.username == user.username }) {
            switchToAccount(targetAccount)
        }
    }

    func switchToAccount(_ account: AuthAccount) {
        resetFriendRequests()
        AppConfig.currentInstanceOption = account.instanceOption
        AppConfig.customInstanceHost = account.customInstanceHost

        self.token = account.token
        self.currentUser = account.user

        UserDefaults.standard.set(account.token, forKey: tokenKey)
        if let encoded = try? JSONEncoder().encode(account.user) {
            UserDefaults.standard.set(encoded, forKey: "openvk.current_user")
        }

        self.isAuthenticated = true
        self.requiresTwoFactor = false

        CacheService.shared.clearAll()
        NotificationCenter.default.post(name: .openvkAccountDidChange, object: nil)

        fetchCounters()
        AvatarRefreshService.shared.start()
    }

    func removeAccount(byUsername username: String) {
        let isActive = (currentUser?.username == username)

        accounts.removeAll { $0.user.username == username }
        saveAccounts()

        if isActive {
            if let nextAccount = accounts.first {
                switchToAccount(nextAccount)
            } else {
                signOutAll()
            }
        }
    }

    func signOutAll() {
        resetFriendRequests()
        token = nil
        pendingToken = nil
        currentUser = nil
        isAuthenticated = false
        requiresTwoFactor = false
        emailDraft = nil
        passwordDraft = nil
        accounts = []

        UserDefaults.standard.removeObject(forKey: tokenKey)
        UserDefaults.standard.removeObject(forKey: "openvk.current_user")
        UserDefaults.standard.removeObject(forKey: "openvk.accounts")

        CacheService.shared.clearAll()
        NotificationCenter.default.post(name: .openvkAccountDidChange, object: nil)
    }

    func signOut() {
        if let activeUsername = currentUser?.username {
            removeAccount(byUsername: activeUsername)
        } else {
            signOutAll()
        }
    }

    func fetchCounters() {
        guard isAuthenticated else { return }

        Task { await refreshFriendRequests() }
        APIClient.shared.call(
            method: "account.getCounters",
            parameters: ["filter": "notifications"],
            httpMethod: "GET",
            as: VKCountersResponse.self
        ) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let response):
                    self?.notificationsCount = response.notifications ?? 0
                case .failure(let error):
                    print("Failed to fetch counters: \(error.localizedDescription)")
                }
            }
        }
    }

    private var requestAccount: APIClient.AccountContext? {
        guard isAuthenticated, let token else { return nil }
        return APIClient.AccountContext(baseURL: AppConfig.apiBaseURL, token: token)
    }

    private func resetFriendRequests() {
        friendRequestTask?.cancel()
        friendRequestTask = nil
        friendRequests = IncomingFriendRequestsState()
    }

    @MainActor
    func refreshFriendRequests() async {
        if let friendRequestTask {
            await friendRequestTask.value
            return
        }
        guard let account = requestAccount, friendRequests.actingOn == nil else { return }
        let service = IncomingFriendRequestsAPI(client: APIClient(accountContext: account))
        let task = Task { await loadFriendRequests(using: service, account: account) }
        friendRequestTask = task
        await task.value
        if !task.isCancelled { friendRequestTask = nil }
    }

    @MainActor
    func resolveFriendRequest(_ id: Int, action: FriendRequestAction) async throws {
        if let friendRequestTask { await friendRequestTask.value }
        guard let account = requestAccount, friendRequests.actingOn == nil,
              friendRequests.rows?.contains(where: { $0.id == id }) == true else { return }
        let service = IncomingFriendRequestsAPI(client: APIClient(accountContext: account))
        friendRequests.actingOn = id
        defer {
            if requestAccount == account { friendRequests.actingOn = nil }
        }
        try await service.resolve(id, action: action)
        guard requestAccount == account else { return }
        friendRequests.rows?.removeAll { $0.id == id }
        if let count = friendRequests.count, count > 0 { friendRequests.count = count - 1 }
        await loadFriendRequests(using: service, account: account)
    }

    @MainActor
    func mutualFriendsCount(with id: Int, for ownerID: Int) async -> Int? {
        guard currentUser?.uid == ownerID, let account = requestAccount else { return nil }
        let service = IncomingFriendRequestsAPI(client: APIClient(accountContext: account))
        let count = try? await service.mutualCount(with: id)
        return requestAccount == account ? count : nil
    }

    @MainActor
    private func loadFriendRequests(using service: IncomingFriendRequestsAPI, account: APIClient.AccountContext) async {
        friendRequests.isLoading = true
        friendRequests.error = nil
        defer {
            if requestAccount == account && !Task.isCancelled { friendRequests.isLoading = false }
        }
        do {
            let count = try await service.count()
            guard requestAccount == account, !Task.isCancelled else { return }
            do {
                let rows = try await service.requests(expectedCount: count)
                guard requestAccount == account, !Task.isCancelled else { return }
                friendRequests.count = count
                friendRequests.rows = rows
            } catch {
                guard requestAccount == account, !Task.isCancelled else { return }
                friendRequests.count = count
                friendRequests.rows = nil
                throw error
            }
        } catch {
            guard requestAccount == account, !Task.isCancelled else { return }
            friendRequests.error = error.localizedDescription
        }
    }

    func fetchBalance() {
        guard isAuthenticated else { return }
        isBalanceLoading = true

        APIClient.shared.call(
            method: "account.getBalance",
            parameters: [:],
            httpMethod: "GET",
            as: VKBalanceResponse.self
        ) { [weak self] result in
            DispatchQueue.main.async {
                self?.isBalanceLoading = false
                switch result {
                case .success(let response):
                    self?.balanceVotes = response.votes
                case .failure(let error):
                    print("Failed to fetch balance: \(error.localizedDescription)")
                }
            }
        }
    }

    func updateAppIconBadge() {
        let showNotifications = UserDefaults.standard.object(forKey: "badge_notify") as? Bool ?? true
        let showFriends = UserDefaults.standard.object(forKey: "badge_friend") as? Bool ?? true

        var totalBadge = 0
        if showNotifications { totalBadge += notificationsCount }
        if showFriends { totalBadge += friendsCount }

        UIApplication.shared.applicationIconBadgeNumber = totalBadge
    }

    func updateCurrentUserIfNeeded(_ user: User) {
        guard let currentUser, currentUser.uid == user.uid else { return }

        self.currentUser = user
        if let encoded = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(encoded, forKey: "openvk.current_user")
        }
        updateAccountUser(user)
    }

    func refreshCurrentUser() {
        guard isAuthenticated, let token else { return }

        fetchUserProfile(token: token) { [weak self] result in
            guard let self else { return }
            guard case .success(let user) = result else { return }

            let apply: () -> Void = { [weak self] in
                guard let self,
                      self.token == token,
                      (self.currentUser?.uid == user.uid || self.currentUser?.uid == nil || self.currentUser?.username == "user") else { return }
                self.currentUser = user
                if let encoded = try? JSONEncoder().encode(user) {
                    UserDefaults.standard.set(encoded, forKey: "openvk.current_user")
                }
                self.updateAccountUser(user)
            }

            guard let avatarURL = user.avatarURL else {
                DispatchQueue.main.async(execute: apply)
                return
            }

            ImageCache.shared.load(avatarURL, maximumAge: 5 * 60, forceRefresh: true) { _ in
                apply()
            }
        }
    }

    private func saveAccounts() {
        if let encoded = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(encoded, forKey: "openvk.accounts")
        }
    }

    private func updateAccountUser(_ user: User) {
        if let idx = accounts.firstIndex(where: { $0.user.username == user.username }) {
            let currentAccount = accounts[idx]
            accounts[idx] = AuthAccount(
                user: user,
                token: currentAccount.token,
                instanceOption: currentAccount.instanceOption,
                customInstanceHost: currentAccount.customInstanceHost
            )
            saveAccounts()
        }
    }

    private func requestToken(email: String,
                              password: String,
                              code: String?,
                              completion: @escaping (Result<Void, AuthError>) -> Void) {
        let host = AppConfig.currentHost
        var raw = host
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "https://" + raw
        }
        if !raw.hasSuffix("/") { raw += "/" }

        var queryItems = [
            URLQueryItem(name: "username", value: email),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "grant_type", value: "password"),
            URLQueryItem(name: "client_name", value: "openvk_ios")
        ]
        if let code = code {
            queryItems.append(URLQueryItem(name: "code", value: code))
        }

        var urlComponents = URLComponents(string: raw + "token")!
        urlComponents.queryItems = queryItems

        var request = URLRequest(url: urlComponents.url!)
        request.httpMethod = "POST"
        request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")

        var formComponents = URLComponents()
        formComponents.queryItems = queryItems
        if let percentEncodedQuery = formComponents.percentEncodedQuery {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = percentEncodedQuery.data(using: .utf8)
        }

#if DEBUG
        let maskedURL = urlComponents.url!.absoluteString.replacingOccurrences(of: password, with: "***")
        let maskedBody = request.httpBody.flatMap { String(data: $0, encoding: .utf8)?.replacingOccurrences(of: password, with: "***") } ?? "nil"
        os_log("[Token Request] %{public}@ %{public}@ body: %{public}@", log: authLog, type: .debug, request.httpMethod ?? "POST", maskedURL, maskedBody)
#endif

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }

            let failOnMain: (AuthError) -> Void = { err in
                DispatchQueue.main.async { completion(.failure(err)) }
            }

            if error != nil { failOnMain(.network); return }

            guard let http = response as? HTTPURLResponse else { failOnMain(.network); return }
            guard let data = data else { failOnMain(.network); return }

            if let errJSON = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let errorStr = errJSON["error"] as? String

                if errorStr == "need_validation" {
                    if code == nil {
                        DispatchQueue.main.async {
                            self.emailDraft = email
                            self.passwordDraft = password
                            self.requiresTwoFactor = true
                            completion(.success(()))
                        }
                        return
                    } else {
                        failOnMain(.invalidCredentials)
                        return
                    }
                }
            }

            guard (200..<300).contains(http.statusCode) else {
                failOnMain(.invalidCredentials)
                return
            }

            struct TokenResponse: Decodable {
                let access_token: String
                let user_id: Int
            }

            do {
                let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
                let tokenToSave = decoded.access_token

                self.fetchUserProfile(token: tokenToSave) { userResult in
                    DispatchQueue.main.async {
                        switch userResult {
                        case .success(let user):
                            self.token = tokenToSave
                            UserDefaults.standard.set(tokenToSave, forKey: self.tokenKey)

                            if let encoded = try? JSONEncoder().encode(user) {
                                UserDefaults.standard.set(encoded, forKey: "openvk.current_user")
                            }

                            let newAccount = AuthAccount(
                                user: user,
                                token: tokenToSave,
                                instanceOption: AppConfig.currentInstanceOption,
                                customInstanceHost: AppConfig.customInstanceHost
                            )
                            self.accounts.removeAll { $0.user.username == user.username }
                            self.accounts.append(newAccount)
                            self.saveAccounts()

                            self.currentUser = user
                            self.requiresTwoFactor = false
                            self.isAuthenticated = true
                            self.emailDraft = nil
                            self.passwordDraft = nil
                            self.resetFriendRequests()
                            self.fetchCounters()
                            NotificationCenter.default.post(name: .openvkAccountDidChange, object: nil)
                            completion(.success(()))
                        case .failure:
                            completion(.failure(.network))
                        }
                    }
                }
            } catch {
                failOnMain(.invalidCredentials)
            }
        }.resume()
    }

    private func fetchUserProfile(token: String, completion: @escaping (Result<User, Error>) -> Void) {
        let host = AppConfig.currentHost
        var raw = host
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "https://" + raw
        }
        if !raw.hasSuffix("/") { raw += "/" }

        var components = URLComponents(string: raw + "method/users.get")!
        components.queryItems = [
            URLQueryItem(name: "v", value: "5.131"),
            URLQueryItem(name: "access_token", value: token),
            URLQueryItem(name: "fields", value: "photo_100,photo_200,city,online,verified,screen_name"),
            URLQueryItem(name: "ovk_cache_bust", value: UUID().uuidString)
        ]

        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let data = data else {
                completion(.failure(URLError(.cannotDecodeContentData)))
                return
            }

            struct VKCity: Decodable {
                let id: Int?
                let title: String?

                init(from decoder: Decoder) throws {
                    if let container = try? decoder.container(keyedBy: CodingKeys.self) {
                        id = try? container.decode(Int.self, forKey: .id)
                        title = try? container.decode(String.self, forKey: .title)
                    } else if let stringValue = try? decoder.singleValueContainer().decode(String.self) {
                        id = nil
                        title = stringValue
                    } else {
                        id = nil
                        title = nil
                    }
                }

                enum CodingKeys: String, CodingKey {
                    case id, title
                }
            }

            struct VKUserResponse: Decodable {
                let id: Int
                let first_name: String
                let last_name: String
                let screen_name: String?
                let photo_100: String?
                let photo_200: String?
                let city: VKCity?
                let online: Int?
                let verified: Int?
            }

            struct VKResponseWrapper: Decodable {
                let response: [VKUserResponse]?
            }

            do {
                let decoded = try JSONDecoder().decode(VKResponseWrapper.self, from: data)
                if let vkUser = decoded.response?.first {
                    let user = User(
                        uid: vkUser.id,
                        username: vkUser.screen_name ?? "id\(vkUser.id)",
                        displayName: "\(vkUser.first_name) \(vkUser.last_name)".trimmingCharacters(in: .whitespaces),
                        avatarURL: (vkUser.photo_200 ?? vkUser.photo_100).flatMap { URL(string: $0) },
                        city: vkUser.city?.title,
                        isOnline: vkUser.online == 1,
                        lastSeen: nil,
                        isOfficial: vkUser.verified == 1
                    )
                    completion(.success(user))
                } else {
                    completion(.failure(URLError(.cannotParseResponse)))
                }
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }
}


struct IncomingFriendRequestsState {
    var count: Int?
    var rows: [IncomingFriendRequest]?
    var error: String?
    var isLoading = false
    var actingOn: Int?
}

struct IncomingFriendRequest: Identifiable {
    let profile: VKUserProfile
    let mutualCount: Int?

    var id: Int { profile.id }
}

enum FriendRequestAction {
    case accept
    case decline
}

struct IncomingFriendRequestsAPI {
    private struct MutualFriends: Decodable {
        let commonCount: Int?
        let commonFriends: [Int]?
    }

    private struct RequestItem: Decodable {
        let id: Int
        let profile: VKUserProfile?
        let mutualCount: Int?

        private enum CodingKeys: String, CodingKey { case id, userId, uid, mutual }
        private struct Mutual: Decodable { let count: Int }

        init(from decoder: Decoder) throws {
            if let id = try? decoder.singleValueContainer().decode(Int.self) {
                self.id = id
                profile = nil
                mutualCount = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let id = try container.decodeIfPresent(Int.self, forKey: .id) {
                self.id = id
            } else if let id = try container.decodeIfPresent(Int.self, forKey: .userId) {
                self.id = id
            } else {
                id = try container.decode(Int.self, forKey: .uid)
            }
            profile = try? VKUserProfile(from: decoder)
            mutualCount = (try? container.decode(Mutual.self, forKey: .mutual))?.count
        }
    }

    private struct RequestPage: Decodable {
        let count: Int
        let items: [RequestItem]
    }

    private struct Relationship: Decodable {
        let userId: Int
        let friendStatus: Int
    }

    private struct MutationResponse: Decodable {
        let code: Int
        let incomingRequestDeleted: Bool?

        private enum CodingKeys: String, CodingKey { case success, inRequestDeleted }

        init(from decoder: Decoder) throws {
            if let code = try? decoder.singleValueContainer().decode(Int.self) {
                self.code = code
                incomingRequestDeleted = nil
            } else {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                code = try container.decode(Int.self, forKey: .success)
                incomingRequestDeleted = try container.decodeIfPresent(Int.self, forKey: .inRequestDeleted).map { $0 == 1 }
            }
        }
    }

    enum Failure: LocalizedError {
        case inconsistentList
        case requestChanged
        case declineUnavailable

        var errorDescription: String? {
            switch self {
            case .inconsistentList: return "Сервер вернул список подписчиков, который не совпадает с числом входящих заявок."
            case .requestChanged: return "Заявка изменилась на сервере. Обновите список."
            case .declineUnavailable: return "Сервер не поддерживает отклонение этой заявки через API. Откройте заявки на сайте."
            }
        }
    }

    let client: APIClientProtocol
    private let fields = "first_name,last_name,screen_name,photo_100,photo_200,friend_status"
    private let pageSize = 100

    func count() async throws -> Int {
        let counters = try await client.call(method: "account.getCounters", parameters: ["filter": "friends"], httpMethod: "GET", as: VKCountersResponse.self)
        guard let count = counters.friends, count >= 0 else { throw APIError.invalidResponse }
        return count
    }

    func requests(expectedCount: Int) async throws -> [IncomingFriendRequest] {
        let first = try await requestPage(offset: 0)
        guard first.count >= expectedCount, first.count >= first.items.count else { throw Failure.inconsistentList }
        // OpenVK's followers endpoint also includes rejected requests. The server's
        // pending counter can confirm an empty list even when followers remain.
        guard expectedCount > 0 else { return [] }
        guard first.count == expectedCount, !first.items.isEmpty else { throw Failure.inconsistentList }

        var items = first.items
        var ids = Set(items.map(\.id))
        var pageNumber = 1
        var usesItemOffset = false
        while items.count < expectedCount {
            try Task.checkCancellation()
            var page = try await requestPage(offset: usesItemOffset ? items.count : pageNumber)
            if !usesItemOffset && page.items.contains(where: { ids.contains($0.id) }) {
                usesItemOffset = true
                page = try await requestPage(offset: items.count)
            }
            guard page.count == expectedCount, !page.items.isEmpty else { throw Failure.inconsistentList }
            for item in page.items {
                guard ids.insert(item.id).inserted else { throw Failure.inconsistentList }
                items.append(item)
            }
            pageNumber += 1
        }
        guard items.count == expectedCount, ids.count == expectedCount else { throw Failure.inconsistentList }

        var profiles: [Int: VKUserProfile] = [:]
        for item in items {
            if let profile = item.profile, hasName(profile) { profiles[item.id] = profile }
        }
        let missing = items.filter { profiles[$0.id] == nil }.map { String($0.id) }
        for offset in stride(from: 0, to: missing.count, by: pageSize) {
            try Task.checkCancellation()
            let batch = missing[offset..<min(offset + pageSize, missing.count)].joined(separator: ",")
            let result = try await client.call(method: "users.get", parameters: ["user_ids": batch, "fields": fields], httpMethod: "GET", as: [VKUserProfile].self)
            for profile in result where hasName(profile) { profiles[profile.id] = profile }
        }
        return try items.map { item in
            guard let profile = profiles[item.id], profile.friendStatus == nil || profile.friendStatus == 2 else {
                throw Failure.inconsistentList
            }
            return IncomingFriendRequest(profile: profile, mutualCount: item.mutualCount)
        }
    }

    private func requestPage(offset: Int) async throws -> RequestPage {
        try await client.call(method: "friends.getRequests", parameters: [
            "out": "0", "suggested": "0", "extended": "1", "need_mutual": "1", "fields": fields,
            "offset": String(offset), "count": String(pageSize)
        ], httpMethod: "GET", as: RequestPage.self)
    }

    private func hasName(_ profile: VKUserProfile) -> Bool {
        [profile.firstName, profile.lastName].compactMap { $0 }.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func mutualCount(with id: Int) async throws -> Int? {
        let result = try await client.call(method: "friends.getMutual", parameters: [
            "target_uid": String(id), "need_common_count": "1"
        ], httpMethod: "GET", as: MutualFriends.self)
        return result.commonCount ?? result.commonFriends?.count
    }

    func resolve(_ id: Int, action: FriendRequestAction) async throws {
        let relationships = try await client.call(method: "friends.areFriends", parameters: ["user_ids": String(id)], httpMethod: "GET", as: [Relationship].self)
        guard relationships.first(where: { $0.userId == id })?.friendStatus == 2 else { throw Failure.requestChanged }
        let method = action == .accept ? "friends.add" : "friends.delete"
        do {
            let result = try await client.call(method: method, parameters: ["user_id": String(id)], httpMethod: "POST", as: MutationResponse.self)
            let succeeded = action == .accept ? result.code == 2 : result.code == 1 && result.incomingRequestDeleted != false
            guard succeeded else { throw Failure.requestChanged }
        } catch APIError.vk(let code, _) where action == .decline && [3, 15].contains(code) {
            throw Failure.declineUnavailable
        }
    }
}
