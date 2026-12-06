import SwiftUI

enum ThreadDetailInitialDestination: Hashable {
    case replies
}

/// Identity of a thread shown in the trailing detail column of the
/// regular-width reader layout.
struct ReaderSplitThreadRoute: Hashable {
    let threadID: Int64
    let forumID: Int64?
    let initialPostID: UInt64?
    let initialDestination: ThreadDetailInitialDestination?
    let ownThreadDeletionTarget: OwnThreadDeletionTarget?
    let mainPostFallback: ThreadMainPostFallback?

    init(
        threadID: Int64,
        forumID: Int64?,
        initialPostID: UInt64? = nil,
        initialDestination: ThreadDetailInitialDestination? = nil,
        ownThreadDeletionTarget: OwnThreadDeletionTarget? = nil,
        mainPostFallback: ThreadMainPostFallback? = nil
    ) {
        self.threadID = threadID
        self.forumID = forumID
        self.initialPostID = initialPostID
        self.initialDestination = initialDestination
        self.ownThreadDeletionTarget = ownThreadDeletionTarget
        self.mainPostFallback = mainPostFallback
    }
}

/// Action injected into the leading column of `ReaderSplitLayout`. Thread
/// lists that find it hand thread opens to the shared detail column instead
/// of pushing onto their local stack. The detail column deliberately leaves
/// it unset so lists pushed inside the detail column keep plain pushes.
struct ReaderSplitOpenThreadAction {
    let open: (ReaderSplitThreadRoute) -> Void

    func callAsFunction(_ route: ReaderSplitThreadRoute) {
        open(route)
    }
}

private struct ReaderSplitOpenThreadKey: EnvironmentKey {
    static let defaultValue: ReaderSplitOpenThreadAction? = nil
}

private struct ReaderSplitListColumnKey: EnvironmentKey {
    static let defaultValue = false
}

private struct IgnoresTrailingInsetInListColumnKey: EnvironmentKey {
    static let defaultValue = false
}

private struct IsSplitDetailOpenKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ReaderSplitSelectedThreadIDKey: EnvironmentKey {
    static let defaultValue: Int64? = nil
}

extension EnvironmentValues {
    var readerSplitOpenThread: ReaderSplitOpenThreadAction? {
        get { self[ReaderSplitOpenThreadKey.self] }
        set { self[ReaderSplitOpenThreadKey.self] = newValue }
    }

    var isReaderSplitListColumn: Bool {
        get { self[ReaderSplitListColumnKey.self] }
        set { self[ReaderSplitListColumnKey.self] = newValue }
    }

    var ignoresTrailingInsetInListColumn: Bool {
        get { self[IgnoresTrailingInsetInListColumnKey.self] }
        set { self[IgnoresTrailingInsetInListColumnKey.self] = newValue }
    }

    var isSplitDetailOpen: Bool {
        get { self[IsSplitDetailOpenKey.self] }
        set { self[IsSplitDetailOpenKey.self] = newValue }
    }

    var readerSplitSelectedThreadID: Int64? {
        get { self[ReaderSplitSelectedThreadIDKey.self] }
        set { self[ReaderSplitSelectedThreadIDKey.self] = newValue }
    }
}

private struct ReaderSplitListColumnInsetsModifier: ViewModifier {
    @Environment(\.ignoresTrailingInsetInListColumn) private var ignoresTrailing

    func body(content: Content) -> some View {
        content.ignoresSafeArea(.container, edges: ignoresTrailing ? .trailing : [])
    }
}

extension View {
    /// In the Duo split list column, neither the root list nor pushed
    /// destinations reach the screen's trailing edge (where the floating tab
    /// bar / status strip sits), yet `NavigationStack` still forwards that
    /// trailing safe-area inset to every pushed page. Stripping it on every
    /// page in the list column prevents an empty trailing strip beside the
    /// fold divider while leaving the detail column and single-column layouts
    /// untouched.
    func readerSplitListColumnInsets() -> some View {
        modifier(ReaderSplitListColumnInsetsModifier())
    }
}

enum ReaderSplitColumnWidthPolicy {
    private static let minimumListWidth: CGFloat = 320
    private static let maximumListWidth: CGFloat = 560
    private static let minimumDetailWidth: CGFloat = 440
    private static let listFraction: CGFloat = 0.4

    static func preferredWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return 400 }
        let maximumLeavingDetail = max(containerWidth - minimumDetailWidth, 0)
        return min(
            max(containerWidth * listFraction, minimumListWidth),
            min(maximumListWidth, maximumLeavingDetail)
        )
    }
}

