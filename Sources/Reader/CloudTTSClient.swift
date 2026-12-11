import Foundation

public struct CloudVoiceDescriptor: Identifiable, Hashable, Sendable {
    public enum Provider: String, Sendable {
        case azure
        case volc3
        case volc2
    }

    public let id: String
    public let displayName: String
    public let subtitle: String
    public let provider: Provider
    public let primaryVoice: String
    public let fallbackVoice: String?

    public static let all: [CloudVoiceDescriptor] = [
        CloudVoiceDescriptor(
            id: "cloud:xiaoxiao",
            displayName: "晓晓（微软 AI 女声）",
            subtitle: "温暖自然 · 适合小说与散文",
            provider: .azure,
            primaryVoice: "zh-CN-XiaoxiaoNeural",
            fallbackVoice: nil
        ),
        CloudVoiceDescriptor(
            id: "cloud:yunxi",
            displayName: "云希（微软 AI 男声）",
            subtitle: "沉稳清朗 · 适合非虚构与传记",
            provider: .azure,
            primaryVoice: "zh-CN-YunxiNeural",
            fallbackVoice: nil
        ),
        CloudVoiceDescriptor(
            id: "cloud:wenrou",
            displayName: "温柔淑女（豆包 AI 女声）",
            subtitle: "剪映同款 · 柔和有声书质感",
            provider: .volc3,
            primaryVoice: "multi_female_wenroushunv_v3_uranus_bigtts",
            fallbackVoice: "zh_female_wenroushunv_uranus_bigtts"
        ),
        CloudVoiceDescriptor(
            id: "cloud:cixing",
            displayName: "磁性解说（豆包 AI 男声）",
            subtitle: "剪映同款 · 播客与解说质感",
            provider: .volc2,
            primaryVoice: "zh_male_cixingjieshuonan_uranus_bigtts",
            fallbackVoice: nil
        )
    ]

    public static func find(_ id: String) -> CloudVoiceDescriptor? {
        all.first { $0.id == id }
    }
}

public struct CloudTTSCredentials: Codable, Equatable, Sendable {
    public var azureKey: String = ""
    public var azureRegion: String = ""
    public var volcApiKey: String = ""
    public var volcAppId: String = ""
    public var volcAccessKey: String = ""

    public init(azureKey: String = "", azureRegion: String = "", volcApiKey: String = "", volcAppId: String = "", volcAccessKey: String = "") {
        self.azureKey = azureKey
        self.azureRegion = azureRegion
        self.volcApiKey = volcApiKey
        self.volcAppId = volcAppId
        self.volcAccessKey = volcAccessKey
    }

