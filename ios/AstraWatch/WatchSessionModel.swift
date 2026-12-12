import Foundation
import WatchConnectivity
import WatchKit

/// 手表端桥：iPhone 通过 applicationContext 推配置与状态，
/// 手表发送走 sendMessage。配置（专用会话 + 模型）由 iPhone 决定，手表不选模型。
@MainActor
final class WatchSessionModel: NSObject, ObservableObject {
    /// 发送结果文案状态
    enum SendState: Equatable {
        case none
        case recording     // 录音中（再点一下结束并发送）
        case transcribing  // 音频已传给 iPhone，等转写
        case sent          // 已发送
        case queued        // 已排队，当前任务结束后自动发送
        case stored        // iPhone 不在线，已暂存，连接后自动发送
        case failed(String)
    }

    @Published private(set) var sessionId: String?
    @Published private(set) var sessionTitle: String?
    @Published private(set) var model: String?
    @Published private(set) var running = false
    @Published private(set) var lastReply: String?
    @Published private(set) var ttsSpeaking = false
    @Published private(set) var sendState: SendState = .none
    /// 录音状态与已录时长（秒），界面显示计时
    @Published private(set) var recording = false
    @Published private(set) var recordElapsed: TimeInterval = 0
    /// 收到的最近回复（最多 10 条，新的在前）
    @Published private(set) var history: [String] = []
    @Published private(set) var phoneReachable = false
    /// 绑定配置（iPhone 推送）：手机不在身边时直连中继用。
    /// scheme/host/port 走 applicationContext（不敏感），secret 走即时消息
    /// 送达后存 Keychain——applicationContext 是系统落盘的，不放密钥
    @Published private(set) var binding: WatchDirectClient.Binding?

