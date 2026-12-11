import SwiftUI

/// 根视图：有选中的桌面端 → 应用主壳；否则 → 欢迎页（绑定入口）
struct RootView: View {
    @EnvironmentObject var store: DesktopStore
    @EnvironmentObject var appState: AppState

    var body: some View {
        Group {
            if let desktop = store.current,
               KeychainStore.load(account: desktop.id) != nil {
                // id 必须挂在 DesktopRoot 上：切换桌面（currentID 变化）时让整个壳重建，
                // 否则 @StateObject 的 ShellStore 会继续连着旧桌面（内部 .id 只能重建子视图）
                DesktopRoot(desktop: desktop)
                    .id(desktop.id)
            } else {
                WelcomeView()
            }
        }
        .sheet(isPresented: $appState.showScanner) {
            ScanSheet()
        }
    }
}

/// 单个已绑定桌面的壳根：创建并持有该桌面的 ShellStore
struct DesktopRoot: View {
    @StateObject private var shell: ShellStore
    @EnvironmentObject private var desktops: DesktopStore
    private let desktop: BoundDesktop

    init(desktop: BoundDesktop) {
        self.desktop = desktop
        let secret = KeychainStore.load(account: desktop.id) ?? ""
        _shell = StateObject(wrappedValue: ShellStore(desktop: desktop, secret: secret))
    }

    var body: some View {
        AppShellView()
            .environmentObject(shell)
            .environmentObject(shell.messages)
            .id(desktop.id)
            // 同桌面重扫（换 key）只变 updatedAt 不变 id，StateObject 不会重建；
            // 在这里热更新凭证并重连，避免拿旧 secret 撞 401
            .onChange(of: desktop.updatedAt) { _ in
                if let secret = KeychainStore.load(account: desktop.id) {
                    shell.rebind(secret: secret)
                }
            }
            // hello 回报的电脑用户名 → 回写绑定项显示名（列表/顶栏/设置页同步）
            .onChange(of: shell.machine) { machine in
                if let name = machine?.displayName {
                    desktops.setName(name, for: desktop.id)
                }
            }
    }
}

/// 扫码 sheet：识别成功即绑定并进入对话页。
/// 作为 sheet 可嵌套在其他 sheet（用户页）之上；失败提示也在这里就地弹，
/// 不再借 NotificationCenter 回到根视图——否则 alert 同样会被上层 sheet 压住。
struct ScanSheet: View {
    @EnvironmentObject var store: DesktopStore
    @Environment(\.dismiss) private var dismiss
    @State private var bindError: String?

    var body: some View {
        ScanView { code in
            if let target = BindTarget.parse(code) {
                store.bind(target)
                dismiss()
            } else {
                bindError = "二维码内容不是 Astra 绑定链接：\n\(code)"
            }
        } onCancel: {
            dismiss()
        }
        .ignoresSafeArea()
        .alert("无法绑定",
               isPresented: Binding(get: { bindError != nil },
                                    set: { if !$0 { bindError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(bindError ?? "")
        }
    }
}
