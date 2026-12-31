package app.echoread.android.core

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.text.Html
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.net.URLDecoder
import java.nio.charset.Charset
import java.util.Base64
import java.util.zip.ZipFile

class UnsupportedBookFormatException(message: String) : Exception(message)

/**
 * Pure local offline parser supporting 16 ebook formats on Android:
 * EPUB / PDF / TXT / MOBI / AZW3 / AZW / PRC / DOCX / RTF / HTML / HTM / MD / FB2 / CBZ / CBR / CHM.
 */
object BookParser {

    val SUPPORTED_FORMATS: Set<String> = setOf(
        "epub", "pdf", "txt", "mobi", "azw3", "azw", "prc",
        "docx", "rtf", "html", "htm", "md", "fb2", "cbz", "cbr", "chm"
    )

    private val chapterHeadingRegex = Regex(
        """^\s*(第[零一二三四五六七八九十百千万0-9]+[章节回卷部篇讲节集](?:[\s:：、\-·—].*)?|Chapter\s+\d+.*|CHAPTER\s+\d+.*|序[言章幕]?|前言|引言|楔子|尾声|后记|番外.*)\s*$"""
    )

    fun isSupportedFormat(ext: String): Boolean {
        val norm = ext.lowercase().removePrefix(".")
        return norm in SUPPORTED_FORMATS || norm == "markdown"
    }

    fun normalizeFormat(ext: String): String {
        val norm = ext.lowercase().removePrefix(".")
        return if (norm == "markdown") "md" else norm
    }

    fun parseBook(file: File, format: String, fallbackTitle: String): ParsedBook {
        val fmt = normalizeFormat(format)
        return when (fmt) {
            "epub" -> parseEpub(file, fallbackTitle)
            "pdf" -> parsePdfMeta(file, fallbackTitle)
            "txt" -> parseTxt(file, fallbackTitle)
            "mobi", "azw3", "azw", "prc" -> parseMobi(file, fmt, fallbackTitle)
            "docx" -> parseDocx(file, fallbackTitle)
            "rtf" -> parseRtf(file, fallbackTitle)
            "html", "htm" -> parseHtmlBook(file, fmt, fallbackTitle)
            "md" -> parseMarkdown(file, fallbackTitle)
            "fb2" -> parseFb2(file, fallbackTitle)
            "cbz" -> parseCbz(file, fallbackTitle)
            "cbr" -> parseCbr(file, fallbackTitle)
            "chm" -> parseChm(file, fallbackTitle)
            else -> throw UnsupportedBookFormatException("暂不支持该格式：.$fmt")
        }
    }

    fun extractCover(file: File, format: String, destCoverFile: File): Boolean {
        return try {
            when (normalizeFormat(format)) {
                "epub" -> extractEpubCover(file, destCoverFile)
                "pdf" -> extractPdfCover(file, destCoverFile)
                "cbz" -> extractCbzCover(file, destCoverFile)
                else -> false
            }
        } catch (_: Exception) {
            false
        }
    }

    // ==================== EPUB ====================

