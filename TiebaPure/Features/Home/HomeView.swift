import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var contentSubmissionSettingsStore: ContentSubmissionSettingsStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.readingPreferences) private var readingPreferences
    let account: Account?
    let refreshToken: Int

    @ObservedObject private var blocklistStore = BlocklistStore.shared
    @State private var activeSearch: SearchRoute?
    @State private var threads: [ThreadSummary]
    @State private var page = 1
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var hasReceivedFirstPage = false
    @State private var errorMessage: String?
    @State private var navigationPath: [HomeNavigationRoute] = []
    @State private var programmaticRefreshToken = 0
    @State private var scrollToTopRequest = 0
    @State private var requestGeneration = 0
    @State private var loadTask: Task<[ThreadSummary], Error>?
    @State private var pendingPaginationRequest = false
    @State private var paginationRequestScheduled = false
    @State private var splitDetailPath: [ReaderSplitThreadRoute] = []
    @State private var homeLikeOperationIDs: [Int64: UUID] = [:]
    @State private var homeLikeTasks: [Int64: Task<Void, Never>] = [:]
    @State private var likeActionError: String?

    // An offline launch can show a retry action without making the cached
    // rows part of the live feed when the first request eventually succeeds.
    private var didLoad: Bool { hasReceivedFirstPage || errorMessage != nil }

    init(account: Account?, homePreview: [ThreadSummary] = [], refreshToken: Int = 0) {
        self.account = account
        self.refreshToken = refreshToken
        // Seed the first frame before the view's network task is scheduled.
        _threads = State(initialValue: HomeFeedMerge.refresh(
            existing: [],
            incoming: homePreview.filter(TiebaContentFilter.shouldKeep(thread:))
        ))
    }

    var body: some View {
        ReaderSplitLayout(
            account: account,
            tab: .home,
            navigationPath: $navigationPath,
            detailPath: $splitDetailPath,
            hasExternalDetail: activeSearch != nil,
            closeExternalDetail: { activeSearch = nil },
            openThreadInDetail: { openThreadInSplitDetail($0) },
            openThreadInCompact: { openThreadInCompactStack($0) },
            listColumn: { feedColumn },
            detailRoot: { placeholder in
                // Regular width routes global search into the detail column so
                // the feed list stays visible and drivable next to it.
                placeholder
                    .navigationDestination(isPresented: splitSearchIsActive) {
                        if let activeSearch {
                            SearchResultsView(account: account, scope: .global, initialKeyword: activeSearch.keyword)
                                .interactiveNavigationPopStateSync {
                                    self.activeSearch = nil
                                }
                        }
                    }
            },
            duoExternalDetail: {
                if let activeSearch {
                    SearchResultsView(account: account, scope: .global, initialKeyword: activeSearch.keyword)
                        .interactiveNavigationPopStateSync {
                            self.activeSearch = nil
                        }
                }
            }
        )
        .toolbar(.visible, for: .tabBar)
        .onChange(of: horizontalSizeClass) { sizeClass in
            foldNavigationForSizeClassChange(to: sizeClass)
        }
        .onChange(of: refreshToken) { _ in
            // Observe outside the feed's navigation destination so reselecting
            // Home also works while a detail or search view covers the list.
            if navigationPath.isEmpty == false || activeSearch != nil
                || splitDetailPath.isEmpty == false {
                navigationPath = []
                activeSearch = nil
                splitDetailPath = []
                return
            }
            // Returning to the top must still work during an existing refresh;
            // the refresh modifier separately coalesces duplicate requests.
            scrollToTopRequest &+= 1
            programmaticRefreshToken &+= 1
        }
        .alert("提示", isPresented: likeActionErrorIsPresented) {
            Button("好", role: .cancel) { likeActionError = nil }
        } message: {
            Text(likeActionError ?? "")
        }
    }

    private var feedColumn: some View {
        ScrollViewReader { scrollProxy in
            refreshableScrollView {
                feedContent
            }
            .onChange(of: scrollToTopRequest) { _ in
                // Feed changes during an animated scroll-to-top can make the
                // lazy layout update endlessly on iOS 26. Finish the jump in
                // a transaction that cannot inherit the refresh animation.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scrollProxy.scrollTo(HomeScrollTarget.top, anchor: .top)
                }
            }
        }
        // "首页" stays the title so back buttons and the tab keep it; the bar
        // shows the brand wordmark in its place.
        .navigationTitle("首页")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HomeWordmark()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if usesSplitDetailLayout {
                        splitDetailPath = []
                    }
                    activeSearch = SearchRoute(keyword: "")
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .minTouchTarget()
                .accessibilityLabel("搜索")
                .accessibilityHint("打开单独的搜索页面")
                .accessibilityIdentifier("home-search-button")
            }
        }
        .navigationDestination(isPresented: searchIsActive) {
            if let activeSearch {
                SearchResultsView(account: account, scope: .global, initialKeyword: activeSearch.keyword)
                    .interactiveNavigationPopStateSync {
                        self.activeSearch = nil
                    }
                    .readerSplitListColumnInsets()
            }
        }
        .navigationDestination(for: HomeNavigationRoute.self) { route in
            switch route {
            case let .thread(threadRoute):
                ThreadDetailView(
                    account: account,
                    threadID: threadRoute.threadID,
                    forumID: threadRoute.forumID,
                    initialPostID: threadRoute.initialPostID,
                    initialDestination: threadRoute.initialDestination,
                    ownThreadDeletionTarget: threadRoute.ownThreadDeletionTarget,
                    mainPostFallback: threadRoute.mainPostFallback,
                    openUserInParent: { user in
                        openUser(user, sourceThreadID: threadRoute.threadID)
                    },
                    openForumInParent: openForum
                )
                .interactiveNavigationPopStateSync {
                    removeNavigationRouteIfCurrent(route)
                }
                .readerSplitListColumnInsets()
            case let .forum(id, name, displayName, avatarURL):
                ForumThreadsView(
                    account: account,
                    forum: Forum(
                        id: id,
                        name: name,
                        displayName: displayName,
                        avatarURL: avatarURL,
                        memberCount: 0,
                        threadCount: 0
                    ),
                    openThreadInParent: { route in
                        openThreadFromNestedForum(route)
                    },
                    openUserInParent: { user in
                        openUser(user, sourceThreadID: nil)
                    }
                )
                .interactiveNavigationPopStateSync {
                    removeNavigationRouteIfCurrent(route)
                }
                .readerSplitListColumnInsets()
            case let .user(user, sourceThreadID):
                UserProfileView(
                    account: account,
                    user: user,
                    sourceThreadID: sourceThreadID,
                    onReturnToSourceThread: {
                        removeNavigationRouteIfCurrent(route)
                    },
                    openThreadInParent: openThreadFromNestedForum,
                    openForumInParent: openForum
                )
                .interactiveNavigationPopStateSync {
                    removeNavigationRouteIfCurrent(route)
                }
                .readerSplitListColumnInsets()
            }
        }
        .interactiveNavigationPopRevealSource()
        .task {
            guard !didLoad, !isLoading else { return }
            await reload()
        }
        .onChange(of: account?.sessionIdentity) { _ in
            cancelHomeLikeTasks()
            requestGeneration += 1
            loadTask?.cancel()
            threads = []
            page = 1
            hasMore = true
            hasReceivedFirstPage = false
            isLoading = false
            pendingPaginationRequest = false
            paginationRequestScheduled = false
            errorMessage = nil
            navigationPath = []
            splitDetailPath = []
            Task { await reload() }
        }
        .onChange(of: blocklistStore.entries) { _ in
            threads.removeAll { TiebaContentFilter.shouldKeep(thread: $0) == false }
        }
        .onDisappear {
            // Navigating to a thread, forum, user, or search in single-column
            // mode covers the feed temporarily; keep any in-flight load alive
            // so returning does not leave pagination or initial load aborted.
            // Keep the first page alive across tab switches as well. The next
            // appearance joins the existing load instead of restarting it.
            guard navigationPath.isEmpty, activeSearch == nil, didLoad else { return }
            loadTask?.cancel()
            requestGeneration += 1
            isLoading = false
            pendingPaginationRequest = false
            paginationRequestScheduled = false
        }
    }

    private var usesSplitDetailLayout: Bool {
        horizontalSizeClass == .regular
    }

    // Search presents in exactly one column per layout: the feed stack when
    // compact, the detail column when the split layout is active.
    private var searchIsActive: Binding<Bool> {
        Binding(
            get: { usesSplitDetailLayout == false && activeSearch != nil },
            set: { isActive in
                if isActive == false {
                    activeSearch = nil
                }
            }
        )
    }

    private var splitSearchIsActive: Binding<Bool> {
        Binding(
            get: { usesSplitDetailLayout && activeSearch != nil },
            set: { isActive in
                if isActive == false {
                    activeSearch = nil
                }
            }
        )
    }

    private func removeNavigationRouteIfCurrent(_ route: HomeNavigationRoute) {
        navigationPath = HomeNavigationPathPolicy.removingCurrent(
            route,
            from: navigationPath
        )
    }

    private func openThread(
        _ thread: ThreadSummary,
        initialDestination: ThreadDetailInitialDestination? = nil
    ) {
        let route = ReaderSplitThreadRoute(
            threadID: thread.id,
            forumID: thread.forumID,
            initialDestination: initialDestination,
            mainPostFallback: ThreadMainPostFallback(thread: thread)
        )
        if usesSplitDetailLayout {
            openThreadInSplitDetail(route)
            return
        }
        navigationPath = HomeNavigationPathPolicy.pushing(
            .thread(route),
            onto: navigationPath
        )
    }

    private func openThreadInSplitDetail(_ route: ReaderSplitThreadRoute) {
        // A newly selected thread owns the whole detail column; a search page
        // pushed there would otherwise keep covering the new selection.
        activeSearch = nil
        splitDetailPath = [route]
    }

    private func openThreadInCompactStack(_ route: ReaderSplitThreadRoute) {
        navigationPath = HomeNavigationPathPolicy.pushing(
            .thread(route),
            onto: navigationPath
        )
    }

    private func openThreadFromNestedForum(_ route: ReaderSplitThreadRoute) {
        if usesSplitDetailLayout {
            openThreadInSplitDetail(route)
        } else {
            openThreadInCompactStack(route)
        }
    }

    private func openForum(_ forum: Forum) {
        RecentForumStore.shared.save(forum)
        if DuoDevice.isDuoHardware, usesSplitDetailLayout {
            activeSearch = nil
            splitDetailPath = []
        }
        navigationPath = HomeNavigationPathPolicy.pushing(
            .fromForum(forum),
            onto: navigationPath
        )
    }

    private func openUser(_ user: UserSummary, sourceThreadID: Int64?) {
        navigationPath = HomeNavigationPathPolicy.pushing(
            .user(user: user, sourceThreadID: sourceThreadID),
            onto: navigationPath
        )
    }

    /// Keeps the open thread when the split layout appears or collapses
    /// mid-session (e.g. iPad Split View resizes across the width threshold).
    private func foldNavigationForSizeClassChange(to sizeClass: UserInterfaceSizeClass?) {
        let bridged = HomeSplitDetailBridgePolicy.state(
            changingTo: sizeClass,
            navigationPath: navigationPath,
            splitDetail: splitDetailPath.last
        )
        navigationPath = bridged.navigationPath
        splitDetailPath = bridged.splitDetail.map { [$0] } ?? []
    }

    @ViewBuilder
    private var feedContent: some View {
        Color.clear
            .frame(height: 0)
            .id(HomeScrollTarget.top)

        if !didLoad && threads.isEmpty {
            HomeLoadingPlaceholder()
        } else if let errorMessage, threads.isEmpty {
            ReaderStateView.error(message: errorMessage) {
                Task { await reload() }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, TiebaPureTheme.Spacing.lg)
        } else if threads.isEmpty {
            ReaderStateView.empty(
                title: "暂无推荐",
                message: "下拉即可刷新推荐帖子。",
                actionTitle: hasMore && didLoad ? "继续加载" : nil,
                action: hasMore && didLoad ? { Task { await loadMore() } } : nil
            )
            .frame(maxWidth: .infinity)
            .padding(.top, TiebaPureTheme.Spacing.lg)
        } else {
            LazyVStack(spacing: TiebaPureTheme.Spacing.sm, pinnedViews: []) {
                ForEach(Array(threads.enumerated()), id: \.element.id) { index, thread in
                    ForumThreadRow(
                        thread: thread,
                        presentation: .homeFeed,
                        onOpenThread: {
                            openThread(thread)
                        },
                        onOpenForum: { forum in
                            openForum(forum)
                        },
                        onOpenUser: { openUser($0, sourceThreadID: nil) },
                        onBlockForum: { blockedThread in
                            blocklistStore.addForum(
                                id: blockedThread.forumID,
                                named: blockedThread.forumName
                            )
                        },
                        onOpenMedia: { item, mediaItems, sourceFrame, sourceImage, sourceAnchor in
                            switch HomeMediaActionPolicy.action(for: item, in: mediaItems) {
                            case let .previewImages(images, index):
                                ImagePreviewCoordinator.shared.present(
                                    ImagePreviewSession(
                                        images: images,
                                        initialIndex: index,
                                        sourceFrame: sourceFrame,
                                        sourceImage: sourceImage,
                                        sourceAnchor: sourceAnchor,
                                        prefetchesAdjacentPages: readingPreferences.mediaLoading != .manual
                                    )
                                )
                            case let .playVideo(video):
                                VideoPreviewCoordinator.shared.present(
                                    VideoPreviewSession(
                                        video: video,
                                        sourceFrame: sourceFrame,
                                        sourceImage: sourceImage,
                                        sourceAnchor: sourceAnchor
                                    )
                                )
                            case .openThread:
                                openThread(thread)
                            }
                        },
                        onOpenComments: {
                            openThread(
                                thread,
                                initialDestination: .replies
                            )
                        },
                        isLikeUpdating: homeLikeOperationIDs[thread.id] != nil,
                        onToggleLike: contentSubmissionSettingsStore.likesEnabled
                            && thread.firstPostID != nil
                            ? { toggleHomeThreadLike(thread) }
                            : nil,
                        commentsAccessibilityIdentifier: "home-comments-button-\(thread.id)",
                        likesAccessibilityIdentifier: "home-like-button-\(thread.id)"
                    )
                    .onAppear {
                        requestLoadMoreIfNeeded(currentIndex: index, totalCount: threads.count)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("thread-row")

                    if index == threads.count - 1, isLoading, didLoad, page > 1 {
                        ProgressView()
                            .padding(TiebaPureTheme.Spacing.md)
                            .accessibilityLabel("正在加载更多帖子")
                    }
                }

                if let errorMessage {
                    InlineLoadErrorView(message: errorMessage) {
                        Task {
                            if page <= 1 { await reload() }
                            else {
                                self.errorMessage = nil
                                await loadMore()
                            }
                        }
                    }
                } else if hasMore, isLoading == false, didLoad {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        Label("加载更多", systemImage: "arrow.down.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .minTouchTarget()
                    .accessibilityHint("加载下一页推荐帖子")
                    .padding(.horizontal, TiebaPureTheme.Spacing.md)
                }

                Color.clear
                    .frame(height: 64)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, TiebaPureTheme.Spacing.sm)
            .padding(.vertical, TiebaPureTheme.Spacing.sm)
            .readableWidth()
        }
    }

    private var likeActionErrorIsPresented: Binding<Bool> {
        Binding(
            get: { likeActionError != nil },
            set: { isPresented in
                if isPresented == false { likeActionError = nil }
            }
        )
    }

    private func toggleHomeThreadLike(_ thread: ThreadSummary) {
        guard contentSubmissionSettingsStore.likesEnabled else { return }
        guard homeLikeOperationIDs[thread.id] == nil else { return }
        guard let account else {
            likeActionError = "登录后才能点赞。"
            return
        }
        guard let postID = thread.firstPostID, postID > 0 else {
            likeActionError = "暂时无法获取该帖的点赞信息。"
            return
        }

        let operationID = UUID()
        let requestedSession = account.sessionIdentity
        let targetState = thread.isLiked == false
        homeLikeOperationIDs[thread.id] = operationID
        likeActionError = nil

        let task = Task {
            do {
                try await environment.socialMutationCoordinator.setPostLiked(
                    account: account,
                    threadID: thread.id,
                    postID: postID,
                    objectType: .thread,
                    liked: targetState
                )
                try Task.checkCancellation()
                guard homeLikeOperationIDs[thread.id] == operationID,
                      self.account?.sessionIdentity == requestedSession else {
                    throw CancellationError()
                }
                applyHomeThreadLikeState(threadID: thread.id, liked: targetState)
            } catch is CancellationError {
                // The coordinator owns an already-started write. This view
                // only stops stale presentation updates.
            } catch {
                guard Task.isCancelled == false,
                      homeLikeOperationIDs[thread.id] == operationID,
                      self.account?.sessionIdentity == requestedSession else {
                    finishHomeLikeOperation(threadID: thread.id, operationID: operationID)
                    return
                }
                likeActionError = ReaderErrorMessage.message(for: error)
            }
            finishHomeLikeOperation(threadID: thread.id, operationID: operationID)
        }
        homeLikeTasks[thread.id] = task
    }

    private func applyHomeThreadLikeState(threadID: Int64, liked: Bool) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }),
              threads[index].isLiked != liked else { return }
        threads[index].isLiked = liked
        let delta = liked ? 1 : -1
        threads[index].likeCount = max(threads[index].likeCount + delta, 0)
    }

    private func finishHomeLikeOperation(threadID: Int64, operationID: UUID) {
        guard homeLikeOperationIDs[threadID] == operationID else { return }
        homeLikeOperationIDs[threadID] = nil
        homeLikeTasks[threadID] = nil
    }

    private func cancelHomeLikeTasks() {
        homeLikeTasks.values.forEach { $0.cancel() }
        homeLikeTasks.removeAll()
        homeLikeOperationIDs.removeAll()
    }

    @ViewBuilder
    private func refreshableScrollView<Content: View>(
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .accessibilityIdentifier("home-feed-scroll-view")
        .shortPullRefresh(
            isEnabled: didLoad && isLoading == false,
            surface: .grouped,
            accessibilityIdentifier: "home-refresh-animation",
            programmaticRefreshToken: programmaticRefreshToken
        ) { source in
            if source == .pullGesture {
                guard isLoading == false else { return }
            }
            await reload()
        }
        .background(TiebaPureTheme.ColorToken.readerGroupedBackground)
    }

    private func reload() async {
        loadTask?.cancel()
        requestGeneration += 1
        let generation = requestGeneration
        isLoading = false
        pendingPaginationRequest = false
        paginationRequestScheduled = false
        page = 1
        hasMore = true
        errorMessage = nil
        await loadMore(generation: generation)
    }

    private func loadMore() async {
        await loadMore(generation: requestGeneration)
    }

    private func loadMore(
        generation: Int,
        consecutiveHiddenPageCount: Int = 0
    ) async {
        guard hasMore else {
            pendingPaginationRequest = false
            return
        }
        guard errorMessage == nil else {
            pendingPaginationRequest = false
            return
        }
        guard isLoading == false else {
            pendingPaginationRequest = true
            return
        }
        let requestedSession = account?.sessionIdentity
        isLoading = true
        errorMessage = nil
        var continuation: LocallyFilteredPaginationDecision?

        do {
            let requestedPage = page
            let task = Task {
                try await environment.api.personalizedThreads(
                    account: account,
                    page: requestedPage,
                    loadType: requestedPage == 1 ? 1 : 2
                )
            }
            loadTask = task
            let next = try await task.value
            guard generation == requestGeneration,
                  requestedSession == account?.sessionIdentity else { return }
            let visibleNext = next.filter(TiebaContentFilter.shouldKeep(thread:))
            if requestedPage == 1 {
                // The launch preview has no server cursor. Discard it when
                // the first authoritative response arrives, even if empty.
                threads = HomeFeedMerge.refresh(existing: hasReceivedFirstPage ? threads : [], incoming: visibleNext)
                hasReceivedFirstPage = true
                Task { await environment.launchCache.saveHome(visibleNext, for: account) }
            } else {
                threads = HomeFeedMerge.append(existing: threads, incoming: visibleNext)
            }
            // Pagination follows the service page, not the number left after
            // applying local block rules.
            hasMore = next.isEmpty == false
            page = requestedPage + 1
            continuation = LocallyFilteredPaginationPolicy.decision(
                visibleItemCount: visibleNext.count,
                serverHasMore: hasMore,
                consecutiveHiddenPageCount: consecutiveHiddenPageCount
            )
        } catch is CancellationError {
            guard generation == requestGeneration,
                  requestedSession == account?.sessionIdentity else { return }
            loadTask = nil
            isLoading = false
            pendingPaginationRequest = false
            paginationRequestScheduled = false
            return
        } catch {
            guard generation == requestGeneration,
                  requestedSession == account?.sessionIdentity else { return }
            errorMessage = ReaderErrorMessage.message(for: error)
        }
        guard generation == requestGeneration,
              requestedSession == account?.sessionIdentity else { return }
        loadTask = nil
        isLoading = false
        if let continuation, continuation.shouldAutomaticallyLoadNextPage {
            await loadMore(
                generation: generation,
                consecutiveHiddenPageCount: continuation.consecutiveHiddenPageCount
            )
            return
        }
        if continuation?.shouldOfferManualContinuation == true {
            // A still-visible footer/empty-state button resumes with a fresh
            // bounded batch instead of turning a queued prefetch into a loop.
            pendingPaginationRequest = false
            return
        }
        let shouldContinuePagination = pendingPaginationRequest
            && hasMore
            && errorMessage == nil
        pendingPaginationRequest = false
        if shouldContinuePagination {
            await loadMore(generation: generation)
        }
    }

    private func requestLoadMoreIfNeeded(currentIndex: Int, totalCount: Int) {
        guard didLoad else { return }
        guard PaginationPrefetchPolicy.shouldLoadMore(
            currentIndex: currentIndex,
            totalCount: totalCount
        ) else { return }
        if isLoading {
            pendingPaginationRequest = true
            return
        }
        guard paginationRequestScheduled == false else { return }
        paginationRequestScheduled = true
        Task {
            await loadMore()
            paginationRequestScheduled = false
        }
    }
}

