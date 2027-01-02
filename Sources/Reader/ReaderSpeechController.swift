import AVFoundation
import Combine
import EchoReadCore
import Foundation
import MediaPlayer
#if os(iOS)
import UIKit
#endif

public enum CustomTTSConnectionStatus: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
}

public enum SleepTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60
    case endOfChapter = -1

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .off: return L10n.t("关闭", "Off")
        case .minutes15: return L10n.t("15 分钟", "15 min")
        case .minutes30: return L10n.t("30 分钟", "30 min")
        case .minutes60: return L10n.t("60 分钟", "60 min")
        case .endOfChapter: return L10n.t("播完本章", "End of Chapter")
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
    /// Intentionally NOT @Published: fires 5-15x/sec during playback and would otherwise re-render
    /// the entire BookReaderView SwiftUI hierarchy on every spoken word. Use `onWordProgress` instead.
    public private(set) var currentWordProgress: Double = 0
    @Published public private(set) var errorMessage: String? = nil
    @Published public var speedMultiplier: Float = 1.0 {
        didSet {
            UserDefaults.standard.set(speedMultiplier, forKey: "echoread.speech.speed")
            if let player = audioPlayer, player.isPlaying {
                player.rate = min(max(speedMultiplier, 0.5), 2.0)
                updateNowPlaying(isPlaying: true)
            } else if state == .playing || state == .preparing {
                restartCurrentSentence()
            }
        }
    }
    @Published public var selectedVoiceIdentifier: String = "" {
        didSet {
            guard selectedVoiceIdentifier != oldValue else { return }
            UserDefaults.standard.set(selectedVoiceIdentifier, forKey: "echoread.speech.voice")
            errorMessage = nil
            // 立即中断旧音色的在途合成/网络请求，彻底根治切换音色时卡在 `.preparing` 转圈不退出的问题
            generation += 1
            activeAudioTask?.cancel()
            activeAudioTask = nil
            clearPrefetchCache()
            if MiliOfflineTTS.isMiliVoiceID(selectedVoiceIdentifier) {
                MiliOfflineTTS.shared.warmUpIfNeeded()
            }
            if state == .playing || state == .preparing || (state == .failed && !segments.isEmpty) {
                restartCurrentSentence()
            }
        }
    }
    @Published public var customTTSConfig: CustomTTSConfig = CustomTTSConfig.load() {
        didSet {
            if customTTSConfig.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
                != oldValue.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
               customTTSConnectionStatus == .connected {
                customTTSConnectionStatus = .disconnected
                if customTTSConfig.isEnabled {
                    customTTSConfig.isEnabled = false
                }
            }
            customTTSConfig.save()
            clearPrefetchCache()
        }
    }
    @Published public private(set) var customTTSConnectionStatus: CustomTTSConnectionStatus = .disconnected

    /// 仅当用户主动开启且实时探测已连通时，自定义接口音色才真正可用并出现在音色菜单中
    public var isCustomTTSReady: Bool {
        customTTSConfig.isConfigured && customTTSConfig.isEnabled && customTTSConnectionStatus == .connected
    }

    private var reachabilityProbeTask: Task<Void, Never>?
    @Published public var sleepOption: SleepTimerOption = .off {
        didSet { configureSleepTimer() }
    }
    @Published public private(set) var sleepRemainingSeconds: Int? = nil

    public var onChapterFinished: (() -> Void)?
    public var onSentenceChanged: ((Int) -> Void)?
    public var onWordProgress: ((Double) -> Void)?
    public var nowPlayingBookTitle: String = L10n.t("阅声", "EchoRead")
    public var nowPlayingChapterTitle: String = ""

    private let synthesizer = AVSpeechSynthesizer()
    private struct ClauseKey: Hashable {
        let sentenceIndex: Int
        let clauseIndex: Int
    }

    private var audioPlayer: AVAudioPlayer?
    private var preparedNextPlayer: (key: ClauseKey, player: AVAudioPlayer)?
    private var audioProgressTimer: Timer?
    private var activeAudioTask: Task<Void, Never>?
    private var inFlightPrefetch: (key: ClauseKey, voiceID: String, task: Task<Data, Error>)?
    private var prefetchedAudio: [ClauseKey: Data] = [:]
    private var currentClauseList: [String] = []
    private var currentClauseIndex: Int = 0
    private var audioSessionActive = false
    private var remoteCommandsInstalled = false
    private var segments: [SpeechSegment] = []
    private var isEnglishBook: Bool = false
    private var generation: Int = 0
    private var activeUtterance: AVSpeechUtterance?
    private var sleepTimer: Timer?
    private var backgroundActivity: NSObjectProtocol?
    #if os(iOS)
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var transitionBgTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

    public override init() {
        super.init()
        synthesizer.delegate = self
        #if os(iOS)
        synthesizer.usesApplicationAudioSession = true
        installAudioInterruptionObserver()
        installAudioRouteChangeObserver()
        installMediaServicesResetObserver()
        #endif
        let savedSpeed = UserDefaults.standard.float(forKey: "echoread.speech.speed")
        if savedSpeed >= 0.5 && savedSpeed <= 2.0 {
            self.speedMultiplier = savedSpeed
        }
        let hasSavedVoice = UserDefaults.standard.object(forKey: "echoread.speech.voice") != nil
        let rawSavedVoice = UserDefaults.standard.string(forKey: "echoread.speech.voice") ?? ""
        let savedVoice = MiliOfflineTTS.migrateLegacyVoiceID(rawSavedVoice)
        let lowerSaved = savedVoice.lowercased()
        let isMiliVoice = MiliOfflineTTS.isMiliVoiceID(savedVoice)
        if !hasSavedVoice && MiliOfflineTTS.isAvailable {
            self.selectedVoiceIdentifier = MiliOfflineTTS.suqingVoiceID
            MiliOfflineTTS.shared.warmUpIfNeeded()
        } else if savedVoice.hasPrefix("cloud:") || lowerSaved.contains("tingting") || lowerSaved.contains("meijia")
            || (isMiliVoice && !MiliOfflineTTS.isAvailable) {
            self.selectedVoiceIdentifier = MiliOfflineTTS.isAvailable ? MiliOfflineTTS.suqingVoiceID : ""
        } else if CustomTTSClient.isCustomVoiceID(savedVoice) && !customTTSConfig.isEnabled {
            // 按钮未启用时绝不偷偷连局域网，自动回到内置离线人声
            self.selectedVoiceIdentifier = MiliOfflineTTS.isAvailable ? MiliOfflineTTS.suqingVoiceID : ""
            if MiliOfflineTTS.isAvailable { MiliOfflineTTS.shared.warmUpIfNeeded() }
        } else {
            self.selectedVoiceIdentifier = savedVoice
            if isMiliVoice {
                MiliOfflineTTS.shared.warmUpIfNeeded()
            }
        }
        if customTTSConfig.isConfigured && customTTSConfig.isEnabled {
            refreshCustomTTSConnection()
        }
    }

    private func fallbackVoiceIdentifier() -> String {
        MiliOfflineTTS.isAvailable ? MiliOfflineTTS.suqingVoiceID : ""
    }

    /// 实时检测自定义 TTS 是否真正可达；若不在局域网则自动切为「未连接」并平滑回退内置离线人声
    public func refreshCustomTTSConnection() {
        reachabilityProbeTask?.cancel()
        guard customTTSConfig.isConfigured && customTTSConfig.isEnabled else {
            customTTSConnectionStatus = .disconnected
            if CustomTTSClient.isCustomVoiceID(selectedVoiceIdentifier) {
                selectedVoiceIdentifier = fallbackVoiceIdentifier()
            }
            return
        }
        let snapshot = customTTSConfig
        customTTSConnectionStatus = .connecting
        reachabilityProbeTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await CustomTTSClient.checkReachability(config: snapshot)
                guard !Task.isCancelled else { return }
                self.customTTSConnectionStatus = .connected
            } catch {
                guard !Task.isCancelled else { return }
                self.customTTSConnectionStatus = .disconnected
                if CustomTTSClient.isCustomVoiceID(self.selectedVoiceIdentifier) {
                    self.selectedVoiceIdentifier = self.fallbackVoiceIdentifier()
                }
            }
        }
    }

    /// 点击「启用此接口」时先做真实连通检测，连得上才点亮并启用；不在局域网绝不假启用
    @discardableResult
    public func connectCustomTTS() async -> Result<Void, Error> {
        reachabilityProbeTask?.cancel()
        guard customTTSConfig.isConfigured else {
            customTTSConnectionStatus = .disconnected
            return .failure(CustomTTSError.invalidEndpoint)
        }
        let snapshot = customTTSConfig
        customTTSConnectionStatus = .connecting
        do {
            try await CustomTTSClient.checkReachability(config: snapshot)
            customTTSConfig.isEnabled = true
            customTTSConnectionStatus = .connected
            let firstID = CustomTTSClient.voiceID(for: customTTSConfig.parsedVoices.first ?? "default")
            selectedVoiceIdentifier = firstID
            return .success(())
        } catch {
            customTTSConfig.isEnabled = false
            customTTSConnectionStatus = .disconnected
            if CustomTTSClient.isCustomVoiceID(selectedVoiceIdentifier) {
                selectedVoiceIdentifier = fallbackVoiceIdentifier()
            }
            return .failure(error)
        }
    }

    /// 点击「已连接」主动断开自定义 TTS，并自动回到内置离线人声
    public func disconnectCustomTTS() {
        reachabilityProbeTask?.cancel()
        customTTSConfig.isEnabled = false
        customTTSConnectionStatus = .disconnected
        if CustomTTSClient.isCustomVoiceID(selectedVoiceIdentifier) {
            selectedVoiceIdentifier = fallbackVoiceIdentifier()
        }
    }

    private func beginBackgroundPlaybackProtection() {
        #if os(macOS)
        if backgroundActivity == nil {
            backgroundActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "EchoRead background audiobook playback"
            )
        }
        #elseif os(iOS)
        if !audioSessionActive {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio, options: [])
            try? session.setActive(true)
            audioSessionActive = true
        }
        #endif
    }

    private func endBackgroundPlaybackProtection(deactivateAudioSession: Bool) {
        #if os(macOS)
        if let activity = backgroundActivity {
            ProcessInfo.processInfo.endActivity(activity)
            backgroundActivity = nil
        }
        #elseif os(iOS)
        if deactivateAudioSession {
            endTransitionBackgroundTask()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioSessionActive = false
        }
        #endif
    }

    #if os(iOS)
    /// 锁屏跨章节加载或首句未命中预缓冲时申请短时后台任务保活，防止静默间隙被 iOS 挂起。
    private func beginTransitionBackgroundTask() {
        guard transitionBgTaskID == .invalid else { return }
        transitionBgTaskID = UIApplication.shared.beginBackgroundTask(withName: "EchoRead.SpeechTransition") { [weak self] in
            Task { @MainActor [weak self] in
                self?.endTransitionBackgroundTask()
            }
        }
    }

    private func endTransitionBackgroundTask() {
        guard transitionBgTaskID != .invalid else { return }
        let id = transitionBgTaskID
        transitionBgTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private func installMediaServicesResetObserver() {
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasPlaying = (self.state == .playing || self.state == .preparing)
                self.audioSessionActive = false
                self.remoteCommandsInstalled = false
                self.preparedNextPlayer = nil
                if wasPlaying {
                    self.beginBackgroundPlaybackProtection()
                    self.installRemoteCommandsIfNeeded()
                    self.speakCurrent()
                }
            }
        }
    }

    private func installAudioInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
            let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    if self.state == .playing { self.pause() }
                case .ended:
                    if options.contains(.shouldResume), self.state == .paused {
                        self.resume()
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func installAudioRouteChangeObserver() {
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
            // 飞行模式断蓝牙 / 摘下耳机 / 音频输出切换时，安全暂停并清空底层音频缓冲
            if reason == .oldDeviceUnavailable || reason == .categoryChange {
                Task { @MainActor [weak self] in
                    guard let self, self.state == .playing else { return }
                    self.pause()
                }
            }
        }
    }
    #endif

    public var activeVoiceLabel: String {
        if let mili = MiliOfflineTTS.voice(for: selectedVoiceIdentifier) {
            return mili.displayName
        }
        if CustomTTSClient.isCustomVoiceID(selectedVoiceIdentifier) {
            let v = CustomTTSClient.resolvedVoiceName(for: selectedVoiceIdentifier, config: customTTSConfig)
            return v.isEmpty ? L10n.t("自定义 TTS", "Custom TTS") : L10n.t("自定义 · \(v)", "Custom · \(v)")
        }
        if let curated = Self.curatedVoices().first(where: { $0.id == selectedVoiceIdentifier }) {
            return curated.displayName
        }
        return L10n.t("自动优选", "Auto")
    }

    private var isExternalAudioEngineSelected: Bool {
        CustomTTSClient.isCustomVoiceID(selectedVoiceIdentifier)
            || MiliOfflineTTS.isMiliVoiceID(selectedVoiceIdentifier)
    }

    private func clearPrefetchCache() {
        inFlightPrefetch?.task.cancel()
        inFlightPrefetch = nil
        preparedNextPlayer = nil
        prefetchedAudio.removeAll()
        MiliOfflineTTS.shared.invalidatePendingSynthesis()
    }

    private func stopAudioPlayerOnly(clearPrepared: Bool = true) {
        activeAudioTask?.cancel()
        activeAudioTask = nil
        audioProgressTimer?.invalidate()
        audioProgressTimer = nil
        audioPlayer?.stop()
        audioPlayer = nil
        if clearPrepared {
            preparedNextPlayer = nil
        }
    }

    /// 试听自定义 `/v1/audio/speech` 接口
    public func previewCustomTTS(config: CustomTTSConfig) async throws {
        let sample = L10n.t("你好，这里是阅声自定义语音试听测试，祝你阅读愉快。", "Hello, this is an EchoRead custom voice test.")
        let data = try await CustomTTSClient.synthesize(text: sample, speed: speedMultiplier, config: config)
        beginBackgroundPlaybackProtection()
        stopAudioPlayerOnly(clearPrepared: false)
        let player = try AVAudioPlayer(data: data)
        player.enableRate = true
        player.rate = min(max(speedMultiplier, 0.5), 2.0)
        player.prepareToPlay()
        self.audioPlayer = player
        player.play()
    }

    /// 试听阅声内置离线人声（苏晴 / 林溪 / 陆川）
    public func previewMiliVoice(_ voiceID: String) async throws {
        let sample = L10n.t("你好，欢迎使用阅声内置离线语音，飞行模式也能自然朗读。", "Hello, welcome to EchoRead built-in offline voice. Enjoy reading anytime.")
        let data = try await MiliOfflineTTS.shared.synthesizeClauseWAV(clause: sample, voiceID: voiceID, speed: 1.0)
        beginBackgroundPlaybackProtection()
        stopAudioPlayerOnly(clearPrepared: false)
        let player = try AVAudioPlayer(data: data)
        player.enableRate = true
        player.rate = min(max(speedMultiplier, 0.5), 2.0)
        player.prepareToPlay()
        self.audioPlayer = player
        player.play()
    }

    private static var cachedCuratedVoices: [CuratedVoice]?
    private static var cachedCuratedVoicesEnglish: Bool?

    public static func curatedVoices() -> [CuratedVoice] {
        let isEn = L10n.isEnglish
        if let cached = cachedCuratedVoices, !cached.isEmpty, cachedCuratedVoicesEnglish == isEn {
            return cached
        }
        let all = AVSpeechSynthesisVoice.speechVoices()

        struct Candidate {
            let voice: AVSpeechSynthesisVoice
            let qualityTier: Int // 0 = neural/premium, 1 = enhanced, 2 = compact/default, 3 = super-compact
            let isNeural: Bool
            let isPremium: Bool
            let isEnhanced: Bool
            let rank: Int
            let dedupKey: String
        }

        var candidates: [Candidate] = []
        for voice in all {
            let lowerID = voice.identifier.lowercased()
            guard voice.language.hasPrefix("zh") || voice.language.hasPrefix("en-US") || voice.language.hasPrefix("en-GB") else {
                continue
            }
            if lowerID.contains("eloquence")
                || lowerID.contains("speech.synthesis.voice.")
                || lowerID.contains("tingting")
                || lowerID.contains("meijia") {
                continue
            }

            let isNeural = lowerID.contains("siri.natural") || lowerID.contains("gryphon-neural") || lowerID.contains("neural") || lowerID.contains("siri_")
            let isPremium = voice.quality == .premium || lowerID.contains("premium")
            let isEnhanced = voice.quality == .enhanced || lowerID.contains("enhanced")
            let isSuperCompact = lowerID.contains("super-compact")

            let qualityTier: Int
            if isNeural || isPremium { qualityTier = 0 }
            else if isEnhanced { qualityTier = 1 }
            else if !isSuperCompact { qualityTier = 2 }
            else { qualityTier = 3 }

            let isHighQuality = isNeural || isPremium || isEnhanced
            let rank: Int
            if voice.language.hasPrefix("zh-CN") {
                rank = (isNeural || isPremium) ? 0 : (isEnhanced ? 1 : 2)
            } else if voice.language.hasPrefix("zh-TW") {
                rank = isHighQuality ? 3 : 4
            } else if voice.language.hasPrefix("zh-HK") {
                rank = isHighQuality ? 5 : 6
            } else {
                rank = isHighQuality ? 7 : 8
            }

            let baseKey = canonicalVoiceKey(voice: voice)
            candidates.append(Candidate(
                voice: voice,
                qualityTier: qualityTier,
                isNeural: isNeural,
                isPremium: isPremium,
                isEnhanced: isEnhanced,
                rank: rank,
                dedupKey: "\(voice.language)|\(baseKey)"
            ))
        }

        // Prefer higher quality tier first so premium/enhanced/compact beats super-compact for the same voice
        candidates.sort { lhs, rhs in
            if lhs.qualityTier != rhs.qualityTier { return lhs.qualityTier < rhs.qualityTier }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.voice.identifier < rhs.voice.identifier
        }

        var items: [CuratedVoice] = []
        var seenBase = Set<String>()
        var seenLabel = Set<String>()
        var englishCount = 0
        let preferredEnglishKeys = ["zoe", "evan", "nora", "samantha", "daniel", "ava", "allison", "nicky", "aaron", "arthur"]

        for c in candidates {
            if c.voice.language.hasPrefix("en") {
                let lowerName = c.voice.name.lowercased()
                let lowerID = c.voice.identifier.lowercased()
                let isPreferred = c.isNeural || c.isPremium || c.isEnhanced
                    || preferredEnglishKeys.contains(where: { lowerID.contains($0) || lowerName.contains($0) })
                guard isPreferred, englishCount < 2 else { continue }
            }
            guard seenBase.insert(c.dedupKey).inserted else { continue }
            let label = friendlyVoiceLabel(voice: c.voice, isNeural: c.isNeural, isPremium: c.isPremium, isEnhanced: c.isEnhanced)
            let labelKey = "\(c.voice.language)|\(label)"
            guard seenLabel.insert(labelKey).inserted else { continue }
            if c.voice.language.hasPrefix("en") { englishCount += 1 }
            items.append(CuratedVoice(id: c.voice.identifier, displayName: label, language: c.voice.language, rank: c.rank))
        }

        let sorted = items.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.displayName < rhs.displayName
        }
        if !sorted.isEmpty {
            cachedCuratedVoices = sorted
            cachedCuratedVoicesEnglish = isEn
        }
        return sorted
    }

    private static func canonicalVoiceKey(voice: AVSpeechSynthesisVoice) -> String {
        let lowerID = voice.identifier.lowercased()
        let knownKeys = [
            "han", "lilian", "yue", "linfei", "yu-shu", "yushu", "li-mu", "limu",
            "shufen", "meijia", "tingting", "lili", "sinji", "nora", "samantha",
            "daniel", "karen", "moira", "nicky", "aaron", "arthur", "martha", "zoe", "evan"
        ]
        for key in knownKeys where lowerID.contains(key) {
            return key.replacingOccurrences(of: "-", with: "")
        }
        let cleanedName = voice.name
            .replacingOccurrences(of: " (Premium)", with: "")
            .replacingOccurrences(of: " (Enhanced)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !cleanedName.isEmpty && !cleanedName.hasPrefix("声音") && !cleanedName.hasPrefix("voice") {
            return cleanedName
        }
        return lowerID
    }

    private static func friendlyVoiceLabel(voice: AVSpeechSynthesisVoice, isNeural: Bool, isPremium: Bool, isEnhanced: Bool) -> String {
        let lowerID = voice.identifier.lowercased()
        let region: String
        if voice.language.hasPrefix("zh-CN") { region = L10n.t("普通话", "Mandarin") }
        else if voice.language.hasPrefix("zh-TW") { region = L10n.t("台湾国语", "Taiwanese") }
        else if voice.language.hasPrefix("zh-HK") { region = L10n.t("粤语", "Cantonese") }
        else { region = L10n.t("英文", "English") }

        let tag: String
        if isNeural || isPremium { tag = L10n.t("自然", "Premium") }
        else if isEnhanced { tag = L10n.t("增强", "Enhanced") }
        else { tag = L10n.t("标准", "Standard") }

        let enOnly = L10n.t("仅读英文书", "English books only")
        if lowerID.contains("han") && voice.language.hasPrefix("zh") { return L10n.t("\(region) · 翰（\(tag)男声）", "\(region) · Han (\(tag) Male)") }
        if lowerID.contains("lilian") { return L10n.t("\(region) · 丽莲（\(tag)女声）", "\(region) · Lilian (\(tag) Female)") }
        if lowerID.contains("yue") { return L10n.t("\(region) · 悦（\(tag)女声）", "\(region) · Yue (\(tag) Female)") }
        if lowerID.contains("linfei") { return L10n.t("\(region) · 林菲（Siri 自然女声）", "\(region) · Linfei (Siri Natural Female)") }
        if lowerID.contains("yu-shu") || lowerID.contains("yushu") { return L10n.t("\(region) · 雨舒（Siri \(tag)女声）", "\(region) · Yushu (Siri \(tag) Female)") }
        if lowerID.contains("li-mu") || lowerID.contains("limu") { return L10n.t("\(region) · 李牧（Siri \(tag)男声）", "\(region) · Limu (Siri \(tag) Male)") }
        if lowerID.contains("shufen") { return L10n.t("\(region) · 淑芬（自然女声）", "\(region) · Shufen (Natural Female)") }
        if lowerID.contains("meijia") { return L10n.t("\(region) · 美佳（\(tag)女声）", "\(region) · Meijia (\(tag) Female)") }
        if lowerID.contains("tingting") { return L10n.t("\(region) · 婷婷（\(tag)女声）", "\(region) · Tingting (\(tag) Female)") }
        if lowerID.contains("lili") { return L10n.t("\(region) · 莉莉（\(tag)女声）", "\(region) · Lili (\(tag) Female)") }
        if lowerID.contains("sinji") { return L10n.t("\(region) · 善怡（\(tag)女声）", "\(region) · Sinji (\(tag) Female)") }
        if lowerID.contains("nora") { return L10n.t("\(region) · 诺拉（自然女声 · \(enOnly)）", "\(region) · Nora (Natural Female · \(enOnly))") }
        if lowerID.contains("samantha") { return L10n.t("\(region) · 萨曼莎（\(tag)女声 · \(enOnly)）", "\(region) · Samantha (\(tag) Female · \(enOnly))") }
        if lowerID.contains("daniel") { return L10n.t("\(region) · 丹尼尔（\(tag)男声 · \(enOnly)）", "\(region) · Daniel (\(tag) Male · \(enOnly))") }
        if lowerID.contains("zoe") { return L10n.t("\(region) · 佐伊（\(tag)女声 · \(enOnly)）", "\(region) · Zoe (\(tag) Female · \(enOnly))") }
        if lowerID.contains("evan") { return L10n.t("\(region) · 埃文（\(tag)男声 · \(enOnly)）", "\(region) · Evan (\(tag) Male · \(enOnly))") }
        let cleanName = voice.name
            .replacingOccurrences(of: " (Premium)", with: "")
            .replacingOccurrences(of: " (Enhanced)", with: "")
        if voice.language.hasPrefix("en") {
            return L10n.t("\(region) · \(cleanName)（\(tag) · \(enOnly)）", "\(region) · \(cleanName) (\(tag) · \(enOnly))")
        }
        return L10n.t("\(region) · \(cleanName)（\(tag)）", "\(region) · \(cleanName) (\(tag))")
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
            errorMessage = L10n.t("当前章节没有可朗读的文字。", "No readable text in this chapter.")
            return
        }
        segments = segs
        isEnglishBook = Self.detectEnglishBook(text)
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
        case .failed:
            if !segments.isEmpty {
                restartCurrentSentence()
            } else {
                start(text: fallbackText())
            }
        default:
            start(text: fallbackText())
        }
    }

    public func pause() {
        guard state == .playing || state == .preparing else { return }
        // 避开 Apple AVSpeechSynthesizer pauseSpeaking/continueSpeaking 在飞行模式或音频路由切换后复读单字的底层 Bug：
        // 暂停时直接安全清空底层音频缓冲并保留当前句索引，继续播放时从当前句干净重播。
        generation += 1
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        stopAudioPlayerOnly(clearPrepared: false)
        state = .paused
        #if os(iOS)
        endTransitionBackgroundTask()
        #endif
        endBackgroundPlaybackProtection(deactivateAudioSession: false)
        updateNowPlaying(isPlaying: false)
    }

    public func resume() {
        guard state == .paused else { return }
        guard !segments.isEmpty, currentIndex < segments.count else {
            state = .idle
            return
        }
        speakCurrent()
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
        stopAudioPlayerOnly(clearPrepared: false)
        clearPrefetchCache()
        state = .idle
        currentSentence = ""
        errorMessage = nil
        if resetSleepTimer {
            sleepTimer?.invalidate()
            sleepTimer = nil
            sleepRemainingSeconds = nil
            endBackgroundPlaybackProtection(deactivateAudioSession: true)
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
                if self.state == .playing { self.pause() }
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
        currentWordProgress = 0
        let wasActive = synthesizer.isSpeaking || synthesizer.isPaused
        activeUtterance = nil
        if wasActive {
            synthesizer.stopSpeaking(at: .immediate)
        }
        stopAudioPlayerOnly(clearPrepared: false)
        errorMessage = nil

        let sentence = segments[currentIndex].text
        currentSentence = sentence
        onSentenceChanged?(currentIndex)
        beginBackgroundPlaybackProtection()
        if currentIndex == 0 || currentIndex % 5 == 0 || state != .playing {
            updateNowPlaying(isPlaying: true)
        }

        let spokenText = isEnglishBook ? sentence : Self.correctChinesePronunciation(sentence)

        // 若自定义接口未启用或已断连，直接零转圈平滑降级为内置离线人声
        if CustomTTSClient.isCustomVoiceID(selectedVoiceIdentifier) && !isCustomTTSReady {
            customTTSConnectionStatus = .disconnected
            let fb = fallbackVoiceIdentifier()
            selectedVoiceIdentifier = fb
            return
        }

        if isExternalAudioEngineSelected {
            speakCurrentWithExternalEngine(spokenText: spokenText, sentenceIndex: currentIndex, token: token)
            return
        }

        let utterance = AVSpeechUtterance(string: spokenText)
        utterance.voice = resolveVoice(for: sentence)
        utterance.volume = 1.0
        let defaultRate = AVSpeechUtteranceDefaultSpeechRate
        let scaled = defaultRate * speedMultiplier
        utterance.rate = min(max(scaled, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        activeUtterance = utterance
        state = .playing
        #if os(iOS)
        endTransitionBackgroundTask()
        #endif

        if wasActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                guard let self, self.generation == token, self.state == .playing else { return }
                self.synthesizer.speak(utterance)
            }
        } else {
            synthesizer.speak(utterance)
        }
    }

    private static let spacedLatinLettersRegex = try? NSRegularExpression(
        pattern: #"(?<![A-Za-z])(?:[A-Za-z]\s+){2,}[A-Za-z](?![A-Za-z])"#
    )
    private static let accentedLatinWordRegex = try? NSRegularExpression(
        pattern: #"[A-Za-z\u00C0-\u024F]+"#
    )

    /// 仅用于送给 AVSpeechUtterance 的中文多音字与 PDF 英文断字发音纠正：
    /// 1. 中文多音字替换严格保持等长；
    /// 2. 归一化全角英文字母、带重音拉丁字母（如 Sirén -> Siren）及 PDF 误拆开的字母空格（如 E n c h a n t e d -> Enchanted），避免中文语音逐个拼字母。
    internal static func correctChinesePronunciation(_ text: String) -> String {
        var result = text
        // 1. 全角英文字母 -> 半角 ASCII（等长，防止 TTS 逐个拼字母）
        var normalizedScalars = String.UnicodeScalarView()
        normalizedScalars.reserveCapacity(result.unicodeScalars.count)
        for s in result.unicodeScalars {
            if (0xFF21...0xFF3A).contains(s.value) || (0xFF41...0xFF5A).contains(s.value) {
                if let ascii = UnicodeScalar(s.value - 0xFEE0) {
                    normalizedScalars.append(ascii)
                    continue
                }
            }
            normalizedScalars.append(s)
        }
        result = String(normalizedScalars)

        // 2. 带重音拉丁字母（如 Sirén）去重音为标准拉丁字母，避免中文人声拆开拼读
        if let re = accentedLatinWordRegex {
            let matches = re.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let r = Range(m.range, in: result) {
                    let word = String(result[r])
                    if word.unicodeScalars.contains(where: { $0.value >= 0x00C0 }),
                       let stripped = word.applyingTransform(.stripDiacritics, reverse: false) {
                        result.replaceSubrange(r, with: stripped)
                    }
                }
            }
        }

        // 3. 修复 PDF 文字层中单个字母间被误插的空格（如 "E n c h a n t e d" -> "Enchanted"）
        if let re = spacedLatinLettersRegex {
            let matches = re.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for m in matches.reversed() {
                if let r = Range(m.range, in: result) {
                    let compact = result[r].filter { !$0.isWhitespace }
                    result.replaceSubrange(r, with: compact)
                }
            }
        }

        return ChinesePolyphoneEngine.shared.apply(to: result)
    }

    private static func detectEnglishBook(_ text: String) -> Bool {
        var hanCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars.prefix(3000) {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                hanCount += 1
            } else if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
                latinCount += 1
            }
        }
        return latinCount >= 40 && hanCount * 10 < latinCount
    }

    private static func isEnglishDominantSentence(_ sentence: String) -> Bool {
        var hanCount = 0
        var latinCount = 0
        for scalar in sentence.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                hanCount += 1
            } else if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
                latinCount += 1
            }
        }
        return latinCount >= 6 && hanCount == 0
    }

    private func resolveVoice(for sentence: String) -> AVSpeechSynthesisVoice? {
        let useEnglish = isEnglishBook || Self.isEnglishDominantSentence(sentence)
        if !selectedVoiceIdentifier.isEmpty,
           let chosen = AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier) {
            let matchesLang = useEnglish ? chosen.language.hasPrefix("en") : chosen.language.hasPrefix("zh")
            if matchesLang {
                return chosen
            }
        }
        let curated = Self.curatedVoices()
        if !useEnglish {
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
        if sleepOption == .endOfChapter {
            sleepOption = .off
            stop()
            return
        }
        state = .finished
        #if os(iOS)
        // 锁屏跨章瞬间申请后台任务兜底，确保下一章文本加载与首句合成不被系统挂起
        beginTransitionBackgroundTask()
        #endif
        onChapterFinished?()
    }

    public func setCustomSleepTimer(minutes: Int) {
        let clamped = max(1, min(minutes, 480))
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepOption = .off
        sleepRemainingSeconds = clamped * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let rem = self.sleepRemainingSeconds else { return }
                if rem <= 1 {
                    self.sleepTimer?.invalidate()
                    self.sleepTimer = nil
                    self.sleepRemainingSeconds = nil
                    self.stop()
                } else {
                    self.sleepRemainingSeconds = rem - 1
                }
            }
        }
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

    private func clausesForSentence(at sentenceIndex: Int, voiceID: String) -> [String] {
        guard sentenceIndex >= 0, sentenceIndex < segments.count else { return [] }
        let raw = segments[sentenceIndex].text
        let spoken = isEnglishBook ? raw : Self.correctChinesePronunciation(raw)
        if CustomTTSClient.isCustomVoiceID(voiceID) {
            return [spoken]
        }
        let prepared = MiliOfflineTTS.preprocessForMili(spoken)
        let clauses = MiliOfflineTTS.splitClausesForMili(prepared)
        return clauses.isEmpty ? [prepared] : clauses
    }

    private func synthesizeClauseAudio(clauseText: String, voiceID: String, isPrefetch: Bool = false) async throws -> Data {
        if CustomTTSClient.isCustomVoiceID(voiceID) {
            return try await CustomTTSClient.synthesize(
                text: clauseText,
                speed: 1.0,
                config: customTTSConfig,
                voiceOverride: CustomTTSClient.resolvedVoiceName(for: voiceID, config: customTTSConfig)
            )
        }
        return try await MiliOfflineTTS.shared.synthesizeClauseWAV(
            clause: clauseText,
            voiceID: voiceID,
            speed: 1.0,
            isPrefetch: isPrefetch
        )
    }

    private func speakCurrentWithExternalEngine(spokenText: String, sentenceIndex: Int, token: Int) {
        let voiceID = selectedVoiceIdentifier
        currentClauseList = clausesForSentence(at: sentenceIndex, voiceID: voiceID)
        currentClauseIndex = 0
        speakClause(sentenceIndex: sentenceIndex, clauseIndex: 0, voiceID: voiceID, token: token)
    }

    private func speakClause(sentenceIndex: Int, clauseIndex: Int, voiceID: String, token: Int) {
        guard clauseIndex >= 0, clauseIndex < currentClauseList.count else { return }
        let key = ClauseKey(sentenceIndex: sentenceIndex, clauseIndex: clauseIndex)
        let clauseText = currentClauseList[clauseIndex]

        // 零延迟直切已预热的下一子句 AVAudioPlayer，消除标点与段落衔接咔顿
        if let ready = preparedNextPlayer, ready.key == key {
            preparedNextPlayer = nil
            prefetchedAudio.removeValue(forKey: key)
            playPrebuiltAudioPlayer(ready.player, key: key, voiceID: voiceID, token: token)
            scheduleNextClausePrefetch(after: key, voiceID: voiceID)
            return
        }

        if let cached = prefetchedAudio.removeValue(forKey: key) {
            playSynthesizedAudio(cached, key: key, voiceID: voiceID, token: token)
            scheduleNextClausePrefetch(after: key, voiceID: voiceID)
            return
        }

        // 复用正在合成同一子句的在途任务，绝不二次排队
        let existingTask: Task<Data, Error>?
        if let inflight = inFlightPrefetch, inflight.key == key, inflight.voiceID == voiceID {
            existingTask = inflight.task
            inFlightPrefetch = nil
        } else {
            existingTask = nil
        }

        if clauseIndex == 0 {
            state = .preparing
        }
        #if os(iOS)
        beginTransitionBackgroundTask()
        #endif
        activeAudioTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data: Data
                if let existingTask {
                    data = try await existingTask.value
                } else {
                    data = try await self.synthesizeClauseAudio(clauseText: clauseText, voiceID: voiceID, isPrefetch: false)
                }
                guard !Task.isCancelled, self.generation == token else { return }
                self.playSynthesizedAudio(data, key: key, voiceID: voiceID, token: token)
                self.scheduleNextClausePrefetch(after: key, voiceID: voiceID)
            } catch {
                guard !Task.isCancelled, self.generation == token else { return }
                #if os(iOS)
                self.endTransitionBackgroundTask()
                #endif
                // 局域网/自定义 TTS 中途断连时立刻置为未连接，并自动降级为内置离线人声续播，绝不卡转圈
                if CustomTTSClient.isCustomVoiceID(voiceID),
                   case CustomTTSError.unreachable = error {
                    self.customTTSConnectionStatus = .disconnected
                    let fb = self.fallbackVoiceIdentifier()
                    if fb != voiceID {
                        self.selectedVoiceIdentifier = fb
                        return
                    }
                }
                self.state = .failed
                self.errorMessage = error.localizedDescription
                self.updateNowPlaying(isPlaying: false)
            }
        }
    }

    private func nextClauseKeys(after key: ClauseKey, voiceID: String) -> [(ClauseKey, String)] {
        var result: [(ClauseKey, String)] = []
        var sIdx = key.sentenceIndex
        var cIdx = key.clauseIndex + 1
        while result.count < 5 && sIdx < segments.count {
            let list = (sIdx == key.sentenceIndex && !currentClauseList.isEmpty)
                ? currentClauseList
                : clausesForSentence(at: sIdx, voiceID: voiceID)
            while cIdx < list.count && result.count < 5 {
                result.append((ClauseKey(sentenceIndex: sIdx, clauseIndex: cIdx), list[cIdx]))
                cIdx += 1
            }
            sIdx += 1
            cIdx = 0
        }
        return result
    }

    private func prepareImmediateNextPlayerIfCached(after key: ClauseKey, voiceID: String) {
        guard let immediateNext = nextClauseKeys(after: key, voiceID: voiceID).first?.0 else { return }
        if preparedNextPlayer?.key == immediateNext { return }
        guard let nextData = prefetchedAudio[immediateNext] else { return }
        if let player = try? AVAudioPlayer(data: nextData) {
            player.delegate = self
            player.enableRate = true
            player.rate = min(max(speedMultiplier, 0.5), 2.0)
            player.prepareToPlay()
            preparedNextPlayer = (key: immediateNext, player: player)
        }
    }

    private func scheduleNextClausePrefetch(after key: ClauseKey, voiceID: String) {
        let upcoming = nextClauseKeys(after: key, voiceID: voiceID)
        prepareImmediateNextPlayerIfCached(after: key, voiceID: voiceID)
        guard let target = upcoming.first(where: { prefetchedAudio[$0.0] == nil }) else { return }
        if let inflight = inFlightPrefetch, inflight.key == target.0, inflight.voiceID == voiceID {
            return
        }
        inFlightPrefetch?.task.cancel()
        let task = Task<Data, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.synthesizeClauseAudio(clauseText: target.1, voiceID: voiceID, isPrefetch: true)
        }
        inFlightPrefetch = (key: target.0, voiceID: voiceID, task: task)

        Task { [weak self] in
            guard let self else { return }
            if let data = try? await task.value {
                guard self.selectedVoiceIdentifier == voiceID, self.state != .idle else { return }
                if self.inFlightPrefetch?.key == target.0 {
                    self.inFlightPrefetch = nil
                }
                if self.prefetchedAudio.count > 10 {
                    self.prefetchedAudio = self.prefetchedAudio.filter { $0.key.sentenceIndex >= self.currentIndex }
                }
                self.prefetchedAudio[target.0] = data
                let liveAnchor = ClauseKey(sentenceIndex: self.currentIndex, clauseIndex: self.currentClauseIndex)
                self.prepareImmediateNextPlayerIfCached(after: liveAnchor, voiceID: voiceID)
                if self.state == .playing {
                    self.scheduleNextClausePrefetch(after: liveAnchor, voiceID: voiceID)
                }
            }
        }
    }

    private func playSynthesizedAudio(_ data: Data, key: ClauseKey, voiceID: String, token: Int) {
        guard generation == token else { return }
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.enableRate = true
            player.rate = min(max(speedMultiplier, 0.5), 2.0)
            player.prepareToPlay()
            playPrebuiltAudioPlayer(player, key: key, voiceID: voiceID, token: token)
        } catch {
            state = .failed
            errorMessage = L10n.t("音频解码失败：\(error.localizedDescription)", "Audio decode failed: \(error.localizedDescription)")
            updateNowPlaying(isPlaying: false)
        }
    }

    private func playPrebuiltAudioPlayer(_ player: AVAudioPlayer, key: ClauseKey, voiceID: String, token: Int) {
        guard generation == token else { return }
        player.rate = min(max(speedMultiplier, 0.5), 2.0)
        audioPlayer = player
        let wasAlreadyPlaying = (state == .playing)
        state = .playing
        errorMessage = nil
        if !wasAlreadyPlaying {
            updateNowPlaying(isPlaying: true)
        }
        player.play()
        #if os(iOS)
        endTransitionBackgroundTask()
        #endif
        prepareImmediateNextPlayerIfCached(after: key, voiceID: voiceID)

        audioProgressTimer?.invalidate()
        audioProgressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, let p = self.audioPlayer, p.duration > 0 else { return }
                let ratio = min(max(p.currentTime / p.duration, 0), 1)
                if abs(ratio - self.currentWordProgress) >= 0.06 || ratio == 0 {
                    self.currentWordProgress = ratio
                    self.onWordProgress?(ratio)
                }
            }
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.audioProgressTimer?.invalidate()
            self.audioProgressTimer = nil
            self.audioPlayer = nil
            guard self.state == .playing else { return }
            // 如果当前句还有未播完的后续子句，无缝续播下一子句（不跳聚光灯、不切句号）
            if self.currentClauseIndex + 1 < self.currentClauseList.count {
                self.currentClauseIndex += 1
                self.speakClause(
                    sentenceIndex: self.currentIndex,
                    clauseIndex: self.currentClauseIndex,
                    voiceID: self.selectedVoiceIdentifier,
                    token: self.generation
                )
            } else if self.currentIndex + 1 < self.segments.count {
                self.currentIndex += 1
                self.speakCurrent()
            } else {
                self.handleEndOfChapter()
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let total = (utterance.speechString as NSString).length
        guard total > 0 else { return }
        let ratio = min(max(Double(characterRange.location) / Double(total), 0), 1)
        Task { @MainActor in
            guard self.activeUtterance === utterance else { return }
            if abs(ratio - self.currentWordProgress) >= 0.06 || ratio == 0 {
                self.currentWordProgress = ratio
                self.onWordProgress?(ratio)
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
