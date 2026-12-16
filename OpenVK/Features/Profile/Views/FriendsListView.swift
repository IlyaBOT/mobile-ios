//
//  FriendsListView.swift
//  OpenVK for iOS
//
//  Экран списка друзей.
//

import SwiftUI

enum FriendSortOrder: String, CaseIterable {
    case online = "По активности"
    case alphabet = "По алфавиту"
}

struct FriendsListView: View {

    let ownerID: Int
    @EnvironmentObject private var auth: AuthService
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Binding var selectedMedia: Attachment?
    @Binding var owningPost: Post?
    @State private var friends: [User] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var actionError: String?
    @State private var friendsCount: Int?
    @State private var friendsLoadID = UUID()

    private var showsRequests: Bool { ownerID > 0 && ownerID == auth.currentUser?.uid }

    private var webRequestsURL: URL? {
        let url = AppConfig.webBaseURL.appendingPathComponent("friends\(ownerID)")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        components?.queryItems = [URLQueryItem(name: "act", value: "incoming")]
        return components?.url
    }

    init(ownerID: Int, selectedMedia: Binding<Attachment?> = .constant(nil), owningPost: Binding<Post?> = .constant(nil)) {
        self.ownerID = ownerID
        self._selectedMedia = selectedMedia
        self._owningPost = owningPost
    }
    
    @State private var sortOrder: FriendSortOrder = .online
    @State private var searchQuery = ""
    @State private var dragSelectedLetter: String? = nil

    private var filteredFriends: [User] {
        if searchQuery.isEmpty {
            return friends
        }
        return friends.filter { $0.displayName.localizedCaseInsensitiveContains(searchQuery) }
    }

    private var sortedFriends: [User] {
        switch sortOrder {
        case .online:
            return filteredFriends.sorted { $0.isOnline && !$1.isOnline }
        case .alphabet:
            return filteredFriends.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        }
    }

    private var groupedByLetter: [(String, [User])] {
        let grouped = Dictionary(grouping: sortedFriends) { user -> String in
            guard let firstChar = user.displayName.trimmingCharacters(in: .whitespacesAndNewlines).first else {
                return "#"
            }
            let uppercaseChar = String(firstChar).uppercased()
            
            let cyrillicPattern = "^[А-ЯЁ]$"
            let latinPattern = "^[A-Z]$"
            
            if uppercaseChar.range(of: cyrillicPattern, options: .regularExpression) != nil {
                return uppercaseChar
            } else if uppercaseChar.range(of: latinPattern, options: .regularExpression) != nil {
                return uppercaseChar
            } else {
                return "#"
            }
        }
        
        return grouped.sorted { sec1, sec2 in
            let label1 = sec1.key
            let label2 = sec2.key
            
            if label1 == "#" { return false }
            if label2 == "#" { return true }
            
            let isCyr1 = label1.range(of: "^[А-ЯЁ]$", options: .regularExpression) != nil
            let isCyr2 = label2.range(of: "^[А-ЯЁ]$", options: .regularExpression) != nil
            
            if isCyr1 && !isCyr2 { return true }
            if !isCyr1 && isCyr2 { return false }
            
            return label1.localizedStandardCompare(label2) == .orderedAscending
        }
    }

