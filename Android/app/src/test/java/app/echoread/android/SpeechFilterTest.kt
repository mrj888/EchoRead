package app.echoread.android

import app.echoread.android.speech.ReaderSpeechController
import app.echoread.android.speech.MiliTtsEngine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeechFilterTest {

    @Test
    fun skipsHeadersFootersPageNumbersAndFootnotes() {
        val raw = """
            - 156 -
            第 156 页
            正文第一句很重要[1]。
            ① 这是脚注引用，不应该被朗读。
            注：此处引用史料原文。
            [12] 见《中国近代史》第 30 页。
            正文第二句继续讲解。
            Page 156 of 523
            iv
        """.trimIndent()

        val segs = ReaderSpeechController.segmentText(raw)
        assertEquals(2, segs.size)
        assertEquals("正文第一句很重要。", segs[0])
        assertEquals("正文第二句继续讲解。", segs[1])
        assertFalse(segs.any { it.contains("脚注") || it.contains("156") || it.contains("注：") })
        assertTrue(ReaderSpeechController.isNonBodySpeechLine("〔3〕引用来源"))
        assertTrue(ReaderSpeechController.isNonBodySpeechLine("参考文献"))
        assertTrue(ReaderSpeechController.isNonBodySpeechLine("156 / 523"))
    }

    @Test
    fun findsExactStartingSentenceEvenAcrossPunctuationAndCitations() {
        val segs = listOf(
            "第一章开始。",
            "这是第二句内容。",
            "第三句提到了关键的历史事件。",
            "第四句总结前面的论点。"
        )
        // Cross-sentence selection starting in sentence 3 must land on index 2, never 0!
        assertEquals(2, ReaderSpeechController.findStartingSegmentIndex(segs, "关键的历史事件。第四句总结"))
        // Selection containing inline citation markers & extra spaces
        assertEquals(2, ReaderSpeechController.findStartingSegmentIndex(segs, "第三句[1] 提到了关键"))
        // Short phrase in sentence 2
        assertEquals(1, ReaderSpeechController.findStartingSegmentIndex(segs, "第二句"))
        // Last sentence
        assertEquals(3, ReaderSpeechController.findStartingSegmentIndex(segs, "总结前面的论点"))
    }

    @Test
    fun mergesWrappedPdfLinesIntoNaturalPunctuatedSentences() {
        val wrappedPdf = """
            俄罗斯和边疆事务由理藩
            院管理，而不是由礼
            部管辖。清朝官员认为
            这是处理外事最恰当的
            方式。
            English words wrapped
            across two lines.
        """.trimIndent()
        val segs = ReaderSpeechController.segmentText(wrappedPdf)
        assertEquals(3, segs.size)
        assertEquals("俄罗斯和边疆事务由理藩院管理，而不是由礼部管辖。", segs[0])
        assertEquals("清朝官员认为这是处理外事最恰当的方式。", segs[1])
        assertEquals("English words wrapped across two lines.", segs[2])
    }

    @Test
    fun disambiguatesRepeatedWordsAndSingleCharSelectionsByOffsetAndContext() {
        val segs = listOf(
            "阅声 Markdown 体验测试",
            "这是第一段正文内容，用来验证 Markdown 渲染与左右翻页是否顺畅。",
            "选中任意句子后，点击「从这里听」应当精准从那一句开始朗读，而不是回到开头。",
            "这是第二段重要内容。",
            "当你长按选中这一段里的词语时，暗色操作栏会直接出现在选中文字附近。"
        )
        // "内容" appears in both seg[1] and seg[3]; context & charOffset must pick seg[3], NEVER seg[1]!
        assertEquals(
            3,
            ReaderSpeechController.findStartingSegmentIndex(
                segments = segs,
                snippet = "内容",
                charOffset = 88,
                totalChars = 135,
                contextSnippet = "这是第二段重要内容[1]。"
            )
        )
        // "Markdown" appears in both seg[0] and seg[1]; context & charOffset must pick seg[1], NEVER seg[0]!
        assertEquals(
            1,
            ReaderSpeechController.findStartingSegmentIndex(
                segments = segs,
                snippet = "Markdown",
                charOffset = 28,
                totalChars = 135,
                contextSnippet = "这是第一段正文内容，用来验证 Markdown 渲染与左右翻页是否顺畅。"
            )
        )
        // Single-character selection in seg[4] must land on seg[4], NEVER 0!
        assertEquals(
            4,
            ReaderSpeechController.findStartingSegmentIndex(
                segments = segs,
                snippet = "词",
                charOffset = 104,
                totalChars = 135,
                contextSnippet = "当你长按选中这一段里的词语时，暗色操作栏会直接出现在选中文字附近。"
            )
        )
    }

    @Test
    fun preservesHeadingSeparateFromFirstParagraph() {
        val mdPlain = "阅声 Markdown 体验测试\n\n这是第一段正文内容。\n\n这是第二段重要内容。"
        val segs = ReaderSpeechController.segmentText(mdPlain)
        assertEquals(3, segs.size)
        assertEquals("阅声 Markdown 体验测试", segs[0])
        assertEquals("这是第一段正文内容。", segs[1])
        assertEquals("这是第二段重要内容。", segs[2])
    }

    @Test
    fun splitsLongChineseParagraphIntoBalancedMiliClauses() {
        val longText = "欢迎使用阅声离线语音引擎，这是一段用来测试中英双语流畅切分与自动续播的长句子，包含 Markdown 与 EPUB 等多种常见格式。"
        val clauses = MiliTtsEngine.splitClausesForMili(longText)
        assertTrue("Expected multiple clauses, got: $clauses", clauses.size >= 2)
        assertEquals(longText, clauses.joinToString(""))
    }

    @Test
    fun splitsEnglishParagraphsBySentencePeriodsWithoutBreakingAbbreviationsOrDecimals() {
        val en = "Dr. Smith read 3.14 chapters, e.g. Ch. 2 on p. 15. Then he closed the book. \"What a story!\" He smiled."
        val segs = ReaderSpeechController.segmentText(en)
        assertEquals(4, segs.size)
        assertEquals("Dr. Smith read 3.14 chapters, e.g. Ch. 2 on p. 15.", segs[0])
        assertEquals("Then he closed the book.", segs[1])
        assertEquals("\"What a story!", segs[2])
        assertEquals("\" He smiled.", segs[3])
    }
}
