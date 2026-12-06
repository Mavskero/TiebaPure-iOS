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
struct ReaderSplitLayout<Route: Hashable, ListColumn: View, DetailRoot: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.displayScale) private var displayScale

    let account: Account?
    @Binding var navigationPath: [Route]
    @Binding var detailPath: [ReaderSplitThreadRoute]
    var openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)?
    var openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)?
    let listColumn: () -> ListColumn
    let detailRoot: (ReaderSplitDetailPlaceholder) -> DetailRoot

    init(
        account: Account?,
        navigationPath: Binding<[Route]>,
        detailPath: Binding<[ReaderSplitThreadRoute]>,
        openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)? = nil,
        openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)? = nil,
        @ViewBuilder listColumn: @escaping () -> ListColumn,
        detailRoot: @escaping (ReaderSplitDetailPlaceholder) -> DetailRoot
    ) {
        self.account = account
        _navigationPath = navigationPath
        _detailPath = detailPath
        self.openThreadInDetail = openThreadInDetail
        self.openThreadInCompact = openThreadInCompact
        self.listColumn = listColumn
        self.detailRoot = detailRoot
    }

    var body: some View {
        if DuoDevice.isDuoHardware {
            GeometryReader { geometry in
                let isSplit = horizontalSizeClass == .regular
                duoNavigation(
                    isSplit: isSplit,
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

    /// iPhone Duo layout. `NavigationSplitView` collapses to a single stack on
    /// an iPhone, so the two columns are laid out directly and their boundary
    /// follows the fold. Keeping `duoListColumn` as the unconditional first
    /// child preserves its `NavigationStack` identity (and every pushed page's
    /// loaded state and scroll position) across outer screen, portrait, and
    /// landscape split transitions.
    private func duoNavigation(isSplit: Bool, plan: DuoSplitPlan) -> some View {
        DuoSplitColumnsLayout(plan: plan) {
            duoListColumn(isSplit: isSplit)
            if isSplit {
                duoFoldSeparator(plan: plan)
                detailStack
            }
        }
    }

    private func duoListColumn(isSplit: Bool) -> some View {
        NavigationStack(path: $navigationPath) {
            listColumn()
                // The stack inherits the trailing inset of the whole tab
                // (the status bar / tab bar strip at the screen edge) even
                // when the column ends at the fold, which would leave a
                // blank band beside the list. The container around the
                // columns already keeps clear of the real inset.
                .readerSplitListColumnInsets()
        }
        .ignoresSafeArea(.container, edges: isSplit ? .trailing : [])
        .environment(\.ignoresTrailingInsetInListColumn, isSplit)
        .environment(\.isReaderSplitListColumn, isSplit)
        .environment(
            \.readerSplitOpenThread,
            isSplit ? ReaderSplitOpenThreadAction(open: resolvedOpenThread) : compactOpenThreadAction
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
                .environment(
                    \.readerSplitOpenThread,
                    ReaderSplitOpenThreadAction(open: resolvedOpenThread)
                )
        } else {
            splitListStack
                .navigationSplitViewColumnWidth(leadingColumnWidth)
                .environment(\.isReaderSplitListColumn, true)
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

extension ReaderSplitLayout where DetailRoot == ReaderSplitDetailPlaceholder {
    init(
        account: Account?,
        navigationPath: Binding<[Route]>,
        detailPath: Binding<[ReaderSplitThreadRoute]>,
        openThreadInDetail: ((ReaderSplitThreadRoute) -> Void)? = nil,
        openThreadInCompact: ((ReaderSplitThreadRoute) -> Void)? = nil,
        @ViewBuilder listColumn: @escaping () -> ListColumn
    ) {
        self.init(
            account: account,
            navigationPath: navigationPath,
            detailPath: detailPath,
            openThreadInDetail: openThreadInDetail,
            openThreadInCompact: openThreadInCompact,
            listColumn: listColumn,
            detailRoot: { $0 }
        )
    }
}
