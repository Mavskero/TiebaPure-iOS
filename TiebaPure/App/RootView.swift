import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase
    @State private var account: Account?
    @State private var lastScenePhase: ScenePhase = .inactive
    @State private var didLoadAccount = false
    @State private var homePreview: [ThreadSummary] = []
    @State private var externalRoute: ExternalRoute?
    @State private var accountTransitionTask: Task<Void, Never>?
    @State private var accountTransitionGeneration = 0
    @State private var expiringSession: AccountSessionIdentity?
    @State private var sessionExpirationTask: Task<Void, Never>?
    @State private var sessionExpirationNotice: SessionExpirationNotice?

    var body: some View {
        Group {
            if didLoadAccount == false {
                TiebaPureTheme.ColorToken.readerGroupedBackground.ignoresSafeArea()
            } else {
                MainTabView(account: account, homePreview: homePreview)
            }
        }
        .task {
            let generation = accountTransitionGeneration
            let loadedAccount = try? await environment.accountStore.load()
            guard generation == accountTransitionGeneration else { return }
            await updateAccount(loadedAccount, generation: generation)
            guard generation == accountTransitionGeneration else { return }
            didLoadAccount = true
            await signAutomaticallyIfNeeded()
        }
        .onChange(of: scenePhase) { newPhase in
            let previousPhase = lastScenePhase
            lastScenePhase = newPhase
            // Flush stale idle connections as soon as the app leaves the
            // background (covering both .background -> .inactive -> .active
            // and direct .background -> .active transitions).
            if previousPhase == .background, newPhase != .background {
                environment.resetNetworkConnections()
            }
            // "First open of the day" also covers returning from the
            // background: the store's own per-day stamp keeps it to one run.
            guard previousPhase == .background, newPhase == .active else { return }
            Task { await signAutomaticallyIfNeeded() }
        }
        .onReceive(environment.accountStore.accountDidChange) { newAccount in
            accountTransitionGeneration &+= 1
            let generation = accountTransitionGeneration
            accountTransitionTask?.cancel()
            accountTransitionTask = Task { @MainActor in
                await updateAccount(newAccount, generation: generation)
                guard Task.isCancelled == false,
                      generation == accountTransitionGeneration else { return }
                didLoadAccount = true
                await signAutomaticallyIfNeeded()
            }
        }
        .onReceive(environment.sessionExpirationMonitor.expiredSessions) { session in
            handleSessionExpiration(session)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didReceiveMemoryWarningNotification
        )) { _ in
            InlineContentTextMeasurementCache.drain()
            InlineContentTextViewPool.drain()
            Task {
                await TiebaImagePipeline.shared.releaseDecodedImageCache()
            }
        }
        .onOpenURL { url in
            guard let route = ExternalRoute.parse(url) else { return }
            externalRoute = route
        }
        .fullScreenCover(item: $externalRoute) { route in
            ExternalRouteView(account: account, route: route) {
                externalRoute = nil
            }
        }
        .alert(item: $sessionExpirationNotice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.message),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    private func signAutomaticallyIfNeeded() async {
        await environment.forumSignCoordinator.signAutomaticallyIfNeeded(account: account)
    }

    @MainActor
    private func handleSessionExpiration(_ session: AccountSessionIdentity) {
        guard SessionExpirationHandlingPolicy.shouldHandle(
            reportedSession: session,
            currentAccount: account,
            expiringSession: expiringSession
        ) else { return }

        expiringSession = session
        sessionExpirationNotice = .expired()
        sessionExpirationTask = Task { @MainActor in
            do {
                try await environment.logoutCoordinator.logOut()
            } catch is CancellationError {
                if account?.sessionIdentity == session {
                    expiringSession = nil
                }
            } catch {
                if account?.sessionIdentity == session {
                    expiringSession = nil
                    sessionExpirationNotice = .logoutFailed(
                        reason: ReaderErrorMessage.message(for: error)
                    )
                }
            }
            sessionExpirationTask = nil
        }
    }

    @MainActor
    private func updateAccount(_ newAccount: Account?, generation: Int) async {
        let previousAccount = account
        let invalidatedAccountID = AccountTransitionPolicy.invalidatedAccountID(
            previous: previousAccount,
            next: newAccount
        )
        let invalidatedSession = AccountTransitionPolicy.invalidatedSession(
            previous: previousAccount,
            next: newAccount
        )
        if let invalidatedSession {
            environment.socialMutationCoordinator.establishInvalidationBarrier(
                session: invalidatedSession
            )
            environment.forumSignCoordinator.establishInvalidationBarrier(
                session: invalidatedSession
            )
        }
        if let invalidatedAccountID {
            environment.contentSubmissionCoordinator.establishInvalidationBarrier(
                accountID: invalidatedAccountID
            )
        }
        var socialDrain: Task<Void, Never>?
        if let invalidatedSession {
            socialDrain = Task { @MainActor in
                await environment.socialMutationCoordinator.drainInvalidatedOperations(
                    session: invalidatedSession
                )
            }
        }
        var contentDrain: Task<Void, Never>?
        if let invalidatedAccountID {
            contentDrain = Task { @MainActor in
                await environment.contentSubmissionCoordinator.drainInvalidatedOperations(
                    accountID: invalidatedAccountID
                )
            }
        }
        var forumSignDrain: Task<Void, Never>?
        if let invalidatedSession {
            forumSignDrain = Task { @MainActor in
                await environment.forumSignCoordinator.drainInvalidatedOperations(
                    session: invalidatedSession
                )
            }
        }
        if let socialDrain {
            await socialDrain.value
        }
        if let contentDrain {
            await contentDrain.value
        }
        if let forumSignDrain {
            await forumSignDrain.value
        }
        defer {
            if let invalidatedAccountID {
                environment.contentSubmissionCoordinator.endInvalidation(
                    accountID: invalidatedAccountID
                )
            }
            if let invalidatedSession {
                environment.forumSignCoordinator.endInvalidation(
                    session: invalidatedSession
                )
                environment.socialMutationCoordinator.endInvalidation(
                    session: invalidatedSession
                )
            }
        }

        if let previousAccount, invalidatedSession != nil {
            environment.socialRelationshipState.reset(accountID: previousAccount.id)
        }
        guard Task.isCancelled == false,
              generation == accountTransitionGeneration else { return }
        if !didLoadAccount || previousAccount?.sessionIdentity != newAccount?.sessionIdentity {
            let preview = await environment.launchCache.restore(for: newAccount)
            guard !Task.isCancelled, generation == accountTransitionGeneration else { return }
            homePreview = preview.home ?? []
            environment.followedForums.start(account: newAccount, cached: preview.forums)
        }
        account = newAccount
        if newAccount?.sessionIdentity != expiringSession {
            expiringSession = nil
        }
        if AccountTransitionPolicy.shouldReleaseGlobalInvalidation(
            previous: previousAccount,
            next: newAccount
        ) {
            // A successful logout deliberately leaves the global submission
            // barrier active. Release it only after the replacement account is
            // the session visible to the application.
            environment.contentSubmissionCoordinator.endInvalidation()
            environment.socialMutationCoordinator.endInvalidation()
            environment.forumSignCoordinator.endInvalidation()
        }
    }
}

