import Foundation
import Speech

/// 手表录音的文件转写。
/// watchOS SDK 里没有 Speech.framework，手表只负责录音，
/// 识别统一回到 iPhone 上做（SFSpeechURLRecognitionRequest）。
enum VoiceTranscriber {
    enum Failure: Error {
        /// 语音识别未授权
        case unauthorized
        /// 识别引擎不可用（离线/机型不支持）
        case unavailable
        /// 没识别出内容
        case empty
    }

    /// 转写音频文件；20 秒无结果按空结果处理
    static func transcribe(url: URL) async throws -> String {
        guard await ensureAuthorization() else { throw Failure.unauthorized }

        let preferred = Locale(identifier: Locale.preferredLanguages.first ?? "zh-CN")
        guard let recognizer = SFSpeechRecognizer(locale: preferred)
                ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else { throw Failure.unavailable }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let box = RecognitionBox(recognizer: recognizer)
        let stream = AsyncStream<String?> { continuation in
            box.task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    continuation.yield(result.bestTranscription.formattedString)
                    continuation.finish()
                } else if error != nil {
                    continuation.yield(nil)
                    continuation.finish()
                }
            }
            box.timeout = Task {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                continuation.yield(nil)
                continuation.finish()
            }
            continuation.onTermination = { _ in box.finish() }
        }
        defer { box.finish() }

        for await value in stream {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure.empty
            }
            return value
        }
        throw Failure.empty
    }

    private static func ensureAuthorization() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
        default:
            return false
        }
    }

    /// 持有 recognizer / task / 超时任务，随 stream 结束一起释放
    private final class RecognitionBox {
        var task: SFSpeechRecognitionTask?
        var timeout: Task<Void, Never>?
        private let recognizer: SFSpeechRecognizer

        init(recognizer: SFSpeechRecognizer) {
            self.recognizer = recognizer
        }

        func finish() {
            task?.cancel()
            timeout?.cancel()
            task = nil
            timeout = nil
            _ = recognizer   // 识别期间必须保持强引用
        }
    }
}
