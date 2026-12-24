import XCTest
@testable import EchoReadKit

final class PolyphoneTests: XCTestCase {
    func testSharedDictionaryIntegrity() {
        let entries = ChinesePolyphoneEngine.shared.entries
        XCTAssertGreaterThanOrEqual(entries.count, 50, "Shared zh-polyphones.json should be loaded with all curated entries")

        var seen = Set<String>()
        for entry in entries {
            XCTAssertGreaterThanOrEqual(entry.word.count, 2, "Single-character rules are forbidden: \(entry.word)")
            XCTAssertEqual(entry.word.count, entry.replace.count, "Replacement must be exact equal length: \(entry.word) -> \(entry.replace)")
            XCTAssertTrue(seen.insert(entry.word).inserted, "Duplicate dictionary entry: \(entry.word)")
        }
    }

    func testLongestMatchFirstAndNoSingleCharRules() {
        let custom = ChinesePolyphoneEngine(entries: [
            .init(word: "大", replace: "代"), // must be rejected (single char)
            .init(word: "不省", replace: "不醒"),
            .init(word: "不省人事", replace: "不星人事")
        ])
        XCTAssertEqual(custom.entries.count, 2, "Single-char entry must be ignored")
        XCTAssertEqual(custom.apply(to: "大小"), "大小", "Single-char rule must never apply")
        XCTAssertEqual(custom.apply(to: "他不省人事了"), "他不星人事了", "4-char rule must win over 2-char prefix")
    }

    func testBoundaryProtectionNoFalsePositives() {
        let engine = ChinesePolyphoneEngine.shared

        // 「目的」与「目的地」均应纠音，而「项目的 / 盲目的 / 节目的」保持原样
        XCTAssertEqual(engine.apply(to: "我们的目的很明确"), "我们的目帝很明确")
        XCTAssertEqual(engine.apply(to: "按时到达目的地"), "按时到达目帝地")
        XCTAssertEqual(engine.apply(to: "这个项目的进展"), "这个项目的进展")
        XCTAssertEqual(engine.apply(to: "不要盲目的推进"), "不要盲目的推进")
        XCTAssertEqual(engine.apply(to: "这个节目的效果"), "这个节目的效果")

        // 「的确」与「的确定 / 的确实 / 的确认」
        XCTAssertEqual(engine.apply(to: "这件事的确很难"), "这件事敌确很难")
        XCTAssertEqual(engine.apply(to: "需要进一步的确切证据和的确定论"), "需要进一步的确切证据和的确定论")

        // 「似的」与「类似的 / 相似的」
        XCTAssertEqual(engine.apply(to: "像变了个人似的"), "像变了个人是的")
        XCTAssertEqual(engine.apply(to: "和类似的做法不同"), "和类似的做法不同")

        // 「好恶」与「好恶心 / 好恶毒」
        XCTAssertEqual(engine.apply(to: "从不隐藏自己的好恶"), "从不隐藏自己的耗务")
        XCTAssertEqual(engine.apply(to: "但不会觉得好恶心也不好恶毒"), "但不会觉得好恶心也不好恶毒")

        // 「不省人事」不误伤「不省心」
        XCTAssertEqual(engine.apply(to: "差点不省人事"), "差点不醒人事")
        XCTAssertEqual(engine.apply(to: "这孩子真不省心"), "这孩子真不省心")

        // 天然读对的常见词与歧义词不被强行替换
        let untouched = "银行音乐下载空调效率西藏便宜调整调查抛头露面口角微扬消息不得外传结伴同行戴上桂冠"
        XCTAssertEqual(engine.apply(to: untouched), untouched)
    }

    func testCuratedRealWorldLandmines() {
        let engine = ChinesePolyphoneEngine.shared
        XCTAssertEqual(engine.apply(to: "敌军遭到重创"), "敌军遭到重疮")
        XCTAssertEqual(engine.apply(to: "游说各方多年的说客"), "游税各方多年的税客")
        XCTAssertEqual(engine.apply(to: "施展浑身解数"), "施展浑身谢数")
        XCTAssertEqual(engine.apply(to: "招降守将宁死不降的降兵"), "招祥守匠泞死不祥的祥兵")
        XCTAssertEqual(engine.apply(to: "边疆要塞与塞翁失马"), "边疆要赛与赛翁失马")
        XCTAssertEqual(engine.apply(to: "夜里自省终于省悟"), "夜里自醒终于醒悟")
        XCTAssertEqual(engine.apply(to: "鲜见鲜有鲜为人知"), "显见显有显为人知")
        XCTAssertEqual(engine.apply(to: "审时度势反复忖度"), "审时夺势反复忖夺")
        XCTAssertEqual(engine.apply(to: "露馅连载矿藏"), "漏馅连宰矿葬")
    }

    func testHighlightCharacterAlignment1To1() {
        let engine = ChinesePolyphoneEngine.shared
        let sample = "我们的目的是按时到达目的地，主角在要塞中施展浑身解数，从不隐藏好恶，也不觉得好恶心。"
        let (spoken, offsetMap) = engine.applyWithOffsetMap(to: sample)
        XCTAssertEqual(spoken.count, sample.count, "Spoken text must preserve exact character count for Spotlight alignment")
        XCTAssertEqual(offsetMap, Array(0..<sample.count), "1:1 offset map must match every original character index")
    }
}
