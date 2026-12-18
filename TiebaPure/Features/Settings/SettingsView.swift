import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var appearanceStore: AppAppearanceStore
    @EnvironmentObject private var contentSubmissionSettingsStore: ContentSubmissionSettingsStore
    @EnvironmentObject private var forumSignSettingsStore: ForumSignSettingsStore
    @EnvironmentObject private var forumSignCoordinator: ForumSignCoordinator
    @Environment(\.colorScheme) private var effectiveColorScheme
    let account: Account?

    @State private var confirmsLogout = false
    @State private var isLoggingOut = false
    @State private var logoutErrorMessage: String?
    @AppStorage(RootTab.launchKey) private var launchTab = RootTab.home
    @AppStorage(EdgeBackPreferences.enabledKey) private var edgeBackEnabled = true
    @AppStorage(EdgeBackPreferences.widthKey(.outer, .left))
    private var outerLeftWidth = EdgeBackPreferences.defaultWidth(.outer, .left)
    @AppStorage(EdgeBackPreferences.widthKey(.outer, .right))
    private var outerRightWidth = EdgeBackPreferences.defaultWidth(.outer, .right)
    @AppStorage(EdgeBackPreferences.widthKey(.inner, .left))
    private var innerLeftWidth = EdgeBackPreferences.defaultWidth(.inner, .left)
    @AppStorage(EdgeBackPreferences.widthKey(.inner, .right))
    private var innerRightWidth = EdgeBackPreferences.defaultWidth(.inner, .right)
    @AppStorage(EdgeBackPreferences.hapticsKey) private var edgeBackHaptics = true
    @AppStorage(EdgeBackPreferences.triggerKey) private var edgeBackTrigger = EdgeBackPreferences.defaultTrigger
    @AppStorage(EdgeBackPreferences.sidesKey) private var edgeBackSides = EdgeBackSides.both.rawValue
    @AppStorage(InnerRotationLimit.key) private var innerRotation = InnerRotationLimit.defaultValue.rawValue

    private func edgeWidth(_ screen: EdgeBackScreen, _ side: EdgeBackSide) -> Binding<Double> {
        switch (screen, side) {
        case (.outer, .left): $outerLeftWidth
        case (.outer, .right): $outerRightWidth
        case (.inner, .left): $innerLeftWidth
        case (.inner, .right): $innerRightWidth
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("显示模式", selection: appearanceSelection) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Label(appearance.title, systemImage: appearance.systemImage)
                            .tag(appearance)
                            .accessibilityIdentifier("appearance-option-\(appearance.rawValue)")
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("appearance-picker")
            } header: {
                HStack(alignment: .firstTextBaseline, spacing: TiebaPureTheme.Spacing.sm) {
                    Text("显示模式")
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("appearance-section-title")

                    Spacer(minLength: TiebaPureTheme.Spacing.sm)

                    Text(effectiveAppearanceTitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .accessibilityLabel("当前显示为\(effectiveAppearanceTitle)")
                        .accessibilityIdentifier("appearance-effective-mode")
                }
                .frame(maxWidth: .infinity)
            } footer: {
                Text("选择后会立即应用；跟随系统会随 iPhone 的外观设置自动切换。")
            }

            Section {
                Picker("启动页", selection: $launchTab) {
                    ForEach(RootTab.allCases, id: \.self) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .accessibilityIdentifier("settings-launch-tab")
            } footer: {
                Text("下次启动时打开所选页面。在首页、进吧和我的页面中间左右滑动，即可切换标签。")
            }

            Section {
                Toggle(isOn: $edgeBackEnabled) {
                    Label("侧滑返回", systemImage: "arrow.left.and.right")
                }
                .accessibilityIdentifier("settings-edge-back-toggle")

                if edgeBackEnabled {
                    Picker("边缘", selection: $edgeBackSides) {
                        ForEach(EdgeBackSides.allCases) { side in
                            Text(side.title).tag(side.rawValue)
                        }
                    }
                    .accessibilityIdentifier("settings-edge-back-sides-picker")

                    ForEach(EdgeBackScreen.allCases) { screen in
                        ForEach(EdgeBackSide.allCases) { side in
                            if side == .left ? edgeBackSides != EdgeBackSides.right.rawValue
                                             : edgeBackSides != EdgeBackSides.left.rawValue {
                                EdgeWidthSlider(screen: screen, side: side, value: edgeWidth(screen, side),
                                                range: EdgeBackPreferences.widths)
                                    .accessibilityIdentifier("settings-edge-back-width-\(screen.rawValue)-\(side.rawValue)")
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("触发距离")
                            Spacer(minLength: 8)
                            Text("\(Int(edgeBackTrigger.rounded())) pt")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $edgeBackTrigger, in: EdgeBackPreferences.triggers, step: 1)
                            .accessibilityLabel("侧滑返回触发距离")
                            .accessibilityValue("\(Int(edgeBackTrigger.rounded())) 点")
                    }
                    .accessibilityIdentifier("settings-edge-back-trigger")
                    Button("恢复默认宽度和距离") {
                        EdgeBackPreferences.resetWidths()
                        outerLeftWidth = EdgeBackPreferences.defaultWidth(.outer, .left)
                        outerRightWidth = EdgeBackPreferences.defaultWidth(.outer, .right)
                        innerLeftWidth = EdgeBackPreferences.defaultWidth(.inner, .left)
                        innerRightWidth = EdgeBackPreferences.defaultWidth(.inner, .right)
                        edgeBackTrigger = EdgeBackPreferences.defaultTrigger
                    }
                    .accessibilityIdentifier("settings-edge-back-width-reset")
                    Toggle("到位时震动", isOn: $edgeBackHaptics)
                        .accessibilityIdentifier("settings-edge-back-haptics-toggle")
                }
            } header: {
                Text("手势")
            } footer: {
                Text("像安卓的返回手势：从屏幕左边缘或右边缘向内滑，依次收起键盘、关闭图片、返回上一页、关闭弹出页；在进吧和我的页面回到首页；在首页最上级回到顶部并刷新，之后 3 秒内再滑一次退出。双栏时左边缘先返回左栏、右边缘先返回右栏，这一栏没有可返回的页面时返回另一栏。\n\n侧滑区域宽度按左右、内外屏分开设置（内屏指 iPhone Duo 展开后的大屏，iPad 也用这一组）；内屏左侧默认宽 40%，留出保护壳边框。拖动滑杆时屏幕边缘会显示一层半透明区域，就是当前的感应宽度。触发距离是手指向内滑多远松手才返回（窄窗格按比例缩短），默认 75 pt。")
            }

            Section {
                Picker(selection: $innerRotation) {
                    ForEach(InnerRotationLimit.allCases) { Text($0.title).tag($0.rawValue) }
                } label: {
                    Label("内屏自动旋转", systemImage: "rotate.right")
                }
                .onChange(of: innerRotation) { _ in InnerScreenRotation.refreshAll() }
            } header: {
                Text("屏幕方向")
            } footer: {
                Text(InnerRotationLimit.footer)
            }

            Section {
                Toggle(isOn: newThreadsEnabledSelection) {
                    Label("允许发帖", systemImage: "square.and.pencil")
                }
                .accessibilityHint("开启后可通过非官方实验接口发布新主题；内容可能被隐藏或删除，账号可能受限或冻结")
                .accessibilityIdentifier("settings-new-threads-enabled-toggle")

                Toggle(isOn: repliesEnabledSelection) {
                    Label("允许回帖", systemImage: "bubble.left.and.bubble.right")
                }
                .accessibilityHint("开启后可通过非官方实验接口回复帖子、楼层和楼中楼；内容可能被隐藏或删除，账号可能受限或冻结")
                .accessibilityIdentifier("settings-replies-enabled-toggle")

                Toggle(isOn: likesEnabledSelection) {
                    Label("允许点赞", systemImage: "hand.thumbsup")
                }
                .accessibilityHint("关闭后仍会显示点赞数量，但不能点赞或取消点赞")
                .accessibilityIdentifier("settings-likes-enabled-toggle")

                NavigationLink {
                    ReadingSettingsView()
                } label: {
                    Label("阅读设置", systemImage: "textformat.size")
                }
                .accessibilityHint("调整帖子正文、回复排序和媒体加载方式")
                .accessibilityIdentifier("settings-reading-entry")

                NavigationLink {
                    SavedThreadsView(account: account)
                } label: {
                    Label("本地保存的帖子", systemImage: "internaldrive")
                }
                .accessibilityHint("查看和管理保存在这台设备上的完整帖子快照")
                .accessibilityIdentifier("settings-saved-threads-entry")

                NavigationLink {
                    BlocklistSettingsView()
                } label: {
                    Label("屏蔽设置", systemImage: "hand.raised")
                }
                .accessibilityHint("管理本机保存的关键词、用户和吧屏蔽")
                .accessibilityIdentifier("settings-blocklist-entry")
            } header: {
                Text("内容")
            } footer: {
                Text("发帖和回帖使用非官方实验接口。开启并使用后，可能触发贴吧风控，造成内容被隐藏或删除、账号功能受限；极端情况下账号可能被冻结。请确认能够承担风险后再使用。关闭点赞后仍会显示点赞数量；设置和屏蔽规则仅保存在本机。")
            }

            if let account {
                Section {
                    Toggle(isOn: automaticSignSelection) {
                        Label("自动签到", systemImage: "checkmark.seal")
                    }
                    .accessibilityHint("每天第一次打开应用时，为关注的贴吧依次签到")
                    .accessibilityIdentifier("settings-automatic-sign-toggle")

                    Button {
                        startManualSign(account: account)
                    } label: {
                        HStack {
                            Label("立即签到", systemImage: "hand.tap")
                            Spacer(minLength: TiebaPureTheme.Spacing.sm)
                            if forumSignCoordinator.isRunning {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(forumSignCoordinator.isRunning)
                    .accessibilityHint("立即为关注的贴吧签到")
                    .accessibilityIdentifier("settings-sign-now-button")
                } header: {
                    Text("签到")
                } footer: {
                    Text(signFooterText)
                }

                Section("账号") {
                    HStack(spacing: TiebaPureTheme.Spacing.sm) {
                        AvatarView(
                            url: account.portraitURL,
                            title: account.displayName,
                            size: TiebaPureTheme.AvatarSize.large
                        )

                        VStack(alignment: .leading, spacing: TiebaPureTheme.Spacing.xxs) {
                            Text(account.displayName)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)

                            if account.name != account.displayName {
                                Text(account.name)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            Text("UID \(account.uid)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, TiebaPureTheme.Spacing.xs)
                }

                Section {
                    Button(role: .destructive) {
                        confirmsLogout = true
                    } label: {
                        HStack(spacing: TiebaPureTheme.Spacing.sm) {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")

                            Spacer(minLength: TiebaPureTheme.Spacing.sm)

                            if isLoggingOut {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isLoggingOut)
                    .accessibilityHint("清除本机保存的百度登录状态")
                }
            }
        }
        .navigationTitle("设置")
        .confirmationDialog(
            "退出登录？",
            isPresented: $confirmsLogout,
            titleVisibility: .visible
        ) {
            Button("退出登录", role: .destructive) {
                Task { await logOut() }
            }

            Button("取消", role: .cancel) {}
        } message: {
            Text("这会清除本机保存的百度登录状态。")
        }
        .alert(
            "退出失败",
            isPresented: Binding(
                get: { logoutErrorMessage != nil },
                set: { isPresented in
                    if isPresented == false {
                        logoutErrorMessage = nil
                    }
                }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            if let logoutErrorMessage {
                Text(logoutErrorMessage)
            }
        }
        .fullScreenInteractiveNavigationPop()
    }

    private var automaticSignSelection: Binding<Bool> {
        Binding(
            get: { forumSignSettingsStore.automaticSignEnabled },
            set: { forumSignSettingsStore.setAutomaticSignEnabled($0) }
        )
    }

    private var signFooterText: String {
        if let message = signStatusMessage {
            return message
        }
        return "签到会按关注列表逐个请求，需要几秒到几十秒；同一天只会自动执行一次。"
    }

    private var signStatusMessage: String? {
        if let error = forumSignCoordinator.lastError { return error }
        guard let summary = forumSignCoordinator.lastSummary else { return nil }
        return ForumSignSummaryText.message(for: summary)
    }

    private func startManualSign(account: Account) {
        guard forumSignCoordinator.isRunning == false else { return }
        Task { await forumSignCoordinator.signAllFollowedForums(account: account) }
    }

    private var appearanceSelection: Binding<AppAppearance> {
        Binding(
            get: { appearanceStore.selection },
            set: { appearanceStore.select($0) }
        )
    }

    private var effectiveAppearanceTitle: String {
        effectiveColorScheme == .dark ? "深色" : "浅色"
    }

    private var repliesEnabledSelection: Binding<Bool> {
        Binding(
            get: { contentSubmissionSettingsStore.repliesEnabled },
            set: { contentSubmissionSettingsStore.setRepliesEnabled($0) }
        )
    }

    private var newThreadsEnabledSelection: Binding<Bool> {
        Binding(
            get: { contentSubmissionSettingsStore.newThreadsEnabled },
            set: { contentSubmissionSettingsStore.setNewThreadsEnabled($0) }
        )
    }

    private var likesEnabledSelection: Binding<Bool> {
        Binding(
            get: { contentSubmissionSettingsStore.likesEnabled },
            set: { contentSubmissionSettingsStore.setLikesEnabled($0) }
        )
    }

    private func logOut() async {
        isLoggingOut = true
        defer { isLoggingOut = false }

        do {
            try await environment.logoutCoordinator.logOut()
        } catch {
            logoutErrorMessage = ReaderErrorMessage.message(for: error)
        }
    }
}
