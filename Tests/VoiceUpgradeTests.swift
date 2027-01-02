import EchoReadKit
import Foundation
import XCTest

final class VoiceUpgradeTests: XCTestCase {
    func testCustomTTSURLNormalization() {
        XCTAssertEqual(
            CustomTTSConfig(endpointURL: "http://127.0.0.1:8880").normalizedSpeechURL()?.absoluteString,
            "http://127.0.0.1:8880/v1/audio/speech"
        )
        XCTAssertEqual(
            CustomTTSConfig(endpointURL: "192.168.1.10:8880/v1/").normalizedSpeechURL()?.absoluteString,
            "http://192.168.1.10:8880/v1/audio/speech"
        )
        XCTAssertEqual(
            CustomTTSConfig(endpointURL: "https://api.openai.com/v1/audio/speech").normalizedSpeechURL()?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
        XCTAssertNil(CustomTTSConfig(endpointURL: "   ").normalizedSpeechURL())
    }

    func testMiliCamelCaseAndNumberPreprocessing() {
        XCTAssertEqual(
            MiliOfflineTTS.preprocessForMili("欢迎使用 EchoRead 阅读器"),
            "欢迎使用 Echo Read 阅读器"
        )
        XCTAssertEqual(
            MiliOfflineTTS.preprocessForMili("他存了1000元，在2026年增长了98.5%。"),
            "他存了一千元，在二零二六年增长了百分之九十八点五。"
        )
        XCTAssertEqual(
            MiliOfflineTTS.preprocessForMili("There are 1000 pages in EchoRead"),
            "There are one thousand pages in Echo Read"
        )
        XCTAssertEqual(
            MiliOfflineTTS.preprocessForMili("Chapter 16 in 2026: v2.4.3 is 100% free."),
            "Chapter sixteen in twenty twenty six: version two point four point three is one hundred percent free."
        )
        XCTAssertEqual(
            MiliOfflineTTS.preprocessForMili("On the 21st of May, 1984, it cost $50."),
            "On the twenty first of May, nineteen eighty four, it cost fifty dollars."
        )
    }

    func testMiliLegacyVoiceMigrationAndIndexMapping() {
        XCTAssertEqual(MiliOfflineTTS.migrateLegacyVoiceID("sherpa:zf_001"), MiliOfflineTTS.suqingVoiceID)
        XCTAssertEqual(MiliOfflineTTS.migrateLegacyVoiceID("sherpa:zm_009"), MiliOfflineTTS.luchuanVoiceID)
        XCTAssertEqual(MiliOfflineTTS.migrateLegacyVoiceID("mili:linxi"), MiliOfflineTTS.linxiVoiceID)
        XCTAssertEqual(MiliOfflineTTS.voiceIndex(for: MiliOfflineTTS.suqingVoiceID), 0)
        XCTAssertEqual(MiliOfflineTTS.voiceIndex(for: MiliOfflineTTS.linxiVoiceID), 1)
        XCTAssertEqual(MiliOfflineTTS.voiceIndex(for: MiliOfflineTTS.luchuanVoiceID), 2)
    }

    @MainActor
    func testMiliEnglishLocalizationHasNoChineseLeakage() {
        let prev = ReaderSettingsStore.shared.appLanguage
        defer { ReaderSettingsStore.shared.appLanguage = prev }
        ReaderSettingsStore.shared.appLanguage = .en
        XCTAssertTrue(L10n.isEnglish)
        let hanPattern = try! NSRegularExpression(pattern: "[\\u4E00-\\u9FFF]")
        func assertPureEnglish(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            XCTAssertNil(hanPattern.firstMatch(in: text, range: range), "Unexpected Chinese in English UI string: \(text)", file: file, line: line)
        }
        for voice in MiliOfflineTTS.builtInVoices {
            assertPureEnglish(voice.shortName)
            assertPureEnglish(voice.displayName)
            assertPureEnglish(voice.subtitle)
        }
        for opt in SleepTimerOption.allCases {
            assertPureEnglish(opt.label)
        }
        for err in [
            MiliOfflineTTS.EngineError.runtimeNotLinked,
            .modelsNotFound,
            .initFailed("test"),
            .synthesisFailed("test")
        ] {
            assertPureEnglish(err.localizedDescription)
        }
    }

    func testMiliBundledModelsAndLiveSynthesis() async throws {
        XCTAssertNotNil(MiliOfflineTTS.bundledModelsDirectory(), "Bundled MiliTTS GGUF models should exist in EchoReadKit resources")
        guard MiliOfflineTTS.isAvailable else {
            return
        }
        let wav = try await MiliOfflineTTS.shared.synthesizeClauseWAV(
            clause: "你好，这是阅声内置离线语音测试。",
            voiceID: MiliOfflineTTS.suqingVoiceID,
            speed: 1.0
        )
        XCTAssertGreaterThan(wav.count, 4096)
        XCTAssertEqual(String(data: wav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
    }

    @MainActor
    func testCustomTTSCannotEnableWhenOffLANOrUnreachable() async {
        let speech = ReaderSpeechController()
        let prevCfg = speech.customTTSConfig
        let prevVoice = speech.selectedVoiceIdentifier
        defer {
            speech.customTTSConfig = prevCfg
            speech.selectedVoiceIdentifier = prevVoice
        }

        // 模拟不在局域网 / 服务未开启的不可达端口
        speech.customTTSConfig = CustomTTSConfig(
            endpointURL: "http://127.0.0.1:59999/v1/audio/speech",
            model: "neutts-mini-1",
            voice: "mei",
            apiKey: "",
            isEnabled: false
        )
        let res = await speech.connectCustomTTS()
        if case .success = res {
            XCTFail("Unreachable LAN endpoint must NOT succeed or enable")
        }
        XCTAssertFalse(speech.customTTSConfig.isEnabled, "Off-LAN endpoint must stay disabled")
        XCTAssertEqual(speech.customTTSConnectionStatus, .disconnected)
        XCTAssertFalse(speech.isCustomTTSReady)
        XCTAssertFalse(CustomTTSClient.isCustomVoiceID(speech.selectedVoiceIdentifier))
    }
}
