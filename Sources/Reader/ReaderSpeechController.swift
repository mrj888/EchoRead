import AVFoundation
import Combine
import EchoReadCore
import Foundation

public enum SleepTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60
    case endOfChapter = -1

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .off: return "关闭"
        case .minutes15: return "15 分钟"
        case .minutes30: return "30 分钟"
        case .minutes60: return "60 分钟"
        case .endOfChapter: return "播完本章"
        }
    }
}

@MainActor
public final class ReaderSpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published public private(set) var state: SpeechState = .idle
    @Published public private(set) var currentSentence: String = ""
    @Published public private(set) var currentIndex: Int = 0
    @Published public private(set) var totalSentences: Int = 0
    @Published public var speedMultiplier: Float = 1.0 {
        didSet {
            UserDefaults.standard.set(speedMultiplier, forKey: "echoread.speech.speed")
            if state == .playing { restartCurrentSentence() }
        }
    }
    @Published public var selectedVoiceIdentifier: String = "" {
        didSet {
            UserDefaults.standard.set(selectedVoiceIdentifier, forKey: "echoread.speech.voice")
            if state == .playing { restartCurrentSentence() }
        }
    }
    @Published public var sleepOption: SleepTimerOption = .off {
        didSet { configureSleepTimer() }
    }
    @Published public private(set) var sleepRemainingSeconds: Int? = nil

    public var onChapterFinished: (() -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var segments: [SpeechSegment] = []
    private var generation: Int = 0
    private var activeUtterance: AVSpeechUtterance?
    private var sleepTimer: Timer?

    public override init() {
        super.init()
        synthesizer.delegate = self
        let savedSpeed = UserDefaults.standard.float(forKey: "echoread.speech.speed")
        if savedSpeed >= 0.5 && savedSpeed <= 2.0 {
            self.speedMultiplier = savedSpeed
        }
        self.selectedVoiceIdentifier = UserDefaults.standard.string(forKey: "echoread.speech.voice") ?? ""
    }

    public static func availableVoices() -> [AVSpeechSynthesisVoice] {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("zh") || $0.language.hasPrefix("en")
        }
        return voices.sorted { lhs, rhs in
            let lZh = lhs.language.hasPrefix("zh")
            let rZh = rhs.language.hasPrefix("zh")
            if lZh != rZh { return lZh }
            return lhs.name < rhs.name
        }
    }

    public func start(text: String, startingAtSnippet snippet: String? = nil) {
        stop(resetSleepTimer: false)
        let segs = SpeechProbe.segment(text)
        guard !segs.isEmpty else {
            state = .failed
            return
        }
        segments = segs
        totalSentences = segs.count
        var startIndex = 0
        if let snippet = snippet?.trimmingCharacters(in: .whitespacesAndNewlines), !snippet.isEmpty {
            let needle = String(snippet.prefix(24))
            if let found = segs.firstIndex(where: { $0.text.contains(needle) || needle.contains($0.text) }) {
                startIndex = found
            }
        }
        currentIndex = startIndex
        configureSleepTimer()
        speakCurrent()
    }

    public func togglePlayPause(fallbackText: () -> String) {
        switch state {
        case .playing:
            pause()
        case .paused:
            resume()
        default:
            start(text: fallbackText())
        }
    }

    public func pause() {
        guard state == .playing else { return }
        if synthesizer.pauseSpeaking(at: .immediate) {
            state = .paused
        }
    }

    public func resume() {
        guard state == .paused else { return }
        if synthesizer.continueSpeaking() {
            state = .playing
        }
    }

    public func previousSentence() {
        guard !segments.isEmpty else { return }
        currentIndex = max(0, currentIndex - 1)
        speakCurrent()
    }

    public func nextSentence() {
        guard !segments.isEmpty else { return }
        if currentIndex + 1 < segments.count {
            currentIndex += 1
            speakCurrent()
        } else {
            handleEndOfChapter()
        }
    }

    public func stop(resetSleepTimer: Bool = true) {
        generation += 1
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        state = .idle
        currentSentence = ""
        if resetSleepTimer {
            sleepTimer?.invalidate()
            sleepTimer = nil
            sleepRemainingSeconds = nil
        }
    }

    private func restartCurrentSentence() {
        guard !segments.isEmpty, currentIndex < segments.count else { return }
        speakCurrent()
    }

    private func speakCurrent() {
        guard currentIndex >= 0, currentIndex < segments.count else {
            handleEndOfChapter()
            return
        }
        generation += 1
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)

        let sentence = segments[currentIndex].text
        currentSentence = sentence
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = resolveVoice(for: sentence)
        let defaultRate = AVSpeechUtteranceDefaultSpeechRate
        let scaled = defaultRate * speedMultiplier
        utterance.rate = min(max(scaled, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        activeUtterance = utterance
        state = .playing
        synthesizer.speak(utterance)
    }

    private func resolveVoice(for sentence: String) -> AVSpeechSynthesisVoice? {
        if !selectedVoiceIdentifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier) {
            return chosen
        }
        let hasHan = sentence.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        return AVSpeechSynthesisVoice(language: hasHan ? "zh-CN" : "en-US")
    }

    private func handleEndOfChapter() {
        activeUtterance = nil
        if sleepOption == .endOfChapter {
            sleepOption = .off
            stop()
            return
        }
        state = .finished
        onChapterFinished?()
    }

    private func configureSleepTimer() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepRemainingSeconds = nil
        guard sleepOption.rawValue > 0 else { return }
        sleepRemainingSeconds = sleepOption.rawValue * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let rem = self.sleepRemainingSeconds else { return }
                if rem <= 1 {
                    self.sleepOption = .off
                    self.stop()
                } else {
                    self.sleepRemainingSeconds = rem - 1
                }
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.activeUtterance === utterance else { return }
            self.activeUtterance = nil
            if self.currentIndex + 1 < self.segments.count {
                self.currentIndex += 1
                self.speakCurrent()
            } else {
                self.handleEndOfChapter()
            }
        }
    }
}
