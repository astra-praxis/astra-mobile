import AVFoundation

/// 手表端录音：只负责采集与落盘（16kHz 单声道 m4a，几十 KB）。
/// 转写在 iPhone 上做——watchOS SDK 里没有 Speech.framework，表上无法识别。
@MainActor
final class WatchVoiceRecorder {
    /// 单次录音上限（秒），到点由调用方自动收尾
    static let maxDuration: TimeInterval = 30

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    /// 失败原因（start/stop 返回 nil 时给界面展示）
    private(set) var failureReason: String?

    func start() async -> Bool {
        failureReason = nil
        guard await requestPermission() else {
            failureReason = "麦克风权限被拒绝，请在手表设置里开启"
            return false
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.prepareToRecord()
            guard recorder.record() else {
                failureReason = "录音启动失败"
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return false
            }
            self.recorder = recorder
            fileURL = url
            return true
        } catch {
            failureReason = "录音启动失败：\(error.localizedDescription)"
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }
    }

    /// 结束录音并返回音频文件；时长过短视为误触，丢弃并置 failureReason
    func stop() -> URL? {
        guard let recorder else { return nil }
        let duration = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        try? AVAudioSession.sharedInstance()
            .setActive(false, options: .notifyOthersOnDeactivation)
        guard let url = fileURL else { return nil }
        fileURL = nil
        guard duration >= 0.6 else {
            failureReason = "录音太短"
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    private func requestPermission() async -> Bool {
        if #available(watchOS 10.0, *) {
            return await withCheckedContinuation { cont in
                AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) }
            }
        }
        return await withCheckedContinuation { cont in
            AVAudioSession.sharedInstance().requestRecordPermission { cont.resume(returning: $0) }
        }
    }
}
