import Foundation

// ===== 桥协议的数据模型与解析（全部来自壳自持 WS 的广播，见 docs/BINDING_PROTOCOL.md）=====

/// 会话元数据（/api/sessions 与 hello.sessions）
struct SessionMeta: Identifiable, Equatable {
    let id: String
    let title: String
    let projectName: String?
    let updatedAt: TimeInterval?

    var updatedAtDate: Date? {
        updatedAt.map { Date(timeIntervalSince1970: $0) }
    }
}

/// PC 发送队列条目（hello.queue / queue 事件）
struct QueueItem: Identifiable, Equatable {
    let id: String
    let sessionId: String
    let text: String
    let sender: String?
}

/// 桥配置（hello.config / config 事件；set_model/set_thinking/set_auto_mode 的对象）
struct BridgeConfig: Equatable {
    struct RunningModel: Equatable {
        let port: Int
        let label: String
    }

    struct Provider: Equatable {
        let id: String
        let name: String
        let activeModel: String?
    }

    var sourceType: String?       // "model" | "provider"
    var modelPort: Int?
    var providerId: String?
    var overrideModel: String?
    var runningModels: [RunningModel]
    var providers: [Provider]
    var providerModels: [String]  // 当前 provider 的可选模型（name 或 id）
    var thinkingEnabled: Bool
    var thinkingEffort: String    // minimal | low | medium | high
    var autoMode: String          // off | project | workspace | all

    static let empty = BridgeConfig(
        sourceType: nil, modelPort: nil, providerId: nil, overrideModel: nil,
        runningModels: [], providers: [], providerModels: [],
        thinkingEnabled: false, thinkingEffort: "medium", autoMode: "off")

    static func parse(_ d: [String: Any]) -> BridgeConfig {
        let running = (d["running_models"] as? [Any] ?? []).compactMap { any -> RunningModel? in
            guard let m = any as? [String: Any],
                  let port = (m["port"] as? NSNumber)?.intValue else { return nil }
            return RunningModel(port: port, label: m["label"] as? String ?? "端口 \(port)")
        }
        let providers = (d["providers"] as? [Any] ?? []).compactMap { any -> Provider? in
            guard let p = any as? [String: Any],
                  let id = p["id"] as? String else { return nil }
            return Provider(id: id, name: p["name"] as? String ?? id,
                            activeModel: p["active_model"] as? String)
        }
        let pmodels = (d["provider_models"] as? [Any] ?? []).compactMap { any -> String? in
            guard let m = any as? [String: Any] else { return nil }
            return (m["name"] as? String) ?? (m["id"] as? String)
        }
        return BridgeConfig(
            sourceType: d["source_type"] as? String,
            modelPort: (d["model_port"] as? NSNumber)?.intValue,
            providerId: d["provider_id"] as? String,
            overrideModel: d["override_model"] as? String,
            runningModels: running,
            providers: providers,
            providerModels: pmodels,
            thinkingEnabled: d["thinking_enabled"] as? Bool ?? false,
            thinkingEffort: d["thinking_effort"] as? String ?? "medium",
            autoMode: d["auto_mode"] as? String ?? "off")
    }
}

/// PC 端可切换的项目目录候选（fs_dirs_result.dirs）
struct PCDirEntry: Identifiable, Equatable {
    let id: String        // 绝对路径（唯一）
    let name: String
    let path: String
    let recent: Bool      // 来源是「最近使用」
    let current: Bool     // 桌面当前打开的项目
}

/// 桌面机标识（hello.machine）：用户名用作绑定显示的默认名，host 作副标题
struct DesktopMachine: Equatable {
    let user: String?
    let host: String?

    /// 显示名优先用户名；取不到时回落 hostname（再不行由调用方回落 host:port）
    var displayName: String? {
        if let u = user, !u.isEmpty { return u }
        if let h = host, !h.isEmpty { return h }
        return nil
    }
}

/// 壳关心的事件子集（其余事件由 WebView 内的页面渲染）
enum ShellEvent {
    case hello(sessions: [SessionMeta], queue: [QueueItem], config: BridgeConfig?,
               current: String?, live: [[String: Any]], scope: String,
               machine: DesktopMachine?)
    case view(String)
    case queue([QueueItem])
    case config(BridgeConfig)
    case toast(String)
    case runSettled(String?)
    case envelope([String: Any])      // agent-event 载荷
    case question([String: Any])      // agent-question 载荷（提问/选项）
    case fsFilesResult(reqId: UInt64, project: String?, files: [String], error: String?)
    case fsReadResult(reqId: UInt64, path: String?, content: String?, error: String?)
    case fsDirsResult(reqId: UInt64, project: String?, dirs: [PCDirEntry], error: String?)
    case fsSetDirResult(reqId: UInt64, project: String?, error: String?)