private struct SessionExpirationNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String

    static func expired() -> SessionExpirationNotice {
        SessionExpirationNotice(
            title: "登录已失效",
            message: "当前账号的登录状态已失效，应用将退出该账号，请重新登录。"
        )
    }

    static func logoutFailed(reason: String) -> SessionExpirationNotice {
        SessionExpirationNotice(
            title: "自动退出失败",
            message: "登录状态已失效，但未能清理本机账号数据。\(reason)"
        )
    }
}

enum AccountTransitionPolicy {
    static func invalidatedSession(
        previous: Account?,
        next: Account?
    ) -> AccountSessionIdentity? {
        guard let previous else { return nil }
        guard next?.sessionIdentity == previous.sessionIdentity else {
            return previous.sessionIdentity
        }
        return nil
    }

    static func invalidatedAccountID(previous: Account?, next: Account?) -> String? {
        invalidatedSession(previous: previous, next: next)?.accountID
    }

    static func shouldReleaseGlobalInvalidation(previous: Account?, next: Account?) -> Bool {
        previous == nil && next != nil
    }
}

/// Container for externally opened destinations. A cover with its own stack
/// keeps deep links independent of whichever tab and stack the user was in.
private struct ExternalRouteView: View {
    let account: Account?
    let route: ExternalRoute
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch route {
                case let .thread(id, postID):
                    ThreadDetailView(account: account, threadID: id, initialPostID: postID)
                case let .forum(name):
                    ForumThreadsView(account: account, forum: Forum(
                        id: 0,
                        name: name,
                        displayName: name.hasSuffix("吧") ? name : "\(name)吧",
                        avatarURL: nil,
                        memberCount: 0,
                        threadCount: 0
                    ))
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭", action: onClose)
                        .accessibilityIdentifier("external-route-close")
                }
            }
        }
    }
}

