package app.echoread.android

import app.echoread.android.core.BookParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.FileOutputStream
import java.nio.charset.Charset
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class BookParserTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private fun fixtureFile(name: String): File {
        val candidates = listOf(
            File("../../Tests/Fixtures/$name"),
            File("../Tests/Fixtures/$name"),
            File("Tests/Fixtures/$name")
        )
        return candidates.first { it.exists() }
    }

    @Test
    fun parsesRepositoryEpubFixtures() {
        val sample = BookParser.parseBook(fixtureFile("sample.epub"), "epub", "fallback")
        assertEquals("epub", sample.format)
        assertTrue("Expected chapters in sample.epub", sample.chapters.isNotEmpty())
        assertTrue(sample.title.isNotBlank())

        val ncx = BookParser.parseBook(fixtureFile("ncx.epub"), "epub", "fallback")
        assertEquals("epub", ncx.format)
        assertTrue("Expected chapters in ncx.epub", ncx.chapters.isNotEmpty())

        val nav = BookParser.parseBook(fixtureFile("nav.epub"), "epub", "fallback")
        assertEquals("epub", nav.format)
        assertTrue("Expected chapters in nav.epub", nav.chapters.isNotEmpty())
    }

    @Test
    fun parsesSyntheticEpubWithNcxRelativePathsEntitiesAndStripsScripts() {
        val epub = tempFolder.newFile("synthetic.epub")
        ZipOutputStream(FileOutputStream(epub)).use { zip ->
            fun putText(path: String, content: String) {
                zip.putNextEntry(ZipEntry(path))
                zip.write(content.toByteArray(Charsets.UTF_8))
                zip.closeEntry()
            }
            putText("mimetype", "application/epub+zip")
            putText(
                "META-INF/container.xml",
                """<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>"""
            )
            putText(
                "OEBPS/content.opf",
                """
                <package xmlns:dc="http://purl.org/dc/elements/1.1/">
                  <metadata>
                    <dc:title>光与影 &amp; 诗</dc:title>
                    <dc:creator>测试作者</dc:creator>
                  </metadata>
                  <manifest>
                    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
                    <item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
                    <item id="c2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
                  </manifest>
                  <spine toc="ncx">
                    <itemref idref="c1"/>
                    <itemref idref="c2"/>
                  </spine>
                </package>
                """.trimIndent()
            )
            putText(
                "OEBPS/toc.ncx",
                """
                <ncx>
                  <navMap>
                    <navPoint id="p1"><navLabel><text>序章&#160;启程</text></navLabel><content src="text/ch1.xhtml#top"/></navPoint>
                    <navPoint id="p2"><navLabel><text>终章 归来</text></navLabel><content src="text/ch2.xhtml"/></navPoint>
                  </navMap>
                </ncx>
                """.trimIndent()
            )
            putText(
                "OEBPS/text/ch1.xhtml",
                """<html><body><script>alert("xss")</script><p>第一段内容。</p><p>第二段内容。</p></body></html>"""
            )
            putText(
                "OEBPS/text/ch2.xhtml",
                """<html><body><h1>标题</h1><p>尾声正文。</p></body></html>"""
            )
        }

        val parsed = BookParser.parseBook(epub, "epub", "fallback")
        assertEquals("光与影 & 诗", parsed.title)
        assertEquals("测试作者", parsed.author)
        assertEquals(2, parsed.chapters.size)
        assertEquals("序章\u00A0启程", parsed.chapters[0].title)
        assertEquals("终章 归来", parsed.chapters[1].title)
        assertFalse("Script must be stripped", parsed.chapters[0].htmlBody.contains("<script"))
        assertTrue(parsed.chapters[0].plainText.contains("第一段内容。"))
        assertTrue(parsed.chapters[1].plainText.contains("尾声正文。"))
    }

    @Test
    fun parsesTxtUtf8BomGb18030AndChapterSplitting() {
        val utf8Bom = tempFolder.newFile("utf8bom.txt")
        val content = "\uFEFF第一章 晨光\n窗外有薄雾。\n这一行像第1章但以句号结尾。\n第二章 午后\n阳光落满桌面。\n"
        utf8Bom.writeBytes(content.toByteArray(Charsets.UTF_8))

        val parsedUtf8 = BookParser.parseBook(utf8Bom, "txt", "默认标题")
        assertEquals(2, parsedUtf8.chapters.size)
        assertEquals("第一章 晨光", parsedUtf8.chapters[0].title)
        assertEquals("第二章 午后", parsedUtf8.chapters[1].title)
        assertTrue(parsedUtf8.chapters[0].plainText.contains("窗外有薄雾。"))

        val gbFile = tempFolder.newFile("gb.txt")
        val gbText = "第一章 故人\n春风十里扬州路。\n第二章 归舟\n江上烟波浩渺。"
        gbFile.writeBytes(gbText.toByteArray(Charset.forName("GB18030")))
        val parsedGb = BookParser.parseBook(gbFile, "txt", "GB测试")
        assertEquals(2, parsedGb.chapters.size)
        assertEquals("第一章 故人", parsedGb.chapters[0].title)
        assertTrue(parsedGb.chapters[1].plainText.contains("江上烟波浩渺。"))
    }

    @Test
    fun parsesEmptyTxtWithFallbackChapter() {
        val empty = tempFolder.newFile("empty.txt")
        empty.writeText("")
        val parsed = BookParser.parseBook(empty, "txt", "空书")
        assertEquals(1, parsed.chapters.size)
        assertEquals("空书", parsed.chapters[0].title)
    }
}
