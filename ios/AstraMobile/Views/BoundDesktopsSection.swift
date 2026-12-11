import SwiftUI

/// 已绑定桌面端列表（欢迎页与用户页共用）：点选即切换生效桌面，左滑删除本机密钥。
/// 多 client 场景的核心交互——当前生效项用强调色对勾标记，切换后 RootView
/// 会以新桌面重建整个壳（DesktopRoot.id = host:port），连接与手表绑定随之切换。
struct BoundDesktopsSection: View {
    @EnvironmentObject var store: DesktopStore

    var body: some View {
        Section {
            ForEach(store.desktops) { desktop in
                Button {
                    store.select(desktop.id)
                } label: {
                    row(desktop)
                }
                .buttonStyle(.plain)   // 不吃系统强调色：行内文字保持黑/灰
            }
            .onDelete { indices in
                for index in indices {
                    store.remove(store.desktops[index].id)
                }
            }
        } header: {
            Text("已绑定的桌面端")
        } footer: {
            Text("点选即切换；左滑删除本机保存的密钥（桌面端密钥不受影响，可重新扫码绑定）。")
        }
    }

    private func row(_ desktop: BoundDesktop) -> some View {
        let isCurrent = desktop.id == store.currentID
        return HStack(spacing: 10) {
            Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 17))
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(desktop.label)
                    .font(.body.monospaced())
                    .foregroundStyle(.primary)
                Text(isCurrent
                     ? (desktop.name != nil ? "使用中 · \(desktop.address)" : "使用中 · 更新于 \(desktop.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                     : (desktop.name != nil
                        ? "\(desktop.address) · 添加于 \(desktop.addedAt.formatted(date: .abbreviated, time: .shortened))"
                        : "添加于 \(desktop.addedAt.formatted(date: .abbreviated, time: .shortened))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
