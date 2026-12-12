import SwiftUI
import WatchKit

/// 手表主页：状态行 + 回复卡片（主角）+ 播报控制 + 麦克风（唯一强调色）。
/// 动效只回应动作：发送、展开、状态翻转；运行中呼吸点是唯一的自主动效。
struct WatchHomeView: View {
    @EnvironmentObject var link: WatchSessionModel
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var expanded = false

    var body: some View {
        ScrollView {
            if dimmed {
                // AOD 低功耗常显：状态 + 回复摘要，无交互元素、无动画
                aodContent
            } else if link.isUnconfigured {
                unconfigured
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    statusRow
                    replyCard
                    ttsBar
                    micButton
                    sendStatusText
                    detailLink
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: link.sendState)
                .animation(.spring(response: 0.32, dampingFraction: 0.8), value: link.ttsSpeaking)
            }
        }
        .navigationTitle(link.sessionTitle ?? "Astra")
        .background(Color.black.ignoresSafeArea())
    }

    // MARK: - AOD 常显

    /// 手腕放下时的低功耗画面：系统会限制刷新率与交互，只保留可扫一眼的信息
    private var aodContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if link.isUnconfigured {
                Text("未配置 · 请在 iPhone 上设置")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.4))
            } else {
                HStack(spacing: 6) {
                    LiveDot(active: link.running, animate: false)
                    Text(link.running ? "运行中" : "空闲")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                    Spacer()
                    if let model = link.model {
                        Text(model)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.25))
                            .lineLimit(1)
                    }
                }
                if let reply = link.lastReply {
                    Text(reply)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(4)
                        .lineSpacing(3)
                }
                if link.ttsSpeaking {
                    Text("iPhone 播报中")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.25))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }

    // MARK: - 状态行

    private var statusRow: some View {
        HStack(spacing: 6) {
            LiveDot(active: link.running)
            Text(link.running ? "运行中" : "空闲")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            Spacer()
            if let model = link.model {
                Text(model)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.35))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: - 回复卡片（主角）

    private var replyCard: some View {
        Group {
            if let reply = link.lastReply {
                Text(reply)
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(4)
                    .lineLimit(expanded ? nil : 3)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("点一下麦克风开始说话")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("说完再点一下，自动转写发送")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
        }
        .glassCard()
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            guard link.lastReply != nil else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                expanded.toggle()
            }
        }
        .accessibilityHint("点按展开全文")
    }

    // MARK: - 播报控制

    @ViewBuilder
    private var ttsBar: some View {
        if link.lastReply != nil {
            HStack(spacing: 8) {
                if link.ttsSpeaking {
                    WaveformBars()
                }
                Spacer()
                Button {
                    link.ttsControl(link.ttsSpeaking ? "stop" : "replay")
                } label: {
                    Label(link.ttsSpeaking ? "停止" : "重播",
                          systemImage: link.ttsSpeaking ? "stop.fill" : "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(PressableButtonStyle())
                .background(.white.opacity(0.10), in: Capsule())
                .padding(.horizontal, -6)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - 麦克风（点一下开始录，再点一下发送）

    private var micButton: some View {
        Button {
            Task {
                if link.recording {
                    await link.stopVoiceAndSend()
                } else {
                    await link.startVoice()
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: link.recording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 20, weight: .semibold))
                if link.recording {
                    Text(Self.elapsedText(link.recordElapsed))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(link.recording ? Color.red.opacity(0.85) : Color.astraAccent)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(link.recording ? "结束并发送" : "说点什么")
    }

    private static func elapsedText(_ elapsed: TimeInterval) -> String {
        let total = Int(elapsed.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - 发送状态

    @ViewBuilder
    private var sendStatusText: some View {
        switch link.sendState {
        case .none:
            EmptyView()
        case .recording:
            statusBanner(icon: "waveform", tint: .red, text: "录音中，点麦克风结束")
        case .transcribing:
            statusBanner(icon: "hourglass", tint: .astraAccent, text: "已发送，正在转写…")
        case .sent:
            statusBanner(icon: "checkmark.circle.fill", tint: .astraAccent, text: "已发送")
        case .queued:
            statusBanner(icon: "clock.fill", tint: .astraAccent, text: "已排队，稍后自动发送")
        case .stored:
            statusBanner(icon: "tray.and.arrow.down.fill", tint: .astraAccent, text: "已暂存，iPhone 连上后自动发送")
        case .failed(let reason):
            statusBanner(icon: "exclamationmark.circle.fill", tint: .red, text: reason)
        }
    }

    private func statusBanner(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12))
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .glassCard(radius: 12, interactive: false)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var detailLink: some View {
        NavigationLink {
            WatchDetailView()
        } label: {
            HStack {
                Text("最近回复")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.30))
            }
            .padding(.horizontal, 4)
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: - 未配置

    private var unconfigured: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "applewatch")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.55))
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .background(Color.black.clipShape(Circle()).padding(-1))
            }
            Text("配置失效")
                .font(.system(size: 15, weight: .semibold))
            Text("请在 iPhone 的 Astra › 用户 › Apple Watch 里重新选择会话")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

}
