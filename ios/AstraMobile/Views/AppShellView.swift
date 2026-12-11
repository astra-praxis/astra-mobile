import SwiftUI
import UIKit

/// 应用主壳：环境光背景 + 全屏消息流 + 悬浮玻璃顶栏/输入卡 + 左侧负一屏。
/// 交互（浮岛抽屉）：负一屏是一张悬浮圆角卡片（四周留边 + 投影），从左侧滑入；
/// 主页面不再整页推走，只在原地轻微压暗/收边（保留当前阅读位置的感觉）；
/// 开合带 soft 触感反馈，弹簧略带回弹。
/// 拖拽仍为进度驱动（0→1）：左缘右滑拉出，主屏右缘点按/向左甩动收起。
struct AppShellView: View {
    @EnvironmentObject var store: ShellStore
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var desktops: DesktopStore
    @Environment(\.scenePhase) private var scenePhase
    /// 减弱动态效果（系统辅助功能）：关闭位移/缩放，只保留压暗与滑入
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionFactor: CGFloat { reduceMotion ? 0 : 1 }

    /// 负一屏进度 0(关)→1(开)：拖动中逐帧跟手，松手后弹簧落到端点
    @State private var drawerProgress: CGFloat = 0
    /// 负一屏搜索态：点击搜索框进入，列表页占满整屏
    @State private var drawerSearchMode = false
    @State private var dragBase: CGFloat?
    @State private var dragHorizontal: Bool?

    /// 设置页跟手返回：横向位移（0 = 完全展示，width = 已滑出）
    @State private var settingsDrag: CGFloat = 0
    @State private var settingsDragHorizontal: Bool?

