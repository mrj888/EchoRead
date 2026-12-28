package app.echoread.android

import app.echoread.android.core.ChinesePolyphoneEngine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class PolyphoneEngineTest {

    private fun loadSharedEngine(): ChinesePolyphoneEngine {
        val candidates = listOf(
            File("../../Sources/Resources/Dict/zh-polyphones.json"),
            File("../Sources/Resources/Dict/zh-polyphones.json"),
            File("Sources/Resources/Dict/zh-polyphones.json")
        )
        val dictFile = candidates.first { it.exists() }
        return dictFile.inputStream().use { ChinesePolyphoneEngine.fromStream(it) }
    }

    @Test
    fun sharedDictionaryIntegrity() {
        val engine = loadSharedEngine()
        assertTrue("Expected >= 60 shared polyphone entries, got ${engine.entries.size}", engine.entries.size >= 60)
        val seen = HashSet<String>()
        for (e in engine.entries) {
            assertTrue("Single-char rule forbidden: ${e.word}", e.word.length >= 2)
            assertEquals("Equal-length required: ${e.word}", e.word.length, e.replace.length)
            assertTrue("Duplicate entry: ${e.word}", seen.add(e.word))
        }
    }

    @Test
    fun longestMatchFirstAndBoundaryProtection() {
        val custom = ChinesePolyphoneEngine(
            listOf(
                ChinesePolyphoneEngine.Entry("大", "代"),
                ChinesePolyphoneEngine.Entry("不省", "不醒"),
                ChinesePolyphoneEngine.Entry("不省人事", "不星人事")
            )
        )
        assertEquals(2, custom.entries.size)
        assertEquals("大小", custom.applyPolyphones("大小"))
        assertEquals("他不星人事了", custom.applyPolyphones("他不省人事了"))

        val engine = loadSharedEngine()
        assertEquals("我们的目帝很明确，按时到达目帝地", engine.applyPolyphones("我们的目的很明确，按时到达目的地"))
        assertEquals("这个项目的进展和盲目的推进", engine.applyPolyphones("这个项目的进展和盲目的推进"))
        assertEquals("从不隐藏自己的耗务，但不会觉得好恶心", engine.applyPolyphones("从不隐藏自己的好恶，但不会觉得好恶心"))
        assertEquals("差点不醒人事，这孩子真不省心", engine.applyPolyphones("差点不省人事，这孩子真不省心"))
        assertEquals("他显为人知，这种事显见", engine.applyPolyphones("他鲜为人知，这种事鲜见"))
        assertEquals("宁可泞死不祥，也不做税客游税", engine.applyPolyphones("宁可宁死不降，也不做说客游说"))
        val untouched = "银行音乐下载空调效率西藏便宜调整调查抛头露面口角微扬消息不得外传结伴同行戴上桂冠"
        assertEquals(untouched, engine.applyPolyphones(untouched))
    }

    @Test
    fun boundaryExcludeEdgePositionsAndMismatchRejection() {
        val custom = ChinesePolyphoneEngine(
            listOf(
                ChinesePolyphoneEngine.Entry("目的", "目帝", beforeExclude = "项盲"),
                ChinesePolyphoneEngine.Entry("的确", "敌确", afterExclude = "实定"),
                ChinesePolyphoneEngine.Entry("不等长", "超长替换")
            )
        )
        // Unequal-length rule must be rejected
        assertEquals(2, custom.entries.size)
        // Start-of-string and end-of-string should allow match
        assertEquals("目帝", custom.applyPolyphones("目的"))
        assertEquals("敌确", custom.applyPolyphones("的确"))
        // Excluded neighbors must suppress match
        assertEquals("项目的结果确实不错", custom.applyPolyphones("项目的结果确实不错"))
        assertEquals("的确定敌确", custom.applyPolyphones("的确定的确"))
        // Non-excluded neighbor should still match
        assertEquals("他敌确很好", custom.applyPolyphones("他的确很好"))
    }

    @Test
    fun embeddedLatinNormalizationAnd1To1Alignment() {
        val engine = loadSharedEngine()
        val sample = "我们的目的是按时到达目的地，主角施展浑身解数。自给自足，尽可能尽快。"
        val (spoken, map) = engine.applyWithOffsetMap(sample)
        assertEquals(sample.length, spoken.length)
        assertEquals(sample.length, map.size)
        for (i in map.indices) {
            assertEquals(i, map[i])
        }

        // Every individual dictionary entry preserves exact 1:1 length
        for (e in engine.entries) {
            val (out, outMap) = engine.applyWithOffsetMap(e.word)
            assertEquals("Length mismatch on ${e.word}", e.word.length, out.length)
            assertEquals("Offset map mismatch on ${e.word}", e.word.length, outMap.size)
        }

        val normalized = engine.prepareForSpeech("米娜（Ｅｎｃｈａｎｔｅｄ by Osvald Sirén）：E n c h a n t e d")
        assertTrue(normalized.contains("Enchanted"))
        assertTrue(normalized.contains("Siren"))
        assertFalse(normalized.contains("Sirén"))
    }
}