    private var lastConfigAt: TimeInterval = 0
    /// 录音器（采集 + 落盘，识别在 iPhone）
    private let voice = WatchVoiceRecorder()
    /// 录音计时任务
    private var recordTick: Task<Void, Never>?
    /// applicationContext 里最近一次的绑定端点（secret 送达后用它拼 Binding）
    private var pendingBindScheme: String?
    private var pendingBindHost: String?
    private var pendingBindPort: Int?
    /// 当前密钥在 Keychain 里的 account（解绑/换桌面时清理旧项）
    private var keychainAccount: String?
    /// 直连模式的回复累积（message_delta 拼接，run 结束收整段）
    private var directReplyBuffer: String?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        s.delegate = self
        s.activate()
        applyContext(s.receivedApplicationContext)
    }

    // MARK: - 动作

    /// 发送到专用会话（语音转写后的文本）
    func send(_ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        guard sessionId != nil else { return }
        let s = WCSession.default
        guard s.activationState == .activated else {
            sendState = .failed("WCSession 未激活")
            return
        }
        // 发送语义（iPhone 侧裁决）：会话空闲 → 立即发送；运行中 → 仅排队。
        // 已发送/失败 4s 自动回落；已排队保留到本轮结束（run_state idle）
        if s.isReachable {
            sendState = running ? .queued : .sent
            scheduleSendStateReset()
            WKInterfaceDevice.current().play(.click)
            s.sendMessage(["type": "send", "text": body], replyHandler: { [weak self] reply in
                Task { @MainActor in
                    let ok = reply["ok"] as? Bool ?? false
                    guard let self else { return }
                    if !ok {
                        self.sendState = .failed("发送失败，请重试")
                        WKInterfaceDevice.current().play(.failure)
                    } else {
                        self.sendState = self.running ? .queued : .sent
                        WKInterfaceDevice.current().play(.success)
                    }
                    self.scheduleSendStateReset()
                }
            }, errorHandler: { [weak self] _ in
                Task { @MainActor in
                    self?.sendState = .failed("发送失败，请重试")
                    WKInterfaceDevice.current().play(.failure)
                    self?.scheduleSendStateReset()
                }
            })
        } else if let binding, let sid = sessionId {
            // iPhone 不在身边但绑定配置在手：凭它直连中继（同一份协议）
            sendState = .sent
            WKInterfaceDevice.current().play(.click)
            Task { await self.directSend(body, sid, binding) }
        } else {
            // 无网络可达且无绑定配置：transferUserInfo 系统级必达队列，
            // 对端下次唤醒后补发；排队由系统管理，不占本 app 生命周期
            s.transferUserInfo(["type": "send_offline", "text": body])
            sendState = .stored
            WKInterfaceDevice.current().play(.click)
        }
    }

    // MARK: - 按住说话（录音 → iPhone 转写）

    /// 点一下开始录音（不再弹输入框）
    func startVoice() async {
        guard !recording else { return }
        guard sessionId != nil else { return }
        let s = WCSession.default
        guard s.activationState == .activated else {
            sendState = .failed("WCSession 未激活")
            scheduleSendStateReset()
            return
        }
        guard await voice.start() else {
            sendState = .failed(voice.failureReason ?? "无法开始录音")
            scheduleSendStateReset()
            WKInterfaceDevice.current().play(.failure)
            return
        }
        recording = true
        recordElapsed = 0
        sendState = .recording
        WKInterfaceDevice.current().play(.start)
        recordTick = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, self.recording else { return }
                self.recordElapsed += 0.1
                if self.recordElapsed >= WatchVoiceRecorder.maxDuration {
                    await self.stopVoiceAndSend()
                    return
                }
            }
        }
    }

    /// 再点一下：停止录音并交给 iPhone 转写（transferFile 系统队列，
    /// iPhone 不在线也会在它下次唤醒时自动送达）
    func stopVoiceAndSend() async {
        guard recording else { return }
        recording = false
        recordTick?.cancel()
        recordTick = nil
        guard let url = voice.stop() else {
            sendState = .failed(voice.failureReason ?? "录音失败")
            scheduleSendStateReset()
            WKInterfaceDevice.current().play(.failure)
            return
        }
        WKInterfaceDevice.current().play(.stop)
        sendState = .transcribing
        WCSession.default.transferFile(url, metadata: [
            "type": "voice",
            "created_at": Date().timeIntervalSince1970,
        ])
        // 传输是异步的，给它留够时间再清临时文件
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000_000)
            try? FileManager.default.removeItem(at: url)
        }
        scheduleTranscribeReset()
    }

    // MARK: - 直连中继

    private func directSend(_ text: String, _ sid: String, _ binding: WatchDirectClient.Binding) async {
        let client = WatchDirectClient.shared
        do {
            if !client.isOpen {
                try await client.open(binding)
            }
            client.onEvent = { [weak self] env in
                Task { @MainActor in self?.applyDirectEvent(env) }
            }
            client.onClosed = { [weak self] in
                Task { @MainActor in
                    guard let self, case .sent = self.sendState else { return }
                    self.sendState = .failed("连接中断")
                }
            }
            let ok = await client.send(json: [
                "type": "send",
                "msg_id": UUID().uuidString,
                "text": text,
                "sender": "Watch",
                "session_id": sid,
            ])
            if !ok {
                sendState = .failed("直连发送失败")
                client.close()
            }
        } catch {
            sendState = .failed("直连失败，检查网络")
            client.close()
        }
    }

    /// 直连期间的桌面事件（与 WCSession 转发的是同一份协议流）
    private func applyDirectEvent(_ env: [String: Any]) {
        let type = env["type"] as? String ?? ""
        let isMine = env["session_id"] as? String == sessionId
        switch type {
        case "hello":
            // mid-run 直连：live 里含专用会话的流式事件 → 该会话正跑
            if let live = env["live"] as? [[String: Any]],
               live.contains(where: { ($0["session_id"] as? String) == sessionId }) {
                running = true
            }
        case "message_delta":
            guard isMine else { return }
            directReplyBuffer = (directReplyBuffer ?? "") + (env["text"] as? String ?? "")
            running = true
        case "run_completed":
            guard isMine else { return }
            let reply = directReplyBuffer
            directReplyBuffer = nil
            running = false
            sendState = .none
            if let reply, !reply.isEmpty {
                pushReply(reply)
            }
            WatchDirectClient.shared.close()   // 传输完成省电
        case "run_failed", "run_cancelled":
            guard isMine else { return }
            directReplyBuffer = nil
            running = false
            sendState = .none
        default:
            break
        }
    }

    /// 已发送/失败短暂展示后回落；已排队不动（本轮结束由 applyRunState 清）
    private func scheduleSendStateReset() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if case .sent = sendState { sendState = .none }
            if case .failed = sendState { sendState = .none }
        }
    }

    /// 转写没有回音时的兜底（iPhone 一直没被唤醒），避免一直停在「正在转写」
    private func scheduleTranscribeReset() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if case .transcribing = sendState { sendState = .none }
        }
    }

    /// iPhone 回执里的失败原因 → 界面文案
    private static func reasonText(_ reason: String?) -> String {
        switch reason {
        case "unconfigured":
            return "未配置专用会话"
        case "not_connected":
            return "iPhone 未连接桌面端"
        case "transcribe_empty":
            return "没听清，请再说一次"
        case "transcribe_failed":
            return "转写失败，请重试"
        default:
            return "发送失败，请重试"
        }
    }

    /// 播报控制：重播 / 停止（朗读由 iPhone 代劳）
    func ttsControl(_ action: String) {
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { return }
        s.sendMessage(["type": "tts", "action": action], replyHandler: nil, errorHandler: nil)
    }

    /// 配置是否失效（无会话）
    var isUnconfigured: Bool { sessionId == nil }

    private func applyContext(_ ctx: [String: Any]) {
        let updatedAt = ctx["updated_at"] as? TimeInterval ?? 0
        guard updatedAt >= lastConfigAt else { return }
        lastConfigAt = updatedAt
        let sid = ctx["session_id"] as? String
        sessionId = (sid?.isEmpty == true) ? nil : sid
        let title = ctx["session_title"] as? String
        sessionTitle = (title?.isEmpty == true) ? nil : title
        let m = ctx["model"] as? String
        model = (m?.isEmpty == true) ? nil : m
        let reply = ctx["last_reply"] as? String
        if let reply, !reply.isEmpty, lastReply != reply {
            lastReply = reply
            if !history.contains(reply) {
                history.insert(reply, at: 0)
                if history.count > 10 { history.removeLast(history.count - 10) }
            }
        }
        applyRunState(ctx["run_state"] as? String)
        // 绑定端点：手机不在身边时手表直连中继用（secret 另行走即时消息 + Keychain）
        if let scheme = ctx["bind_scheme"] as? String, !scheme.isEmpty,
           let host = ctx["bind_host"] as? String, !host.isEmpty,
           let port = ctx["bind_port"] as? Int, port > 0 {
            pendingBindScheme = scheme
            pendingBindHost = host
            pendingBindPort = port
            rebuildBinding()
        } else {
            pendingBindScheme = nil
            pendingBindHost = nil
            pendingBindPort = nil
            binding = nil
            if let acct = keychainAccount {
                WatchKeychain.delete(account: acct)
                keychainAccount = nil
            }
        }
    }

    /// 用已知的端点 + Keychain 里的密钥拼 Binding；密钥没到就先不启用直连
    private func rebuildBinding() {
        guard let scheme = pendingBindScheme, let host = pendingBindHost,
              let port = pendingBindPort else {
            binding = nil
            return
        }
        guard let secret = WatchKeychain.load(account: "\(host):\(port)"), !secret.isEmpty else {
            binding = nil   // 端点已更新但密钥未同步：等 iPhone 可达时补发
            return
        }
        let newBinding = WatchDirectClient.Binding(scheme: scheme, host: host,
                                                   port: port, secret: secret)
        if binding != newBinding {
            // 配置变了，旧直连作废
            WatchDirectClient.shared.close()
        }
        binding = newBinding
    }

    private func applyRunState(_ raw: String?) {
        switch raw {
        case "running":
            running = true
        case "idle":
            running = false
            if case .queued = sendState { sendState = .none }
        default:
            break
        }
    }

    /// 回复落卡 + 历史 + 触感（WCSession 与直连两条路共用）
    private func pushReply(_ text: String) {
        let isNew = lastReply != text
        lastReply = text
        if isNew {
            WKInterfaceDevice.current().play(.notification)
        }
        if !history.contains(text) {
            history.insert(text, at: 0)
            if history.count > 10 { history.removeLast(history.count - 10) }
        }
    }

    private func applyMessage(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "reply":
            if let text = message["text"] as? String, !text.isEmpty {
                pushReply(text)
                running = false
                sendState = .none
            }
        case "run_state":
            applyRunState((message["running"] as? Bool == true) ? "running" : "idle")
        case "tts_state":
            ttsSpeaking = message["speaking"] as? Bool ?? false
        case "send_result":
            if message["ok"] as? Bool == true {
                sendState = running ? .queued : .sent
            } else {
                sendState = .failed(Self.reasonText(message["reason"] as? String))
            }
            scheduleSendStateReset()
        case "bind_secret":
            // 密钥只走即时消息（不落 applicationContext），到手即存 Keychain
            if let secret = message["secret"] as? String, !secret.isEmpty,
               let host = message["host"] as? String, !host.isEmpty,
               let port = message["port"] as? Int, port > 0 {
                let acct = "\(host):\(port)"
                if let old = keychainAccount, old != acct {
                    WatchKeychain.delete(account: old)
                }
                WatchKeychain.save(secret: secret, account: acct)
                keychainAccount = acct
                if pendingBindHost == host, pendingBindPort == port {
                    rebuildBinding()
                }
            }
        default:
            break
        }
    }
}

// MARK: - WCSessionDelegate（回调非主线程，统一切主线程）

extension WatchSessionModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.phoneReachable = session.isReachable
            if activationState == .activated {
                self.applyContext(session.receivedApplicationContext)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.applyContext(applicationContext)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.applyMessage(message)
        }
    }

    nonisolated func session(_ session: WCSession, didReachabilityChange reachabilityChanged: Bool) {
        Task { @MainActor in
            self.phoneReachable = reachabilityChanged
            if reachabilityChanged {
                // iPhone 回来了：直连通道作废（避免双路重复收同一份回复）
                self.directReplyBuffer = nil
                WatchDirectClient.shared.close()
            }
        }
    }
}