enum HomeRefreshAnimationPolicy {
    static var minimumVisibleDurationNanoseconds: UInt64 {
        minimumVisibleDurationNanoseconds(arguments: ProcessInfo.processInfo.arguments)
    }

    static func minimumVisibleDurationNanoseconds(arguments: [String]) -> UInt64 {
        #if DEBUG
        if arguments.contains("UITEST_EXTENDED_REFRESH_ANIMATION") {
            return 5_000_000_000
        }
        #endif

        return 600_000_000
    }

    static func disablesUITestAnimations(arguments: [String]) -> Bool {
        #if DEBUG
        return arguments.contains("UITEST_DISABLE_ANIMATIONS")
        #else
        return false
        #endif
    }

    static func remainingVisibleDurationNanoseconds(minimum: UInt64, elapsed: UInt64) -> UInt64 {
        minimum > elapsed ? minimum - elapsed : 0
    }
}

enum HomeOpenRefreshPolicy {
    /// Returning from the background keeps the loaded feed in place instead of
    /// firing an automatic reload (which also raced waking network connections
    /// after long background suspension). Users refresh explicitly by pulling
    /// down or reselecting the Home tab.
    static func shouldRefreshOnScenePhaseChange(
        from previousPhase: ScenePhase,
        to newPhase: ScenePhase,
        didLoad: Bool
    ) -> Bool {
        false
    }
}

