import EchoReadCore
import Foundation
#if canImport(EchoMiliTTS)
import EchoMiliTTS
#endif

/// 阅声内置超轻离线语音引擎（基于 Apache-2.0 `mili-tts` v0.3.0，内置 8.1 MB 中英双语 24 kHz 神经模型与 3 个即时切换音色）
/// - 零下载、零配置、飞行模式开箱即用
/// - `mili:suqing`（0）苏晴 · 温润自然女声
/// - `mili:linxi`（1）林溪 · 清朗柔和女声
/// - `mili:luchuan`（2）陆川 · 沉稳磁性男声
public final class MiliOfflineTTS: @unchecked Sendable {
    public struct BuiltInVoice: Identifiable, Hashable, Sendable {
        public let id: String
        public let voiceIndex: Int32
        public let shortName: String
        public let displayName: String
        public let subtitle: String
    }

    public static let shared = MiliOfflineTTS()

    public static let suqingVoiceID = "mili:suqing"
    public static let linxiVoiceID = "mili:linxi"
    public static let luchuanVoiceID = "mili:luchuan"

    public static var builtInVoices: [BuiltInVoice] {
        [
            BuiltInVoice(
                id: suqingVoiceID,
                voiceIndex: 0,
                shortName: L10n.t("苏晴", "Suqing"),
                displayName: L10n.t("阅声内置 · 苏晴（女声）", "EchoRead Built-in · Suqing (Female)"),
                subtitle: L10n.t("温润自然女声 · 中英双语", "Warm natural female · ZH/EN")
            ),
            BuiltInVoice(
                id: linxiVoiceID,
                voiceIndex: 1,
                shortName: L10n.t("林溪", "Linxi"),
                displayName: L10n.t("阅声内置 · 林溪（女声）", "EchoRead Built-in · Linxi (Female)"),
                subtitle: L10n.t("清朗柔和女声 · 中英双语", "Clear gentle female · ZH/EN")
            ),
            BuiltInVoice(
                id: luchuanVoiceID,
                voiceIndex: 2,
                shortName: L10n.t("陆川", "Luchuan"),
                displayName: L10n.t("阅声内置 · 陆川（男声）", "EchoRead Built-in · Luchuan (Male)"),
                subtitle: L10n.t("沉稳磁性男声 · 中英双语", "Calm rich male · ZH/EN")
            )
        ]
    }

    public static func isMiliVoiceID(_ id: String) -> Bool {
        id.hasPrefix("mili:")
    }

    public static func migrateLegacyVoiceID(_ id: String) -> String {
        switch id {
        case "sherpa:zf_001":
            return suqingVoiceID
        case "sherpa:zm_009":
            return luchuanVoiceID
        default:
            return id
        }
    }

    public static func voiceIndex(for voiceID: String) -> Int32 {
        switch voiceID {
        case linxiVoiceID: return 1
        case luchuanVoiceID: return 2
        default: return 0
        }
    }

    public static func voice(for voiceID: String) -> BuiltInVoice? {
        builtInVoices.first { $0.id == voiceID }
    }

    public static var isRuntimeAvailable: Bool {
        #if canImport(EchoMiliTTS)
        return true
        #else
        return false
        #endif
    }

    public static func bundledModelsDirectory() -> URL? {
        guard let dir = Bundle.module.url(forResource: "MiliTTS", withExtension: nil) else {
            return nil
        }
        let trunk = dir.appendingPathComponent("mili-tts-zh-en-v0.3.0-trunk-pn1p0-q8_0.gguf")
        return FileManager.default.fileExists(atPath: trunk.path) ? dir : nil
    }

    public static var isAvailable: Bool {
        isRuntimeAvailable && bundledModelsDirectory() != nil
    }

    public enum EngineError: LocalizedError {
        case runtimeNotLinked
        case modelsNotFound
        case initFailed(String)
        case synthesisFailed(String)

        public var errorDescription: String? {
            switch self {
            case .runtimeNotLinked:
                return L10n.t("当前构建未链接阅声内置离线语音引擎。", "Built-in offline TTS engine is not linked in this build.")
            case .modelsNotFound:
                return L10n.t("未找到内置离线语音模型文件。", "Bundled offline TTS model files were not found.")
            case .initFailed(let msg):
                return L10n.t("内置离线语音引擎初始化失败：\(msg)", "Failed to initialize offline TTS engine: \(msg)")
            case .synthesisFailed(let msg):
                return L10n.t("内置离线语音合成失败：\(msg)", "Offline speech synthesis failed: \(msg)")
            }
        }
    }

