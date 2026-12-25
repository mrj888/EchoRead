import EchoReadCore
import Foundation
#if canImport(SherpaOnnx)
import SherpaOnnx
#endif

/// `sherpa-onnx` 纯离线本地语音合成桥接（Apache-2.0，Kokoro v1.1 精简双音色）
/// - `sid = 0` → `zf_001`（温润女声）
/// - `sid = 1` → `zm_009`（沉稳男声）
/// - 合成 24 kHz 16-bit PCM WAV 数据，无缝接入现有 `AVAudioPlayer`、聚光灯高亮、锁屏播控与断点续听
public final class SherpaOnnxOfflineTTS: @unchecked Sendable {
    public static let shared = SherpaOnnxOfflineTTS()

    public static var isRuntimeAvailable: Bool {
        #if canImport(SherpaOnnx)
        return true
        #else
        return false
        #endif
    }

    private let queue = DispatchQueue(label: "app.echoread.sherpa-onnx.tts", qos: .userInitiated)
    private var loadedModelPath: String?
    #if canImport(SherpaOnnx)
    private var ttsWrapper: SherpaOnnxOfflineTtsWrapper?
    #endif

    private init() {}

    public func unload() {
        queue.sync {
            #if canImport(SherpaOnnx)
            ttsWrapper = nil
            #endif
            loadedModelPath = nil
        }
    }

    public enum EngineError: LocalizedError {
        case runtimeNotLinked
        case voicePackNotInstalled
        case initFailed
        case synthesisFailed

        public var errorDescription: String? {
            switch self {
            case .runtimeNotLinked:
                return L10n.t("当前构建未链接 sherpa-onnx 离线引擎库。", "sherpa-onnx runtime is not linked in this build.")
            case .voicePackNotInstalled:
                return L10n.t("尚未下载阅声离线自然语音包，请在「听书设置」中一键下载或本地导入。", "Offline voice pack not installed. Download or import it in Speech Settings.")
            case .initFailed:
                return L10n.t("离线语音模型初始化失败，请尝试重新下载语音包。", "Failed to initialize offline TTS model.")
            case .synthesisFailed:
                return L10n.t("离线语音合成失败。", "Offline speech synthesis failed.")
            }
        }
    }

    /// 预处理文本：把驼峰英文词（如 `EchoRead`）拆成 `Echo Read`，避免 Kokoro 英文词典跳过 OOV 复合词
    public static func preprocessForKokoro(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "([a-z])([A-Z])") else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return re.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1 $2")
    }

    /// 异步合成单句 WAV 数据（`speakerID`: 0 = `zf_001` 女声, 1 = `zm_009` 男声）
    public func synthesizeWAV(text: String, speakerID: Int, speed: Float, modelDirectory: URL) async throws -> Data {
        let prepared = Self.preprocessForKokoro(text)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: EngineError.synthesisFailed)
                    return
                }
                #if canImport(SherpaOnnx)
                do {
                    let wrapper = try self.ensureLoadedLocked(modelDirectory: modelDirectory)
                    let clampedSpeed = min(max(speed, 0.5), 2.0)
                    let audio = wrapper.generate(text: prepared, sid: speakerID, speed: clampedSpeed)
                    let count = Int(audio.n)
                    let sampleRate = Int(audio.sampleRate)
                    guard count > 0, sampleRate > 0, let rawSamples = audio.audio?.pointee.samples else {
                        throw EngineError.synthesisFailed
                    }
                    let wav = Self.encodePCM16WAV(samples: rawSamples, count: count, sampleRate: sampleRate)
                    continuation.resume(returning: wav)
                } catch {
                    continuation.resume(throwing: error)
                }
                #else
                _ = prepared
                continuation.resume(throwing: EngineError.runtimeNotLinked)
                #endif
            }
        }
    }

    #if canImport(SherpaOnnx)
    private func ensureLoadedLocked(modelDirectory: URL) throws -> SherpaOnnxOfflineTtsWrapper {
        let dirPath = modelDirectory.path
        if let existing = ttsWrapper, loadedModelPath == dirPath {
            return existing
        }
        ttsWrapper = nil

        let modelPath = modelDirectory.appendingPathComponent("model.int8.onnx").path
        let voicesPath = modelDirectory.appendingPathComponent("voices.bin").path
        let tokensPath = modelDirectory.appendingPathComponent("tokens.txt").path
        let dataDirPath = modelDirectory.appendingPathComponent("espeak-ng-data").path
        let dictDirPath = modelDirectory.appendingPathComponent("dict").path
        let lexiconPath = [
            modelDirectory.appendingPathComponent("lexicon-us-en.txt").path,
            modelDirectory.appendingPathComponent("lexicon-zh.txt").path
        ].joined(separator: ",")
        let ruleFstsPath = [
            modelDirectory.appendingPathComponent("date-zh.fst").path,
            modelDirectory.appendingPathComponent("number-zh.fst").path,
            modelDirectory.appendingPathComponent("phone-zh.fst").path
        ].joined(separator: ",")

        let numThreads = min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 2), 4)

        let kokoro = sherpaOnnxOfflineTtsKokoroModelConfig(
            model: modelPath,
            voices: voicesPath,
            tokens: tokensPath,
            dataDir: dataDirPath,
            lengthScale: 1.0,
            dictDir: dictDirPath,
            lexicon: lexiconPath,
            lang: ""
        )
        let modelCfg = sherpaOnnxOfflineTtsModelConfig(
            kokoro: kokoro,
            numThreads: numThreads,
            debug: 0,
            provider: "cpu"
        )
        var ttsCfg = sherpaOnnxOfflineTtsConfig(
            model: modelCfg,
            ruleFsts: ruleFstsPath,
            maxNumSentences: 1
        )
        let wrapper = SherpaOnnxOfflineTtsWrapper(config: &ttsCfg)
        guard wrapper.tts != nil else {
            throw EngineError.initFailed
        }
        ttsWrapper = wrapper
        loadedModelPath = dirPath
        return wrapper
    }
    #endif

    /// 将 Float32 [-1, 1] PCM 编码为标准 16-bit 单声道 WAV Data（44 字节头）
    public static func encodePCM16WAV(samples: UnsafePointer<Float>, count: Int, sampleRate: Int) -> Data {
        let dataBytes = count * 2
        var data = Data(capacity: 44 + dataBytes)

        func appendUInt32LE(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16LE(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: "RIFF".utf8)
        appendUInt32LE(UInt32(36 + dataBytes))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendUInt32LE(16)
        appendUInt16LE(1)
        appendUInt16LE(1)
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(UInt32(sampleRate * 2))
        appendUInt16LE(2)
        appendUInt16LE(16)
        data.append(contentsOf: "data".utf8)
        appendUInt32LE(UInt32(dataBytes))

        for i in 0..<count {
            let clamped = max(-1.0, min(1.0, samples[i]))
            let int16 = Int16(clamped * 32767.0)
            var le = int16.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }
}
