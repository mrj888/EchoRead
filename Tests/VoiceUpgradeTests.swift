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

    func testKokoroCamelCaseAndChineseNumberPreprocessing() {
        XCTAssertEqual(
            SherpaOnnxOfflineTTS.preprocessForKokoro("欢迎使用 EchoRead 阅读器"),
            "欢迎使用 Echo Read 阅读器"
        )
        XCTAssertEqual(
            SherpaOnnxOfflineTTS.preprocessForKokoro("他存了1000元，在2026年增长了98.5%。"),
            "他存了一千元，在二零二六年增长了百分之九十八点五。"
        )
        XCTAssertEqual(
            SherpaOnnxOfflineTTS.preprocessForKokoro("There are 1000 pages in EchoRead"),
            "There are one thousand pages in Echo Read"
        )
        XCTAssertEqual(
            SherpaOnnxOfflineTTS.preprocessForKokoro("Chapter 16 in 2026: v2.4.3 is 100% free."),
            "Chapter sixteen in twenty twenty six: version two point four point three is one hundred percent free."
        )
        XCTAssertEqual(
            SherpaOnnxOfflineTTS.preprocessForKokoro("On the 21st of May, 1984, it cost $50."),
            "On the twenty first of May, nineteen eighty four, it cost fifty dollars."
        )
    }

    func testPCM16WAVEncodingHeaderAndLength() {
        let samples: [Float] = [0.0, 0.5, -0.5, 1.0, -1.0]
        let wav = samples.withUnsafeBufferPointer { buf in
            SherpaOnnxOfflineTTS.encodePCM16WAV(samples: buf.baseAddress!, count: buf.count, sampleRate: 24000)
        }
        XCTAssertEqual(wav.count, 44 + samples.count * 2)
        XCTAssertEqual(String(data: wav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
    }
}