    var body: some View {
        GeometryReader { geo in
            let panelWidth = geo.size.width * 0.85
            ZStack {
                AmbientBackground()

                ZStack(alignment: .leading) {
                    // 主屏：浮岛抽屉展开时只轻微压暗 + 收边（不整页推走），
                    // 让“左卡片浮起、主屏沉下去”的层次直接可见。
                    // 性能：只用位移/缩放/压暗（均为合成层变换）；不做逐帧高斯模糊与
                    // 动画圆角裁剪——两者都需要每帧重建离屏缓冲，是老机型拖拽卡顿的主因。
                    mainContent(geo.safeAreaInsets)
                        .offset(x: panelWidth * 0.06 * drawerProgress * motionFactor)
                        .scaleEffect(1 - 0.015 * drawerProgress * motionFactor)
                        .overlay {
                            Color.black.opacity(0.34 * drawerProgress)
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                        }

                    // 左缘手势条：屏幕左缘右滑，负一屏跟手拉出
                    Color.clear
                        .frame(width: 18)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(edgeDrag(width: panelWidth))
                        .allowsHitTesting(drawerProgress < 0.05)
                        .zIndex(1)

                    // 露出的主屏右缘：点按收起（负一屏盖住左侧，只有这条缝可点）
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { closeDrawer() }
                        .allowsHitTesting(drawerProgress > 0.05)
                        .zIndex(2)

                    // 负一屏常驻树：不随开合增删，保持 List 滚动位置与状态；
                    // 关闭时整体滑出屏外，点按命中随进度门控；
                    // 搜索态占满整屏（宽度=屏宽、偏移归零），返回按钮退出
                    DrawerView(isOpen: drawerIsOpen,
                               width: drawerSearchMode ? geo.size.width : panelWidth,
                               searchMode: $drawerSearchMode,
                               insets: geo.safeAreaInsets)
                        .simultaneousGesture(edgeDrag(width: panelWidth))   // 本体上左滑也能收（与 List 纵向滚动方向竞争）
                        // 浮岛卡片：自身圆角 + 发丝边 + 随进度加深的投影
                        // 投影半径固定、只变透明度（合成层属性，不逐帧重算模糊）
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 30, style: .continuous)
                                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.16 * drawerProgress), radius: 18, x: 8, y: 4)
                        .padding(.leading, drawerSearchMode ? 0 : 10)
                        .padding(.vertical, drawerSearchMode ? 0 : 10)
                        .offset(x: drawerSearchMode ? 0 : (drawerProgress - 1) * (panelWidth + 10))
                        .offset(x: drawerSearchMode ? (drawerProgress - 1) * geo.size.width : 0)
                        .allowsHitTesting(drawerProgress > 0.02)
                        .zIndex(3)

                    // 设置页：整页从右侧滑入（非底部弹框），右滑可跟手返回；
                    // 常驻挂载保证滑出/滑入连续，隐藏时不受手势命中
                    SettingsView()
                        .offset(x: appState.showSettings ? settingsDrag : geo.size.width)
                        .allowsHitTesting(appState.showSettings)
                        .simultaneousGesture(settingsDragGesture(width: geo.size.width))
                        .zIndex(4)
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: appState.showSettings)
        }
        .sheet(isPresented: $store.showQueue) { QueueSheet() }
        .sheet(isPresented: $store.showConfig) { ConfigSheet() }
        .overlay(alignment: .top) {
            if let msg = store.toast {
                Label(msg, systemImage: "info.circle")
                    .font(.system(.footnote, design: .rounded))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassCapsule()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: store.toast)
        .onAppear {
            store.start()
            #if DEBUG
            // 模拟器截图/调试钩子：启动直接展开负一屏 / 打开设置页
            if ProcessInfo.processInfo.arguments.contains("-mockOpenPanel") {
                drawerProgress = 1
                store.refreshSessions()
            }
            if ProcessInfo.processInfo.arguments.contains("-mockOpenUser") {
                appState.showSettings = true
            }
            if ProcessInfo.processInfo.arguments.contains("-mockSessions") {
                store.seedMockSessionsForPreview()
            }
            if ProcessInfo.processInfo.arguments.contains("-mockMarkdown") {
                store.startMockMarkdownPreview()
            }
            #endif
        }
        .onDisappear { store.stop() }
        .onChange(of: scenePhase) { phase in
            // 息屏/切走后回来：socket 可能被 iOS 挂起掐成半开且不报错，
            // 主动探活/重连（ShellStore.appDidBecomeActive）
            if phase == .active { store.appDidBecomeActive() }
        }
    }

    // MARK: - 抽屉手势与开合

    /// 同一根跟手拖拽：开（左缘条）、收（暗化层）、收（本体横向甩动）共用。
    /// 首帧判定横向轴，纵向拖动不劫持（负一屏内 List 照常滚动）。
    private func edgeDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { updateDrag($0, width: width) }
            .onEnded { finishDrag($0, width: width) }
    }

    private func updateDrag(_ v: DragGesture.Value, width: CGFloat) {
        if dragBase == nil {
            dragBase = drawerProgress
            dragHorizontal = abs(v.translation.width) >= abs(v.translation.height)
        }
        guard dragHorizontal == true else { return }
        drawerProgress = min(1, max(0, (dragBase ?? 0) + v.translation.width / width))
    }

    private func finishDrag(_ v: DragGesture.Value, width: CGFloat) {
        defer {
            dragBase = nil
            dragHorizontal = nil
        }
        guard dragHorizontal == true else { return }
        // 甩动意图优先（预测位移超过阈值），否则看过没过半程
        let predicted = v.predictedEndTranslation.width
        let shouldOpen = abs(predicted) > 70 ? predicted > 0 : drawerProgress > 0.5
        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
            drawerProgress = shouldOpen ? 1 : 0
        }
        drawerHaptic(open: shouldOpen)
        if shouldOpen { store.refreshSessions() }
    }

    private func openDrawer() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.84)) { drawerProgress = 1 }
        drawerHaptic(open: true)
        store.refreshSessions()
    }

    private func closeDrawer() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { drawerProgress = 0 }
        drawerHaptic(open: false)
    }

    /// 开合触感反馈：轻、短促，不喧宾夺主
    private func drawerHaptic(open: Bool) {
        DrawerFeedback.shared.fire(open: open)
    }

    /// 设置页右滑返回：首帧判横向轴，纵向交给 Form 滚动；甩动意图优先，否则看过没过三分之一
    private func settingsDragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global)
            .onChanged { v in
                guard appState.showSettings else { return }
                if settingsDragHorizontal == nil {
                    settingsDragHorizontal = abs(v.translation.width) >= abs(v.translation.height)
                }
                guard settingsDragHorizontal == true else { return }
                settingsDrag = min(max(0, v.translation.width), width)
            }
            .onEnded { v in
                defer { settingsDragHorizontal = nil }
                guard appState.showSettings, settingsDragHorizontal == true else { return }
                let predicted = v.predictedEndTranslation.width
                let shouldClose = abs(predicted) > 80 ? predicted > 0 : settingsDrag > width * 0.33
                if shouldClose {
                    appState.showSettings = false
                    settingsDrag = 0
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { settingsDrag = 0 }
                }
            }
    }

    /// DrawerView 只认 Bool：>0.5 视为开，置 false 即弹簧收起
    private var drawerIsOpen: Binding<Bool> {
        Binding(
            get: { drawerProgress > 0.5 },
            set: { if !$0 { closeDrawer() } })
    }

    private func mainContent(_ insets: EdgeInsets) -> some View {
        ChatView()
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
            // 虚化垫层夹在中间：消息流从它底下滚过，顶栏/输入卡/提示语压在它上面
            .overlay { SafeAreaVeil(insets: insets, bottomExtra: 56) }
            .safeAreaInset(edge: .bottom, spacing: 0) { InputBar() }
    }

    // MARK: - 悬浮玻璃顶栏：玻璃圆钮菜单 + 状态胶囊（同一 GlassEffectContainer，可融合/互变）

    private var topBar: some View {
        topBarRow
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 4)
        }

    @ViewBuilder
    private var topBarRow: some View {
        if #available(iOS 26.0, *) {
            // container spacing < HStack spacing：静止不融合，靠近/动画时才融合
            GlassEffectContainer(spacing: 8) {
                topBarContent
            }
        } else {
            topBarContent
        }
    }

    private var topBarContent: some View {
        HStack(spacing: 10) {
            Button {
                openDrawer()
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.8))
                    .frame(width: 34, height: 34)
            }
            .glassToolbarButton()

            ttsButton

            Button {
                store.openNew()
            } label: {
                Image(systemName: "plus.bubble")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.8))
                    .frame(width: 34, height: 34)
            }
            .glassToolbarButton()
            .disabled(store.isScoped)
            .opacity(store.isScoped ? 0.4 : 1)

            Spacer(minLength: 8)

            desktopMenu
        }
    }

    /// 桌面端切换菜单：状态胶囊即入口——绑了多台桌面（client）时可一键切换，
    /// 底部固定「扫码添加」；切换后 RootView 以新桌面重建整个壳
    private var desktopMenu: some View {
        Menu {
            ForEach(desktops.desktops) { desktop in
                Button {
                    desktops.select(desktop.id)
                } label: {
                    if desktop.id == desktops.currentID {
                        Label(desktop.label, systemImage: "checkmark")
                    } else {
                        Text(desktop.label)
                    }
                }
            }
            Divider()
            Button {
                appState.showScanner = true
            } label: {
                Label("扫码添加桌面端", systemImage: "qrcode.viewfinder")
            }
        } label: {
            statusPill
        }
        .accessibilityLabel("切换桌面端")
    }

    /// 朗读开关：关→开（agent 回复完成自动朗读）；朗读中点按停止本次；开→关
    private var ttsButton: some View {
        Button {
            if store.tts.speaking {
                store.tts.stop()
            } else if store.ttsEnabled {
                store.ttsEnabled = false
            } else {
                store.ttsEnabled = true
            }
        } label: {
            Image(systemName: store.ttsEnabled ? "speaker.wave.2" : "speaker.slash")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(topBarIconTint)
                .frame(width: 34, height: 34)
        }
        .glassToolbarButton()
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: store.ttsEnabled)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: store.tts.speaking)
    }

    private var topBarIconTint: Color {
        if store.tts.speaking { return .accentColor }
        return store.ttsEnabled ? .primary.opacity(0.85) : .primary.opacity(0.45)
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(connColor)
                .frame(width: 7, height: 7)
                .shadow(color: connColor.opacity(0.6), radius: 3)
            Text(connText)
                .font(.system(.caption2, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .glassCapsule()
    }

    private var connColor: Color {
        switch store.connState {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .red
        }
    }

    private var connText: String {
        switch store.connState {
        case .connected: return store.isScoped ? "绑定会话" : "\(store.sessions.count) 个会话"
        case .connecting: return "连接中…"
        case .disconnected: return "未连接"
        }
    }
}

// MARK: - 左侧负一屏：贴边全高（占屏宽 85%），与主界面同底色（同一张壁纸），
// 右缘发丝线 + 投影分层；搜索 + 历史会话 + 用户入口

struct DrawerView: View {
    @EnvironmentObject var store: ShellStore
    @EnvironmentObject var appState: AppState
    @Binding var isOpen: Bool
    let width: CGFloat
    /// 搜索态由壳层持有：宽度/偏移要跟着切到全屏
    @Binding var searchMode: Bool
    /// 设备安全区 insets：顶/底磨砂垫层用
    let insets: EdgeInsets

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filtered: [SessionMeta] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.sessions }
        return store.sessions.filter {
            ($0.title + " " + ($0.projectName ?? "")).lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部：常规态只有搜索框；搜索态是返回按钮 + 搜索框
            HStack(spacing: 10) {
                if searchMode {
                    Button {
                        exitSearch()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 30, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                searchField
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: searchMode)

            if searchMode {
                searchPage
            } else {
                historyPage
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background {
            // 同一张环境光壁纸：负一屏与主界面共底色，像同一张屏的左右两页
            AmbientBackground()
        }
        // 浮岛卡片常规态已内缩安全区，不再叠磨砂垫层；搜索态全屏时保留
        .overlay { if searchMode { SafeAreaVeil(insets: insets) } }
        .onAppear {
            store.refreshSessions()
        }
        .onChange(of: isOpen) { open in
            if !open {
                searchFocused = false
                query = ""
                searchMode = false
            }
        }
        .onChange(of: searchFocused) { focused in
            guard focused, !searchMode else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { searchMode = true }
        }
    }

    /// 会话按更新时间分桶：今天 / 昨天 / 7天内 / 30天内 / 历史（桶内按更新时间倒序）
    private func groupSessions(_ sessions: [SessionMeta]) -> [(title: String, items: [SessionMeta])] {
        let cal = Calendar.current
        let now = Date()
        var buckets: [(title: String, items: [SessionMeta])] = [
            ("今天", []), ("昨天", []), ("7天内", []), ("30天内", []), ("历史", []),
        ]
        for session in sessions.sorted(by: { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }) {
            guard let date = session.updatedAtDate else {
                buckets[4].items.append(session)   // 无时间戳归入历史
                continue
            }
            let days = cal.dateComponents([.day],
                                          from: cal.startOfDay(for: date),
                                          to: cal.startOfDay(for: now)).day ?? 0
            switch days {
            case 0:      buckets[0].items.append(session)
            case 1:      buckets[1].items.append(session)
            case 2...6:  buckets[2].items.append(session)
            case 7...29: buckets[3].items.append(session)
            default:     buckets[4].items.append(session)
            }
        }
        return buckets.filter { !$0.items.isEmpty }
    }

    /// 常规页：历史会话列表 + 用户入口
    private var historyPage: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("历史会话")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                if !filtered.isEmpty {
                    Text("\(filtered.count)")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(.quaternary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 2)

            if filtered.isEmpty {
                emptyState(icon: "clock.arrow.circlepath",
                           text: store.sessions.isEmpty ? "暂无历史会话" : "没有匹配的会话")
            } else {
                sessionList(groupSessions(filtered))
            }

            Divider().opacity(0.5)
            Button {
                appState.showSettings = true
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(GlassTokens.brandGradient)
                        Image(systemName: "person.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("用户")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(store.desktop.label)
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)
        }
    }

    /// 搜索页：聚焦即进入；空关键词显示引导，有关键词才搜历史记录
    @ViewBuilder
    private var searchPage: some View {
        if trimmedQuery.isEmpty {
            emptyState(icon: "text.magnifyingglass",
                       text: "搜索对话记录",
                       hint: "输入关键词查找会话标题与项目")
        } else if filtered.isEmpty {
            emptyState(icon: "questionmark.text.magnifyingglass",
                       text: "没有匹配的会话")
        } else {
            sessionList(groupSessions(filtered))
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("搜索历史对话", text: $query)
                .font(.body)
                .submitLabel(.search)
                .focused($searchFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .glassCapsuleButton()
    }

    /// 分组列表：Section 头是时间桶名（今天 / 昨天 / 7天内 / 30天内 / 历史）+ 条数
    private func sessionList(_ groups: [(title: String, items: [SessionMeta])]) -> some View {
        List {
            ForEach(groups, id: \.title) { group in
                Section {
                    ForEach(group.items) { session in
                        sessionRow(session)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.title)
                        Spacer()
                        Text("\(group.items.count)")
                            .foregroundStyle(.quaternary)
                    }
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func emptyState(icon: String, text: String, hint: String? = nil) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(.quaternary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func exitSearch() {
        searchFocused = false
        query = ""
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { searchMode = false }
    }

    private func sessionRow(_ session: SessionMeta) -> some View {
        let isCurrent = session.id == currentSessionIdForMark
        let isRunning = store.runningSessionIds.contains(session.id)
        return Button {
            store.openSession(session.id)
            close()
        } label: {
            HStack(spacing: 10) {
                sessionGlyph(isCurrent: isCurrent)
                VStack(alignment: .leading, spacing: 4) {
                    titleText(session)
                        .font(.system(size: 15, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    metaRow(session, isRunning: isRunning)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isCurrent ? Color.accentColor.opacity(0.09) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.accentColor.opacity(isCurrent ? 0.16 : 0), lineWidth: 1)
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SessionRowButtonStyle())
    }

    /// 会话图标块：当前会话用品牌渐变实心，其余用极浅强调色底
    private func sessionGlyph(isCurrent: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isCurrent ? AnyShapeStyle(GlassTokens.brandGradient)
                                : AnyShapeStyle(Color.accentColor.opacity(0.10)))
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isCurrent ? Color.white : Color.accentColor)
        }
        .frame(width: 34, height: 34)
    }

    /// 副信息行：时间 · 项目徽标 · 执行中
    private func metaRow(_ session: SessionMeta, isRunning: Bool) -> some View {
        HStack(spacing: 6) {
            if let date = session.updatedAtDate {
                Text(SessionTimeFormat.text(date))
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            if let project = session.projectName, !project.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 8, weight: .semibold))
                    Text(project)
                        .font(.system(.caption2, design: .rounded))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.055), in: Capsule())
            }
            if isRunning {
                HStack(spacing: 3) {
                    PulseDots().scaleEffect(0.6)
                    Text("执行中")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(.orange)
                }
                .transition(.opacity)
            }
        }
        .lineLimit(1)
    }

    /// 标题：搜索态下高亮命中的关键词
    private func titleText(_ session: SessionMeta) -> Text {
        let q = trimmedQuery
        guard !q.isEmpty else { return Text(session.title) }
        var out = Text("")
        var rest = Substring(session.title)
        while let r = rest.range(of: q, options: .caseInsensitive) {
            out = out + Text(rest[..<r.lowerBound])
                      + Text(rest[r]).foregroundColor(.accentColor).bold()
            rest = rest[r.upperBound...]
        }
        return out + Text(rest)
    }

    private struct SessionRowButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .opacity(configuration.isPressed ? 0.85 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }

    private var currentSessionIdForMark: String? {
        store.currentSessionId
    }

    private func close() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { isOpen = false }
    }
}

/// 抽屉开合触感：复用同一个 generator 并先 prepare，
/// 避免每次开合都新建（新建后立刻触发容易丢触感，也有分配开销）
private final class DrawerFeedback {
    static let shared = DrawerFeedback()
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let light = UIImpactFeedbackGenerator(style: .light)

    func fire(open: Bool) {
        let generator = open ? soft : light
        generator.prepare()
        generator.impactOccurred(intensity: open ? 0.7 : 0.5)
    }
}

/// 历史会话的时间文案：今天/昨天带时分，7 天内带星期，更早只给日期
private enum SessionTimeFormat {
    static let hm: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    static let weekdayHM: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE HH:mm"
        return f
    }()
    static let monthDay: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "M月d日"; return f
    }()
    static let yearMonthDay: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy年M月d日"; return f
    }()

    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "今天 " + hm.string(from: date) }
        if calendar.isDateInYesterday(date) { return "昨天 " + hm.string(from: date) }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 99
        if days >= 0 && days < 7 { return weekdayHM.string(from: date) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return monthDay.string(from: date)
        }
        return yearMonthDay.string(from: date)
    }
}
