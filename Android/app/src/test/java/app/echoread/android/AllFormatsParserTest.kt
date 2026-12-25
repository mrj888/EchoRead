package app.echoread.android

import app.echoread.android.core.BookParser
import app.echoread.android.core.UnsupportedBookFormatException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class AllFormatsParserTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun supportedFormatRegistryContainsAll16Formats() {
        val expected = listOf(
            "epub", "pdf", "txt", "mobi", "azw3", "azw", "prc",
            "docx", "rtf", "html", "htm", "md", "fb2", "cbz", "cbr", "chm"
        )
        assertEquals(16, BookParser.SUPPORTED_FORMATS.size)
        for (fmt in expected) {
            assertTrue("Missing format: $fmt", BookParser.isSupportedFormat(fmt))
        }
        assertTrue(BookParser.isSupportedFormat("markdown"))
        assertEquals("md", BookParser.normalizeFormat("markdown"))
    }

    @Test
    fun parsesMobiAzw3AzwPrcPalmDoc() {
        val text = "<html><body><h1>第一章 PalmDOC</h1><p>你好，阅声 Kindle 格式离线解析。</p></body></html>"
        val mobiBytes = buildSyntheticPalmDoc(title = "测试Mobi", bodyText = text, encryption = 0)
        for (ext in listOf("mobi", "azw3", "azw", "prc")) {
            val f = tempFolder.newFile("book.$ext")
            f.writeBytes(mobiBytes)
            val parsed = BookParser.parseBook(f, ext, "fallback")
            assertEquals(ext, parsed.format)
            assertEquals("测试Mobi", parsed.title)
            assertTrue(parsed.chapters.isNotEmpty())
            assertTrue(parsed.chapters.first().plainText.contains("阅声 Kindle 格式离线解析"))
        }

        // DRM protected MOBI must be rejected explicitly
        val drmFile = tempFolder.newFile("drm.mobi")
        drmFile.writeBytes(buildSyntheticPalmDoc("DRM书", text, encryption = 2))
        var threwDrm = false
        try {
            BookParser.parseBook(drmFile, "mobi", "fallback")
        } catch (e: UnsupportedBookFormatException) {
            threwDrm = e.message?.contains("DRM") == true
        }
        assertTrue("Expected DRM rejection", threwDrm)
    }

    @Test
    fun parsesDocx() {
        val docx = tempFolder.newFile("sample.docx")
        ZipOutputStream(FileOutputStream(docx)).use { zip ->
            zip.putNextEntry(ZipEntry("word/document.xml"))
            zip.write(
                """
                <w:document><w:body>
                  <w:p><w:r><w:t>第一章 DOCX 章节</w:t></w:r></w:p>
                  <w:p><w:r><w:t>这是 &amp; Word 文档正文。</w:t></w:r></w:p>
                </w:body></w:document>
                """.trimIndent().toByteArray(Charsets.UTF_8)
            )
            zip.closeEntry()
        }
        val parsed = BookParser.parseBook(docx, "docx", "fallback")
        assertEquals("docx", parsed.format)
        assertTrue(parsed.chapters.first().plainText.contains("这是 & Word 文档正文。"))
    }

    @Test
    fun parsesRtfWithUnicodeAndParagraphs() {
        val rtf = tempFolder.newFile("sample.rtf")
        rtf.writeBytes("""{\rtf1\ansi{\fonttbl{\f0 Arial;}}Hello \par \u20013?\u25991? RTF\par}""".toByteArray(Charsets.ISO_8859_1))
        val parsed = BookParser.parseBook(rtf, "rtf", "RTF测试")
        assertEquals("rtf", parsed.format)
        assertTrue("Got: [${parsed.chapters.first().plainText}]", parsed.chapters.first().plainText.contains("Hello"))
        assertTrue("Got: [${parsed.chapters.first().plainText}]", parsed.chapters.first().plainText.contains("中文"))
    }

    @Test
    fun parsesHtmlAndHtm() {
        val html = """<html><head><title>网页电子书</title><style>p{color:red}</style></head><body><script>bad()</script><p>离线 HTML 正文。</p></body></html>"""
        for (ext in listOf("html", "htm")) {
            val f = tempFolder.newFile("page.$ext")
            f.writeText(html, Charsets.UTF_8)
            val parsed = BookParser.parseBook(f, ext, "fallback")
            assertEquals(ext, parsed.format)
            assertEquals("网页电子书", parsed.title)
            assertTrue(parsed.chapters.first().plainText.contains("离线 HTML 正文。"))
        }
    }

    @Test
    fun parsesMarkdownWithHeadingSplits() {
        val md = tempFolder.newFile("notes.md")
        md.writeText("# 序章\n这是 **加粗** 与 `代码`。\n\n## 第二节\n继续阅读。\n", Charsets.UTF_8)
        val parsed = BookParser.parseBook(md, "md", "fallback")
        assertEquals("md", parsed.format)
        assertEquals(2, parsed.chapters.size)
        assertEquals("序章", parsed.chapters[0].title)
        assertTrue(parsed.chapters[0].htmlBody.contains("<strong>加粗</strong>"))
        assertEquals("第二节", parsed.chapters[1].title)
    }

    @Test
    fun parsesFb2() {
        val fb2 = tempFolder.newFile("book.fb2")
        fb2.writeText(
            """
            <FictionBook>
              <description><title-info>
                <book-title>FB2 测试书</book-title>
                <author><first-name>张</first-name><last-name>三</last-name></author>
              </title-info></description>
              <body>
                <section><title><p>第一卷</p></title><p>FB2 正文内容。</p></section>
              </body>
            </FictionBook>
            """.trimIndent(),
            Charsets.UTF_8
        )
        val parsed = BookParser.parseBook(fb2, "fb2", "fallback")
        assertEquals("fb2", parsed.format)
        assertEquals("FB2 测试书", parsed.title)
        assertEquals("张 三", parsed.author)
        assertTrue(parsed.chapters.first().plainText.contains("FB2 正文内容。"))
    }

    @Test
    fun parsesCbzAndZipBackedCbr() {
        val fakePng = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        val cbz = tempFolder.newFile("comic.cbz")
        ZipOutputStream(FileOutputStream(cbz)).use { zip ->
            zip.putNextEntry(ZipEntry("page2.png")); zip.write(fakePng); zip.closeEntry()
            zip.putNextEntry(ZipEntry("page1.png")); zip.write(fakePng); zip.closeEntry()
        }
        val parsedCbz = BookParser.parseBook(cbz, "cbz", "漫画")
        assertEquals("cbz", parsedCbz.format)
        assertEquals(2, parsedCbz.chapters.size)
        assertTrue(parsedCbz.chapters[0].htmlBody.contains("data:image/png;base64,"))

        val cbrZip = tempFolder.newFile("comic.cbr")
        cbrZip.writeBytes(cbz.readBytes())
        val parsedCbrZip = BookParser.parseBook(cbrZip, "cbr", "漫画CBR")
        assertEquals("cbr", parsedCbrZip.format)
        assertEquals(2, parsedCbrZip.chapters.size)

        // Real RAR magic header reports honest offline message
        val realRar = tempFolder.newFile("real.cbr")
        realRar.writeBytes("Rar!\u001a\u0007\u0000".toByteArray(Charsets.ISO_8859_1))
        var threwRar = false
        try {
            BookParser.parseBook(realRar, "cbr", "fallback")
        } catch (e: UnsupportedBookFormatException) {
            threwRar = e.message?.contains("RAR") == true
        }
        assertTrue("Expected honest RAR error", threwRar)
    }

    @Test
    fun parsesUncompressedChmAndRejectsInvalidChm() {
        val chm = tempFolder.newFile("doc.chm")
        val content = "ITSF\u0003\u0000\u0000\u0000<body><p>这是一段可直接提取的 CHM 正文测试内容，长度足够。</p></body>"
        chm.writeBytes(content.toByteArray(Charsets.UTF_8))
        val parsed = BookParser.parseBook(chm, "chm", "CHM测试")
        assertEquals("chm", parsed.format)
        assertTrue(parsed.chapters.first().plainText.contains("CHM 正文测试内容"))

        val badChm = tempFolder.newFile("bad.chm")
        badChm.writeBytes("NOTCHM".toByteArray(Charsets.US_ASCII))
        var threwBad = false
        try {
            BookParser.parseBook(badChm, "chm", "fallback")
        } catch (_: UnsupportedBookFormatException) {
            threwBad = true
        }
        assertTrue(threwBad)
    }

    private fun buildSyntheticPalmDoc(title: String, bodyText: String, encryption: Int): ByteArray {
        val rec1 = bodyText.toByteArray(Charsets.UTF_8)
        val rec0 = ByteArray(16)
        val bb0 = ByteBuffer.wrap(rec0)
        bb0.putShort(0, 1) // no compression
        bb0.putShort(8, 1) // 1 text record
        bb0.putShort(12, encryption.toShort())

        val headerSize = 78 + 2 * 8
        val rec0Offset = headerSize
        val rec1Offset = rec0Offset + rec0.size

        val out = ByteArrayOutputStream()
        val nameBytes = ByteArray(32)
        val tb = title.toByteArray(Charsets.UTF_8)
        System.arraycopy(tb, 0, nameBytes, 0, minOf(tb.size, 31))
        out.write(nameBytes)
        out.write(ByteArray(44)) // attrs..uniqueIDSeed
        val numRec = ByteBuffer.allocate(2).putShort(2).array()
        out.write(numRec)

        val table = ByteBuffer.allocate(16)
        table.putInt(rec0Offset); table.putInt(0)
        table.putInt(rec1Offset); table.putInt(1)
        out.write(table.array())
        out.write(rec0)
        out.write(rec1)
        return out.toByteArray()
    }
}