    public var isAzureReady: Bool {
        !azureKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !azureRegion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isVolcReady: Bool {
        !volcApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        (!volcAppId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
         !volcAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    public func isReady(for voice: CloudVoiceDescriptor) -> Bool {
        switch voice.provider {
        case .azure: return isAzureReady
        case .volc3, .volc2: return isVolcReady
        }
    }

    private static let storageKey = "echoread.cloudtts.credentials"

    public static func load() -> CloudTTSCredentials {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(CloudTTSCredentials.self, from: data) else {
            return CloudTTSCredentials()
        }
        return decoded
    }

    public func save() {
        var cleaned = self
        cleaned.azureKey = azureKey.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.azureRegion = azureRegion.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        cleaned.volcApiKey = volcApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.volcAppId = volcAppId.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.volcAccessKey = volcAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = try? JSONEncoder().encode(cleaned) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

public enum CloudTTSError: LocalizedError {
    case missingCredentials(String)
    case invalidRegion
    case networkFailure(String)
    case httpFailure(Int, String)
    case voiceUnavailable(String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .missingCredentials(let msg): return msg
        case .invalidRegion: return "Azure 区域格式无效（例如 eastasia、eastus）。"
        case .networkFailure(let msg): return msg
        case .httpFailure(let code, let detail): return detail.isEmpty ? "云端语音返回错误（\(code)）。" : detail
        case .voiceUnavailable(let msg): return msg
        case .emptyAudio: return "云端语音未返回有效音频。"
        }
    }
}

public enum CloudTTSClient {
    public static func synthesize(
        voice: CloudVoiceDescriptor,
        text: String,
        speed: Float,
        credentials: CloudTTSCredentials
    ) async throws -> Data {
        let cleanedText = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedText.isEmpty else { throw CloudTTSError.emptyAudio }
        let clampedSpeed = min(max(Double(speed), 0.5), 2.0)

        switch voice.provider {
        case .azure:
            return try await synthesizeAzure(voice: voice, text: cleanedText, speed: clampedSpeed, creds: credentials)
        case .volc3:
            guard credentials.isVolcReady else {
                throw CloudTTSError.missingCredentials("请先在「云端语音密钥」中填写火山引擎 API Key（或 App ID 与 Access Token）。")
            }
            if !credentials.volcApiKey.isEmpty {
                do {
                    return try await synthesizeVolc3(voiceID: voice.primaryVoice, text: cleanedText, speed: clampedSpeed, creds: credentials)
                } catch CloudTTSError.voiceUnavailable {
                    if let fallback = voice.fallbackVoice {
                        return try await synthesizeVolc2(speaker: fallback, text: cleanedText, speed: clampedSpeed, creds: credentials)
                    }
                    throw CloudTTSError.voiceUnavailable("当前账号暂未开通该 3.0 音色。")
                }
            }
            return try await synthesizeVolc2(speaker: voice.fallbackVoice ?? voice.primaryVoice, text: cleanedText, speed: clampedSpeed, creds: credentials)
        case .volc2:
            guard credentials.isVolcReady else {
                throw CloudTTSError.missingCredentials("请先在「云端语音密钥」中填写火山引擎 API Key（或 App ID 与 Access Token）。")
            }
            return try await synthesizeVolc2(speaker: voice.primaryVoice, text: cleanedText, speed: clampedSpeed, creds: credentials)
        }
    }

    private static func synthesizeAzure(voice: CloudVoiceDescriptor, text: String, speed: Double, creds: CloudTTSCredentials) async throws -> Data {
        guard creds.isAzureReady else {
            throw CloudTTSError.missingCredentials("请先在「云端语音密钥」中填写微软 Azure 语音密钥与区域（如 eastasia）。")
        }
        let region = creds.azureRegion.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard region.range(of: #"^[a-z0-9]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://\(region).tts.speech.microsoft.com/cognitiveservices/v1") else {
            throw CloudTTSError.invalidRegion
        }

        let escaped = text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let rateStr = String(format: "%.2f", speed)
        let ssml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <speak version="1.0" xml:lang="zh-CN" xmlns="http://www.w3.org/2001/10/synthesis">
        <voice name="\(voice.primaryVoice)"><prosody rate="\(rateStr)">\(escaped)</prosody></voice>
        </speak>
        """

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(creds.azureKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        request.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        request.setValue("EchoRead", forHTTPHeaderField: "User-Agent")
        request.httpBody = ssml.data(using: .utf8)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudTTSError.networkFailure("无法连接微软 Azure 语音服务，请检查网络与区域设置。")
        }

        guard let http = response as? HTTPURLResponse else { throw CloudTTSError.emptyAudio }
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPError(status: http.statusCode, service: "Azure", body: String(data: data, encoding: .utf8) ?? "")
        }
        guard !data.isEmpty else { throw CloudTTSError.emptyAudio }
        return data
    }

    private static func synthesizeVolc3(voiceID: String, text: String, speed: Double, creds: CloudTTSCredentials) async throws -> Data {
        let encoded = voiceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? voiceID
        guard let url = URL(string: "https://voice.cn-beijing.volces.com/api/v3/text-to-speech/\(encoded)/streaming") else {
            throw CloudTTSError.networkFailure("火山引擎接口地址无效。")
        }
        let body: [String: Any] = [
            "text": text,
            "model_id": "doubao-seed-tts-3.0",
            "language_code": "zh",
            "enable_inline_tag": false,
            "output_format": ["format": "mp3", "sample_rate": 24000, "bit_rate": 64000],
            "voice_settings": ["speed": speed]
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(creds.volcApiKey, forHTTPHeaderField: "X-Api-Key")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-Id")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        return try await executeVolcRequest(request)
    }

    private static func synthesizeVolc2(speaker: String, text: String, speed: Double, creds: CloudTTSCredentials) async throws -> Data {
        guard let url = URL(string: "https://openspeech.bytedance.com/api/v3/tts/unidirectional") else {
            throw CloudTTSError.networkFailure("火山引擎接口地址无效。")
        }
        let speechRate = max(-50, min(100, Int(((speed - 1.0) * 100.0).rounded())))
        let body: [String: Any] = [
            "req_params": [
                "text": text,
                "speaker": speaker,
                "audio_params": [
                    "format": "mp3",
                    "sample_rate": 24000,
                    "speech_rate": speechRate
                ]
            ]
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("seed-tts-2.0", forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
        if !creds.volcApiKey.isEmpty {
            request.setValue(creds.volcApiKey, forHTTPHeaderField: "X-Api-Key")
        } else {
            request.setValue(creds.volcAppId, forHTTPHeaderField: "X-Api-App-Id")
            request.setValue(creds.volcAccessKey, forHTTPHeaderField: "X-Api-Access-Key")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        return try await executeVolcRequest(request)
    }

    private static func executeVolcRequest(_ request: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudTTSError.networkFailure("无法连接火山引擎语音服务，请检查网络。")
        }

        guard let http = response as? HTTPURLResponse else { throw CloudTTSError.emptyAudio }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if (200..<300).contains(http.statusCode) && contentType.hasPrefix("audio/") && !data.isEmpty {
            return data
        }

        let rawText = String(data: data, encoding: .utf8) ?? ""
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPError(status: http.statusCode, service: "火山引擎", body: rawText)
        }

        var combined = Data()
        var lastError = ""
        for line in rawText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let lineData = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }

            if let event = json["event"] as? String {
                if event == "audio", let b64 = json["audio"] as? String, let chunk = Data(base64Encoded: b64) {
                    combined.append(chunk)
                } else if event == "error" {
                    if let errDict = json["error"] as? [String: Any], let msg = errDict["message"] as? String {
                        lastError = msg
                    } else if let msg = json["message"] as? String {
                        lastError = msg
                    }
                }
            }
            if let code = json["code"] as? Int {
                if code == 0, let b64 = json["data"] as? String, let chunk = Data(base64Encoded: b64) {
                    combined.append(chunk)
                } else if code != 0 && code != 20000000, let msg = json["message"] as? String {
                    lastError = msg
                }
            }
        }

        if !combined.isEmpty { return combined }
        if isVoiceMissing(status: 200, body: lastError) {
            throw CloudTTSError.voiceUnavailable(lastError.isEmpty ? "当前账号暂未开通该音色。" : lastError)
        }
        throw CloudTTSError.httpFailure(200, lastError.isEmpty ? "火山引擎未返回音频。" : "火山引擎未返回音频：\(lastError.prefix(80))")
    }

    private static func mapHTTPError(status: Int, service: String, body: String) -> CloudTTSError {
        if status == 404 || isVoiceMissing(status: status, body: body) {
            return .voiceUnavailable("该音色在当前账号中不可用。")
        }
        if status == 401 || status == 403 {
            return .httpFailure(status, "\(service)密钥被拒绝，或对应语音服务尚未开通。")
        }
        if status == 429 {
            return .httpFailure(status, "\(service)请求限流，请稍后再试。")
        }
        return .httpFailure(status, "\(service)返回错误 \(status)。")
    }

    private static func isVoiceMissing(status: Int, body: String) -> Bool {
        guard status != 401 else { return false }
        let lower = body.lowercased()
        if lower.contains("unauthorized") || lower.contains("api_key") || lower.contains("subscription") || body.contains("鉴权") || body.contains("密钥") {
            return false
        }
        return lower.contains("voice") || lower.contains("speaker") || lower.contains("not found") || body.contains("音色") || body.contains("不存在")
    }
}