/// Detail-column resting state before any thread is selected.
struct ReaderSplitDetailPlaceholder: View {
    var body: some View {
        CompatibleUnavailableView(
            "选择一个帖子开始阅读",
            systemImage: "text.bubble",
            description: Text("从左侧列表中打开的帖子会显示在这里。")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TiebaPureTheme.ColorToken.readerGroupedBackground)
        .accessibilityIdentifier("split-detail-placeholder")
    }
}

/// Two-column reader layout for regular-width screens. The leading column
/// hosts the tab's existing navigation stack; thread opens from lists inside
/// it land in a shared detail column. Compact width keeps the plain stack so
/// iPhone and narrow iPad Split View behavior is unchanged.
///
/// On iPhone Duo inner screen (landscape), the detail pane stays collapsed
/// until a thread or split search is actually opened — matching HupuX — and
/// slides in/out from the trailing edge while the list column smoothly
/// contracts and expands on the same curve.
struct ReaderSplitLayout<
    Route: Hashable,
    ListColumn: View,
    DetailRoot: View,
    DuoExternalDetail: View
>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastIsSplit: Bool?
    @State private var stripsTrailingInset = false
    @State private var trailingInsetGeneration = 0

    let account: Account?
    let tab: RootTab?
    @Binding var navigationPath: [Route]
    @Binding var detailPath: [ReaderSplitThreadRoute]
    var hasExternalDetail: Bool
    var closeExternalDetail: (() -> Void)?
    var openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)?
    var openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)?
    let listColumn: () -> ListColumn
    let detailRoot: (ReaderSplitDetailPlaceholder) -> DetailRoot
    let duoExternalDetail: () -> DuoExternalDetail

    init(
        account: Account?,
        tab: RootTab? = nil,
        navigationPath: Binding<[Route]>,
        detailPath: Binding<[ReaderSplitThreadRoute]>,
        hasExternalDetail: Bool = false,
        closeExternalDetail: (() -> Void)? = nil,
        openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)? = nil,
        openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)? = nil,
        @ViewBuilder listColumn: @escaping () -> ListColumn,
        detailRoot: @escaping (ReaderSplitDetailPlaceholder) -> DetailRoot,
        @ViewBuilder duoExternalDetail: @escaping () -> DuoExternalDetail
    ) {
        self.account = account
        self.tab = tab
        _navigationPath = navigationPath
        _detailPath = detailPath
        self.hasExternalDetail = hasExternalDetail
        self.closeExternalDetail = closeExternalDetail
        self.openThreadInDetail = openThreadInDetail
        self.openThreadInCompact = openThreadInCompact
        self.listColumn = listColumn
        self.detailRoot = detailRoot
        self.duoExternalDetail = duoExternalDetail
    }

    var body: some View {
        if DuoDevice.isDuoHardware {
            GeometryReader { geometry in
                let isSplit = horizontalSizeClass == .regular
                duoNavigation(
                    isSplit: isSplit,
                    containerSize: geometry.size,
                    plan: DuoLayoutPolicy.plan(
                        size: geometry.size,
                        fold: isSplit ? DuoLayoutPolicy.fold(in: geometry) : nil
                    )
                )
            }
        } else if horizontalSizeClass == .regular {
            GeometryReader { geometry in
                let leadingColumnWidth = ReaderSplitColumnWidthPolicy.preferredWidth(
                    containerWidth: geometry.size.width
                )

                splitNavigation(leadingColumnWidth: leadingColumnWidth)
            }
        } else {
            compactNavigation
        }
    }

    private func splitNavigation(leadingColumnWidth: CGFloat) -> some View {
        NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
            splitListNavigation(leadingColumnWidth: leadingColumnWidth)
        } detail: {
            detailStack
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var detailStack: some View {
        NavigationStack(path: $detailPath) {
            detailRoot(ReaderSplitDetailPlaceholder())
                .navigationDestination(for: ReaderSplitThreadRoute.self) { route in
                    ThreadDetailView(
                        account: account,
                        threadID: route.threadID,
                        forumID: route.forumID,
                        initialPostID: route.initialPostID,
                        initialDestination: route.initialDestination,
                        ownThreadDeletionTarget: route.ownThreadDeletionTarget,
                        mainPostFallback: route.mainPostFallback
                    )
                    // Replacing the selection must never reuse the
                    // previous thread's loaded state.
                    .id(route)
                }
        }
    }

    private var hasDetail: Bool {
        detailPath.isEmpty == false || hasExternalDetail
    }

    private var disablesAnimations: Bool {
        HomeRefreshAnimationPolicy.disablesUITestAnimations(
            arguments: ProcessInfo.processInfo.arguments
        )
    }

    /// iPhone Duo layout. Keeps `duoListColumn` as one persistent
    /// `NavigationStack` across outer screen, inner portrait, inner full-width,
    /// and inner split states so pushed pages never lose their loaded state or
    /// scroll position. When no thread or search is open, the list fills the
    /// whole width; opening one slides the reading pane in from the trailing
    /// edge (matching HupuX).
    private func duoNavigation(
        isSplit: Bool,
        containerSize: CGSize,
        plan: DuoSplitPlan
    ) -> some View {
        let isDetailOpen = DuoLayoutPolicy.showsDetailPane(
            isSplit: isSplit,
            hasDetail: hasDetail
        )
        let listWidth = isDetailOpen
            ? min(max(plan.listWidth, 0), containerSize.width)
            : containerSize.width
        let gap = isDetailOpen
            ? min(plan.gap, max(containerSize.width - listWidth, 0))
            : 0
        let detailPaneWidth = max(0, containerSize.width - listWidth)
        // Animate only when toggling the detail pane inside the same split
        // posture; folding/unfolding/rotating snaps cleanly without sliding.
        let animatesDetailToggle = lastIsSplit == isSplit
        let splitAnimation = animatesDetailToggle
            ? DuoLayoutPolicy.splitAnimation(
                reduceMotion: reduceMotion,
                disablesAnimations: disablesAnimations
            )
            : nil

        return duoListColumn(
            isSplit: isSplit,
            isDetailOpen: isDetailOpen,
            stripsTrailingInset: isSplit && stripsTrailingInset
        )
            .frame(
                width: listWidth,
                height: containerSize.height,
                alignment: .topLeading
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .trailing) {
                if isDetailOpen {
                    duoDetailOverlay(
                        plan: plan,
                        gap: gap,
                        deferDelay: animatesDetailToggle && disablesAnimations == false
                            ? (reduceMotion ? 0.22 : 0.36)
                            : 0
                    )
                        .frame(width: detailPaneWidth, height: containerSize.height)
                        .background(TiebaPureTheme.ColorToken.readerGroupedBackground)
                        .transition(.move(edge: .trailing))
                }
            }
            .clipped()
            .background(TiebaPureTheme.ColorToken.readerGroupedBackground.ignoresSafeArea())
            .animation(splitAnimation, value: isDetailOpen)
            .onAppear {
                lastIsSplit = isSplit
                stripsTrailingInset = isDetailOpen
                syncEdgeBackDetailCloser(isDetailOpen: isDetailOpen)
            }
            .onChange(of: isSplit) { newValue in
                lastIsSplit = newValue
                let nextOpen = DuoLayoutPolicy.showsDetailPane(
                    isSplit: newValue,
                    hasDetail: hasDetail
                )
                trailingInsetGeneration &+= 1
                stripsTrailingInset = nextOpen
                syncEdgeBackDetailCloser(isDetailOpen: nextOpen)
            }
            .onChange(of: isDetailOpen) { newValue in
                syncTrailingInset(
                    isDetailOpen: newValue,
                    animated: lastIsSplit == isSplit && disablesAnimations == false
                )
                syncEdgeBackDetailCloser(isDetailOpen: newValue)
                SplitTapAnchor.restoreSoon()
            }
            .onDisappear {
                if let tab {
                    DuoSplitEdgeBackCoordinator.setDetailCloser(nil, for: tab)
                }
            }
    }

    private func syncTrailingInset(isDetailOpen: Bool, animated: Bool) {
        trailingInsetGeneration &+= 1
        guard animated else {
            stripsTrailingInset = isDetailOpen
            return
        }
        let generation = trailingInsetGeneration
        if isDetailOpen {
            // Delay stripping the trailing inset by one beat until the column
            // has started contracting below full width; turning it on at t=0
            // while still at 867pt briefly expands ScrollView into the 84pt
            // rail and shifts centered 680pt cards ~40pt right before shrinking.
            let delay = reduceMotion ? 0.03 : 0.06
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard trailingInsetGeneration == generation else { return }
                stripsTrailingInset = true
            }
            return
        }
        // Keep the trailing inset stripped while the left column expands past
        // narrow split width so it never crushes by 84pt at t=0, then restore
        // it as the column approaches full width so centered cards glide
        // monotonically to their resting position without overshooting right.
        let delay = reduceMotion ? 0.09 : 0.16
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard trailingInsetGeneration == generation else { return }
            stripsTrailingInset = false
        }
    }

    private func duoListPath(isSplit: Bool) -> Binding<[Route]> {
        Binding(
            get: { navigationPath },
            set: { newValue in
                let popped = newValue.count < navigationPath.count
                navigationPath = newValue
                // Leaving a pushed list (e.g. exiting a forum back to 进吧)
                // closes the open detail pane alongside it, matching HupuX.
                if isSplit, popped, hasDetail {
                    closeDetail()
                }
            }
        )
    }

    private func duoListColumn(
        isSplit: Bool,
        isDetailOpen: Bool,
        stripsTrailingInset: Bool
    ) -> some View {
        NavigationStack(path: duoListPath(isSplit: isSplit)) {
            listColumn()
                // When the reading pane is open, the list column no longer
                // touches the screen's right edge where the floating tab bar /
                // status rail sits, yet NavigationStack still forwards that
                // 84pt trailing inset into every page. Strip it inside the
                // stack (matching HupuX) so unsplit lists keep clear of the
                // right rail without expanding the outer stack frame on open.
                .readerSplitListColumnInsets()
        }
        .environment(\.ignoresTrailingInsetInListColumn, stripsTrailingInset)
        .environment(\.isReaderSplitListColumn, isSplit)
        .environment(\.isSplitDetailOpen, isDetailOpen)
        .environment(
            \.readerSplitSelectedThreadID,
            isDetailOpen ? detailPath.last?.threadID : nil
        )
        .environment(
            \.readerSplitOpenThread,
            isSplit ? ReaderSplitOpenThreadAction(open: resolvedOpenThread) : compactOpenThreadAction
        )
    }

    private func duoDetailOverlay(
        plan: DuoSplitPlan,
        gap: CGFloat,
        deferDelay: Double
    ) -> some View {
        HStack(spacing: 0) {
            duoFoldSeparator(plan: plan)
                .frame(width: max(gap, 1 / max(displayScale, 1)))
            DuoDeferredDetailShell(delay: deferDelay) {
                duoDetailStack
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var duoDetailStack: some View {
        NavigationStack {
            Group {
                if let route = detailPath.last {
                    ThreadDetailView(
                        account: account,
                        threadID: route.threadID,
                        forumID: route.forumID,
                        initialPostID: route.initialPostID,
                        initialDestination: route.initialDestination,
                        ownThreadDeletionTarget: route.ownThreadDeletionTarget,
                        mainPostFallback: route.mainPostFallback
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            duoDetailCloseButton
                        }
                    }
                } else if hasExternalDetail {
                    duoExternalDetail()
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                duoDetailCloseButton
                            }
                        }
                }
            }
        }
        .id(duoDetailIdentity)
    }

    private var duoDetailIdentity: DuoDetailRootIdentity {
        if let route = detailPath.last {
            return .thread(route)
        }
        return .external
    }

    private var duoDetailCloseButton: some View {
        Button(action: closeDetail) {
            Image(systemName: "chevron.left")
                .font(.body.weight(.semibold))
        }
        .minTouchTarget()
        .accessibilityLabel("关闭右侧内容")
        .accessibilityIdentifier("split-detail-close-button")
    }

    private func closeDetail() {
        SplitTapAnchor.captureSelectedIfNeeded()
        detailPath = []
        closeExternalDetail?()
    }

    private func syncEdgeBackDetailCloser(isDetailOpen: Bool) {
        guard let tab else { return }
        DuoSplitEdgeBackCoordinator.setDetailCloser(
            isDetailOpen ? { closeDetail() } : nil,
            for: tab
        )
    }

    /// A hairline between the columns, widened to cover the fold band so
    /// nothing readable sits on the crease.
    private func duoFoldSeparator(plan: DuoSplitPlan) -> some View {
        ZStack {
            if plan.gap > 0 {
                TiebaPureTheme.ColorToken.readerGroupedBackground
            }
            Rectangle()
                .fill(Color(uiColor: .separator))
                .frame(width: 1 / max(displayScale, 1))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func splitListNavigation(leadingColumnWidth: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            // A sidebar toggle could hide the list and strand the detail
            // thread without a way back.
            splitListStack
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(leadingColumnWidth)
                .environment(\.isReaderSplitListColumn, true)
                .environment(\.isSplitDetailOpen, hasDetail)
                .environment(
                    \.readerSplitSelectedThreadID,
                    detailPath.last?.threadID
                )
                .environment(
                    \.readerSplitOpenThread,
                    ReaderSplitOpenThreadAction(open: resolvedOpenThread)
                )
        } else {
            splitListStack
                .navigationSplitViewColumnWidth(leadingColumnWidth)
                .environment(\.isReaderSplitListColumn, true)
                .environment(\.isSplitDetailOpen, hasDetail)
                .environment(
                    \.readerSplitSelectedThreadID,
                    detailPath.last?.threadID
                )
                .environment(
                    \.readerSplitOpenThread,
                    ReaderSplitOpenThreadAction(open: resolvedOpenThread)
                )
        }
    }

    private var splitListStack: some View {
        NavigationStack(path: $navigationPath) {
            listColumn()
        }
    }

    private var compactNavigation: some View {
        NavigationStack(path: $navigationPath) {
            listColumn()
        }
        // A compact handler lets the parent keep ownership of a thread opened
        // by a nested list. The same selection remains transferable when the
        // horizontal size class changes between compact and regular.
        .environment(\.readerSplitOpenThread, compactOpenThreadAction)
    }

    private var resolvedOpenThread: (ReaderSplitThreadRoute) -> Void {
        openThreadInDetail ?? { route in detailPath = [route] }
    }

    private var compactOpenThreadAction: ReaderSplitOpenThreadAction? {
        openThreadInCompact.map { ReaderSplitOpenThreadAction(open: $0) }
    }
}

