package app.echoread.android.core

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.text.Html
import java.io.File
import java.io.FileOutputStream
import java.nio.charset.Charset
import java.util.zip.ZipFile

/**
 * Pure local offline parser for EPUB, TXT, and PDF files on Android.
 */
object BookParser {

    private val chapterHeadingRegex = Regex(
        """^\s*(第[零一二三四五六七八九十百千万0-9]+[章节回卷部篇讲节](?:[\s:：、\-·—].*)?|Chapter\s+\d+.*|CHAPTER\s+\d+.*|序言|前言|引言|楔子|尾声|后记|番外.*)\s*$"""
    )

    fun parseBook(file: File, format: String, fallbackTitle: String): ParsedBook {
        return when (format.lowercase()) {
            "epub" -> parseEpub(file, fallbackTitle)
            "txt" -> parseTxt(file, fallbackTitle)
            "pdf" -> parsePdfMeta(file, fallbackTitle)
            else -> parseTxt(file, fallbackTitle)
        }
    }

    fun extractCover(file: File, format: String, destCoverFile: File): Boolean {
        return try {
            when (format.lowercase()) {
                "epub" -> extractEpubCover(file, destCoverFile)
                "pdf" -> extractPdfCover(file, destCoverFile)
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

            // Parse manifest id -> href
            val manifest = LinkedHashMap<String, String>()
            val itemRegex = Regex("""<item\b([^>]+)/?>""", RegexOption.IGNORE_CASE)
            for (m in itemRegex.findAll(opfXml)) {
                val attrs = m.groupValues[1]
                val id = extractAttr(attrs, "id") ?: continue
                val href = extractAttr(attrs, "href") ?: continue
                manifest[id] = resolveRelative(opfDir, href)
            }

            // Parse optional NCX titles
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

            // Parse spine order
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
                        plainText = plain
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
                (lower.contains("cover") && (lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png") || lower.endsWith(".webp")))
            } ?: entries.firstOrNull {
                val lower = it.name.lowercase()
                lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png")
            } ?: return false

            destCoverFile.parentFile?.mkdirs()
            zip.getInputStream(coverEntry).use { input ->
                FileOutputStream(destCoverFile).use { out ->
                    input.copyTo(out)
                }
            }
            return destCoverFile.exists() && destCoverFile.length() > 0
        }
    }

    // ==================== TXT ====================

    private fun parseTxt(file: File, fallbackTitle: String): ParsedBook {
        val bytes = file.readBytes()
        val text = decodeBestCharset(bytes).replace("\r\n", "\n").replace("\r", "\n")
        val lines = text.split("\n")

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
                chapters.add(
                    BookChapter(
                        index = chapters.size,
                        title = currentTitle,
                        htmlBody = html,
                        plainText = paragraphs.joinToString("\n")
                    )
                )
            }
            buffer.clear()
        }

        for (line in lines) {
            val trimmed = line.trim()
            val isHeading = trimmed.length in 1..40 &&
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
        return ParsedBook("txt", fallbackTitle, "未知作者", chapters)
    }

    private fun decodeBestCharset(bytes: ByteArray): String {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) {
            return String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
        }
        val utf8 = String(bytes, Charsets.UTF_8)
        if (!utf8.contains('\uFFFD')) return utf8
        return try {
            String(bytes, Charset.forName("GB18030"))
        } catch (_: Exception) {
            utf8
        }
    }

    // ==================== PDF ====================

    private fun parsePdfMeta(file: File, fallbackTitle: String): ParsedBook {
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        val pageCount = pfd.use {
            PdfRenderer(it).use { renderer -> renderer.pageCount }
        }
        return ParsedBook(
            format = "pdf",
            title = fallbackTitle,
            author = "PDF 文档",
            chapters = emptyList(),
            pdfPageCount = pageCount
        )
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
                    val canvas = Canvas(bitmap)
                    canvas.drawColor(Color.WHITE)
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

    private fun readZipText(zip: ZipFile, path: String): String? {
        val entry = zip.getEntry(path)
            ?: zip.getEntry(java.net.URLDecoder.decode(path, "UTF-8"))
            ?: return null
        return zip.getInputStream(entry).bufferedReader(Charsets.UTF_8).readText()
    }

    private fun extractAttr(attrs: String, name: String): String? {
        val re = Regex("""\b$name\s*=\s*["']([^"']+)["']""", RegexOption.IGNORE_CASE)
        return re.find(attrs)?.groupValues?.getOrNull(1)
    }

    private fun resolveRelative(dir: String, href: String): String {
        val cleanHref = href.substringBefore('#')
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

    private fun stripHtml(s: String): String {
        return s.replace(Regex("""<[^>]+>"""), "")
            .replace("&nbsp;", " ")
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
    }

    private fun htmlToPlainText(html: String): String {
        val withNewlines = html
            .replace(Regex("""</(p|div|h[1-6]|li|blockquote|br)\s*>""", RegexOption.IGNORE_CASE), "\n")
            .replace(Regex("""<br\s*/?>""", RegexOption.IGNORE_CASE), "\n")
        val decoded = try {
            Html.fromHtml(withNewlines, Html.FROM_HTML_MODE_LEGACY).toString()
        } catch (_: Throwable) {
            stripHtml(withNewlines)
        }
        return decoded.lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
    }

    private fun escapeHtml(s: String): String =
        s.replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")
}
