import SwiftUI

/// PC 项目目录查看/切换：经桥 fs_dirs / fs_set_dir 转发到桌面前端。
/// 候选范围由桌面端给出（当前项目 + 工作空间项目 + 最近使用）并在桌面侧做白名单校验，
/// 手机只能在这些目录间切换，不能把 Agent 指到任意路径。
/// 切换成功后 PC「文件」浏览与 Agent 新会话都锚到新目录。
struct PCDirectoryView: View {
    @EnvironmentObject var store: ShellStore
    @Environment(\.dismiss) private var dismiss

    @State private var dirs: [PCDirEntry] = []
    @State private var current: String?
    /// 整页加载失败（保留重试入口）
    @State private var loadError: String?
    @State private var loading = false
    /// 切换失败（列表保留，弹窗提示）
    @State private var actionError: String?
    /// 正在切换的目标路径：行内转圈 + 全局禁用防连点
    @State private var switching: String?

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    errorView(loadError)
                } else if loading && dirs.isEmpty {
                    ProgressView("正在读取 PC 目录…")
                } else if dirs.isEmpty {
                    emptyView
                } else {
                    listView
                }
            }
            .navigationTitle("PC 项目目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        load()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading || switching != nil)
                }
            }
        }
        .onAppear { load() }
        .alert("切换失败", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
    }

    private var listView: some View {
        List {
            Section {
                if let current {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前目录")
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(.secondary)
                        Text(current)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                } else {
                    Label("PC 端尚未打开项目", systemImage: "folder")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("桌面端")
            }

            Section {
                ForEach(dirs) { entry in
                    row(entry)
                }
            } header: {
                Text("可切换目录")
            } footer: {
                Text("切换后 PC 端会在新目录下开启会话（当前会话有内容时自动新建），手机「PC 文件」随即读取新目录。")
                    .font(.caption2)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ entry: PCDirEntry) -> some View {
        Button {
            switchTo(entry)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: entry.current ? "folder.fill" : "folder")
                    .font(.system(size: 15))
                    .foregroundStyle(entry.current ? Color.accentColor : Color.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(.system(.callout, design: .rounded))
                            .lineLimit(1)
                        if entry.current {
                            badge("当前")
                        } else if entry.recent {
                            badge("最近")
                        }
                    }
                    Text(entry.path)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 0)

                if switching == entry.path {
                    ProgressView().controlSize(.small)
                } else if !entry.current {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(switching != nil || loading)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.07), in: Capsule())
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("PC 端没有可选目录")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("请先在 PC 端打开一个项目，或在工作空间里添加项目后再来切换。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("重试") { load() }
                .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() {
        loading = true
        loadError = nil
        store.requestPCDirs { project, dirs, err in
            loading = false
            if let err {
                self.loadError = err
            } else {
                self.current = project
                self.dirs = dirs
            }
        }
    }

    private func switchTo(_ entry: PCDirEntry) {
        guard switching == nil, !entry.current else { return }
        switching = entry.path
        store.requestPCSetDir(path: entry.path) { project, err in
            switching = nil
            if let err {
                actionError = err
                return
            }
            let name = project.map { ($0 as NSString).lastPathComponent } ?? entry.name
            store.showToast("PC 目录已切换到 \(name)")
            dismiss()
        }
    }
}