private enum DuoDetailRootIdentity: Hashable {
    case thread(ReaderSplitThreadRoute)
    case external
}

/// Defers mounting the detail `NavigationStack` until the reading pane's
/// slide-in animation finishes (matching HupuX's `DeferredFirstFrame`),
/// keeping the main thread free so the left column contracts smoothly without
/// stalling halfway. Switching threads while already open renders immediately.
private struct DuoDeferredDetailShell<Content: View>: View {
    let delay: Double
    @ViewBuilder let content: () -> Content
    @State private var isReady: Bool

    init(delay: Double, @ViewBuilder content: @escaping () -> Content) {
        self.delay = delay
        self.content = content
        _isReady = State(initialValue: delay <= 0)
    }

    var body: some View {
        ZStack {
            if isReady {
                content()
            } else {
                TiebaPureTheme.ColorToken.readerGroupedBackground
                    .ignoresSafeArea()
            }
        }
        .task {
            guard isReady == false else { return }
            await Task.yield()
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard Task.isCancelled == false else { return }
            isReady = true
        }
    }
}

extension ReaderSplitLayout where DuoExternalDetail == EmptyView {
    init(
        account: Account?,
        tab: RootTab? = nil,
        navigationPath: Binding<[Route]>,
        detailPath: Binding<[ReaderSplitThreadRoute]>,
        openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)? = nil,
        openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)? = nil,
        @ViewBuilder listColumn: @escaping () -> ListColumn,
        detailRoot: @escaping (ReaderSplitDetailPlaceholder) -> DetailRoot
    ) {
        self.init(
            account: account,
            tab: tab,
            navigationPath: navigationPath,
            detailPath: detailPath,
            hasExternalDetail: false,
            closeExternalDetail: nil,
            openThreadInDetail: openThreadInDetail,
            openThreadInCompact: openThreadInCompact,
            listColumn: listColumn,
            detailRoot: detailRoot,
            duoExternalDetail: { EmptyView() }
        )
    }
}

extension ReaderSplitLayout
where DetailRoot == ReaderSplitDetailPlaceholder, DuoExternalDetail == EmptyView {
    init(
        account: Account?,
        tab: RootTab? = nil,
        navigationPath: Binding<[Route]>,
        detailPath: Binding<[ReaderSplitThreadRoute]>,
        openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)? = nil,
        openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)? = nil,
        @ViewBuilder listColumn: @escaping () -> ListColumn
    ) {
        self.init(
            account: account,
            tab: tab,
            navigationPath: navigationPath,
            detailPath: detailPath,
            hasExternalDetail: false,
            closeExternalDetail: nil,
            openThreadInDetail: openThreadInDetail,
            openThreadInCompact: openThreadInCompact,
            listColumn: listColumn,
            detailRoot: { $0 },
            duoExternalDetail: { EmptyView() }
        )
    }
}
