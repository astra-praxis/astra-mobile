import SwiftUI

/// 欢迎页：绑定入口 + 已绑定桌面端列表
struct WelcomeView: View {
    @EnvironmentObject var store: DesktopStore
    @EnvironmentObject var appState: AppState
    @State private var pasteError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        appState.showScanner = true
                    } label: {
                        Label("扫描桌面端二维码", systemImage: "qrcode.viewfinder")
                            .font(.body.weight(.semibold))
                    }
                    Button {
                        bindFromPasteboard()
                    } label: {
                        Label("粘贴链接绑定", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("绑定桌面端")
                } footer: {
                    Text("可反复扫码绑定多台桌面端，在下方列表中一键切换；密钥只存于本机 Keychain。")
                }

                if !store.desktops.isEmpty {
                    BoundDesktopsSection()
                }
            }
            .navigationTitle("Astra")
            .alert("无法绑定",
                   isPresented: Binding(get: { pasteError != nil },
                                        set: { if !$0 { pasteError = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(pasteError ?? "")
            }
        }
    }

    private func bindFromPasteboard() {
        guard let raw = UIPasteboard.general.string, !raw.isEmpty else {
            pasteError = "剪贴板为空"
            return
        }
        guard let target = BindTarget.parse(raw) else {
            pasteError = "剪贴板内容不是 Astra 绑定链接\n（应为 http://host:port/m#secret）"
            return
        }
        store.bind(target)
    }
}