private struct MainTabView: View {
    let account: Account?
    let homePreview: [ThreadSummary]
    @State private var selectedTab = RootTab.launchTab()
    @State private var homeRefreshToken = 0

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                modernTabView
            } else {
                legacyTabView
            }
        }
        .background(
            TabSelectionObserver(onSwipe: { translation, velocity in
                if let tab = selectedTab.destination(translation: translation, velocity: velocity) {
                    selectedTab = tab
                }
            }) {
                homeRefreshToken += 1
            }
        )
        .background(EdgeBackInstaller().frame(width: 0, height: 0).accessibilityHidden(true))
        .onAppear { updateEdgeBackRoot() }
        .onChange(of: selectedTab) { _ in updateEdgeBackRoot() }
    }

    /// Edge Back at the root of the tabs, as Android's Back: 进吧 / 我的 go
    /// to 首页; 首页 scrolls to the top and refreshes, the same as tapping
    /// its tab again.
    private func updateEdgeBackRoot() {
        // Another tab: a swipe after this is a new Back, never the second swipe of "再滑一次退出".
        EdgeBackRoot.disarmExit()
        DuoSplitEdgeBackCoordinator.setSelectedTab(selectedTab)
        EdgeBackRoot.goHome = selectedTab == .home ? nil : { selectedTab = .home }
        EdgeBackRoot.refreshHome = { homeRefreshToken += 1 }
    }

    @available(iOS 18.0, *)
    private var modernTabView: some View {
        TabView(selection: tabSelection) {
            Tab(RootTab.home.title, systemImage: "house", value: RootTab.home) {
                HomeView(account: account, homePreview: homePreview, refreshToken: homeRefreshToken)
                    .duoPortraitSingleColumn()
            }

            Tab(RootTab.forums.title, systemImage: "square.grid.2x2", value: RootTab.forums) {
                ForumHubView(account: account)
                    .duoPortraitSingleColumn()
            }

            Tab(RootTab.me.title, systemImage: "person.circle", value: RootTab.me) {
                MeView(account: account)
            }
        }
    }

    private var legacyTabView: some View {
        TabView(selection: tabSelection) {
            HomeView(account: account, homePreview: homePreview, refreshToken: homeRefreshToken)
                .duoPortraitSingleColumn()
                .tabItem {
                    Label(RootTab.home.title, systemImage: "house")
                }
                .tag(RootTab.home)

            ForumHubView(account: account)
                .duoPortraitSingleColumn()
                .tabItem {
                    Label(RootTab.forums.title, systemImage: "square.grid.2x2")
                }
                .tag(RootTab.forums)

            MeView(account: account)
                .tabItem {
                    Label(RootTab.me.title, systemImage: "person.circle")
                }
                .tag(RootTab.me)
        }
    }

    private var tabSelection: Binding<RootTab> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                selectedTab = newValue
            }
        )
    }
}

enum RootTab: String, CaseIterable {
    case home
    case forums
    case me

    static let launchKey = "navigation.launchTab"

    static func launchTab(defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: launchKey).flatMap(Self.init(rawValue:)) ?? .home
    }

    var title: String {
        switch self {
        case .home: "首页"
        case .forums: "进吧"
        case .me: "我的"
        }
    }

    func destination(translation: CGPoint, velocity: CGPoint) -> Self? {
        let dx = translation.x
        let speed = dx < 0 ? -velocity.x : velocity.x
        guard abs(dx) > 1.75 * abs(translation.y),
              (abs(dx) >= 60 && speed > -200) || (abs(dx) >= 24 && speed > 500),
              let index = Self.allCases.firstIndex(of: self) else { return nil }
        return Self(tabIndex: index + (dx < 0 ? 1 : -1))
    }
}

