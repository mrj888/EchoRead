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
    private let tokenLock = NSLock()
    private var activeCancelToken: Int = 0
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

    /// 静默后台预热模型，避免第一次点击听书时卡顿 1~2 秒
    public func warmUpIfNeeded(modelDirectory: URL) {
        queue.async { [weak self] in
            #if canImport(SherpaOnnx)
            _ = try? self?.ensureLoadedLocked(modelDirectory: modelDirectory)
            #endif
        }
    }

    /// 预处理文本：
    /// 1. 拆分驼峰英文词（`EchoRead` -> `Echo Read`），避免 Kokoro 词典跳过 OOV；
    /// 2. 将正文中的常见阿拉伯数字/百分比（如 `1000` -> `一千`、`98%` -> `百分之九十八`）规范化为自然中文读法，避免误读成电话号码 `一零零零`。
    public static func preprocessForKokoro(_ text: String) -> String {
        var result = text
        if let camelRe = try? NSRegularExpression(pattern: "([a-z])([A-Z])") {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = camelRe.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1 $2")
        }
        // 仅在包含中文字符的句子里做中文数字规范化；纯英文句子将数字转为英文词，防止底层 number-zh.fst 把英文里的数字念成中文
        let hasHan = result.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        guard hasHan else { return expandEnglishNumbers(result) }

        // 1. 百分比：如 50% -> 百分之五十，3.5% -> 百分之三点五
        if let pctRe = try? NSRegularExpression(pattern: #"(?<![0-9A-Za-z])(\d+(?:\.\d+)?)%"#) {
            let matches = pctRe.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let fullRange = Range(m.range, in: result), let numRange = Range(m.range(at: 1), in: result) {
                    let numStr = String(result[numRange])
                    result.replaceSubrange(fullRange, with: "百分之" + chineseNumberString(numStr))
                }
            }
        }

        // 2. 年份（1900~2099 年）：保持逐字念法（如 2026年 -> 二零二六年），不转成两千零二十六
        if let yearRe = try? NSRegularExpression(pattern: #"(?<![0-9])(19\d{2}|20\d{2})(?=年)"#) {
            let matches = yearRe.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let r = Range(m.range(at: 1), in: result) {
                    let digits = result[r].map { digitToHan($0) }.joined()
                    result.replaceSubrange(r, with: digits)
                }
            }
        }

        // 3. 普通整数/小数（1~8 位，排除带前导 0 的编号如 007）：如 1000 -> 一千，2500 -> 两千五百，3.14 -> 三点一四
        if let numRe = try? NSRegularExpression(pattern: #"(?<![0-9A-Za-z\.])([1-9]\d{0,7}(?:\.\d+)?|0\.\d+)(?![0-9A-Za-z\.])"#) {
            let matches = numRe.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let r = Range(m.range(at: 1), in: result) {
                    let raw = String(result[r])
                    result.replaceSubrange(r, with: chineseNumberString(raw))
                }
            }
        }
        return result
    }

    private static func englishIntToWords(_ nInput: Int64) -> String {
        if nInput == 0 { return "zero" }
        if nInput < 0 { return "minus " + englishIntToWords(-nInput) }
        let ones = [
            "", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
            "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
            "seventeen", "eighteen", "nineteen"
        ]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        func under1000(_ num: Int) -> String {
            var parts: [String] = []
            let h = num / 100
            let rem = num % 100
            if h > 0 { parts.append("\(ones[h]) hundred") }
            if rem >= 20 {
                let t = tens[rem / 10]
                let o = ones[rem % 10]
                parts.append(o.isEmpty ? t : "\(t) \(o)")
            } else if rem > 0 {
                parts.append(ones[rem])
            }
            return parts.joined(separator: " ")
        }
        let scales = ["", "thousand", "million", "billion"]
        var n = nInput
        var idx = 0
        var groups: [String] = []
        while n > 0 && idx < scales.count {
            let chunk = Int(n % 1000)
            if chunk > 0 {
                let w = under1000(chunk)
                groups.append(scales[idx].isEmpty ? w : "\(w) \(scales[idx])")
            }
            n /= 1000
            idx += 1
        }
        return groups.reversed().joined(separator: " ")
    }

    private static func englishDecimalToWords(_ raw: String) -> String {
        let segs = raw.split(separator: ".").map(String.init)
        guard let firstStr = segs.first else { return raw }
        let first = englishIntToWords(Int64(firstStr) ?? 0)
        let rest = segs.dropFirst().map { part -> String in
            if segs.count > 2 {
                return englishIntToWords(Int64(part) ?? 0)
            }
            return part.compactMap { ch -> String? in
                guard let d = ch.wholeNumberValue else { return nil }
                return englishIntToWords(Int64(d))
            }.joined(separator: " ")
        }
        return ([first] + rest).joined(separator: " point ")
    }

    /// 将纯英文句子中的阿拉伯数字/年份/百分比/序数/版本号转为英文词，避免 number-zh.fst 误念成中文
    public static func expandEnglishNumbers(_ text: String) -> String {
        guard text.contains(where: { $0.isASCII && $0.isNumber }) else { return text }
        var out = text

        func replaceRegex(_ pattern: String, options: NSRegularExpression.Options = [], transform: (NSTextCheckingResult, String) -> String?) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            let matches = re.matches(in: out, range: NSRange(out.startIndex..<out.endIndex, in: out))
            for m in matches.reversed() {
                guard let fullRange = Range(m.range, in: out) else { continue }
                if let rep = transform(m, out) {
                    out.replaceSubrange(fullRange, with: rep)
                }
            }
        }

        // Version numbers: v2.4.3
        replaceRegex(#"\bv(\d+(?:\.\d+)+)\b"#, options: .caseInsensitive) { m, s in
            guard let r = Range(m.range(at: 1), in: s) else { return nil }
            return "version " + englishDecimalToWords(String(s[r]))
        }
        // Decimals & multi-dot numbers: 3.14, 2.4.3
        replaceRegex(#"(?<![0-9.])(\d+\.\d+(?:\.\d+)*)(?![0-9.])"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s) else { return nil }
            return englishDecimalToWords(String(s[r]))
        }
        // Percentages: 100%
        replaceRegex(#"(?<![0-9])(\d{1,3}(?:,\d{3})*|\d+)%"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int64(String(s[r]).replacingOccurrences(of: ",", with: "")) else { return nil }
            return "\(englishIntToWords(n)) percent"
        }
        // USD currency: $50
        replaceRegex(#"\$(\d{1,3}(?:,\d{3})*|\d+)"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int64(String(s[r]).replacingOccurrences(of: ",", with: "")) else { return nil }
            return "\(englishIntToWords(n)) \(n == 1 ? "dollar" : "dollars")"
        }
        // Ordinals: 1st, 2nd, 3rd, 21st
        replaceRegex(#"\b(\d{1,4})(st|nd|rd|th)\b"#, options: .caseInsensitive) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int(s[r]), (1...9999).contains(n) else { return nil }
            var parts = englishIntToWords(Int64(n)).split(separator: " ").map(String.init)
            guard let last = parts.last else { return nil }
            let special: [String: String] = [
                "one": "first", "two": "second", "three": "third", "five": "fifth",
                "eight": "eighth", "nine": "ninth", "twelve": "twelfth"
            ]
            if let sp = special[last] {
                parts[parts.count - 1] = sp
            } else if last.hasSuffix("y") {
                parts[parts.count - 1] = String(last.dropLast()) + "ieth"
            } else {
                parts[parts.count - 1] = last + "th"
            }
            return parts.joined(separator: " ")
        }
        // Years: 1900-2099
        replaceRegex(#"(?<![0-9,])(19\d{2}|20\d{2})(?![0-9])(?!,\d)"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s), let y = Int(s[r]) else { return nil }
            let hi = y / 100
            let lo = y % 100
            if y == 2000 { return "two thousand" }
            if (2001...2009).contains(y) { return "two thousand \(englishIntToWords(Int64(lo)))" }
            if lo == 0 { return "\(englishIntToWords(Int64(hi))) hundred" }
            if lo < 10 { return "\(englishIntToWords(Int64(hi))) oh \(englishIntToWords(Int64(lo)))" }
            return "\(englishIntToWords(Int64(hi))) \(englishIntToWords(Int64(lo)))"
        }
        // Comma-formatted & plain integers
        replaceRegex(#"(?<![0-9])(\d{1,3}(?:,\d{3})+|\d{1,9})(?![0-9])"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int64(String(s[r]).replacingOccurrences(of: ",", with: "")) else { return nil }
            return englishIntToWords(n)
        }
        return out
    }

    private static func digitToHan(_ ch: Character) -> String {
        switch ch {
        case "0": return "零"
        case "1": return "一"
        case "2": return "二"
        case "3": return "三"
        case "4": return "四"
        case "5": return "五"
        case "6": return "六"
        case "7": return "七"
        case "8": return "八"
        case "9": return "九"
        default: return String(ch)
        }
    }

    private static func chineseNumberString(_ raw: String) -> String {
        let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let intPart = Int(parts[0]) ?? 0
        var out = intToChinese(intPart)
        if parts.count == 2 && !parts[1].isEmpty {
            out += "点" + parts[1].map { digitToHan($0) }.joined()
        }
        return out
    }

    private static func intToChinese(_ n: Int) -> String {
        if n == 0 { return "零" }
        let digits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        func section(_ val: Int) -> String {
            var v = val
            let units = ["", "十", "百", "千"]
            var res = ""
            var unitPos = 0
            var zero = true
            while v > 0 {
                let d = v % 10
                if d == 0 {
                    if !zero {
                        zero = true
                        res = "零" + res
                    }
                } else {
                    zero = false
                    res = digits[d] + units[unitPos] + res
                }
                unitPos += 1
                v /= 10
            }
            return res
        }
        let wan = n / 10_000
        let rest = n % 10_000
        var result = ""
        if wan > 0 {
            result += section(wan) + "万"
            if rest > 0 && rest < 1000 {
                result += "零"
            }
        }
        if rest > 0 {
            result += section(rest)
        }
        if result.hasPrefix("一十") {
            result.removeFirst()
        }
        return result
    }

    /// 针对 Kokoro 子句级流式首播：首子句 ≤16 字（~1.2 秒先出声），后续子句统一控制在 ≤20 字，
    /// 避免 30+ 字触发 ONNX 自注意力平方级延迟（6 秒卡顿），并合并过短尾段防止标点处碎片感。
    public static func splitClausesForKokoro(_ text: String, maxChars: Int = 20, firstClauseMaxChars: Int = 16) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.count <= firstClauseMaxChars { return [trimmed] }

        let breakChars: Set<Character> = ["，", ",", "；", ";", "：", ":", "、", "—", "…"]
        var rawPieces: [String] = []
        var current = ""
        for ch in trimmed {
            current.append(ch)
            if breakChars.contains(ch) && current.count >= 6 {
                rawPieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { rawPieces.append(current) }

        var merged: [String] = []
        var buf = ""
        func currentLimit() -> Int { merged.isEmpty ? firstClauseMaxChars : maxChars }

        for piece in rawPieces {
            let limit = currentLimit()
            if !buf.isEmpty && buf.count + piece.count > limit {
                merged.append(buf)
                buf = ""
            }
            let activeLimit = currentLimit()
            if piece.count > activeLimit {
                if !buf.isEmpty { merged.append(buf); buf = "" }
                var idx = piece.startIndex
                while idx < piece.endIndex {
                    let step = merged.isEmpty ? firstClauseMaxChars : maxChars
                    let end = piece.index(idx, offsetBy: step, limitedBy: piece.endIndex) ?? piece.endIndex
                    merged.append(String(piece[idx..<end]))
                    idx = end
                }
            } else {
                buf += piece
            }
        }
        if !buf.isEmpty { merged.append(buf) }
        var cleaned = merged.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // 合并末尾过短残片（≤4 字），避免标点后单独合成极短音频造成顿挫
        if cleaned.count >= 2, let last = cleaned.last, last.count <= 4,
           cleaned[cleaned.count - 2].count + last.count <= maxChars + 4 {
            cleaned[cleaned.count - 2] += last
            cleaned.removeLast()
        }
        return cleaned
    }

    /// 合成单个短子句的 WAV 数据（用于子句级流式首播，单次调用 ~1.2~2s 即返回音频）
    public func synthesizeSingleClauseWAV(clause: String, speakerID: Int, speed: Float, modelDirectory: URL) async throws -> Data {
        let myToken = currentCancelToken()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: EngineError.synthesisFailed)
                    return
                }
                guard self.currentCancelToken() == myToken else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                #if canImport(SherpaOnnx)
                do {
                    let wrapper = try self.ensureLoadedLocked(modelDirectory: modelDirectory)
                    let clampedSpeed = min(max(speed, 0.5), 2.0)
                    let audio = wrapper.generate(text: clause, sid: speakerID, speed: clampedSpeed)
                    let count = Int(audio.n)
                    let sr = Int(audio.sampleRate)
                    guard count > 0, sr > 0, let rawSamples = audio.audio?.pointee.samples else {
                        throw EngineError.synthesisFailed
                    }
                    let samples = Array(UnsafeBufferPointer(start: rawSamples, count: count))
                    let trimmed = Self.trimEdgeSilence(samples, sampleRate: sr)
                    let wav = trimmed.withUnsafeBufferPointer { buf in
                        Self.encodePCM16WAV(samples: buf.baseAddress!, count: buf.count, sampleRate: sr)
                    }
                    continuation.resume(returning: wav)
                } catch {
                    continuation.resume(throwing: error)
                }
                #else
                _ = clause
                continuation.resume(throwing: EngineError.runtimeNotLinked)
                #endif
            }
        }
    }

    /// 递增取消令牌：用户切句/选新位置/暂停时，立刻打断正在队列中排队或处于子句循环中的旧合成任务
    public func invalidatePendingSynthesis() {
        tokenLock.lock()
        activeCancelToken += 1
        tokenLock.unlock()
    }

    private func currentCancelToken() -> Int {
        tokenLock.lock()
        let v = activeCancelToken
        tokenLock.unlock()
        return v
    }

    /// 异步合成单句 WAV 数据（`speakerID`: 0 = `zf_001` 女声, 1 = `zm_009` 男声）
    public func synthesizeWAV(text: String, speakerID: Int, speed: Float, modelDirectory: URL) async throws -> Data {
        let prepared = Self.preprocessForKokoro(text)
        let clauses = Self.splitClausesForKokoro(prepared)
        let myToken = currentCancelToken()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: EngineError.synthesisFailed)
                    return
                }
                guard self.currentCancelToken() == myToken else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                #if canImport(SherpaOnnx)
                do {
                    let wrapper = try self.ensureLoadedLocked(modelDirectory: modelDirectory)
                    let clampedSpeed = min(max(speed, 0.5), 2.0)
                    var combined: [Float] = []
                    var sampleRate = 24000
                    for (idx, clause) in clauses.enumerated() {
                        if self.currentCancelToken() != myToken {
                            throw CancellationError()
                        }
                        let audio = wrapper.generate(text: clause, sid: speakerID, speed: clampedSpeed)
                        let count = Int(audio.n)
                        let sr = Int(audio.sampleRate)
                        if count > 0, sr > 0, let rawSamples = audio.audio?.pointee.samples {
                            sampleRate = sr
                            combined.append(contentsOf: UnsafeBufferPointer(start: rawSamples, count: count))
                            // 子句间插入 45ms 自然微气口，听感衔接更顺滑
                            if idx + 1 < clauses.count {
                                combined.append(contentsOf: repeatElement(Float(0), count: Int(Double(sr) * 0.045)))
                            }
                        }
                    }
                    guard !combined.isEmpty else {
                        throw EngineError.synthesisFailed
                    }
                    let trimmed = Self.trimEdgeSilence(combined, sampleRate: sampleRate)
                    let wav = trimmed.withUnsafeBufferPointer { buf in
                        Self.encodePCM16WAV(samples: buf.baseAddress!, count: buf.count, sampleRate: sampleRate)
                    }
                    continuation.resume(returning: wav)
                } catch {
                    continuation.resume(throwing: error)
                }
                #else
                _ = clauses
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
            modelDirectory.appendingPathComponent("number-zh.fst").path
        ].joined(separator: ",")

        #if os(iOS)
        // iPhone A 系列芯片仅有 2 颗高性能大核，开 3~4 线程会溢出到小核引发 ONNX 线程同步锁等待（导致偶发 6~10 秒卡顿）
        let numThreads = 2
        #else
        let numThreads = min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 2), 4)
        #endif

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

    /// 裁掉 Kokoro 生成音频首尾多余的空白静音（保留开头 25ms + 结尾 85ms 自然气口），消除句间/段间过长停顿
    public static func trimEdgeSilence(_ samples: [Float], sampleRate: Int, threshold: Float = 0.008) -> [Float] {
        guard samples.count > sampleRate / 10 else { return samples }
        var start = 0
        while start < samples.count && abs(samples[start]) < threshold { start += 1 }
        var end = samples.count - 1
        while end > start && abs(samples[end]) < threshold { end -= 1 }
        if start >= end { return samples }
        let leadKeep = Int(Double(sampleRate) * 0.015)
        let tailKeep = Int(Double(sampleRate) * 0.045)
        let lo = max(0, start - leadKeep)
        let hi = min(samples.count, end + 1 + tailKeep)
        return Array(samples[lo..<hi])
    }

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