    /// 基准队列使用 `.utility` 优先调度到能效小核，显著降低长时间离线听书的发热与耗电；
    /// 首句/即时交互合成通过 `.userInitiated` WorkItem 动态提权，保证首句 ~150ms 秒出声。
    private let queue = DispatchQueue(label: "app.echoread.mili-tts", qos: .utility)
    private let tokenLock = NSLock()
    private var activeCancelToken: Int = 0
    #if canImport(EchoMiliTTS)
    private var handle: OpaquePointer?
    #endif

    private init() {}

    deinit {
        #if canImport(EchoMiliTTS)
        if let h = handle {
            echo_mili_destroy(h)
        }
        #endif
    }

    public func invalidatePendingSynthesis() {
        tokenLock.lock()
        activeCancelToken &+= 1
        tokenLock.unlock()
    }

    private func currentCancelToken() -> Int {
        tokenLock.lock()
        let v = activeCancelToken
        tokenLock.unlock()
        return v
    }

    public func unload() {
        queue.sync {
            #if canImport(EchoMiliTTS)
            if let h = handle {
                echo_mili_destroy(h)
                handle = nil
            }
            #endif
        }
    }

    /// 静默后台预热内置模型（~8 MB GGUF 载入仅需 ~100ms），首句开播近乎零等待
    public func warmUpIfNeeded() {
        guard Self.isAvailable else { return }
        queue.async { [weak self] in
            #if canImport(EchoMiliTTS)
            _ = try? self?.ensureLoadedLocked()
            #endif
        }
    }

    /// 合成单句/子句为 24 kHz 16-bit 单声道 PCM WAV
    /// - Parameter isPrefetch: `true` 时在低功耗 `.utility` 小核执行后台预合成，降低长时间听书发热与耗电；
    ///   `false` 时以 `.userInitiated` 优先保证首句秒出声。
    public func synthesizeClauseWAV(clause: String, voiceID: String, speed: Float = 1.0, isPrefetch: Bool = false) async throws -> Data {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw EngineError.synthesisFailed("empty text")
        }
        let myToken = currentCancelToken()
        let vIdx = Self.voiceIndex(for: voiceID)
        let clampedSpeed = min(max(speed, 0.5), 2.0)

        return try await withCheckedThrowingContinuation { continuation in
            let workItem = DispatchWorkItem(qos: isPrefetch ? .utility : .userInitiated) { [weak self] in
                guard let self else {
                    continuation.resume(throwing: EngineError.synthesisFailed("engine released"))
                    return
                }
                guard self.currentCancelToken() == myToken else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                #if canImport(EchoMiliTTS)
                do {
                    let h = try self.ensureLoadedLocked()
                    var outPtr: UnsafeMutablePointer<UInt8>?
                    var outLen: Int = 0
                    let rc = trimmed.withCString { cText in
                        echo_mili_synthesize_wav(h, cText, vIdx, clampedSpeed, &outPtr, &outLen)
                    }
                    guard rc == 0, let ptr = outPtr, outLen > 44 else {
                        let detail = Self.lastErrorString() ?? "code \(rc)"
                        throw EngineError.synthesisFailed(detail)
                    }
                    let data = Data(bytes: ptr, count: outLen)
                    echo_mili_free_bytes(ptr, outLen)
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
                #else
                continuation.resume(throwing: EngineError.runtimeNotLinked)
                #endif
            }
            queue.async(execute: workItem)
        }
    }

    #if canImport(EchoMiliTTS)
    private static func lastErrorString() -> String? {
        guard let cStr = echo_mili_last_error() else { return nil }
        return String(cString: cStr)
    }

    private func ensureLoadedLocked() throws -> OpaquePointer {
        if let existing = handle {
            return existing
        }
        guard let dir = Self.bundledModelsDirectory() else {
            throw EngineError.modelsNotFound
        }
        let created: OpaquePointer? = dir.path.withCString { cDir in
            echo_mili_create(cDir, nil)
        }
        guard let valid = created else {
            throw EngineError.initFailed(Self.lastErrorString() ?? "unknown")
        }
        self.handle = valid
        return valid
    }
    #endif

