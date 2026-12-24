package app.echoread.android

import app.echoread.android.core.ChinesePolyphoneEngine
import org.junit.Assert.assertEquals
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
        assertTrue("Expected >= 50 shared polyphone entries", engine.entries.size >= 50)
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
        val untouched = "银行音乐下载空调效率西藏便宜调整调查抛头露面口角微扬消息不得外传结伴同行戴上桂冠"
        assertEquals(untouched, engine.applyPolyphones(untouched))
    }

    @Test
    fun embeddedLatinNormalizationAnd1To1Alignment() {
        val engine = loadSharedEngine()
        val sample = "我们的目的是按时到达目的地，主角施展浑身解数。"
        val (spoken, map) = engine.applyWithOffsetMap(sample)
        assertEquals(sample.length, spoken.length)
        assertEquals(sample.length, map.size)

        val normalized = engine.prepareForSpeech("米娜（Ｅｎｃｈａｎｔｅｄ by Osvald Sirén）：E n c h a n t e d")
        assertTrue(normalized.contains("Enchanted"))
        assertTrue(normalized.contains("Siren"))
    }
}
