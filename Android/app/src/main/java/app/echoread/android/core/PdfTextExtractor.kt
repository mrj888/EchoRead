package app.echoread.android.core

import android.content.Context
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Normalized (0f..1f) glyph bounding box on a rendered PDF page.
 */
data class PdfGlyphBox(
    val text: String,
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float
)

data class PdfPageLayout(
    val fullText: String,
    val glyphs: List<PdfGlyphBox>
)

/**
 * Low-memory, 100% offline PDF text & coordinate extractor backed by `pdfbox-android` (Apache-2.0).
 * Uses `MemoryUsageSetting.setupTempFileOnly()` and caches a single open handle per book
 * so even 500+ page academic PDFs never exhaust Android's Java heap.
 */
object PdfTextExtractor {
    private val initialized = AtomicBoolean(false)
    private val pageCache = ConcurrentHashMap<String, String>()
    private val layoutCache = ConcurrentHashMap<String, PdfPageLayout>()
    private val docMutex = Mutex()
    private var cachedPath: String? = null
    private var cachedModTime: Long = -1L
    private var cachedDoc: PDDocument? = null

    private fun ensureInit(context: Context) {
        if (initialized.compareAndSet(false, true)) {
            PDFBoxResourceLoader.init(context.applicationContext)
        }
    }

    private fun openDocumentLocked(context: Context, file: File): PDDocument {
        val mod = file.lastModified()
        if (cachedDoc != null && cachedPath == file.absolutePath && cachedModTime == mod) {
            return cachedDoc!!
        }
        runCatching { cachedDoc?.close() }
        cachedDoc = null
        ensureInit(context)
        val tempDir = File(context.cacheDir, "pdfbox_tmp").also { it.mkdirs() }
        val memSetting = MemoryUsageSetting.setupTempFileOnly().setTempDir(tempDir)
        val doc = PDDocument.load(file, memSetting)
        cachedDoc = doc
        cachedPath = file.absolutePath
        cachedModTime = mod
        return doc
    }

    fun closeCachedDocument() {
        runCatching { cachedDoc?.close() }
        cachedDoc = null
        cachedPath = null
        cachedModTime = -1L
    }

    suspend fun extractPageLayout(context: Context, file: File, pageIndex: Int): PdfPageLayout =
        withContext(Dispatchers.IO) {
            val cacheKey = "${file.absolutePath}#${file.lastModified()}#$pageIndex"
            layoutCache[cacheKey]?.let { return@withContext it }
            docMutex.withLock {
                layoutCache[cacheKey]?.let { return@withLock it }
                runCatching {
                    val doc = openDocumentLocked(context, file)
                    val oneBased = pageIndex + 1
                    if (oneBased !in 1..doc.numberOfPages) return@runCatching PdfPageLayout("", emptyList())
                    val page = doc.getPage(pageIndex)
                    val box = page.cropBox ?: page.mediaBox
                    val pageW = box.width.coerceAtLeast(1f)
                    val pageH = box.height.coerceAtLeast(1f)
                    val glyphs = ArrayList<PdfGlyphBox>()
                    val headerCutoff = pageH * 0.06f
                    val footerCutoff = pageH * 0.935f
                    val speechTextBuf = StringBuilder()
                    val stripper = object : PDFTextStripper() {
                        init {
                            startPage = oneBased
                            endPage = oneBased
                            sortByPosition = true
                        }

                        override fun writeString(text: String?, textPositions: MutableList<TextPosition>?) {
                            if (textPositions != null) {
                                var lineInBody = false
                                val lineBuf = StringBuilder()
                                for (tp in textPositions) {
                                    val ch = tp.unicode ?: continue
                                    if (ch.isEmpty()) continue
                                    val y = tp.yDirAdj
                                    if (y in headerCutoff..footerCutoff) {
                                        lineInBody = true
                                        lineBuf.append(ch)
                                    }
                                    if (ch.isBlank()) continue
                                    val l = (tp.xDirAdj / pageW).coerceIn(0f, 1f)
                                    val r = ((tp.xDirAdj + tp.widthDirAdj.coerceAtLeast(4f)) / pageW).coerceIn(0f, 1f)
                                    val b = (y / pageH).coerceIn(0f, 1f)
                                    val t = ((y - tp.heightDir.coerceAtLeast(6f)) / pageH).coerceIn(0f, 1f)
                                    glyphs.add(PdfGlyphBox(ch, l, t, r, b))
                                }
                                if (lineInBody && lineBuf.isNotBlank()) {
                                    speechTextBuf.append(lineBuf.toString().trim()).append('\n')
                                }
                            }
                            super.writeString(text, textPositions)
                        }
                    }
                    // Run stripper to populate both glyphs and margin-filtered speechTextBuf
                    val rawFallback = stripper.getText(doc)
                    val cleaned = (if (speechTextBuf.isNotBlank()) speechTextBuf.toString() else rawFallback)
                        .replace("\r\n", "\n")
                        .replace(Regex("[ \t]+"), " ")
                        .replace(Regex("\n{3,}"), "\n\n")
                        .trim()
                    val layout = PdfPageLayout(cleaned, glyphs)
                    pageCache[cacheKey] = cleaned
                    layoutCache[cacheKey] = layout
                    layout
                }.getOrDefault(PdfPageLayout("", emptyList()))
            }
        }

    suspend fun extractPageText(context: Context, file: File, pageIndex: Int): String =
        withContext(Dispatchers.IO) {
            val cacheKey = "${file.absolutePath}#${file.lastModified()}#$pageIndex"
            pageCache[cacheKey]?.let { return@withContext it }
            extractPageLayout(context, file, pageIndex).fullText
        }

    suspend fun searchAllPages(
        context: Context,
        file: File,
        query: String,
        maxHits: Int = 60
    ): List<Triple<Int, String, String>> = withContext(Dispatchers.IO) {
        val needle = query.trim()
        if (needle.isEmpty()) return@withContext emptyList()
        val hits = ArrayList<Triple<Int, String, String>>()
        docMutex.withLock {
            runCatching {
                val doc = openDocumentLocked(context, file)
                val stripper = PDFTextStripper()
                for (oneBased in 1..doc.numberOfPages) {
                    if (hits.size >= maxHits) break
                    val cacheKey = "${file.absolutePath}#${file.lastModified()}#${oneBased - 1}"
                    val text = pageCache[cacheKey] ?: run {
                        stripper.startPage = oneBased
                        stripper.endPage = oneBased
                        stripper.getText(doc)
                            .replace("\r\n", "\n")
                            .replace(Regex("\\s+"), " ")
                            .trim()
                            .also { pageCache[cacheKey] = it }
                    }
                    var from = 0
                    while (hits.size < maxHits) {
                        val idx = text.indexOf(needle, from, ignoreCase = true)
                        if (idx < 0) break
                        val s = (idx - 16).coerceAtLeast(0)
                        val e = (idx + needle.length + 28).coerceAtMost(text.length)
                        hits.add(Triple(oneBased - 1, L10n.t("第 $oneBased 页", "Page $oneBased"), text.substring(s, e)))
                        from = idx + needle.length
                    }
                }
            }
        }
        hits
    }
}