    // MARK: - 文本规范化与子句切分

    /// 预处理文本：
    /// 1. 拆分驼峰英文词（`EchoRead` -> `Echo Read`）；
    /// 2. 规范化中文/英文句子中的阿拉伯数字、年份、百分比、美元与序数，避免逐字念数字。
    public static func preprocessForMili(_ text: String) -> String {
        var result = text
        if let camelRe = try? NSRegularExpression(pattern: "([a-z])([A-Z])") {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = camelRe.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1 $2")
        }
        let hasHan = result.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        guard hasHan else { return expandEnglishNumbers(result) }

        // 1. 百分比：50% -> 百分之五十，3.5% -> 百分之三点五
        if let pctRe = try? NSRegularExpression(pattern: #"(?<![0-9A-Za-z])(\d+(?:\.\d+)?)%"#) {
            let matches = pctRe.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let fullRange = Range(m.range, in: result), let numRange = Range(m.range(at: 1), in: result) {
                    let numStr = String(result[numRange])
                    result.replaceSubrange(fullRange, with: "百分之" + chineseNumberString(numStr))
                }
            }
        }

        // 2. 年份（1900~2099 年）：逐字念法（2026年 -> 二零二六年）
        if let yearRe = try? NSRegularExpression(pattern: #"(?<![0-9])(19\d{2}|20\d{2})(?=年)"#) {
            let matches = yearRe.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let r = Range(m.range(at: 1), in: result) {
                    let digits = result[r].map { digitToHan($0) }.joined()
                    result.replaceSubrange(r, with: digits)
                }
            }
        }

        // 3. 普通整数/小数（1~8 位，排除前导 0 编号如 007）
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

    /// 针对 mili-tts 的流畅子句切分（25x 实时速度，首句 ≤28 字 ~150ms 出声，后续 ≤44 字保证自然语调）
    public static func splitClausesForMili(_ text: String, maxChars: Int = 44, firstClauseMaxChars: Int = 28) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.count <= firstClauseMaxChars { return [trimmed] }

        let breakChars: Set<Character> = ["，", ",", "；", ";", "：", ":", "、", "—", "…", "。", "！", "？", ".", "!", "?"]
        var rawPieces: [String] = []
        var current = ""
        for ch in trimmed {
            current.append(ch)
            if breakChars.contains(ch) && current.count >= 8 {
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
        if cleaned.count >= 2, let last = cleaned.last, last.count <= 6,
           cleaned[cleaned.count - 2].count + last.count <= maxChars + 6 {
            cleaned[cleaned.count - 2] += last
            cleaned.removeLast()
        }
        return cleaned
    }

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

        replaceRegex(#"\bv(\d+(?:\.\d+)+)\b"#, options: .caseInsensitive) { m, s in
            guard let r = Range(m.range(at: 1), in: s) else { return nil }
            return "version " + englishDecimalToWords(String(s[r]))
        }
        replaceRegex(#"(?<![0-9.])(\d+\.\d+(?:\.\d+)*)(?![0-9.])"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s) else { return nil }
            return englishDecimalToWords(String(s[r]))
        }
        replaceRegex(#"(?<![0-9])(\d{1,3}(?:,\d{3})*|\d+)%"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int64(String(s[r]).replacingOccurrences(of: ",", with: "")) else { return nil }
            return "\(englishIntToWords(n)) percent"
        }
        replaceRegex(#"\$(\d{1,3}(?:,\d{3})*|\d+)"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int64(String(s[r]).replacingOccurrences(of: ",", with: "")) else { return nil }
            return "\(englishIntToWords(n)) \(n == 1 ? "dollar" : "dollars")"
        }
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
        replaceRegex(#"(?<![0-9])(\d{1,3}(?:,\d{3})+|\d{1,9})(?![0-9])"#) { m, s in
            guard let r = Range(m.range(at: 1), in: s),
                  let n = Int64(String(s[r]).replacingOccurrences(of: ",", with: "")) else { return nil }
            return englishIntToWords(n)
        }
        return out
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
}