private enum HomeScrollTarget {
    case top
}

enum HomeFeedMerge {
    static let maximumItemCount = 300

    static func refresh(
        existing: [ThreadSummary],
        incoming: [ThreadSummary],
        maximumItemCount: Int = HomeFeedMerge.maximumItemCount
    ) -> [ThreadSummary] {
        merge(
            preferred: incoming,
            fallback: existing,
            maximumItemCount: maximumItemCount
        )
    }

    static func append(
        existing: [ThreadSummary],
        incoming: [ThreadSummary],
        maximumItemCount: Int = HomeFeedMerge.maximumItemCount
    ) -> [ThreadSummary] {
        merge(
            preferred: existing,
            fallback: incoming,
            maximumItemCount: maximumItemCount
        )
    }

    private static func merge(
        preferred: [ThreadSummary],
        fallback: [ThreadSummary],
        maximumItemCount: Int
    ) -> [ThreadSummary] {
        let boundedCount = max(maximumItemCount, 0)
        guard boundedCount > 0 else { return [] }
        var seen = Set<Int64>()
        var merged: [ThreadSummary] = []
        merged.reserveCapacity(min(preferred.count + fallback.count, boundedCount))

        for thread in preferred + fallback where seen.insert(thread.id).inserted {
            merged.append(thread)
            if merged.count == boundedCount { break }
        }

        return merged
    }
}