struct TabSelectionObserver: UIViewControllerRepresentable {
    let onSwipe: (CGPoint, CGPoint) -> Void
    let onReselectHome: () -> Void

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(onReselectHome: onReselectHome)
        coordinator.onSwipe = onSwipe
        return coordinator
    }

    func makeUIViewController(context: Context) -> Controller {
        Controller(coordinator: context.coordinator)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onReselectHome = onReselectHome
        controller.coordinator = context.coordinator
        controller.isObservationActive = true
        controller.attachToTabBarController()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: Coordinator) {
        controller.isObservationActive = false
        coordinator.detach()
    }

    final class Controller: UIViewController {
        var coordinator: Coordinator
        var isObservationActive = true

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachToTabBarController()
        }

        func attachToTabBarController() {
            guard isObservationActive else { return }
            var visited = Set<ObjectIdentifier>()
            guard let tabBarController = tabBarController ?? findTabBarController(
                from: view.window?.rootViewController,
                visited: &visited
            ) else {
                return
            }
            coordinator.attach(to: tabBarController)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isObservationActive else { return }
                var currentVisited = Set<ObjectIdentifier>()
                guard let currentController = self.tabBarController ?? self.findTabBarController(
                    from: self.view.window?.rootViewController,
                    visited: &currentVisited
                ) else {
                    return
                }
                self.coordinator.attach(to: currentController)
            }
        }

        private func findTabBarController(
            from controller: UIViewController?,
            visited: inout Set<ObjectIdentifier>
        ) -> UITabBarController? {
            guard let controller else { return nil }
            guard visited.insert(ObjectIdentifier(controller)).inserted else { return nil }
            if let tabBarController = controller as? UITabBarController {
                return tabBarController
            }
            if let found = findTabBarController(from: controller.presentedViewController, visited: &visited) {
                return found
            }
            for child in controller.children {
                if let found = findTabBarController(from: child, visited: &visited) {
                    return found
                }
            }
            return nil
        }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate, UIGestureRecognizerDelegate {
        var onReselectHome: () -> Void
        var onSwipe: ((CGPoint, CGPoint) -> Void)?
        private lazy var swipe: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipe))
            pan.maximumNumberOfTouches = 1
            pan.delaysTouchesEnded = false
            pan.delegate = self
            return pan
        }()
        private weak var observedController: UITabBarController?
        private weak var previousDelegate: UITabBarControllerDelegate?

        init(onReselectHome: @escaping () -> Void) {
            self.onReselectHome = onReselectHome
        }

        func attach(to tabBarController: UITabBarController) {
            guard observedController !== tabBarController || tabBarController.delegate !== self else {
                return
            }
            detach()
            previousDelegate = tabBarController.delegate
            observedController = tabBarController
            tabBarController.delegate = self
            tabBarController.view.addGestureRecognizer(swipe)
        }

        func detach() {
            swipe.view?.removeGestureRecognizer(swipe)
            if let observedController, observedController.delegate === self {
                observedController.delegate = previousDelegate
            }
            observedController = nil
            previousDelegate = nil
        }

        @objc private func handleSwipe(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .ended else { return }
            onSwipe?(pan.translation(in: pan.view), pan.velocity(in: pan.view))
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let content = observedController?.selectedViewController?.viewIfLoaded,
                  let target = touch.view, target.isDescendant(of: content) else { return false }
            var ancestor: UIView? = target
            while let view = ancestor, view !== content {
                if view is UITextInput || view is UINavigationBar || view is UISlider { return false }
                if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
                   scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 {
                    return false
                }
                ancestor = view.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let window = gesture.view?.window else { return false }
            let velocity = swipe.velocity(in: window)
            guard abs(velocity.x) > 1.75 * abs(velocity.y) else { return false }
            // EdgeBackPan has priority over every pan in the window. Reuse
            // its navigation resolution to exclude keyboards, pushed pages,
            // sheets, search, and an open Duo reading pane.
            switch EdgeBackStep.resolve(in: window, at: gesture.location(in: window)) {
            case .home, .refresh, .exit: return true
            default: return false
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }

        @available(iOS 18.0, *)
        func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
            // Modern SwiftUI tabs can dispatch the UITab delegate callback
            // instead of the view-controller one.
            if tabBarController.selectedTab === tab, tabBarController.tabs.first === tab {
                onReselectHome()
                return false
            }
            return previousDelegate?.tabBarController?(tabBarController, shouldSelectTab: tab) ?? true
        }

        func tabBarController(
            _ tabBarController: UITabBarController,
            shouldSelect viewController: UIViewController
        ) -> Bool {
            if tabBarController.selectedViewController === viewController,
               tabBarController.viewControllers?.first === viewController {
                // Home owns both returning to its root and refreshing. Letting
                // UIKit reselect first can pop the navigation path before the
                // SwiftUI callback decides which action the user requested.
                onReselectHome()
                return false
            }
            return previousDelegate?.tabBarController?(
                tabBarController,
                shouldSelect: viewController
            ) ?? true
        }

        func tabBarController(
            _ tabBarController: UITabBarController,
            didSelect viewController: UIViewController
        ) {
            previousDelegate?.tabBarController?(tabBarController, didSelect: viewController)
        }

        override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || previousDelegate?.responds(to: aSelector) == true
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if previousDelegate?.responds(to: aSelector) == true {
                return previousDelegate
            }
            return super.forwardingTarget(for: aSelector)
        }
    }
}

enum RootTabHitTester {
    static func tab(at point: CGPoint, itemFrames: [CGRect]) -> RootTab? {
        guard let index = itemFrames.firstIndex(where: { $0.contains(point) }) else { return nil }
        return RootTab(tabIndex: index)
    }
}

extension RootTab {
    init?(tabIndex: Int) {
        guard Self.allCases.indices.contains(tabIndex) else { return nil }
        self = Self.allCases[tabIndex]
    }
}
