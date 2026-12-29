import EchoReadCore
import Foundation

/// 自定义 OpenAI `/v1/audio/speech` 兼容语音接口配置（支持本机/局域网 Kokoro-FastAPI、VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或云端 API）
public struct CustomTTSConfig: Equatable, Sendable {
    public var endpointURL: String
    public var model: String
    public var voice: String
    public var apiKey: String

    public init(
        endpointURL: String = "",
        model: String = "kokoro",
        voice: String = "zf_001",
        apiKey: String = ""
    ) {
        self.endpointURL = endpointURL
        self.model = model
        self.voice = voice
        self.apiKey = apiKey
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
    }

    public static func load() -> CustomTTSConfig {
        let ud = UserDefaults.standard
        return CustomTTSConfig(
            endpointURL: ud.string(forKey: Keys.endpoint) ?? "",
            model: ud.string(forKey: Keys.model) ?? "kokoro",
            voice: ud.string(forKey: Keys.voice) ?? "zf_001",
            apiKey: ud.string(forKey: Keys.apiKey) ?? ""
        )
    }

    public func save() {
        let ud = UserDefaults.standard
        ud.set(endpointURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.endpoint)
        ud.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.model)
        ud.set(voice.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.voice)
        ud.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.apiKey)
    }
}

public enum CustomTTSError: LocalizedError {
    case invalidEndpoint
    case httpError(statusCode: Int, message: String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return L10n.t("请先填写有效的自定义 TTS 接口地址（如 http://127.0.0.1:8880/v1/audio/speech）", "Please enter a valid custom TTS endpoint URL.")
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

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    /// 请求 OpenAI `/v1/audio/speech` 标准接口，返回音频字节流（MP3 / WAV / AAC 等 AVAudioPlayer 支持格式）
    public static func synthesize(
        text: String,
        speed: Float = 1.0,
        config: CustomTTSConfig,
        voiceOverride: String? = nil
    ) async throws -> Data {
        guard let url = config.normalizedSpeechURL() else {
            throw CustomTTSError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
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

        let (data, response) = try await session.data(for: request)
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