enum HomeMediaAction: Equatable {
    case previewImages([ImageContent], index: Int)
    case playVideo(VideoContent)
    case openThread
}

enum HomeMediaActionPolicy {
    static func action(for item: ReaderMediaItem, in mediaItems: [ReaderMediaItem]) -> HomeMediaAction {
        if let video = item.video {
            return .playVideo(video)
        }
        if let image = item.image {
            let images = mediaItems.compactMap(\.image)
            let resolvedImages = images.isEmpty ? [image] : images
            let index = resolvedImages.firstIndex(of: image) ?? 0
            return .previewImages(resolvedImages, index: index)
        }
        return .openThread
    }

    static func action(for item: ReaderMediaItem) -> HomeMediaAction {
        action(for: item, in: [item])
    }
}

enum HomeNavigationRoute: Hashable {
    case thread(ReaderSplitThreadRoute)
    case forum(id: Int64, name: String, displayName: String, avatarURL: URL?)
    case user(user: UserSummary, sourceThreadID: Int64?)

    static func fromForum(_ forum: Forum) -> HomeNavigationRoute {
        .forum(
            id: forum.id,
            name: forum.name,
            displayName: forum.displayName,
            avatarURL: forum.avatarURL
        )
    }
}

enum HomeNavigationPathPolicy {
    static func pushing(
        _ route: HomeNavigationRoute,
        onto navigationPath: [HomeNavigationRoute]
    ) -> [HomeNavigationRoute] {
        navigationPath + [route]
    }

