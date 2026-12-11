import AVFoundation
import Combine
import EchoReadCore
import Foundation
import MediaPlayer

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
public final class ReaderSpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    public struct CuratedVoice: Identifiable, Hashable, Sendable {
        public let id: String
        public let displayName: String
        public let language: String
        public let rank: Int
    }

    @Published public private(set) var state: SpeechState = .idle
    @Published public private(set) var currentSentence: String = ""
    @Published public private(set) var currentIndex: Int = 0
    @Published public private(set) var totalSentences: Int = 0
    @Published public private(set) var errorMessage: String? = nil
    @Published public var cloudCredentials: CloudTTSCredentials = CloudTTSCredentials.load()
    @Published public var speedMultiplier: Float = 1.0 {
        didSet {
            UserDefaults.standard.set(speedMultiplier, forKey: "echoread.speech.speed")
            clearPrefetch()
            if state == .playing { restartCurrentSentence() }
        }
    }
    @Published public var selectedVoiceIdentifier: String = "" {
        didSet {
            UserDefaults.standard.set(selectedVoiceIdentifier, forKey: "echoread.speech.voice")
            clearPrefetch()
            errorMessage = nil
            if state == .playing || state == .preparing { restartCurrentSentence() }
        }
    }
    @Published public var sleepOption: SleepTimerOption = .off {
        didSet { configureSleepTimer() }
    }
    @Published public private(set) var sleepRemainingSeconds: Int? = nil

    public var onChapterFinished: (() -> Void)?
    public var onSentenceChanged: ((Int) -> Void)?
    public var nowPlayingBookTitle: String = "阅声"
    public var nowPlayingChapterTitle: String = ""

    private let synthesizer = AVSpeechSynthesizer()
    private var remoteCommandsInstalled = false
    private var audioPlayer: AVAudioPlayer?
    private var cloudTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchedIndex: Int?
    private var prefetchedData: Data?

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

    public func updateCloudCredentials(_ creds: CloudTTSCredentials) {
        creds.save()
        cloudCredentials = CloudTTSCredentials.load()
        errorMessage = nil
        clearPrefetch()
    }

    public var activeVoiceLabel: String {
        if let cloud = CloudVoiceDescriptor.find(selectedVoiceIdentifier) {
            return cloud.displayName
        }
        if let curated = Self.curatedVoices().first(where: { $0.id == selectedVoiceIdentifier }) {
            return curated.displayName
        }
        return "自动优选"
    }

    public static func curatedVoices() -> [CuratedVoice] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        var items: [CuratedVoice] = []
        var seenBase = Set<String>()

        for voice in all {
            let id = voice.identifier
            let lowerID = id.lowercased()
            guard voice.language.hasPrefix("zh") || voice.language.hasPrefix("en-US") || voice.language.hasPrefix("en-GB") else {
                continue
            }
            if lowerID.contains("eloquence") || lowerID.contains("super-compact") || lowerID.contains("speech.synthesis.voice.") {
                continue
            }

            let isNeural = lowerID.contains("siri.natural") || lowerID.contains("gryphon-neural") || lowerID.contains("neural")
            let isPremium = voice.quality == .premium || lowerID.contains("premium")
            let isEnhanced = voice.quality == .enhanced || lowerID.contains("enhanced")
            let isMeijia = lowerID.contains("meijia")

            guard isNeural || isPremium || isEnhanced || isMeijia else { continue }

            let rank: Int
            if voice.language.hasPrefix("zh-CN") && (isNeural || isPremium) { rank = 0 }
            else if voice.language.hasPrefix("zh-CN") && isEnhanced { rank = 1 }
            else if voice.language.hasPrefix("zh-TW") && (isNeural || isPremium || isEnhanced) { rank = 2 }
            else if voice.language.hasPrefix("zh-HK") && (isNeural || isPremium || isEnhanced) { rank = 3 }
            else if isMeijia { rank = 4 }
            else if voice.language.hasPrefix("en") && (isNeural || isPremium || isEnhanced) { rank = 5 }
            else { rank = 6 }

            let label = friendlyVoiceLabel(voice: voice, isNeural: isNeural, isPremium: isPremium, isEnhanced: isEnhanced)
            let dedupKey = "\(voice.language)|\(label)"
            guard seenBase.insert(dedupKey).inserted else { continue }
            items.append(CuratedVoice(id: id, displayName: label, language: voice.language, rank: rank))
        }

        if items.isEmpty {
            for voice in all where voice.language.hasPrefix("zh") && !voice.identifier.lowercased().contains("eloquence") && !voice.identifier.lowercased().contains("super-compact") {
                items.append(CuratedVoice(id: voice.identifier, displayName: "\(voice.name) (\(voice.language))", language: voice.language, rank: 10))
            }
        }

        return items.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.displayName < rhs.displayName
        }
    }

    private static func friendlyVoiceLabel(voice: AVSpeechSynthesisVoice, isNeural: Bool, isPremium: Bool, isEnhanced: Bool) -> String {
        let lowerID = voice.identifier.lowercased()
        let region: String
        if voice.language.hasPrefix("zh-CN") { region = "普通话" }
        else if voice.language.hasPrefix("zh-TW") { region = "台湾国语" }
        else if voice.language.hasPrefix("zh-HK") { region = "粤语" }
        else { region = "英文" }

        let tag: String
        if isNeural || isPremium { tag = "自然人声" }
        else if isEnhanced { tag = "增强" }
        else { tag = "标准" }

        if lowerID.contains("han") && voice.language.hasPrefix("zh") { return "\(region) · 翰（自然男声）" }
        if lowerID.contains("lilian") { return "\(region) · 丽莲（自然女声）" }
        if lowerID.contains("yue") { return "\(region) · 悦（自然女声）" }
        if lowerID.contains("linfei") { return "\(region) · 林菲（Siri 自然女声）" }
        if lowerID.contains("shufen") { return "\(region) · 淑芬（自然女声）" }
        if lowerID.contains("nora") { return "\(region) · 诺拉（自然女声）" }
        if lowerID.contains("meijia") { return "\(region) · 美佳（\(tag)女声）" }
        if lowerID.contains("tingting") { return "\(region) · 婷婷（\(tag)女声）" }
        if lowerID.contains("lili") { return "\(region) · 莉莉（\(tag)女声）" }
        if lowerID.contains("sinji") { return "\(region) · 善怡（\(tag)女声）" }
        return "\(region) · \(voice.name)（\(tag)）"
    }

    public static func availableVoices() -> [AVSpeechSynthesisVoice] {
        curatedVoices().compactMap { AVSpeechSynthesisVoice(identifier: $0.id) }
    }

    public func start(text: String, startingAtSnippet snippet: String? = nil, startingAtIndex preferredIndex: Int? = nil) {
        stop(resetSleepTimer: false)
        errorMessage = nil
        let segs = SpeechProbe.segment(text)
        guard !segs.isEmpty else {
            state = .failed
            errorMessage = "当前章节没有可朗读的文字。"
            return
        }
        segments = segs
        totalSentences = segs.count
        var startIndex = 0
        if let preferredIndex, preferredIndex >= 0, preferredIndex < segs.count {
            startIndex = preferredIndex
        } else if let snippet = snippet?.trimmingCharacters(in: .whitespacesAndNewlines), !snippet.isEmpty {
            let needle = String(snippet.prefix(24))
            if let found = segs.firstIndex(where: { $0.text.contains(needle) || needle.contains($0.text) }) {
                startIndex = found
            }
        }
        currentIndex = startIndex
        installRemoteCommandsIfNeeded()
        configureSleepTimer()
        speakCurrent()
    }

    public func togglePlayPause(fallbackText: () -> String) {
        switch state {
        case .playing, .preparing:
            pause()
        case .paused:
            resume()
        default:
            start(text: fallbackText())
        }
    }

    public func pause() {
        if let player = audioPlayer, player.isPlaying {
            player.pause()
            state = .paused
            updateNowPlaying(isPlaying: false)
            return
        }
        if state == .preparing {
            cloudTask?.cancel()
            cloudTask = nil
            state = .paused
            updateNowPlaying(isPlaying: false)
            return
        }
        if state == .playing, synthesizer.pauseSpeaking(at: .immediate) {
            state = .paused
            updateNowPlaying(isPlaying: false)
        }
    }

    public func resume() {
        guard state == .paused else { return }
        if let player = audioPlayer {
            player.play()
            state = .playing
            updateNowPlaying(isPlaying: true)
            return
        }
        if CloudVoiceDescriptor.find(selectedVoiceIdentifier) != nil {
            speakCurrent()
            return
        }
        if synthesizer.continueSpeaking() {
            state = .playing
            updateNowPlaying(isPlaying: true)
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
        cloudTask?.cancel()
        cloudTask = nil
        clearPrefetch()
        audioPlayer?.stop()
        audioPlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
        state = .idle
        currentSentence = ""
        errorMessage = nil
        if resetSleepTimer {
            sleepTimer?.invalidate()
            sleepTimer = nil
            sleepRemainingSeconds = nil
            clearNowPlaying()
        }
    }

    private func installRemoteCommandsIfNeeded() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.state == .playing || self.state == .preparing { self.pause() }
                else if self.state == .paused { self.resume() }
            }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextSentence() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousSentence() }
            return .success
        }
    }

    private func updateNowPlaying(isPlaying: Bool) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingBookTitle,
            MPMediaItemPropertyArtist: nowPlayingChapterTitle.isEmpty ? activeVoiceLabel : nowPlayingChapterTitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speedMultiplier) : 0.0
        ]
        if totalSentences > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(totalSentences)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentIndex)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }

    private func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
    }

    private func clearPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchedIndex = nil
        prefetchedData = nil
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
        let token = generation
        activeUtterance = nil
        cloudTask?.cancel()
        cloudTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        synthesizer.stopSpeaking(at: .immediate)
        errorMessage = nil

        let sentence = segments[currentIndex].text
        currentSentence = sentence
        onSentenceChanged?(currentIndex)
        updateNowPlaying(isPlaying: true)

        if let cloudVoice = CloudVoiceDescriptor.find(selectedVoiceIdentifier) {
            speakCloud(voice: cloudVoice, sentence: sentence, index: currentIndex, token: token)
            return
        }

        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = resolveVoice(for: sentence)
        let defaultRate = AVSpeechUtteranceDefaultSpeechRate
        let scaled = defaultRate * speedMultiplier
        utterance.rate = min(max(scaled, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        activeUtterance = utterance
        state = .playing
        synthesizer.speak(utterance)
    }

    private func speakCloud(voice: CloudVoiceDescriptor, sentence: String, index: Int, token: Int) {
        let creds = cloudCredentials
        let speed = speedMultiplier
        state = .preparing

        if prefetchedIndex == index, let cached = prefetchedData {
            prefetchedIndex = nil
            prefetchedData = nil
            playCloudAudio(data: cached, voice: voice, nextIndex: index + 1, token: token)
            return
        }

        cloudTask = Task { [weak self] in
            do {
                let data = try await CloudTTSClient.synthesize(voice: voice, text: sentence, speed: speed, credentials: creds)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.playCloudAudio(data: data, voice: voice, nextIndex: index + 1, token: token)
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.state = .failed
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func playCloudAudio(data: Data, voice: CloudVoiceDescriptor, nextIndex: Int, token: Int) {
        guard generation == token else { return }
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.prepareToPlay()
            audioPlayer = player
            state = .playing
            player.play()
            prefetchNextSentence(voice: voice, index: nextIndex, token: token)
        } catch {
            state = .failed
            errorMessage = "云端音频解码失败：\(error.localizedDescription)"
        }
    }

    private func prefetchNextSentence(voice: CloudVoiceDescriptor, index: Int, token: Int) {
        clearPrefetch()
        guard index < segments.count else { return }
        let nextText = segments[index].text
        let creds = cloudCredentials
        let speed = speedMultiplier
        prefetchTask = Task { [weak self] in
            guard let data = try? await CloudTTSClient.synthesize(voice: voice, text: nextText, speed: speed, credentials: creds),
                  !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.generation == token else { return }
                self.prefetchedIndex = index
                self.prefetchedData = data
            }
        }
    }

    private func resolveVoice(for sentence: String) -> AVSpeechSynthesisVoice? {
        if !selectedVoiceIdentifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier) {
            return chosen
        }
        let hasHan = sentence.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let curated = Self.curatedVoices()
        if hasHan {
            if let bestZh = curated.first(where: { $0.language.hasPrefix("zh") }),
               let voice = AVSpeechSynthesisVoice(identifier: bestZh.id) {
                return voice
            }
            return AVSpeechSynthesisVoice(language: "zh-CN")
        } else {
            if let bestEn = curated.first(where: { $0.language.hasPrefix("en") }),
               let voice = AVSpeechSynthesisVoice(identifier: bestEn.id) {
                return voice
            }
            return AVSpeechSynthesisVoice(language: "en-US")
        }
    }

    private func handleEndOfChapter() {
        activeUtterance = nil
        audioPlayer = nil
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

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.audioPlayer = nil
            if self.currentIndex + 1 < self.segments.count {
                self.currentIndex += 1
                self.speakCurrent()
            } else {
                self.handleEndOfChapter()
            }
        }
    }
}
