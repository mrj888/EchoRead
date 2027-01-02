import EchoReadCore
import Foundation
import Network

/// 自定义 OpenAI `/v1/audio/speech` 兼容语音接口配置（支持本机/局域网 Kokoro-FastAPI、VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或云端 API）
public struct CustomTTSConfig: Equatable, Sendable {
    public var endpointURL: String
    public var model: String
    public var voice: String
    public var apiKey: String
    public var isEnabled: Bool

    public init(
        endpointURL: String = "",
        model: String = "kokoro",
        voice: String = "zf_001",
        apiKey: String = "",
        isEnabled: Bool = false
    ) {
        self.endpointURL = endpointURL
        self.model = model
        self.voice = voice
        self.apiKey = apiKey
        self.isEnabled = isEnabled
    }

    public var isConfigured: Bool {
        normalizedSpeechURL() != nil
    }

    /// 将用户填写的音色字符串按 `/`、`,`、`、`、`;` 拆分为多个独立可选音色（如 `mei/hao/wei` -> `["mei", "hao", "wei"]`）
    public var parsedVoices: [String] {
        let separators = CharacterSet(charactersIn: "/,，、;；\n")
        var seen = Set<String>()
        var list: [String] = []
        for raw in voice.components(separatedBy: separators) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                list.append(trimmed)
            }
        }
        return list.isEmpty ? ["default"] : list
    }

    /// 自动兼容用户填写根地址（如 `http://127.0.0.1:8880`）、`/v1` 或完整 `/v1/audio/speech`
    public func normalizedSpeechURL() -> URL? {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var raw = trimmed
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "http://" + raw
        }
        while raw.hasSuffix("/") { raw.removeLast() }
        let lower = raw.lowercased()
        if !lower.hasSuffix("/audio/speech") {
            if lower.hasSuffix("/v1") {
                raw += "/audio/speech"
            } else if URL(string: raw)?.path.isEmpty ?? true {
                raw += "/v1/audio/speech"
            }
        }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return nil
        }
        return url
    }

    private enum Keys {
        static let endpoint = "echoread.customTTS.endpoint"
        static let model = "echoread.customTTS.model"
        static let voice = "echoread.customTTS.voice"
        static let apiKey = "echoread.customTTS.apiKey"
        static let enabled = "echoread.customTTS.enabled"
    }

    public static func load() -> CustomTTSConfig {
        let ud = UserDefaults.standard
        return CustomTTSConfig(
            endpointURL: ud.string(forKey: Keys.endpoint) ?? "",
            model: ud.string(forKey: Keys.model) ?? "kokoro",
            voice: ud.string(forKey: Keys.voice) ?? "zf_001",
            apiKey: ud.string(forKey: Keys.apiKey) ?? "",
            isEnabled: ud.bool(forKey: Keys.enabled)
        )
    }

    public func save() {
        let ud = UserDefaults.standard
        ud.set(endpointURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.endpoint)
        ud.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.model)
        ud.set(voice.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.voice)
        ud.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.apiKey)
        ud.set(isEnabled, forKey: Keys.enabled)
    }
}

public enum CustomTTSError: LocalizedError {
    case invalidEndpoint
    case unreachable(isLAN: Bool, detail: String)
    case httpError(statusCode: Int, message: String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return L10n.t("请先填写有效的自定义 TTS 接口地址（如 http://127.0.0.1:8880/v1/audio/speech）", "Please enter a valid custom TTS endpoint URL.")
        case .unreachable(let isLAN, let detail):
            if isLAN {
                return L10n.t(
                    "无法连接局域网 TTS 服务（当前可能未在同一局域网），已停止加载；可切回内置离线人声继续听书。",
                    "Cannot reach LAN TTS server (you may be off the local network). Switch to Built-in Offline Voices to continue."
                )
            }
            let suffix = detail.isEmpty ? "" : "（\(detail)）"
            return L10n.t("自定义 TTS 连接超时或不可达\(suffix)", "Custom TTS timed out or is unreachable\(suffix)")
        case .httpError(let code, let message):
            let detail = message.isEmpty ? "" : "：\(message.prefix(80))"
            return L10n.t("自定义 TTS 请求失败（HTTP \(code)\(detail)）", "Custom TTS failed (HTTP \(code)\(detail))")
        case .emptyAudio:
            return L10n.t("接口未返回有效音频数据", "Endpoint returned empty audio data")
        }
    }
}

public enum CustomTTSClient {
    public static let voiceIdentifier = "custom:openai"
    public static let voicePrefix = "custom:voice:"

    public static func voiceID(for voiceName: String) -> String {
        let trimmed = voiceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? voiceIdentifier : "\(voicePrefix)\(trimmed)"
    }

    public static func isCustomVoiceID(_ id: String) -> Bool {
        id == voiceIdentifier || id.hasPrefix(voicePrefix)
    }