    static func removingCurrent(
        _ route: HomeNavigationRoute,
        from navigationPath: [HomeNavigationRoute]
    ) -> [HomeNavigationRoute] {
        guard navigationPath.last == route else { return navigationPath }
        return Array(navigationPath.dropLast())
    }
}

struct HomeSplitDetailBridgeState: Equatable {
    var navigationPath: [HomeNavigationRoute]
    var splitDetail: ReaderSplitThreadRoute?
}

enum HomeSplitDetailBridgePolicy {
    static func state(
        changingTo sizeClass: UserInterfaceSizeClass?,
        navigationPath: [HomeNavigationRoute],
        splitDetail: ReaderSplitThreadRoute?
    ) -> HomeSplitDetailBridgeState {
        switch sizeClass {
        case .compact:
            guard let splitDetail else {
                return HomeSplitDetailBridgeState(
                    navigationPath: navigationPath,
                    splitDetail: nil
                )
            }
            return HomeSplitDetailBridgeState(
                navigationPath: navigationPath + [.thread(splitDetail)],
                splitDetail: nil
            )
        case .regular:
            guard case let .thread(compactDetail)? = navigationPath.last else {
                return HomeSplitDetailBridgeState(
                    navigationPath: navigationPath,
                    splitDetail: splitDetail
                )
            }
            return HomeSplitDetailBridgeState(
                navigationPath: Array(navigationPath.dropLast()),
                splitDetail: compactDetail
            )
        default:
            return HomeSplitDetailBridgeState(
                navigationPath: navigationPath,
                splitDetail: splitDetail
            )
        }
    }
}