    private fun parseEpub(file: File, fallbackTitle: String): ParsedBook {
        ZipFile(file).use { zip ->
            val containerXml = readZipText(zip, "META-INF/container.xml") ?: ""
            val opfPath = Regex("""full-path\s*=\s*["']([^"']+)["']""")
                .find(containerXml)?.groupValues?.getOrNull(1)
                ?: zip.entries().asSequence().map { it.name }.firstOrNull { it.endsWith(".opf", true) }
                ?: return ParsedBook("epub", fallbackTitle, "未知作者", emptyList())

            val opfDir = opfPath.substringBeforeLast('/', "")
            val opfXml = readZipText(zip, opfPath) ?: ""

            val title = Regex("""<dc:title[^>]*>(.*?)</dc:title>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                .find(opfXml)?.groupValues?.getOrNull(1)?.let { stripHtml(it).trim() }
                ?.takeIf { it.isNotEmpty() } ?: fallbackTitle

            val author = Regex("""<dc:creator[^>]*>(.*?)</dc:creator>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                .find(opfXml)?.groupValues?.getOrNull(1)?.let { stripHtml(it).trim() }
                ?.takeIf { it.isNotEmpty() } ?: "未知作者"

            val manifest = LinkedHashMap<String, String>()
            val itemRegex = Regex("""<item\b([^>]+)/?>""", RegexOption.IGNORE_CASE)
            for (m in itemRegex.findAll(opfXml)) {
                val attrs = m.groupValues[1]
                val id = extractAttr(attrs, "id") ?: continue
                val href = extractAttr(attrs, "href") ?: continue
                manifest[id] = resolveRelative(opfDir, href)
            }

            val ncxTitles = HashMap<String, String>()
            val ncxHref = manifest.values.firstOrNull { it.endsWith(".ncx", true) }
            if (ncxHref != null) {
                val ncxXml = readZipText(zip, ncxHref) ?: ""
                val ncxDir = ncxHref.substringBeforeLast('/', "")
                val navPointRegex = Regex(
                    """<navLabel>\s*<text>(.*?)</text>\s*</navLabel>\s*<content[^>]*src=["']([^"'#]+)""",
                    setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)
                )
                for (m in navPointRegex.findAll(ncxXml)) {
                    val label = stripHtml(m.groupValues[1]).trim()
                    val src = resolveRelative(ncxDir, m.groupValues[2])
                    if (label.isNotEmpty() && !ncxTitles.containsKey(src)) {
                        ncxTitles[src] = label
                    }
                }
            }

            val spineIds = ArrayList<String>()
            val itemRefRegex = Regex("""<itemref\b([^>]+)/?>""", RegexOption.IGNORE_CASE)
            for (m in itemRefRegex.findAll(opfXml)) {
                val idref = extractAttr(m.groupValues[1], "idref") ?: continue
                spineIds.add(idref)
            }

            val chapters = ArrayList<BookChapter>()
            for (idref in spineIds) {
                val path = manifest[idref] ?: continue
                val rawHtml = readZipText(zip, path) ?: continue
                val body = extractBodyHtml(rawHtml)
                val plain = htmlToPlainText(body)
                if (plain.isBlank() && !body.contains("<img", ignoreCase = true)) continue

                val headingTitle = ncxTitles[path]
                    ?: Regex("""<h[1-3][^>]*>(.*?)</h[1-3]>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                        .find(body)?.groupValues?.getOrNull(1)?.let { stripHtml(it).trim() }?.takeIf { it.length in 1..48 }
                    ?: "第 ${chapters.size + 1} 章"

                chapters.add(
                    BookChapter(
                        index = chapters.size,
                        title = headingTitle,
                        htmlBody = body,
                        plainText = plain,
                        resourcePath = path
                    )
                )
            }

            return ParsedBook("epub", title, author, chapters)
        }
    }

    private fun extractEpubCover(file: File, destCoverFile: File): Boolean {
        ZipFile(file).use { zip ->
            val entries = zip.entries().asSequence().toList()
            val coverEntry = entries.firstOrNull {
                val lower = it.name.lowercase()
                (lower.contains("cover") && isImageFileName(lower))
            } ?: entries.firstOrNull { isImageFileName(it.name.lowercase()) } ?: return false

            destCoverFile.parentFile?.mkdirs()
            zip.getInputStream(coverEntry).use { input ->
                FileOutputStream(destCoverFile).use { out -> input.copyTo(out) }
            }
            return destCoverFile.exists() && destCoverFile.length() > 0
        }
    }

    // ==================== MOBI / AZW3 / AZW / PRC (PalmDOC) ====================

    private fun parseMobi(file: File, format: String, fallbackTitle: String): ParsedBook {
        val data = file.readBytes()
        if (data.size < 86) throw UnsupportedBookFormatException("无效的 ${format.uppercase()} 文件")
        val numRecords = readUInt16(data, 76)
        if (numRecords < 2 || 78 + numRecords * 8 > data.size) {
            throw UnsupportedBookFormatException("${format.uppercase()} 记录表损坏")
        }

        val offsets = IntArray(numRecords + 1)
        for (i in 0 until numRecords) {
            offsets[i] = readUInt32(data, 78 + i * 8).toInt()
        }
        offsets[numRecords] = data.size

        val rec0Start = offsets[0]
        val rec0End = offsets[1]
        if (rec0Start < 0 || rec0End < rec0Start + 16 || rec0End > data.size) {
            throw UnsupportedBookFormatException("${format.uppercase()} 头部记录无效")
        }
        val rec0 = data.copyOfRange(rec0Start, rec0End)
        val compression = readUInt16(rec0, 0)
        val textRecordCount = readUInt16(rec0, 8)
        val encryption = readUInt16(rec0, 12)
        if (encryption != 0) {
            throw UnsupportedBookFormatException("该 ${format.uppercase()} 电子书带有 DRM 加密保护，无法直接解析")
        }
        if (compression != 1 && compression != 2) {
            throw UnsupportedBookFormatException("该 ${format.uppercase()} 使用了暂不支持的压缩方式 (type=$compression)")
        }

        var charset: Charset = Charsets.UTF_8
        var title = fallbackTitle
        if (rec0.size >= 100 && String(rec0, 16, 4, Charsets.US_ASCII) == "MOBI") {
            val textEnc = readUInt32(rec0, 28)
            if (textEnc == 1252L) charset = Charset.forName("windows-1252")
            val fullNameOffset = readUInt32(rec0, 84).toInt()
            val fullNameLen = readUInt32(rec0, 88).toInt()
            if (fullNameLen > 0 && fullNameOffset >= 0 && fullNameOffset + fullNameLen <= rec0.size) {
                val parsedName = String(rec0, fullNameOffset, fullNameLen, Charsets.UTF_8).trim()
                if (parsedName.isNotEmpty()) title = parsedName
            }
        } else {
            val nameEnd = (0 until minOf(32, data.size)).firstOrNull { data[it] == 0.toByte() } ?: minOf(32, data.size)
            val pdbName = String(data, 0, nameEnd, Charsets.UTF_8).trim()
            if (pdbName.isNotEmpty()) title = pdbName
        }

        val maxRec = minOf(textRecordCount, numRecords - 1)
        if (maxRec < 1) throw UnsupportedBookFormatException("${format.uppercase()} 未包含正文记录")
        val out = ByteArrayOutputStream()
        for (idx in 1..maxRec) {
            val start = offsets[idx]
            val end = offsets[idx + 1]
            if (start < 0 || end <= start || end > data.size) continue
            val slice = data.copyOfRange(start, end)
            if (compression == 1) {
                out.write(slice)
            } else {
                out.write(decompressPalmDoc(slice))
            }
        }
        val rawBytes = out.toByteArray()
        if (rawBytes.isEmpty()) throw UnsupportedBookFormatException("${format.uppercase()} 正文为空")
        val decoded = if (charset == Charsets.UTF_8) decodeBestCharset(rawBytes) else String(rawBytes, charset)
        val plain = htmlToPlainText(extractBodyHtml(decoded))
        val chapters = splitPlainTextChapters(plain, title)
        return ParsedBook(format, title, "未知作者", chapters)
    }

    internal fun decompressPalmDoc(input: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(input.size * 2)
        val buf = ArrayList<Byte>(input.size * 2)
        var i = 0
        while (i < input.size) {
            val b = input[i].toInt() and 0xFF
            i++
            when {
                b == 0 -> buf.add(0)
                b in 1..8 -> {
                    val end = minOf(i + b, input.size)
                    for (k in i until end) buf.add(input[k])
                    i = end
                }
                b in 0x09..0x7F -> buf.add(b.toByte())
                b in 0x80..0xBF -> {
                    if (i >= input.size) break
                    val next = input[i].toInt() and 0xFF
                    i++
                    val pair = (b shl 8) or next
                    val distance = (pair shr 3) and 0x07FF
                    val length = (pair and 0x0007) + 3
                    if (distance in 1..buf.size) {
                        repeat(length) {
                            buf.add(buf[buf.size - distance])
                        }
                    }
                }
                else -> {
                    buf.add(0x20)
                    buf.add((b xor 0x80).toByte())
                }
            }
        }
        val arr = ByteArray(buf.size)
        for (idx in buf.indices) arr[idx] = buf[idx]
        out.write(arr)
        return out.toByteArray()
    }

    // ==================== FB2 (FictionBook 2) ====================

    private fun parseFb2(file: File, fallbackTitle: String): ParsedBook {
        val xml = decodeBestCharset(file.readBytes())
        val title = Regex("""<book-title[^>]*>(.*?)</book-title>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
            .find(xml)?.groupValues?.getOrNull(1)?.let { stripHtml(it).trim() }?.takeIf { it.isNotEmpty() } ?: fallbackTitle
        val authorParts = Regex("""<(?:first-name|last-name)[^>]*>(.*?)</(?:first-name|last-name)>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
            .findAll(xml).map { stripHtml(it.groupValues[1]).trim() }.filter { it.isNotEmpty() }.distinct().take(2).toList()
        val author = authorParts.joinToString(" ").ifBlank { "未知作者" }

        val chapters = ArrayList<BookChapter>()
        val sectionRe = Regex("""<section\b[^>]*>(.*?)</section>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
        for (m in sectionRe.findAll(xml)) {
            val sec = m.groupValues[1]
            var secTitle = Regex("""<title[^>]*>(.*?)</title>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                .find(sec)?.groupValues?.getOrNull(1)?.let { stripHtml(it).trim() }?.takeIf { it.isNotEmpty() }
            val bodyNoTitle = sec.replace(Regex("""<title[^>]*>.*?</title>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)), "")
            val paras = Regex("""<p[^>]*>(.*?)</p>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                .findAll(bodyNoTitle).map { stripHtml(it.groupValues[1]).trim() }.filter { it.isNotEmpty() }.toList()
            val text = if (paras.isNotEmpty()) paras.joinToString("\n") else htmlToPlainText(bodyNoTitle)
            if (secTitle == null) {
                val firstLine = text.lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() }
                secTitle = if (firstLine != null && firstLine.length <= 36) firstLine else "第 ${chapters.size + 1} 节"
            }
            if (text.isNotBlank()) {
                val html = buildString {
                    append("<h2>").append(escapeHtml(secTitle)).append("</h2>")
                    text.lines().filter { it.isNotBlank() }.forEach {
                        append("<p>").append(escapeHtml(it.trim())).append("</p>")
                    }
                }
                chapters.add(BookChapter(chapters.size, secTitle, html, text))
            }
        }
        if (chapters.isEmpty()) {
            return ParsedBook("fb2", title, author, splitPlainTextChapters(htmlToPlainText(xml), title))
        }
        return ParsedBook("fb2", title, author, chapters)
    }

    // ==================== DOCX ====================

    private fun parseDocx(file: File, fallbackTitle: String): ParsedBook {
        ZipFile(file).use { zip ->
            val xml = readZipText(zip, "word/document.xml")
                ?: throw UnsupportedBookFormatException("无效的 DOCX 文件（缺少 word/document.xml）")
            val paras = Regex("""<w:p\b[^>]*>.*?</w:p>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                .findAll(xml)
                .map { pm ->
                    Regex("""<w:t[^>]*>(.*?)</w:t>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
                        .findAll(pm.value)
                        .joinToString("") { decodeXmlEntities(it.groupValues[1]) }
                        .trim()
                }
                .filter { it.isNotEmpty() }
                .toList()
            val plain = paras.joinToString("\n")
            if (plain.isBlank()) throw UnsupportedBookFormatException("DOCX 未包含可提取文字")
            return ParsedBook("docx", fallbackTitle, "未知作者", splitPlainTextChapters(plain, fallbackTitle))
        }
    }

    // ==================== RTF ====================

    private fun stripRtfMetadataGroups(input: String): String {
        val groupKeywords = listOf(
            "\\*", "\\fonttbl", "\\colortbl", "\\stylesheet", "\\info",
            "\\header", "\\footer", "\\pict", "\\object", "\\nonshppict",
            "\\listtable", "\\listoverridetable", "\\revtbl", "\\rsidtbl"
        )
        val out = StringBuilder(input.length)
        var i = 0
        val n = input.length
        while (i < n) {
            if (input[i] == '{') {
                var j = i + 1
                while (j < n && (input[j] == ' ' || input[j] == '\r' || input[j] == '\n' || input[j] == '\t')) j++
                val matched = groupKeywords.any { kw ->
                    input.regionMatches(j, kw, 0, kw.length, ignoreCase = true)
                }
                if (matched) {
                    var depth = 1
                    i++
                    while (i < n && depth > 0) {
                        if (input[i] == '\\' && i + 1 < n) {
                            i += 2
                            continue
                        }
                        when (input[i]) {
                            '{' -> depth++
                            '}' -> depth--
                        }
                        i++
                    }
                    out.append(' ')
                    continue
                }
            }
            out.append(input[i])
            i++
        }
        return out.toString()
    }

    private fun parseRtf(file: File, fallbackTitle: String): ParsedBook {
        var raw = stripRtfMetadataGroups(String(file.readBytes(), Charsets.ISO_8859_1))
        raw = raw.replace(Regex("""\\par[d]?\b"""), "\n")
        raw = raw.replace(Regex("""\\line\b"""), "\n")
        raw = Regex("""\\u(-?\d+)(?:\\'[0-9a-fA-F]{2}|\?)?""").replace(raw) { m ->
            val code = m.groupValues[1].toIntOrNull() ?: 32
            val cp = if (code < 0) code + 65536 else code
            cp.toChar().toString()
        }
        raw = Regex("""\\'([0-9a-fA-F]{2})""").replace(raw) { m ->
            val v = m.groupValues[1].toIntOrNull(16) ?: 32
            v.toChar().toString()
        }
        raw = raw.replace(Regex("""\\[a-zA-Z]+-?\d*\s?"""), "")
            .replace("{", "")
            .replace("}", "")
            .replace("\r\n", "\n")
            .trim()
        return ParsedBook("rtf", fallbackTitle, "未知作者", splitPlainTextChapters(raw, fallbackTitle))
    }

    // ==================== HTML / HTM ====================

    private fun parseHtmlBook(file: File, format: String, fallbackTitle: String): ParsedBook {
        val rawHtml = decodeBestCharset(file.readBytes())
        val title = Regex("""<title[^>]*>(.*?)</title>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
            .find(rawHtml)?.groupValues?.getOrNull(1)?.let { stripHtml(it).trim() }?.takeIf { it.isNotEmpty() } ?: fallbackTitle
        val body = extractBodyHtml(rawHtml)
            .replace(Regex("""<style\b[^>]*>.*?</style>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)), "")
        val plain = htmlToPlainText(body)
        return ParsedBook(format, title, "未知作者", listOf(BookChapter(0, title, body, plain)))
    }

    // ==================== Markdown ====================

    private fun parseMarkdown(file: File, fallbackTitle: String): ParsedBook {
        val md = decodeBestCharset(file.readBytes()).replace("\r\n", "\n").replace("\r", "\n")
        val lines = md.split("\n")
        val chapters = ArrayList<BookChapter>()
        var currentTitle = fallbackTitle
        val buffer = ArrayList<String>()

        fun flush() {
            val rawBlock = buffer.joinToString("\n").trim()
            if (rawBlock.isNotEmpty()) {
                val html = "<h2>${escapeHtml(currentTitle)}</h2>\n${markdownToHtml(rawBlock)}"
                val plain = htmlToPlainText(html)
                chapters.add(BookChapter(chapters.size, currentTitle, html, plain))
            }
            buffer.clear()
        }

        for (line in lines) {
            val hm = Regex("""^(#{1,2})\s+(.+)$""").find(line.trim())
            if (hm != null && buffer.isNotEmpty()) {
                flush()
                currentTitle = hm.groupValues[2].trim()
            } else if (hm != null && chapters.isEmpty() && buffer.isEmpty()) {
                currentTitle = hm.groupValues[2].trim()
            } else {
                buffer.add(line)
            }
        }
        flush()
        if (chapters.isEmpty()) {
            val html = markdownToHtml(md)
            chapters.add(BookChapter(0, fallbackTitle, html, htmlToPlainText(html)))
        }
        return ParsedBook("md", fallbackTitle, "未知作者", chapters)
    }

    private fun markdownToHtml(md: String): String {
        val lines = md.replace("\r\n", "\n").replace("\r", "\n").split("\n")
        val sb = StringBuilder()
        var inCode = false
        var inUl = false
        var inOl = false
        val codeBuf = StringBuilder()

        fun closeLists() {
            if (inUl) { sb.append("</ul>\n"); inUl = false }
            if (inOl) { sb.append("</ol>\n"); inOl = false }
        }
        fun inlineFmt(s: String): String {
            var r = escapeHtml(s)
            r = Regex("""!\[([^\]]*)\]\(([^)]+)\)""").replace(r, "<img src=\"$2\" alt=\"$1\" />")
            r = Regex("""\[([^\]]+)\]\(([^)]+)\)""").replace(r, "<a href=\"$2\">$1</a>")
            r = Regex("""\*\*(.+?)\*\*""").replace(r, "<strong>$1</strong>")
            r = Regex("""\*(.+?)\*""").replace(r, "<em>$1</em>")
            r = Regex("""`([^`]+)`""").replace(r, "<code>$1</code>")
            return r
        }

        for (rawLine in lines) {
            val trimmed = rawLine.trim()
            if (trimmed.startsWith("```")) {
                closeLists()
                if (!inCode) {
                    inCode = true
                    codeBuf.clear()
                } else {
                    sb.append("<pre><code>").append(escapeHtml(codeBuf.toString().trimEnd())).append("</code></pre>\n")
                    inCode = false
                }
                continue
            }
            if (inCode) {
                codeBuf.append(rawLine).append('\n')
                continue
            }
            if (trimmed.isEmpty()) {
                closeLists()
                continue
            }
            if (trimmed == "---" || trimmed == "***" || trimmed == "___") {
                closeLists()
                sb.append("<hr />\n")
                continue
            }
            val hMatch = Regex("""^(#{1,4})\s+(.+)$""").find(trimmed)
            if (hMatch != null) {
                closeLists()
                val lvl = hMatch.groupValues[1].length
                sb.append("<h$lvl>").append(inlineFmt(hMatch.groupValues[2])).append("</h$lvl>\n")
                continue
            }
            if (trimmed.startsWith("> ")) {
                closeLists()
                sb.append("<blockquote>").append(inlineFmt(trimmed.removePrefix("> "))).append("</blockquote>\n")
                continue
            }
            val ulMatch = Regex("""^[-*+]\s+(.+)$""").find(trimmed)
            if (ulMatch != null) {
                if (inOl) { sb.append("</ol>\n"); inOl = false }
                if (!inUl) { sb.append("<ul>\n"); inUl = true }
                sb.append("<li>").append(inlineFmt(ulMatch.groupValues[1])).append("</li>\n")
                continue
            }
            val olMatch = Regex("""^\d+\.\s+(.+)$""").find(trimmed)
            if (olMatch != null) {
                if (inUl) { sb.append("</ul>\n"); inUl = false }
                if (!inOl) { sb.append("<ol>\n"); inOl = true }
                sb.append("<li>").append(inlineFmt(olMatch.groupValues[1])).append("</li>\n")
                continue
            }
            closeLists()
            sb.append("<p>").append(inlineFmt(trimmed)).append("</p>\n")
        }
        if (inCode) {
            sb.append("<pre><code>").append(escapeHtml(codeBuf.toString().trimEnd())).append("</code></pre>\n")
        }
        closeLists()
        return sb.toString()
    }

    // ==================== CBZ / CBR ====================

    private fun parseCbz(file: File, fallbackTitle: String): ParsedBook {
        ZipFile(file).use { zip ->
            val images = zip.entries().asSequence()
                .filter { !it.isDirectory && !it.name.contains("__MACOSX") && isImageFileName(it.name.lowercase()) }
                .sortedWith { a, b -> naturalCompare(a.name, b.name) }
                .toList()
            if (images.isEmpty()) throw UnsupportedBookFormatException("CBZ 压缩包内未找到图片页面")

            val chapters = images.mapIndexed { idx, entry ->
                val bytes = zip.getInputStream(entry).use { it.readBytes() }
                val mime = imageMime(entry.name)
                val b64 = Base64.getEncoder().encodeToString(bytes)
                val html = """<div style="text-align:center"><img src="data:$mime;base64,$b64" alt="第 ${idx + 1} 页" /></div>"""
                BookChapter(idx, "第 ${idx + 1} 页", html, "")
            }
            return ParsedBook("cbz", fallbackTitle, "图集/漫画", chapters)
        }
    }

    private fun extractCbzCover(file: File, destCoverFile: File): Boolean {
        ZipFile(file).use { zip ->
            val first = zip.entries().asSequence()
                .filter { !it.isDirectory && !it.name.contains("__MACOSX") && isImageFileName(it.name.lowercase()) }
                .sortedWith { a, b -> naturalCompare(a.name, b.name) }
                .firstOrNull() ?: return false
            destCoverFile.parentFile?.mkdirs()
            zip.getInputStream(first).use { input ->
                FileOutputStream(destCoverFile).use { out -> input.copyTo(out) }
            }
            return destCoverFile.exists() && destCoverFile.length() > 0
        }
    }

    private fun parseCbr(file: File, fallbackTitle: String): ParsedBook {
        // Many .cbr files are actually ZIP archives; try ZIP first.
        val header = ByteArray(4)
        file.inputStream().use { it.read(header) }
        if (header.size >= 2 && header[0] == 'P'.code.toByte() && header[1] == 'K'.code.toByte()) {
            return parseCbz(file, fallbackTitle).copy(format = "cbr")
        }
        throw UnsupportedBookFormatException("该 CBR 使用 RAR 压缩，纯离线 Android 暂未内置 unrar，请转为 CBZ/EPUB 后导入。")
    }

    // ==================== CHM ====================

    private fun parseChm(file: File, fallbackTitle: String): ParsedBook {
        val bytes = file.readBytes()
        if (bytes.size < 4 || String(bytes, 0, 4, Charsets.US_ASCII) != "ITSF") {
            throw UnsupportedBookFormatException("无效的 CHM 文件（缺少 ITSF 魔数头）")
        }
        // Extract uncompressed embedded HTML fragments when available; otherwise inform honestly.
        val latin = String(bytes, Charsets.ISO_8859_1)
        val htmlMatch = Regex("""<body[^>]*>(.*?)</body>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)).find(latin)
        if (htmlMatch != null) {
            val rawSlice = bytes.copyOfRange(htmlMatch.range.first, minOf(htmlMatch.range.last + 1, bytes.size))
            val decoded = decodeBestCharset(rawSlice)
            val plain = htmlToPlainText(decoded)
            if (plain.length >= 20) {
                return ParsedBook("chm", fallbackTitle, "CHM 文档", splitPlainTextChapters(plain, fallbackTitle))
            }
        }
        throw UnsupportedBookFormatException("该 CHM 使用 LZX 压缩，纯离线环境建议用 Calibre 转为 EPUB 后导入。")
    }

    // ==================== TXT ====================

    private fun parseTxt(file: File, fallbackTitle: String): ParsedBook {
        val text = decodeBestCharset(file.readBytes()).replace("\r\n", "\n").replace("\r", "\n")
        return ParsedBook("txt", fallbackTitle, "未知作者", splitPlainTextChapters(text, fallbackTitle))
    }

    internal fun splitPlainTextChapters(text: String, fallbackTitle: String): List<BookChapter> {
        val lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
        val chapters = ArrayList<BookChapter>()
        var currentTitle = fallbackTitle
        val buffer = ArrayList<String>()

        fun flushChapter() {
            val joined = buffer.joinToString("\n").trim()
            if (joined.isNotEmpty()) {
                val paragraphs = joined.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
                val html = buildString {
                    append("<h2>").append(escapeHtml(currentTitle)).append("</h2>")
                    for (p in paragraphs) {
                        append("<p>").append(escapeHtml(p)).append("</p>")
                    }
                }
                chapters.add(BookChapter(chapters.size, currentTitle, html, paragraphs.joinToString("\n")))
            }
            buffer.clear()
        }

        for (line in lines) {
            val trimmed = line.trim()
            val isHeading = trimmed.length in 1..48 &&
                chapterHeadingRegex.matches(trimmed) &&
                !trimmed.endsWith("。") && !trimmed.endsWith("，") &&
                !trimmed.endsWith("！") && !trimmed.endsWith("？") &&
                !trimmed.endsWith("”") && !trimmed.endsWith("」")

            if (isHeading && buffer.isNotEmpty()) {
                flushChapter()
                currentTitle = trimmed
            } else if (isHeading && chapters.isEmpty() && buffer.isEmpty()) {
                currentTitle = trimmed
            } else if (trimmed.isNotEmpty()) {
                buffer.add(trimmed)
            }
        }
        flushChapter()

        if (chapters.isEmpty()) {
            chapters.add(BookChapter(0, fallbackTitle, "<p>${escapeHtml(text)}</p>", text.trim()))
        }
        return chapters
    }

    // ==================== PDF ====================

    private fun parsePdfMeta(file: File, fallbackTitle: String): ParsedBook {
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        val pageCount = pfd.use {
            PdfRenderer(it).use { renderer -> renderer.pageCount }
        }
        return ParsedBook("pdf", fallbackTitle, "PDF 文档", emptyList(), pdfPageCount = pageCount)
    }

    private fun extractPdfCover(file: File, destCoverFile: File): Boolean {
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        pfd.use {
            PdfRenderer(it).use { renderer ->
                if (renderer.pageCount <= 0) return false
                renderer.openPage(0).use { page ->
                    val targetWidth = 420
                    val scale = targetWidth.toFloat() / page.width.coerceAtLeast(1)
                    val targetHeight = (page.height * scale).toInt().coerceAtLeast(1)
                    val bitmap = Bitmap.createBitmap(targetWidth, targetHeight, Bitmap.Config.ARGB_8888)
                    Canvas(bitmap).drawColor(Color.WHITE)
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    destCoverFile.parentFile?.mkdirs()
                    FileOutputStream(destCoverFile).use { out ->
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
                    }
                    bitmap.recycle()
                }
            }
        }
        return destCoverFile.exists() && destCoverFile.length() > 0
    }

    // ==================== Helpers ====================

    internal fun decodeBestCharset(bytes: ByteArray): String {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) {
            return String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
        }
        if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) {
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
        }
        if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) {
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
        }
        val utf8 = String(bytes, Charsets.UTF_8)
        if (!utf8.contains('\uFFFD')) return utf8
        return try {
            String(bytes, Charset.forName("GB18030"))
        } catch (_: Exception) {
            utf8
        }
    }

    private fun readZipText(zip: ZipFile, path: String): String? {
        val entry = zip.getEntry(path)
            ?: zip.getEntry(URLDecoder.decode(path, "UTF-8"))
            ?: zip.entries().asSequence().firstOrNull { it.name.equals(path, ignoreCase = true) }
            ?: return null
        return zip.getInputStream(entry).use { decodeBestCharset(it.readBytes()) }
    }

    private fun extractAttr(attrs: String, name: String): String? =
        Regex("""\b$name\s*=\s*["']([^"']+)["']""", RegexOption.IGNORE_CASE)
            .find(attrs)?.groupValues?.getOrNull(1)

    private fun resolveRelative(dir: String, href: String): String {
        val cleanHref = href.substringBefore('#').trim()
        if (cleanHref.startsWith('/')) return cleanHref.trimStart('/')
        if (dir.isEmpty()) return cleanHref
        val combined = "$dir/$cleanHref"
        val parts = ArrayDeque<String>()
        for (p in combined.split('/')) {
            when (p) {
                "", "." -> Unit
                ".." -> if (parts.isNotEmpty()) parts.removeLast()
                else -> parts.addLast(p)
            }
        }
        return parts.joinToString("/")
    }

    private fun extractBodyHtml(html: String): String {
        val m = Regex("""<body[^>]*>(.*?)</body>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)).find(html)
        val raw = m?.groupValues?.getOrNull(1) ?: html
        return raw.replace(Regex("""<script\b[^>]*>.*?</script>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)), "")
    }

    private fun decodeXmlEntities(s: String): String = stripHtml(s)

    private fun stripHtml(s: String): String {
        val noTags = s.replace(Regex("""<[^>]+>"""), "")
            .replace("&nbsp;", " ")
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&apos;", "'")
        return Regex("""&#(x?[0-9a-fA-F]+);""").replace(noTags) { m ->
            val raw = m.groupValues[1]
            val code = if (raw.startsWith("x", ignoreCase = true)) {
                raw.drop(1).toIntOrNull(16)
            } else {
                raw.toIntOrNull(10)
            }
            if (code != null && code in 1..0x10FFFF) {
                String(Character.toChars(code))
            } else {
                m.value
            }
        }
    }

    private fun htmlToPlainText(html: String): String {
        val opts = setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE)
        val withNewlines = html
            .replace(Regex("""<(script|style|header|footer|nav|aside)\b[^>]*>.*?</\1>""", opts), " ")
            .replace(Regex("""<(p|li)\b[^>]*(?:epub:type|role|class)=["'][^"']*(?:\bfoot\b|footnote|endnote|rearnote|pagebreak|pagenum|running-head|running-foot|page-header|page-footer)[^"']*["'][^>]*>.*?</\1>""", opts), "\n")
            .replace(Regex("""<(div|section|ol|ul)\b[^>]*(?:epub:type|role|class)=["'][^"']*(?:\bfoot\b|footnote|endnote|rearnote|pagebreak|pagenum|running-head|running-foot|page-header|page-footer)[^"']*["'][^>]*>(?:(?!</?\1\b).)*</\1>""", opts), "\n")
            .replace(Regex("""<a\b[^>]*(?:epub:type|role)=["'][^"']*(?:noteref|doc-noteref)[^"']*["'][^>]*>.*?</a>""", opts), "")
            .replace(Regex("""<sup\b[^>]*>(?:\s|<[^>]+>|[\d\[\]()〔〕（）①-⑳†‡※*＊.,-])*</sup>""", opts), "")
            .replace(Regex("""</(p|div|h[1-6]|li|blockquote|tr)\s*>""", RegexOption.IGNORE_CASE), "\n\n")
            .replace(Regex("""<br\s*/?>""", RegexOption.IGNORE_CASE), "\n")
        val decoded = try {
            Html.fromHtml(withNewlines, Html.FROM_HTML_MODE_LEGACY).toString()
        } catch (_: Throwable) {
            stripHtml(withNewlines)
        }
        val out = StringBuilder()
        var lastWasBlank = true
        for (rawLine in decoded.lines()) {
            val t = rawLine.trim()
            if (t.isEmpty()) {
                if (!lastWasBlank) {
                    out.append("\n\n")
                    lastWasBlank = true
                }
            } else {
                if (!lastWasBlank && out.isNotEmpty()) out.append('\n')
                out.append(t)
                lastWasBlank = false
            }
        }
        return out.toString().trim()
    }

    private fun escapeHtml(s: String): String =
        s.replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")

    private fun isImageFileName(lower: String): Boolean =
        lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png") ||
            lower.endsWith(".webp") || lower.endsWith(".gif")

    private fun imageMime(name: String): String {
        val lower = name.lowercase()
        return when {
            lower.endsWith(".png") -> "image/png"
            lower.endsWith(".gif") -> "image/gif"
            lower.endsWith(".webp") -> "image/webp"
            else -> "image/jpeg"
        }
    }

    private fun naturalCompare(a: String, b: String): Int {
        val re = Regex("""(\d+|\D+)""")
        val ta = re.findAll(a).map { it.value }.toList()
        val tb = re.findAll(b).map { it.value }.toList()
        for (i in 0 until minOf(ta.size, tb.size)) {
            val na = ta[i].toLongOrNull()
            val nb = tb[i].toLongOrNull()
            val cmp = if (na != null && nb != null) na.compareTo(nb) else ta[i].compareTo(tb[i], ignoreCase = true)
            if (cmp != 0) return cmp
        }
        return ta.size.compareTo(tb.size)
    }

    private fun readUInt16(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xFF) shl 8) or (data[offset + 1].toInt() and 0xFF)

    private fun readUInt32(data: ByteArray, offset: Int): Long =
        ((data[offset].toLong() and 0xFF) shl 24) or
            ((data[offset + 1].toLong() and 0xFF) shl 16) or
            ((data[offset + 2].toLong() and 0xFF) shl 8) or
            (data[offset + 3].toLong() and 0xFF)
}