    public static func resolvedVoiceName(for id: String, config: CustomTTSConfig) -> String {
        if id.hasPrefix(voicePrefix) {
            let name = String(id.dropFirst(voicePrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return config.parsedVoices.first ?? "default"
    }

    /// 判断是否为本机或局域网地址（离线/4G 状态下直接快速探活，避免长挂 30~60 秒转圈）
    public static func isPrivateOrLocalHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "::1" || h.hasSuffix(".local") || h.hasSuffix(".lan") {
            return true
        }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 127 || parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        if parts[0] == 169 && parts[1] == 254 { return true }
        return false
    }

    private static let lanSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    private static let cloudSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 25
        return URLSession(configuration: cfg)
    }()

    /// 快速 TCP 端口可达性探活（2.2 秒超时，并即时响应 Task 取消），彻底消除离网点选局域网 TTS 时的长转圈
    private static func verifyTCPReachability(host: String, port: UInt16, timeoutSeconds: Double, isLAN: Bool) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        final class ProbeBox: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            var continuation: CheckedContinuation<Void, Error>?
            var timer: DispatchSourceTimer?

            func finish(_ result: Result<Void, Error>, connection: NWConnection) {
                lock.lock()
                guard !done else {
                    lock.unlock()
                    return
                }
                done = true
                let cont = continuation
                continuation = nil
                let t = timer
                timer = nil
                lock.unlock()

                t?.cancel()
                connection.stateUpdateHandler = nil
                connection.cancel()
                cont?.resume(with: result)
            }
        }

        let box = ProbeBox()
        let probeQueue = DispatchQueue(label: "app.echoread.tts.probe", qos: .userInitiated)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.continuation = continuation

                let timer = DispatchSource.makeTimerSource(queue: probeQueue)
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    box.finish(.failure(CustomTTSError.unreachable(isLAN: isLAN, detail: "timeout")), connection: connection)
                }
                box.timer = timer
                timer.resume()

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        box.finish(.success(()), connection: connection)
                    case .failed(let err):
                        box.finish(.failure(CustomTTSError.unreachable(isLAN: isLAN, detail: err.localizedDescription)), connection: connection)
                    case .waiting(let err):
                        // 离线或无路由时立即快败，不傻等系统重连
                        box.finish(.failure(CustomTTSError.unreachable(isLAN: isLAN, detail: err.localizedDescription)), connection: connection)
                    case .cancelled:
                        box.finish(.failure(CancellationError()), connection: connection)
                    default:
                        break
                    }
                }
                connection.start(queue: probeQueue)
            }
        } onCancel: {
            box.finish(.failure(CancellationError()), connection: connection)
        }
    }

    /// 快速检测自定义 TTS 服务是否真实可达（局域网 2.2s / 公网 3.0s TCP 探活，不消耗合成额度）
    public static func checkReachability(config: CustomTTSConfig, timeoutSeconds: Double? = nil) async throws {
        guard let url = config.normalizedSpeechURL(), let host = url.host else {
            throw CustomTTSError.invalidEndpoint
        }
        let isLAN = isPrivateOrLocalHost(host)
        let defaultPort: UInt16 = (url.scheme?.lowercased() == "https") ? 443 : 80
        let port = UInt16(clamping: url.port ?? Int(defaultPort))
        let timeout = timeoutSeconds ?? (isLAN ? 2.2 : 3.0)
        try await verifyTCPReachability(host: host, port: port, timeoutSeconds: timeout, isLAN: isLAN)
    }

    /// 请求 OpenAI `/v1/audio/speech` 标准接口，返回音频字节流（MP3 / WAV / AAC 等 AVAudioPlayer 支持格式）
    public static func synthesize(
        text: String,
        speed: Float = 1.0,
        config: CustomTTSConfig,
        voiceOverride: String? = nil
    ) async throws -> Data {
        guard let url = config.normalizedSpeechURL(), let host = url.host else {
            throw CustomTTSError.invalidEndpoint
        }

        let isLAN = isPrivateOrLocalHost(host)
        let defaultPort: UInt16 = (url.scheme?.lowercased() == "https") ? 443 : 80
        let port = UInt16(clamping: url.port ?? Int(defaultPort))

        // 局域网/本机地址先做 2.2s 极速 TCP 探活，不在局域网时 2 秒内明确报错，绝不一直转圈
        if isLAN {
            try await verifyTCPReachability(host: host, port: port, timeoutSeconds: 2.2, isLAN: true)
        }
        try Task.checkCancellation()

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = isLAN ? 8 : 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg, audio/wav, audio/*;q=0.9, */*;q=0.5", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let clampedSpeed = min(max(Double(speed), 0.25), 4.0)
        let effectiveVoice = (voiceOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? config.parsedVoices.first
            ?? "zf_001"
        let payload: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "kokoro" : config.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "input": text,
            "voice": effectiveVoice,
            "response_format": "mp3",
            "speed": clampedSpeed
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let activeSession = isLAN ? lanSession : cloudSession
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await activeSession.data(for: request)
        } catch let urlErr as URLError {
            if urlErr.code == .cancelled {
                throw CancellationError()
            }
            throw CustomTTSError.unreachable(isLAN: isLAN, detail: urlErr.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw CustomTTSError.httpError(statusCode: http.statusCode, message: msg)
        }
        guard data.count > 64 else {
            throw CustomTTSError.emptyAudio
        }
        return data
    }
}
