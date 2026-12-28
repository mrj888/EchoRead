package app.echoread.android

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.echoread.android.core.BookParser
import app.echoread.android.core.BookRecord
import app.echoread.android.core.BookStore
import app.echoread.android.core.ChinesePolyphoneEngine
import app.echoread.android.core.HighlightRecord
import app.echoread.android.core.LibraryDataManifest
import app.echoread.android.core.LibraryManifestInterop
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

@RunWith(AndroidJUnit4::class)
class EchoReadInstrumentedTest {

    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    @Test
    fun bundledPolyphoneDictionaryLoadsAndAlignsOnDevice() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val engine = ChinesePolyphoneEngine.getInstance(context)
        assertTrue("Expected >= 60 entries in bundled asset dict, got ${engine.entries.size}", engine.entries.size >= 60)

        val sample = "我们的目的很明确，按时到达目的地，主角施展浑身解数。"
        val (spoken, offsetMap) = engine.applyWithOffsetMap(sample)
        assertEquals(sample.length, spoken.length)
        assertEquals(sample.length, offsetMap.size)
        assertEquals("我们的目帝很明确，按时到达目帝地，主决施展浑身谢数。", spoken)
    }

    @Test
    fun manifestV2RoundTripsOnDeviceStorage() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val store = BookStore(context)
        val backup = if (store.manifestFile.exists()) store.manifestFile.readText(Charsets.UTF_8) else null
        try {
            val manifest = LibraryDataManifest(
                books = listOf(
                    BookRecord(
                        id = "test-book-id",
                        contentHash = "0011223344556677",
                        title = "真机互通测试",
                        author = "阅声",
                        format = "epub",
                        relativeFilePath = "Books/0011223344556677.epub",
                        totalChapters = 3,
                        progressFraction = 0.33
                    )
                ),
                highlights = listOf(
                    HighlightRecord(
                        id = "test-hl-id",
                        bookId = "test-book-id",
                        chapterIndex = 0,
                        chapterTitle = "第一章",
                        quote = "真机验证引用",
                        note = "一切正常"
                    )
                )
            )
            store.saveManifest(manifest)
            val raw = store.manifestFile.readText(Charsets.UTF_8)
            assertTrue("Expected canonical bookID in saved manifest", raw.contains("\"bookID\""))
            assertTrue("Expected canonical exportedAt in saved manifest", raw.contains("\"exportedAt\""))

            val reloaded = LibraryManifestInterop.parseManifestJson(raw)
            assertEquals("真机互通测试", reloaded.books.first().title)
            assertEquals("test-book-id", reloaded.highlights.first().bookId)
        } finally {
            if (backup != null) {
                store.manifestFile.writeText(backup, Charsets.UTF_8)
            } else {
                store.manifestFile.delete()
            }
        }
    }

    @Test
    fun epubAndTxtParsingWorksWithAndroidHtml() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val epubFile = File(context.cacheDir, "instrumented_test.epub")
        ZipOutputStream(FileOutputStream(epubFile)).use { zip ->
            fun put(name: String, text: String) {
                zip.putNextEntry(ZipEntry(name))
                zip.write(text.toByteArray(Charsets.UTF_8))
                zip.closeEntry()
            }
            put("META-INF/container.xml", """<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>""")
            put(
                "content.opf",
                """<package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>仪器测试书</dc:title><dc:creator>测试员</dc:creator></metadata><manifest><item id="c1" href="c1.xhtml"/></manifest><spine><itemref idref="c1"/></spine></package>"""
            )
            put("c1.xhtml", """<html><body><h1>第一章</h1><p>你好，阅声！</p></body></html>""")
        }
        try {
            val parsed = BookParser.parseBook(epubFile, "epub", "fallback")
            assertEquals("仪器测试书", parsed.title)
            assertEquals(1, parsed.chapters.size)
            assertTrue(parsed.chapters[0].plainText.contains("你好，阅声！"))
        } finally {
            epubFile.delete()
        }
    }

    @Test
    fun mainActivityDisplaysLibraryScreen() {
        composeRule.waitForIdle()
        composeRule.waitUntil(timeoutMillis = 5_000) {
            composeRule.onAllNodesWithText("阅声").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("阅声").assertIsDisplayed()
        composeRule.onNodeWithText("导入书籍", useUnmergedTree = true).assertIsDisplayed()
    }
}