    static func parse(_ dict: [String: Any]) -> ShellEvent? {
        switch dict["type"] as? String {
        case "hello":
            return .hello(
                sessions: parseSessions(dict["sessions"] as? [Any] ?? []),
                queue: parseQueue(dict["queue"] as? [Any] ?? []),
                config: (dict["config"] as? [String: Any]).map(BridgeConfig.parse),
                current: dict["current"] as? String,
                live: (dict["live"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? [],
                scope: dict["scope"] as? String ?? "all",
                machine: parseMachine(dict["machine"]))
        case "view":
            return .view(dict["session_id"] as? String ?? "")
        case "queue":
            return .queue(parseQueue(dict["items"] as? [Any] ?? []))
        case "config":
            return .config((dict["config"] as? [String: Any]).map(BridgeConfig.parse) ?? .empty)
        case "toast":
            return .toast(dict["text"] as? String ?? "")
        case "run-settled":
            let sid = (dict["payload"] as? [String: Any])?["session_id"] as? String
            return .runSettled(sid)
        case "agent-event":
            return .envelope(dict["payload"] as? [String: Any] ?? [:])
        case "agent-question":
            return .question(dict["payload"] as? [String: Any] ?? [:])
        case "fs_files_result":
            // 手机浏览 PC 项目文件的应答（带 req_id，多设备各自认领）
            return .fsFilesResult(
                reqId: (dict["req_id"] as? NSNumber)?.uint64Value ?? 0,
                project: dict["project"] as? String,
                files: (dict["files"] as? [Any])?.compactMap { $0 as? String } ?? [],
                error: dict["error"] as? String)
        case "fs_read_result":
            return .fsReadResult(
                reqId: (dict["req_id"] as? NSNumber)?.uint64Value ?? 0,
                path: dict["path"] as? String,
                content: dict["content"] as? String,
                error: dict["error"] as? String)
        case "fs_dirs_result":
            // 手机查看 PC 目录候选（当前项目 + 工作空间项目 + 最近使用）
            return .fsDirsResult(
                reqId: (dict["req_id"] as? NSNumber)?.uint64Value ?? 0,
                project: dict["project"] as? String,
                dirs: (dict["dirs"] as? [Any])?.compactMap { any -> PCDirEntry? in
                    guard let d = any as? [String: Any], let path = d["path"] as? String else { return nil }
                    return PCDirEntry(
                        id: path,
                        name: d["name"] as? String ?? (path as NSString).lastPathComponent,
                        path: path,
                        recent: d["recent"] as? Bool ?? false,
                        current: d["current"] as? Bool ?? false)
                } ?? [],
                error: dict["error"] as? String)
        case "fs_set_dir_result":
            // 手机切换 PC 目录的应答（成功带新项目根，失败带原因）
            return .fsSetDirResult(
                reqId: (dict["req_id"] as? NSNumber)?.uint64Value ?? 0,
                project: dict["project"] as? String,
                error: dict["error"] as? String)
        default:
            return nil  // pair/pong 等壳不关心
        }
    }

    /// hello.machine 解析：空字段归一为 nil，两者皆空视为未提供
    static func parseMachine(_ any: Any?) -> DesktopMachine? {
        guard let d = any as? [String: Any] else { return nil }
        let user = (d["user"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = (d["host"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = (user?.isEmpty ?? true) ? nil : user
        let h = (host?.isEmpty ?? true) ? nil : host
        guard u != nil || h != nil else { return nil }
        return DesktopMachine(user: u, host: h)
    }

    static func parseSessions(_ arr: [Any]) -> [SessionMeta] {
        arr.compactMap { any in
            guard let d = any as? [String: Any], let id = d["id"] as? String else { return nil }
            return SessionMeta(
                id: id,
                title: d["title"] as? String ?? "未命名",
                projectName: d["project_name"] as? String,
                updatedAt: (d["updated_at"] as? NSNumber)?.doubleValue)
        }
    }

    static func parseQueue(_ arr: [Any]) -> [QueueItem] {
        arr.compactMap { any in
            guard let d = any as? [String: Any], let id = d["id"] as? String else { return nil }
            let sid = (d["sessionId"] as? String) ?? (d["session_id"] as? String) ?? ""
            let text = (d["text"] as? String) ?? (d["raw"] as? String) ?? ""
            return QueueItem(id: id, sessionId: sid, text: text, sender: d["sender"] as? String)
        }
    }
}