    private var sectionLetters: [String] {
        groupedByLetter.map { $0.0 }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .topTrailing) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if showsRequests {
                            requestSection
                        }
                        friendsSection
                    }
                }

                if sortOrder == .alphabet && !sortedFriends.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(sectionLetters, id: \.self) { letter in
                            Text(letter)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(dragSelectedLetter == letter ? Color(.label) : .appAccent)
                                .scaleEffect(dragSelectedLetter == letter ? 1.3 : 1.0)
                                .frame(width: 24, height: 16)
                        }
                        Spacer()
                    }
                    .background(Color.clear)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let y = value.location.y
                                let index = Int(y / 16)
                                let clampedIndex = max(0, min(sectionLetters.count - 1, index))
                                let letter = sectionLetters[clampedIndex]
                                if dragSelectedLetter != letter {
                                    dragSelectedLetter = letter
                                    HapticManager.impact(.light)
                                    proxy.scrollTo(letter, anchor: .top)
                                }
                            }
                            .onEnded { _ in
                                dragSelectedLetter = nil
                            }
                    )
                    .padding(.trailing, 2)
                    .padding(.top, 16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemBackground))
        .navigationTitle("Друзья")
        .navigationBarTitleDisplayMode(.inline)
        .customBackButton(title: "Назад")
        .toolbar { toolbarContent }
        .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск друзей")
        .refreshable { await refresh() }
        .task(id: ownerID) { await refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active && showsRequests {
                Task { await refresh() }
            }
        }
        .alert("Не удалось обработать заявку", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
            if let webRequestsURL {
                Button("Открыть заявки на сайте") { openURL(webRequestsURL) }
            }
        } message: {
            Text(actionError ?? "")
        }
    }

    private func refresh() async {
        async let friendsLoad: Void = loadFriends()
        if showsRequests { await auth.refreshFriendRequests() }
        await friendsLoad
    }

    @ViewBuilder
    private var requestSection: some View {
        let requests = auth.friendRequests
        if let rows = requests.rows, !rows.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "person.badge.plus")
                    .foregroundStyle(Color.appAccent)
                (Text("Запросы в друзья: ") + Text("\(requests.count ?? rows.count)").foregroundColor(.appAccent))
                Spacer(minLength: 0)
            }
            .font(.headline)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityAddTraits(.isHeader)

            ForEach(rows) { request in
                requestRow(request)
            }
            SectionSeparator()
        }
        if let error = requests.error {
            VStack(alignment: .leading, spacing: 8) {
                Text("Не удалось загрузить заявки").font(.headline)
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("Повторить") { Task { await auth.refreshFriendRequests() } }
                if requests.rows == nil, requests.count ?? 0 > 0, let webRequestsURL {
                    Link("Открыть заявки на сайте", destination: webRequestsURL)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            SectionSeparator()
        } else if requests.rows == nil {
            ProgressView("Загрузка заявок")
                .frame(maxWidth: .infinity)
                .padding(12)
        }
    }

    private func requestRow(_ request: IncomingFriendRequest) -> some View {
        let user = makeUser(request.profile)
        return HStack(spacing: 8) {
            NavigationLink(destination: ProfileView(user: user, selectedMedia: $selectedMedia, owningPost: $owningPost)) {
                FriendRequestProfile(user: user, request: request, ownerID: ownerID)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if auth.friendRequests.actingOn == request.id {
                ProgressView().frame(width: 96, height: 44)
            } else {
                requestButton("Принять заявку", icon: "person.badge.plus", action: .accept, request: request)
                requestButton("Отклонить заявку", icon: "xmark", action: .decline, request: request)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func requestButton(_ label: String, icon: String, action: FriendRequestAction, request: IncomingFriendRequest) -> some View {
        Button {
            Task {
                do {
                    try await auth.resolveFriendRequest(request.id, action: action)
                    if action == .accept { await loadFriends() }
                } catch {
                    actionError = error.localizedDescription
                    await auth.refreshFriendRequests()
                }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(action == .accept ? Color.white : Color.primary)
                .frame(width: 44, height: 44)
                .background(action == .accept ? Color.appAccent : Color(.tertiarySystemFill), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
        .buttonStyle(.plain)
        .disabled(auth.friendRequests.actingOn != nil)
    }

    @ViewBuilder
    private var friendsSection: some View {
        if let friendsCount {
            Text("Друзья · \(friendsCount)")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityAddTraits(.isHeader)
        }
        if isLoading && friends.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(24)
        } else if let errorMessage {
            VStack(spacing: 12) {
                Text(errorMessage).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Повторить") { Task { await loadFriends() } }
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        if friendsCount != nil && sortedFriends.isEmpty {
            emptyState
        } else if sortOrder == .alphabet {
            ForEach(groupedByLetter, id: \.0) { letter, users in
                VStack(spacing: 0) {
                    sectionHeader(letter)
                    ForEach(users) { user in friendLink(user) }
                }
                .id(letter)
            }
        } else {
            ForEach(sortedFriends) { user in friendLink(user) }
        }
    }

    private func friendLink(_ user: User) -> some View {
        VStack(spacing: 0) {
            NavigationLink(destination: ProfileView(user: user, selectedMedia: $selectedMedia, owningPost: $owningPost)) {
                friendRow(user).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("friend-\(user.uid)")
            SectionSeparator()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer().frame(height: 60)
            Image(systemName: "person.slash")
                .font(.system(size: 40))
                .foregroundColor(Color(.tertiaryLabel))
            Text("Ничего не найдено")
                .font(.system(size: 15))
                .foregroundColor(.secondary)
        }
    }

    private func friendRow(_ user: User) -> some View {
        HStack(spacing: 14) {
            ZStack {
                if let url = user.avatarURL {
                    AsyncImage(url: url) { image in
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Circle()
                            .fill(Color(.tertiarySystemFill))
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(Circle())
                } else {
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: 44, height: 44)
                        .overlay(
                            Image(systemName: "person.fill")
                                .font(.system(size: 20))
                                .foregroundColor(Color(.secondaryLabel))
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(user.displayName)
                        .font(.system(size: 17))
                        .foregroundColor(.primary)
                    
                    if user.isOfficial == true {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.appAccent)
                    }
                    SupporterBadgeView(screenName: user.username, size: 16)
                }

                if user.isOnline {
                    HStack(spacing: 4) {
                        Text("В сети")
                            .font(.system(size: 14))
                            .foregroundColor(.appAccent)
                        if let platform = user.onlinePlatform {
                            PlatformIconView(platform: platform, size: 11, color: .appAccent)
                        }
                    }
                } else if let lastSeen = user.lastSeen {
                    HStack(spacing: 4) {
                        Text(lastSeen)
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                        if let platform = user.onlinePlatform {
                            PlatformIconView(platform: platform, size: 11, color: .secondary)
                        }
                    }
                }
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func sectionHeader(_ letter: String) -> some View {
        HStack {
            Text(letter)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color(.systemGroupedBackground))
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                Picker("Сортировка", selection: $sortOrder) {
                    ForEach(FriendSortOrder.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.appAccent)
            }
        }
    }

    @MainActor
    private func loadFriends() async {
        let loadID = UUID()
        friendsLoadID = loadID
        isLoading = true
        errorMessage = nil
        defer { if friendsLoadID == loadID { isLoading = false } }
        do {
            let response = try await APIClient.shared.call(
                method: "friends.get",
                parameters: [
                    "user_id": String(ownerID),
                    "fields": "photo_100,photo_200,city,online,status,friend_status,counters,about,personal,sex,site,last_seen",
                    "count": "100"
                ],
                as: VKSearchResponseInner<VKUserProfile>.self
            )
            guard !Task.isCancelled, friendsLoadID == loadID else { return }
            guard let items = response.items else { throw APIError.invalidResponse }
            friends = items.map(makeUser)
            friendsCount = response.count ?? items.count
        } catch {
            guard !Task.isCancelled, friendsLoadID == loadID else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func makeUser(_ profile: VKUserProfile) -> User {
        let name = "\(profile.firstName ?? "") \(profile.lastName ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        let lastSeen = (profile.lastSeen?.time).map { Date(timeIntervalSince1970: $0).openvkLastSeen(sex: profile.sex) }
        return User(
            uid: profile.id,
            username: profile.screenName ?? "id\(profile.id)",
            displayName: name.isEmpty ? "Пользователь" : name,
            avatarURL: (profile.photo200 ?? profile.photo100).flatMap { URL(string: $0) },
            city: profile.city?.title,
            isOnline: profile.online == 1,
            onlinePlatform: profile.lastSeen?.platformName,
            lastSeen: lastSeen,
            isFriend: profile.friendStatus == 3,
            status: profile.status,
            photoCount: profile.counters?.photos,
            about: profile.about,
            site: profile.site,
            isOfficial: profile.verified == 1
        )
    }
}

private struct FriendRequestProfile: View {
    let user: User
    let request: IncomingFriendRequest
    let ownerID: Int
    @EnvironmentObject private var auth: AuthService
    @State private var mutualCount: Int?

    var body: some View {
        HStack(spacing: 12) {
            Avatar(user: user, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(user.displayName).font(.body.weight(.medium))
                if let count = request.mutualCount ?? mutualCount, count > 0 {
                    Text("Общие друзья: \(count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: request.id) {
            if request.mutualCount == nil {
                mutualCount = await auth.mutualFriendsCount(with: request.id, for: ownerID)
            }
        }
    }
}
