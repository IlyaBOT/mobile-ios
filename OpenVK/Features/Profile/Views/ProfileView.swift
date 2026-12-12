//
//  ProfileView.swift
//  OpenVK for iOS
//
//  Экран профиля.
//

import SwiftUI

struct ProfileView: View {

    @StateObject private var viewModel: ProfileViewModel
    @State private var showNewPost = false
    @State private var showDetailedInfo = false
    @State private var selectedPost: Post? = nil
    @State private var showDetail = false
    @Binding var selectedMedia: Attachment?
    @Binding var owningPost: Post?

    init(user: User = .current, selectedMedia: Binding<Attachment?> = .constant(nil), owningPost: Binding<Post?> = .constant(nil)) {
        _viewModel = StateObject(wrappedValue: ProfileViewModel(user: user))
        self._selectedMedia = selectedMedia
        self._owningPost = owningPost
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    tabletProfile(availableWidth: geometry.size.width)
                } else {
                    compactProfileContent
                }
            }
        }
        .navigationBarTitle("@\(viewModel.user.username)")
        .navigationBarTitleDisplayMode(.inline)
        .customBackButton(title: "Назад")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if viewModel.user.accessStatus == .active && viewModel.user.canCreatePost {
                    Button(action: { showNewPost = true }) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 17))
                            .foregroundColor(.appAccent)
                    }
                }
            }
        }
        .sheet(isPresented: $showNewPost) {
            NewPostView(
                isPresented: $showNewPost,
                ownerID: viewModel.user.uid,
                targetUser: viewModel.user,
                onPostCreated: { newPost in
                    viewModel.insertPost(newPost)
                }
            )
            .accentColor(Color.appAccent)
            .tint(Color.appAccent)
        }
        .sheet(isPresented: $showDetailedInfo) {
            DetailedProfileInfoView(user: viewModel.user)
                .accentColor(Color.appAccent)
                .tint(Color.appAccent)
        }
        .onAppear { viewModel.loadIfNeeded() }
        .background(
            NavigationLink(
                destination: Group {
                    if let post = selectedPost {
                        PostDetailView(
                            post: post,
                            selectedMedia: $selectedMedia,
                            owningPost: $owningPost
                        )
                    }
                },
                isActive: $showDetail
            ) {
                EmptyView()
            }
            .hidden()
        )
    }

    @ViewBuilder
    private func tabletProfile(availableWidth: CGFloat) -> some View {
        let contentWidth = max(0, availableWidth - 32)
        let singleColumnWidth = min(600, contentWidth)

        if #available(iOS 16.0, *) {
            let usesColumns = contentWidth >= 788
            let headerWidth = min(330, max(270, contentWidth * 0.30))
            let wallWidth = min(720, contentWidth - headerWidth - 18)
            let layout = usesColumns
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                : AnyLayout(VStackLayout(spacing: 0))

            layout {
                tabletProfileHeader
                    .frame(width: usesColumns ? headerWidth : singleColumnWidth)
                tabletProfileBody
                    .frame(width: usesColumns ? wallWidth : singleColumnWidth)
            }
            .frame(maxWidth: .infinity)
            .padding(16)
        } else {
            // Keep the same view hierarchy when a legacy iPad changes size.
            compactProfileContent
                .frame(width: singleColumnWidth)
                .frame(maxWidth: .infinity)
                .padding(16)
        }
    }

    private var tabletProfileHeader: some View {
        VStack(spacing: 0) {
            ProfileHeaderView(user: viewModel.user, avatarRefreshToken: viewModel.avatarRefreshToken)
            if viewModel.user.accessStatus == .active {
                SectionSpacer()
                ProfileInfoSection(user: viewModel.user) { showDetailedInfo = true }
            }
        }
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var tabletProfileBody: some View {
        LazyVStack(spacing: 0) {
            if viewModel.user.accessStatus == .active {
                profilePhotosAndWall
            } else {
                ProfileStatusBanner(status: viewModel.user.accessStatus, user: viewModel.user)
            }
        }
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var compactProfileContent: some View {
        LazyVStack(spacing: 0) {
            ProfileHeaderView(
                user: viewModel.user,
                avatarRefreshToken: viewModel.avatarRefreshToken
            )
            switch viewModel.user.accessStatus {
            case .deleted, .banned, .blacklistedByThem, .blacklistedByMe, .privateProfile:
                SectionSpacer()
                ProfileStatusBanner(status: viewModel.user.accessStatus, user: viewModel.user)
            case .active:
                SectionSpacer()
                profileContent
            }
        }
    }

    private var profileWallContent: some View {
        ProfileWallSection(
            posts: viewModel.wall,
            isLoadingMore: viewModel.isLoadingMoreWall,
            selectedMedia: $selectedMedia,
            owningPost: $owningPost,
            onLike: { post in
                viewModel.like(post: post)
            },
            onCommentTap: { post in
                self.selectedPost = post
                self.showDetail = true
            },
            onRepost: { post, repostsCount in
                viewModel.updateRepostsCount(for: post, count: repostsCount)
            },
            onLoadMore: {
                viewModel.loadMoreWall()
            }
        )
    }

    @ViewBuilder
    private var profileContent: some View {
        ProfileInfoSection(user: viewModel.user, onTapDetails: {
            showDetailedInfo = true
        })

        profilePhotosAndWall
    }

    @ViewBuilder
    private var profilePhotosAndWall: some View {
        if viewModel.photoCount > 0 {
            SectionSpacer()
            ProfilePhotosSection(
                photos: viewModel.photos,
                photoCount: viewModel.photoCount,
                user: viewModel.user,
                selectedMedia: $selectedMedia,
                owningPost: $owningPost
            )
        }

        SectionSpacer()

        profileWallContent
    }
}
