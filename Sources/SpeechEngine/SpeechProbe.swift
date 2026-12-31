import Foundation
import AVFoundation
import Combine
public enum SpeechState: String { case idle, preparing, playing, paused, interrupted, finished, failed }
public final class SpeechProbe: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published public private(set) var state: SpeechState = .idle
    @Published public private(set) var spokenRange: NSRange?
    private let synthesizer = AVSpeechSynthesizer()
    private var segments: [SpeechSegment] = []
    private var cursor = 0
    private var active: AVSpeechUtterance?
    public override init() { super.init(); synthesizer.delegate = self }
    public static func isNonBodySpeechLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }
        let pagePatterns = [
            // Pure decorative dividers
            #"^\s*[=\-*_~—–·•#]{3,}\s*$"#,
            // Standalone page numbers / Roman numerals
            #"^\s*(?:[-—–·•\[\(（【]\s*\d{1,5}\s*[-—–·•\]\)）】]|\d{1,5}|\d{1,5}\s*/\s*\d{1,5}|第\s*\d{1,5}\s*页(?:\s*/\s*共?\s*\d{1,5}\s*页)?|[Pp]age\s+\d{1,5}(?:\s+of\s+\d{1,5})?|[ivxlcdmIVXLCDM]{1,6})\s*$"#,
            // Bracketed/circled/symbol footnotes or Traditional/Simplified Chinese & English note prefixes (with optional "1. " / "3、" numbering)
            #"^\s*(?:\[\d{1,3}\]|〔\d{1,3}〕|（\d{1,3}）|\(\d{1,3}\)|[①-⑳]|[†‡※*＊]|(?:\d{1,3}\s*[.、)）]\s*)?(?:原?[注註]|[注註][释釋]|译[注註]|譯[注註]|编者?[注註]|編者?[注註]|校[注註]|按[语語]?|出处|出處|引自|参见|參見|参考(?:文献|资料)|參考(?:文獻|資料)|[Ff]ootnote|[Nn]ote|[Ss]ource|[Ii]bid\.?)\s*[:：.])"#,
            // Standalone URLs or numbered citation / bibliography entries containing URLs (http://, https://, www.)
            #"^\s*(?:https?://|www\.)\S+\s*$"#,
            #"^\s*(?:\d{1,3}\s*[.、)）]\s*|\[\d{1,3}\]\s*).*(?:https?://|www\.[A-Za-z0-9\-]+\.[A-Za-z]{2,})"#
        ]
        for pattern in pagePatterns {
            if t.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    public static func stripInlineCitations(_ text: String) -> String {
        let filteredLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !Self.isNonBodySpeechLine($0) }
            .joined(separator: " ")
        return filteredLines
            .replacingOccurrences(of: #"(?:\[\d{1,3}\]|〔\d{1,3}〕|[①-⑳†‡])"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func needsCitationOrNoiseCleanup(_ sentence: String) -> Bool {
        if sentence.range(of: #"(?:\[\d{1,3}\]|〔\d{1,3}〕|[①-⑳†‡])"#, options: .regularExpression) != nil {
            return true
        }
        if sentence.contains("\n") {
            let lines = sentence.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n")
            if lines.contains(where: { Self.isNonBodySpeechLine(String($0)) }) {
                return true
            }
        }
        return false
    }

    public static func segment(_ text: String) -> [SpeechSegment] {
        var raw: [(text: String, range: Range<String.Index>)] = []
        // First filter whole paragraphs so multi-sentence footnotes (e.g. "3. 译註：...。第二句...。第三句...。")
        // are skipped completely instead of leaking their 2nd and 3rd sentences.
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byParagraphs) { paragraph, paraRange, _, _ in
            guard let paragraph, !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if Self.isNonBodySpeechLine(paragraph) { return }
            text.enumerateSubstrings(in: paraRange, options: .bySentences) { sentence, range, _, _ in
                guard let sentence, !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if Self.isNonBodySpeechLine(sentence) { return }
                if Self.needsCitationOrNoiseCleanup(sentence) {
                    let cleaned = Self.stripInlineCitations(sentence)
                    guard !cleaned.isEmpty, !Self.isNonBodySpeechLine(cleaned) else { return }
                    raw.append((cleaned, range))
                } else {
                    raw.append((sentence, range))
                }
            }
        }
        // 修复系统按句切分把括号内感叹号/问号（如「超过18百京（也就是18后面有18个零！）粒稻米。」）
        // 错误拆成两句的问题：若前一句存在未闭合括号，或当前句以右括号开头，则合并回前一句。
        var merged: [(text: String, range: Range<String.Index>)] = []
        for item in raw {
            if let last = merged.last {
                let openCount = last.text.filter { $0 == "（" || $0 == "(" }.count
                let closeCount = last.text.filter { $0 == "）" || $0 == ")" }.count
                let trimmedCur = item.text.trimmingCharacters(in: .whitespaces)
                let startsWithClose = trimmedCur.hasPrefix("）") || trimmedCur.hasPrefix(")")
                if openCount > closeCount || startsWithClose {
                    let combinedRange = last.range.lowerBound..<item.range.upperBound
                    merged[merged.count - 1] = (String(text[combinedRange]), combinedRange)
                    continue
                }
            }
            merged.append(item)
        }
        return merged.enumerated().map { idx, item in
            SpeechSegment(id: idx, text: item.text, range: NSRange(item.range, in: text))
        }
    }
    public func play(_ text: String) {
        stop(); state = .preparing; segments = Self.segment(text); cursor = 0
        guard !segments.isEmpty else { state = .failed; return }; next()
    }
    private func next() {
        guard cursor < segments.count else { active = nil; state = .finished; return }
        let utterance = AVSpeechUtterance(string: segments[cursor].text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        active = utterance; state = .playing; synthesizer.speak(utterance)
    }
    public func pause() { if state == .playing, synthesizer.pauseSpeaking(at: .immediate) { state = .paused } }
    public func resume() { if state == .paused, synthesizer.continueSpeaking() { state = .playing } }
    public func stop() { active = nil; synthesizer.stopSpeaking(at: .immediate); spokenRange = nil; state = .idle }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard active === utterance else { return }; active = nil; cursor += 1; next()
    }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        guard active === utterance, cursor < segments.count else { return }
        spokenRange = NSRange(location: segments[cursor].range.location + range.location, length: range.length)
    }
}