/// The Home bar's title: the note mark and a geometric lowercase
/// "puretieba" — "pure" muted, "tieba" in ink, the i's dot a gold pin.
private struct HomeWordmark: View {
    private static let size: CGFloat = 22
    private static let pinGold = Color(red: 0xED / 255, green: 0xB5 / 255, blue: 0x34 / 255)
    private static let pinRing = Color(red: 0x2A / 255, green: 0x18 / 255, blue: 0x30 / 255)

    private var font: Font { .custom("Futura-Bold", fixedSize: Self.size) }

    var body: some View {
        HStack(spacing: 6) {
            Image("BrandMark")
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)
            HStack(spacing: 0) {
                Text(verbatim: "pure").foregroundStyle(.secondary)
                Text(verbatim: "t")
                // A dotless i with the pin in place of its dot.
                Text(verbatim: "\u{0131}")
                    .overlay(alignment: .top) {
                        Circle()
                            .fill(Self.pinGold)
                            .overlay(Circle().strokeBorder(Self.pinRing, lineWidth: 1.4))
                            .frame(width: Self.size * 0.36, height: Self.size * 0.36)
                            .offset(y: Self.size * 0.08)
                    }
                Text(verbatim: "eba")
            }
            .font(font)
            .foregroundStyle(.primary)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PureTieba 首页")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("home-wordmark")
    }
}
