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
    public static func segment(_ text: String) -> [SpeechSegment] {
        var result: [SpeechSegment] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sentence, range, _, _ in
            guard let sentence, !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            result.append(SpeechSegment(id: result.count, text: sentence, range: NSRange(range, in: text)))
        }
        return result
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
