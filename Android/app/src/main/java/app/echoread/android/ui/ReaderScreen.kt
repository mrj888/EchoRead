package app.echoread.android.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.LruCache
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.content.FileProvider
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.Canvas as ComposeCanvas
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlin.math.hypot
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.echoread.android.core.*
import app.echoread.android.speech.CustomTTSClient
import app.echoread.android.speech.MiliTtsEngine
import app.echoread.android.speech.ReaderSpeechController
import app.echoread.android.speech.SpeechPlayState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

private enum class DrawerTab { PROGRESS, THEME, TYPOGRAPHY }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReaderScreen(
    book: BookRecord,
    bookFile: File,
    manifest: LibraryDataManifest,
    speech: ReaderSpeechController,
    onUpdateBook: (BookRecord) -> Unit,
    onUpdateSettings: (ReaderSettings) -> Unit,
    onAddHighlight: (HighlightRecord) -> Unit,
    onDeleteHighlight: (HighlightRecord) -> Unit,
    onToggleBookmark: (BookmarkRecord) -> Unit,
    onDeleteBookmark: (BookmarkRecord) -> Unit,
    onToggleChromeFullscreen: (Boolean) -> Unit,
    onClose: () -> Unit
) {
    val context = LocalContext.current
    val clipboardManager = LocalClipboardManager.current
    val settings = manifest.settings
    val theme = ReaderTheme.fromKey(settings.theme)
    val fontFamily = ReaderFontFamily.fromKey(settings.fontFamily)
    val speechState by speech.uiState.collectAsState()
    val availableVoices by speech.availableVoices.collectAsState()

    var parsedBook by remember(book.id) { mutableStateOf<ParsedBook?>(null) }
    var chapterIndex by remember(book.id) { mutableIntStateOf(book.currentChapterIndex) }
    var scrollFraction by remember(book.id) { mutableDoubleStateOf(book.currentScrollOffset) }
    var shouldRestoreScroll by remember(book.id) { mutableStateOf(book.currentScrollOffset > 0.005) }
    var pdfPageIndex by remember(book.id) { mutableIntStateOf(book.currentPDFPage) }
    var showChrome by remember { mutableStateOf(true) }
    var activeDrawer by remember { mutableStateOf<DrawerTab?>(null) }
    var showTocSheet by remember { mutableStateOf(false) }
    var tocTab by remember { mutableIntStateOf(0) } // 0 = 目录, 1 = 书签
    var showNotesSheet by remember { mutableStateOf(false) }
    var showSearchSheet by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var pdfSearchResults by remember { mutableStateOf<List<Triple<Int, String, String>>>(emptyList()) }
    var pdfStatusHint by remember { mutableStateOf<String?>(null) }
    var showPdfTextSheet by remember { mutableStateOf(false) }
    var pdfSheetText by remember { mutableStateOf("") }
    var spokenLocationIndex by remember { mutableIntStateOf(if (book.format == "pdf") book.currentPDFPage else book.currentChapterIndex) }
    var webScrolledAway by remember { mutableStateOf(false) }
    var showSpeechThemeDialog by remember { mutableStateOf(false) }
    var pdfSelectionAnchorY by remember { mutableStateOf<Float?>(null) }
    var pdfSelectionBottomY by remember { mutableStateOf<Float?>(null) }
    var pdfSelectionPageText by remember { mutableStateOf("") }
    var selectionCharOffset by remember { mutableStateOf<Int?>(null) }
    var selectionTotalChars by remember { mutableStateOf<Int?>(null) }
    var selectionContextSentence by remember { mutableStateOf("") }
    var pdfSelectionTriggerClear by remember { mutableIntStateOf(0) }
    val readerScope = rememberCoroutineScope()
    var shareCardHighlight by remember { mutableStateOf<HighlightRecord?>(null) }
    var showVoiceMenu by remember { mutableStateOf(false) }
    var showSleepMenu by remember { mutableStateOf(false) }
    var selectedText by remember { mutableStateOf("") }
    var showNoteDialog by remember { mutableStateOf(false) }
    var draftNote by remember { mutableStateOf("") }
    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var webPageLoaded by remember { mutableStateOf(false) }

    val bookHighlights = remember(manifest.highlights, book.id) {
        manifest.highlights.filter { it.bookId == book.id }
    }
    val bookBookmarks = remember(manifest.bookmarks, book.id) {
        manifest.bookmarks.filter { it.bookId == book.id }
    }
    val isCurrentBookmarked = remember(bookBookmarks, chapterIndex, pdfPageIndex, book.format) {
        bookBookmarks.any {
            it.chapterIndex == chapterIndex && (book.format != "pdf" || it.pdfPage == pdfPageIndex)
        }
    }

    LaunchedEffect(showChrome) {
        onToggleChromeFullscreen(!showChrome)
        if (!showChrome) activeDrawer = null
    }

    LaunchedEffect(book.id) {
        val parsed = withContext(Dispatchers.IO) {
            BookParser.parseBook(bookFile, book.format, book.title)
        }
        parsedBook = parsed
        if (book.format == "pdf") {
            pdfPageIndex = book.currentPDFPage.coerceIn(0, (parsed.pdfPageCount - 1).coerceAtLeast(0))
        } else {
            chapterIndex = book.currentChapterIndex.coerceIn(0, (parsed.chapters.size - 1).coerceAtLeast(0))
        }
    }

    val latestBook by rememberUpdatedState(book)

    // Track reading time every 15s
    LaunchedEffect(book.id) {
        while (true) {
            delay(15_000)
            val curBook = latestBook
            onUpdateBook(
                curBook.copy(
                    readingSeconds = curBook.readingSeconds + 15,
                    lastOpenedAt = System.currentTimeMillis()
                )
            )
        }
    }

    // Persist chapter/page progress
    fun persistCurrentProgress(spokenSentIdx: Int? = null) {
        val p = parsedBook ?: return
        val curBook = latestBook
        val total = if (curBook.format == "pdf") p.pdfPageCount.coerceAtLeast(1) else p.chapters.size.coerceAtLeast(1)
        val cur = if (curBook.format == "pdf") pdfPageIndex else chapterIndex
        val frac = if (curBook.format == "pdf") {
            ((cur + 1).toDouble() / total.toDouble()).coerceIn(0.0, 1.0)
        } else {
            ((cur.toDouble() + scrollFraction.coerceIn(0.0, 1.0)) / total.toDouble()).coerceIn(0.0, 1.0)
        }
        onUpdateBook(
            curBook.copy(
                currentChapterIndex = chapterIndex,
                currentScrollOffset = scrollFraction.coerceIn(0.0, 1.0),
                currentPDFPage = pdfPageIndex,
                totalChapters = total,
                progressFraction = frac,
                lastSpokenChapterIndex = if (spokenSentIdx != null) chapterIndex else curBook.lastSpokenChapterIndex,
                lastSpokenSentenceIndex = spokenSentIdx ?: curBook.lastSpokenSentenceIndex,
                lastOpenedAt = System.currentTimeMillis()
            )
        )
    }

    LaunchedEffect(chapterIndex, pdfPageIndex, parsedBook) {
        if (parsedBook != null) persistCurrentProgress()
    }

    var lastSpokenPersistAtMs by remember { mutableStateOf(0L) }
    var latestSpokenIdx by remember { mutableStateOf(book.lastSpokenSentenceIndex) }

    // Wire speech callbacks (节流落盘：听书期间每 15 秒写一次盘，切章/暂停/退出立即落盘，避免每句触发整屏重组与磁盘 I/O)
    DisposableEffect(parsedBook, chapterIndex, pdfPageIndex, book.format) {
        speech.nowPlayingBookTitle = book.title
        speech.nowPlayingChapterTitle = if (book.format == "pdf") {
            L10n.t("第 ${pdfPageIndex + 1} 页", "Page ${pdfPageIndex + 1}")
        } else {
            parsedBook?.chapters?.getOrNull(chapterIndex)?.title ?: book.title
        }
        speech.onSentenceChanged = { idx ->
            latestSpokenIdx = idx
            val now = System.currentTimeMillis()
            if (now - lastSpokenPersistAtMs >= 15_000L) {
                lastSpokenPersistAtMs = now
                persistCurrentProgress(spokenSentIdx = idx)
            }
        }
        speech.onChapterFinished = {
            if (book.format == "pdf") {
                val totalPages = parsedBook?.pdfPageCount ?: 0
                if (pdfPageIndex + 1 < totalPages) {
                    val nextPage = pdfPageIndex + 1
                    pdfPageIndex = nextPage
                    spokenLocationIndex = nextPage
                    readerScope.launch {
                        val nextText = PdfTextExtractor.extractPageText(context, bookFile, nextPage)
                        if (nextText.isNotBlank()) {
                            speech.nowPlayingChapterTitle = L10n.t("第 ${nextPage + 1} 页", "Page ${nextPage + 1}")
                            speech.start(nextText)
                        } else {
                            speech.stop()
                        }
                    }
                } else {
                    speech.stop()
                }
            } else {
                val chapters = parsedBook?.chapters.orEmpty()
                if (chapterIndex + 1 < chapters.size) {
                    chapterIndex += 1
                    spokenLocationIndex = chapterIndex
                    val nextChap = chapters[chapterIndex]
                    speech.nowPlayingChapterTitle = nextChap.title
                    speech.start(nextChap.plainText)
                } else {
                    speech.stop()
                }
            }
        }
        onDispose {
            persistCurrentProgress(spokenSentIdx = latestSpokenIdx)
        }
    }

    // Sync WebView Spotlight highlight whenever spoken sentence changes
    LaunchedEffect(speechState.currentSentence, webPageLoaded, settings.speechSpotlightMode) {
        if (webPageLoaded && book.format != "pdf") {
            val escaped = escapeJsString(speechState.currentSentence)
            val spot = if (settings.speechSpotlightMode) "true" else "false"
            webViewRef?.evaluateJavascript("window.__echoHighlightSpoken('$escaped', $spot);", null)
        }
    }

    val isSpeechBarVisible = speechState.state != SpeechPlayState.IDLE || speechState.errorMessage != null
    val currentChapter = parsedBook?.chapters?.getOrNull(chapterIndex)
    val totalCount = if (book.format == "pdf") (parsedBook?.pdfPageCount ?: 1) else (parsedBook?.chapters?.size ?: 1)
    val progressPct = (((if (book.format == "pdf") pdfPageIndex else chapterIndex) + 1) * 100 / totalCount.coerceAtLeast(1)).coerceIn(0, 100)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(theme.bgColor)
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Top bar (hides cleanly in 1-tap fullscreen)
            AnimatedVisibility(visible = showChrome) {
                Surface(color = theme.sideColor.copy(alpha = 0.96f)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .statusBarsPadding()
                            .padding(horizontal = 8.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(onClick = {
                            speech.stop()
                            onClose()
                        }) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = L10n.t("返回", "Back"), tint = theme.textColor)
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = book.title,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = theme.textColor,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = if (book.format == "pdf") L10n.t("第 ${pdfPageIndex + 1} / $totalCount 页", "Page ${pdfPageIndex + 1} / $totalCount")
                                else (currentChapter?.title ?: ""),
                                fontSize = 11.sp,
                                color = theme.textColor.copy(alpha = 0.6f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (isSpeechBarVisible) {
                            IconButton(onClick = { showSpeechThemeDialog = true }) {
                                Icon(Icons.Default.WbSunny, contentDescription = L10n.t("主题与排版", "Theme & Layout"), tint = theme.textColor)
                            }
                        }
                        if (book.format == "pdf") {
                            IconButton(onClick = {
                                readerScope.launch {
                                    pdfSheetText = PdfTextExtractor.extractPageText(context, bookFile, pdfPageIndex)
                                    showPdfTextSheet = true
                                }
                            }) {
                                Icon(Icons.AutoMirrored.Filled.Article, contentDescription = L10n.t("本页文字", "Page Text"), tint = theme.textColor)
                            }
                        }
                        if (book.format != "cbz" && book.format != "cbr") {
                            IconButton(onClick = { showSearchSheet = true }) {
                                Icon(Icons.Default.Search, contentDescription = L10n.t("全书搜索", "Search Book"), tint = theme.textColor)
                            }
                        }
                        IconButton(onClick = {
                            val excerpt = if (book.format == "pdf") {
                                L10n.t("PDF 第 ${pdfPageIndex + 1} 页", "PDF Page ${pdfPageIndex + 1}")
                            } else {
                                currentChapter?.plainText?.take(48).orEmpty()
                            }
                            onToggleBookmark(
                                BookmarkRecord(
                                    bookId = book.id,
                                    chapterIndex = chapterIndex,
                                    chapterTitle = currentChapter?.title ?: L10n.t("第 ${chapterIndex + 1} 章", "Chapter ${chapterIndex + 1}"),
                                    excerpt = excerpt,
                                    pdfPage = pdfPageIndex
                                )
                            )
                        }) {
                            Icon(
                                if (isCurrentBookmarked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                                contentDescription = L10n.t("书签", "Bookmark"),
                                tint = if (isCurrentBookmarked) theme.detailColor else theme.textColor
                            )
                        }
                    }
                }
            }

            // Main Reader Canvas
            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                if (parsedBook == null) {
                    CircularProgressIndicator(
                        color = theme.accentColor,
                        modifier = Modifier.align(Alignment.Center)
                    )
                } else if (book.format == "pdf") {
                    PdfPageViewer(
                        file = bookFile,
                        pageCount = parsedBook?.pdfPageCount?.coerceAtLeast(1) ?: 1,
                        pageIndex = pdfPageIndex,
                        theme = theme,
                        turnMode = ReaderTurnMode.fromKey(settings.turnMode),
                        clearSelectionToken = pdfSelectionTriggerClear,
                        onPageChanged = { newPage -> pdfPageIndex = newPage },
                        onTapCenter = {
                            if (selectedText.isNotBlank()) {
                                selectedText = ""
                                pdfSelectionAnchorY = null
                                pdfSelectionBottomY = null
                                selectionCharOffset = null
                                selectionTotalChars = null
                                selectionContextSentence = ""
                                pdfSelectionTriggerClear++
                            } else {
                                showChrome = !showChrome
                            }
                        },
                        onTextSelected = { text, topPx, bottomPx, fullPageText, charOff, totalCh, ctxSent ->
                            selectedText = text
                            pdfSelectionAnchorY = topPx
                            pdfSelectionBottomY = bottomPx
                            pdfSelectionPageText = fullPageText
                            selectionCharOffset = charOff
                            selectionTotalChars = totalCh
                            selectionContextSentence = ctxSent
                        }
                    )
                } else if (book.format == "cbz" || book.format == "cbr") {
                    ComicCanvasViewer(
                        chapters = parsedBook?.chapters.orEmpty(),
                        pageIndex = chapterIndex,
                        onPageChanged = { newPage -> chapterIndex = newPage },
                        onTapCenter = { showChrome = !showChrome }
                    )
                } else if (currentChapter != null) {
                    val totalChapters = parsedBook?.chapters?.size ?: 0
                    val hasPrevChapter = chapterIndex > 0
                    val hasNextChapter = chapterIndex + 1 < totalChapters
                    val htmlDoc = remember(
                        currentChapter.index,
                        hasPrevChapter,
                        hasNextChapter,
                        theme.key,
                        fontFamily.key,
                        settings.fontWeight,
                        settings.fontSize,
                        settings.lineHeight,
                        settings.horizontalPadding,
                        settings.paragraphSpacing,
                        settings.firstLineIndent,
                        settings.turnMode,
                        settings.highlightStyle,
                        settings.speechSpotlightMode
                    ) {
                        buildReaderHtml(
                            bodyHtml = currentChapter.htmlBody,
                            theme = theme,
                            fontFamily = fontFamily,
                            settings = settings,
                            hasPrevChapter = hasPrevChapter,
                            hasNextChapter = hasNextChapter
                        )
                    }
                    EpubWebView(
                        html = htmlDoc,
                        onWebViewReady = { webViewRef = it },
                        onPageFinished = {
                            webPageLoaded = true
                            if (shouldRestoreScroll && scrollFraction > 0.005) {
                                shouldRestoreScroll = false
                                val targetFrac = scrollFraction.coerceIn(0.0, 1.0)
                                webViewRef?.evaluateJavascript("window.__echoRestoreScroll($targetFrac);", null)
                            }
                            if (speechState.currentSentence.isNotEmpty()) {
                                val escaped = escapeJsString(speechState.currentSentence)
                                val spot = if (settings.speechSpotlightMode) "true" else "false"
                                webViewRef?.evaluateJavascript("window.__echoHighlightSpoken('$escaped', $spot);", null)
                            }
                        },
                        onToggleChrome = { showChrome = !showChrome },
                        onSelectionChanged = { selectedText = it },
                        onSelectionRectChanged = { text, topPx, bottomPx, charOff, totalCh, ctxSent ->
                            selectedText = text
                            pdfSelectionAnchorY = topPx
                            pdfSelectionBottomY = bottomPx
                            selectionCharOffset = charOff
                            selectionTotalChars = totalCh
                            selectionContextSentence = ctxSent
                        },
                        onScrollFractionChanged = { frac ->
                            scrollFraction = frac
                            persistCurrentProgress()
                        },
                        onChapterBoundary = { forward ->
                            val chapters = parsedBook?.chapters.orEmpty()
                            if (forward && chapterIndex + 1 < chapters.size) {
                                scrollFraction = 0.0
                                shouldRestoreScroll = false
                                chapterIndex += 1
                            } else if (!forward && chapterIndex > 0) {
                                scrollFraction = 1.0
                                shouldRestoreScroll = true
                                chapterIndex -= 1
                            }
                        },
                        onScrolledAwayFromSpoken = { away ->
                            webScrolledAway = away
                        },
                        onLinkClick = { rawHref ->
                            val chapters = parsedBook?.chapters.orEmpty()
                            val curPath = currentChapter.resourcePath
                            val targetIdx = resolveEpubLinkChapterIndex(rawHref, curPath, chapters)
                            if (targetIdx != null && targetIdx in chapters.indices) {
                                scrollFraction = 0.0
                                shouldRestoreScroll = false
                                chapterIndex = targetIdx
                            }
                        }
                    )
                }

                // Compact Dark Selection Action Bar (anchored directly above/below selection with zero overlap!)
                if (selectedText.isNotBlank()) {
                    val density = LocalDensity.current
                    var containerHeightPx by remember { mutableIntStateOf(0) }
                    val menuOffsetModifier = if (pdfSelectionAnchorY != null && pdfSelectionBottomY != null) {
                        val topPx = pdfSelectionAnchorY!!
                        val bottomPx = pdfSelectionBottomY!!
                        val menuH = with(density) { 46.dp.toPx() }
                        val gap = with(density) { 12.dp.toPx() }
                        val minY = with(density) { 12.dp.toPx() }
                        val maxY = (containerHeightPx.toFloat() - menuH - minY).coerceAtLeast(minY)
                        val placeAbove = topPx - menuH - gap >= minY
                        val targetY = (if (placeAbove) topPx - menuH - gap else bottomPx + gap).coerceIn(minY, maxY)
                        Modifier
                            .align(Alignment.TopCenter)
                            .offset { IntOffset(0, targetY.roundToInt()) }
                            .padding(horizontal = 12.dp)
                    } else {
                        Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = 16.dp, start = 16.dp, end = 16.dp)
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .onSizeChanged { containerHeightPx = it.height }
                    ) {
                        Surface(
                            color = Color(0xF52B2B2E),
                            shape = RoundedCornerShape(14.dp),
                            shadowElevation = 10.dp,
                            modifier = menuOffsetModifier
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 9.dp),
                                horizontalArrangement = Arrangement.spacedBy(14.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                SelectionActionChip(L10n.t("划线", "Highlight")) {
                                    onAddHighlight(
                                        HighlightRecord(
                                            bookId = book.id,
                                            chapterIndex = if (book.format == "pdf") pdfPageIndex else chapterIndex,
                                            chapterTitle = if (book.format == "pdf") L10n.t("第 ${pdfPageIndex + 1} 页", "Page ${pdfPageIndex + 1}") else (currentChapter?.title ?: ""),
                                            quote = selectedText,
                                            color = HighlightColor.YELLOW.key
                                        )
                                    )
                                    selectedText = ""
                                    pdfSelectionAnchorY = null
                                    pdfSelectionBottomY = null
                                    selectionCharOffset = null
                                    selectionTotalChars = null
                                    selectionContextSentence = ""
                                    pdfSelectionTriggerClear++
                                    webViewRef?.evaluateJavascript("window.getSelection() && window.getSelection().removeAllRanges();", null)
                                }
                                SelectionActionChip(L10n.t("写想法", "Note")) {
                                    draftNote = ""
                                    showNoteDialog = true
                                }
                                SelectionActionChip(L10n.t("复制", "Copy")) {
                                    clipboardManager.setText(AnnotatedString(selectedText))
                                    pdfStatusHint = L10n.t("已复制选中文字", "Copied selection")
                                    selectedText = ""
                                    pdfSelectionAnchorY = null
                                    pdfSelectionBottomY = null
                                    selectionCharOffset = null
                                    selectionTotalChars = null
                                    selectionContextSentence = ""
                                    pdfSelectionTriggerClear++
                                    webViewRef?.evaluateJavascript("window.getSelection() && window.getSelection().removeAllRanges();", null)
                                }
                                SelectionActionChip(L10n.t("从这里听", "Read Here")) {
                                    val snippet = selectedText
                                    val charOff = selectionCharOffset
                                    val totalCh = selectionTotalChars
                                    val ctxSent = selectionContextSentence
                                    selectedText = ""
                                    pdfSelectionAnchorY = null
                                    pdfSelectionBottomY = null
                                    selectionCharOffset = null
                                    selectionTotalChars = null
                                    selectionContextSentence = ""
                                    pdfSelectionTriggerClear++
                                    webViewRef?.evaluateJavascript("window.getSelection() && window.getSelection().removeAllRanges();", null)
                                    if (book.format == "pdf") {
                                        speech.nowPlayingBookTitle = book.title
                                        speech.nowPlayingChapterTitle = L10n.t("第 ${pdfPageIndex + 1} 页", "Page ${pdfPageIndex + 1}")
                                        spokenLocationIndex = pdfPageIndex
                                        speech.start(
                                            text = pdfSelectionPageText.ifBlank { snippet },
                                            startingAtSnippet = snippet,
                                            startingCharOffset = charOff,
                                            startingTotalChars = totalCh,
                                            startingContext = ctxSent.ifBlank { null }
                                        )
                                    } else {
                                        currentChapter?.let {
                                            speech.nowPlayingBookTitle = book.title
                                            speech.nowPlayingChapterTitle = it.title
                                            spokenLocationIndex = chapterIndex
                                            speech.start(
                                                text = it.plainText,
                                                startingAtSnippet = snippet,
                                                startingCharOffset = charOff,
                                                startingTotalChars = totalCh,
                                                startingContext = ctxSent.ifBlank { null }
                                            )
                                        }
                                    }
                                }
                                SelectionActionChip(L10n.t("取消", "Cancel")) {
                                    selectedText = ""
                                    pdfSelectionAnchorY = null
                                    pdfSelectionBottomY = null
                                    selectionCharOffset = null
                                    selectionTotalChars = null
                                    selectionContextSentence = ""
                                    pdfSelectionTriggerClear++
                                    webViewRef?.evaluateJavascript("window.getSelection() && window.getSelection().removeAllRanges();", null)
                                }
                            }
                        }
                    }
                }

                // Floating circular "听" button (enabled for reflowable books & PDF via offline pdfbox-android; hidden for pure-image comics)
                if (showChrome && !isSpeechBarVisible && activeDrawer == null && book.format != "cbz" && book.format != "cbr") {
                    Surface(
                        onClick = {
                            activeDrawer = null
                            pdfStatusHint = null
                            if (book.format == "pdf") {
                                readerScope.launch {
                                    val text = PdfTextExtractor.extractPageText(context, bookFile, pdfPageIndex)
                                    if (text.isBlank()) {
                                        pdfStatusHint = L10n.t("当前 PDF 页无可提取文字（可能是扫描版图片）", "No selectable text on this PDF page (likely scanned image)")
                                    } else {
                                        val resume = if (book.lastSpokenChapterIndex == pdfPageIndex && book.lastSpokenSentenceIndex > 0) {
                                            book.lastSpokenSentenceIndex
                                        } else null
                                        speech.nowPlayingBookTitle = book.title
                                        speech.nowPlayingChapterTitle = L10n.t("第 ${pdfPageIndex + 1} 页", "Page ${pdfPageIndex + 1}")
                                        spokenLocationIndex = pdfPageIndex
                                        speech.start(text, startingAtIndex = resume)
                                    }
                                }
                            } else {
                                currentChapter?.let {
                                    val resume = if (book.lastSpokenChapterIndex == chapterIndex && book.lastSpokenSentenceIndex > 0) {
                                        book.lastSpokenSentenceIndex
                                    } else null
                                    speech.nowPlayingBookTitle = book.title
                                    speech.nowPlayingChapterTitle = it.title
                                    spokenLocationIndex = chapterIndex
                                    speech.start(it.plainText, startingAtIndex = resume)
                                }
                            }
                        },
                        shape = CircleShape,
                        color = Color(0xE62E2E32),
                        shadowElevation = 6.dp,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(end = 18.dp, bottom = 14.dp)
                            .size(46.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Text(L10n.t("听", "TTS"), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = if (L10n.isEnglish) 12.sp else 16.sp)
                        }
                    }
                }

                pdfStatusHint?.let { msg ->
                    Surface(
                        color = Color(0xE62E2E32),
                        shape = RoundedCornerShape(10.dp),
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = 18.dp, start = 20.dp, end = 20.dp)
                            .clickable { pdfStatusHint = null }
                    ) {
                        Text(
                            text = msg,
                            color = Color.White,
                            fontSize = 12.sp,
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp)
                        )
                    }
                }
            }

            // Dedicated floating "回到朗读处" pill (works across PDF pages, EPUB chapters, AND within the same EPUB chapter)
            val currentLoc = if (book.format == "pdf") pdfPageIndex else chapterIndex
            val showJumpBack = showChrome && isSpeechBarVisible &&
                (currentLoc != spokenLocationIndex || (book.format != "pdf" && webScrolledAway))
            AnimatedVisibility(visible = showJumpBack) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 6.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Surface(
                        onClick = {
                            if (book.format == "pdf") {
                                pdfPageIndex = spokenLocationIndex
                            } else {
                                if (chapterIndex != spokenLocationIndex) {
                                    chapterIndex = spokenLocationIndex
                                }
                                webScrolledAway = false
                                webViewRef?.evaluateJavascript("window.__echoScrollToSpoken && window.__echoScrollToSpoken();", null)
                            }
                        },
                        shape = CircleShape,
                        color = theme.detailColor,
                        shadowElevation = 6.dp
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Icon(Icons.Default.MyLocation, contentDescription = null, tint = theme.bgColor, modifier = Modifier.size(15.dp))
                            Text(
                                text = L10n.t("回到朗读处", "Back to Speech"),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = theme.bgColor
                            )
                        }
                    }
                }
            }

            // Bottom Speech Player Bar (respects showChrome so 1-tap fullscreen hides it!)
            AnimatedVisibility(visible = showChrome && isSpeechBarVisible) {
                Surface(color = theme.sideColor.copy(alpha = 0.97f)) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .navigationBarsPadding()
                            .padding(horizontal = 16.dp, vertical = 10.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = speechState.errorMessage ?: speechState.currentSentence,
                                fontSize = 12.sp,
                                color = theme.textColor.copy(alpha = 0.72f),
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f)
                            )
                            IconButton(onClick = { speech.stop() }, modifier = Modifier.size(30.dp)) {
                                Icon(Icons.Default.Close, contentDescription = "关闭朗读", tint = theme.textColor.copy(alpha = 0.65f))
                            }
                        }
                        Spacer(Modifier.height(6.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Text(
                                text = "${speechState.currentIndex + 1}/${speechState.totalSentences.coerceAtLeast(1)}",
                                fontSize = 11.sp,
                                color = theme.textColor.copy(alpha = 0.6f)
                            )
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                IconButton(onClick = { speech.previousSentence() }) {
                                    Icon(Icons.Default.SkipPrevious, contentDescription = "上一句", tint = theme.textColor)
                                }
                                FilledIconButton(
                                    onClick = { speech.togglePlayPause() },
                                    colors = IconButtonDefaults.filledIconButtonColors(
                                        containerColor = theme.detailColor,
                                        contentColor = theme.bgColor
                                    ),
                                    modifier = Modifier.size(46.dp)
                                ) {
                                    Icon(
                                        if (speechState.state == SpeechPlayState.PLAYING) Icons.Default.Pause else Icons.Default.PlayArrow,
                                        contentDescription = "播放/暂停"
                                    )
                                }
                                IconButton(onClick = { speech.nextSentence() }) {
                                    Icon(Icons.Default.SkipNext, contentDescription = "下一句", tint = theme.textColor)
                                }
                            }
                            TextButton(onClick = {
                                val nextSpeed = when {
                                    speechState.speed < 0.9f -> 1.0f
                                    speechState.speed < 1.2f -> 1.25f
                                    speechState.speed < 1.4f -> 1.5f
                                    speechState.speed < 1.7f -> 1.75f
                                    speechState.speed < 1.9f -> 2.0f
                                    else -> 0.75f
                                }
                                speech.setSpeed(nextSpeed)
                                onUpdateSettings(settings.copy(speechSpeed = nextSpeed))
                            }) {
                                Text("${speechState.speed}x", color = theme.detailColor, fontWeight = FontWeight.SemiBold)
                            }
                        }
                        // Voice Picker + Sleep Timer row
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(top = 2.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Box {
                                Surface(
                                    onClick = { showVoiceMenu = true },
                                    shape = RoundedCornerShape(8.dp),
                                    color = theme.textColor.copy(alpha = 0.08f)
                                ) {
                                    val effectiveVoiceId = speechState.selectedVoiceId.ifEmpty { settings.speechVoiceName }
                                    val voiceLabel = when {
                                        MiliTtsEngine.isMiliVoiceId(effectiveVoiceId) ->
                                            MiliTtsEngine.voiceForId(effectiveVoiceId)?.let { L10n.t("内置 · ${it.shortName}", "Built-in · ${it.shortName}") }
                                                ?: L10n.t("内置离线人声", "Built-in Offline")
                                        effectiveVoiceId == CustomTTSClient.VOICE_ID -> L10n.t("自定义 TTS", "Custom TTS")
                                        else -> availableVoices.firstOrNull { it.id == effectiveVoiceId }?.label?.take(10)
                                            ?: L10n.t("音色：系统离线", "Voice: System")
                                    }
                                    Text(
                                        text = voiceLabel,
                                        fontSize = 11.sp,
                                        color = theme.textColor.copy(alpha = 0.85f),
                                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                                        maxLines = 1
                                    )
                                }
                            }
                            Box {
                                Surface(
                                    onClick = { showSleepMenu = true },
                                    shape = RoundedCornerShape(8.dp),
                                    color = if (speechState.sleepRemainingMinutes != null) theme.detailColor.copy(alpha = 0.16f) else theme.textColor.copy(alpha = 0.08f)
                                ) {
                                    Text(
                                        text = speechState.sleepRemainingMinutes?.let { L10n.t("定时 ${it}分", "Timer ${it}m") } ?: L10n.t("定时关闭", "Sleep Timer"),
                                        fontSize = 11.sp,
                                        color = if (speechState.sleepRemainingMinutes != null) theme.detailColor else theme.textColor.copy(alpha = 0.85f),
                                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                                    )
                                }
                                DropdownMenu(expanded = showSleepMenu, onDismissRequest = { showSleepMenu = false }) {
                                    listOf(
                                        null to L10n.t("关闭定时", "Timer Off"),
                                        15 to L10n.t("15 分钟后停止", "Stop in 15 min"),
                                        30 to L10n.t("30 分钟后停止", "Stop in 30 min"),
                                        60 to L10n.t("60 分钟后停止", "Stop in 60 min")
                                    ).forEach { (mins, label) ->
                                        DropdownMenuItem(
                                            text = { Text(label) },
                                            onClick = {
                                                speech.setSleepTimerMinutes(mins)
                                                showSleepMenu = false
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Bottom WYSIWYG Half-Drawer + 5-Icon Dock (v2.4.1 design)
            AnimatedVisibility(visible = showChrome && !isSpeechBarVisible) {
                Surface(
                    color = theme.sideColor.copy(alpha = 0.98f),
                    shape = if (activeDrawer != null) RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp) else RoundedCornerShape(0.dp),
                    shadowElevation = 8.dp
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .navigationBarsPadding()
                    ) {
                        when (activeDrawer) {
                            null -> {
                                // Always-visible slim PDF page progress bar so users can jump pages directly without opening a drawer
                                if (book.format == "pdf" && totalCount > 1) {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 10.dp, vertical = 4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                                    ) {
                                        IconButton(
                                            onClick = { if (pdfPageIndex > 0) pdfPageIndex -= 1 },
                                            enabled = pdfPageIndex > 0,
                                            modifier = Modifier.size(32.dp)
                                        ) {
                                            Icon(
                                                Icons.Default.ChevronLeft,
                                                contentDescription = "上一页",
                                                tint = if (pdfPageIndex > 0) theme.textColor else theme.textColor.copy(alpha = 0.28f)
                                            )
                                        }
                                        Slider(
                                            value = pdfPageIndex.toFloat().coerceIn(0f, (totalCount - 1).toFloat()),
                                            onValueChange = { v ->
                                                pdfPageIndex = v.toInt().coerceIn(0, totalCount - 1)
                                            },
                                            valueRange = 0f..(totalCount - 1).toFloat(),
                                            modifier = Modifier.weight(1f),
                                            colors = SliderDefaults.colors(
                                                thumbColor = theme.detailColor,
                                                activeTrackColor = theme.accentColor,
                                                inactiveTrackColor = theme.textColor.copy(alpha = 0.14f)
                                            )
                                        )
                                        IconButton(
                                            onClick = { if (pdfPageIndex + 1 < totalCount) pdfPageIndex += 1 },
                                            enabled = pdfPageIndex + 1 < totalCount,
                                            modifier = Modifier.size(32.dp)
                                        ) {
                                            Icon(
                                                Icons.Default.ChevronRight,
                                                contentDescription = "下一页",
                                                tint = if (pdfPageIndex + 1 < totalCount) theme.textColor else theme.textColor.copy(alpha = 0.28f)
                                            )
                                        }
                                        Text(
                                            text = "${pdfPageIndex + 1}/$totalCount",
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Medium,
                                            color = theme.textColor.copy(alpha = 0.72f),
                                            modifier = Modifier.padding(end = 6.dp)
                                        )
                                    }
                                    HorizontalDivider(color = theme.textColor.copy(alpha = 0.08f))
                                }
                            }
                            DrawerTab.PROGRESS -> {
                                Column(modifier = Modifier.padding(horizontal = 18.dp, vertical = 14.dp)) {
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                                        StatColumn("$progressPct%", L10n.t("阅读进度", "Progress"), theme)
                                        StatColumn(L10n.t("${(book.readingSeconds / 60).coerceAtLeast(1)}分钟", "${(book.readingSeconds / 60).coerceAtLeast(1)}m"), L10n.t("阅读时长", "Reading Time"), theme)
                                        StatColumn(L10n.t("${bookHighlights.size}条", "${bookHighlights.size}"), L10n.t("笔记", "Notes"), theme)
                                    }
                                    Spacer(Modifier.height(10.dp))
                                    val maxIdx = (totalCount - 1).coerceAtLeast(1).toFloat()
                                    val curIdx = (if (book.format == "pdf") pdfPageIndex else chapterIndex).toFloat()
                                    Slider(
                                        value = curIdx.coerceIn(0f, maxIdx),
                                        onValueChange = { v ->
                                            val target = v.toInt().coerceIn(0, totalCount - 1)
                                            if (book.format == "pdf") pdfPageIndex = target else chapterIndex = target
                                        },
                                        valueRange = 0f..maxIdx,
                                        colors = SliderDefaults.colors(
                                            thumbColor = theme.detailColor,
                                            activeTrackColor = theme.accentColor,
                                            inactiveTrackColor = theme.textColor.copy(alpha = 0.14f)
                                        )
                                    )
                                }
                            }
                            DrawerTab.THEME -> {
                                Column(modifier = Modifier.padding(horizontal = 18.dp, vertical = 14.dp)) {
                                    Text(L10n.t("阅读配色", "Reading Theme"), fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.65f))
                                    Spacer(Modifier.height(10.dp))
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                                        ReaderTheme.entries.forEach { t ->
                                            val selected = t.key == settings.theme
                                            Column(
                                                horizontalAlignment = Alignment.CenterHorizontally,
                                                modifier = Modifier
                                                    .weight(1f)
                                                    .clickable { onUpdateSettings(settings.copy(theme = t.key)) }
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .height(38.dp)
                                                        .clip(RoundedCornerShape(12.dp))
                                                        .background(t.bgColor)
                                                        .border(
                                                            width = if (selected) 2.dp else 0.75.dp,
                                                            color = if (selected) theme.detailColor else theme.textColor.copy(alpha = 0.16f),
                                                            shape = RoundedCornerShape(12.dp)
                                                        )
                                                )
                                                Spacer(Modifier.height(5.dp))
                                                Text(
                                                    t.displayName,
                                                    fontSize = 11.sp,
                                                    color = if (selected) theme.detailColor else theme.textColor.copy(alpha = 0.75f),
                                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal
                                                )
                                            }
                                        }
                                    }
                                    Spacer(Modifier.height(14.dp))
                                    Text(L10n.t("界面语言", "Language"), fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.65f))
                                    Spacer(Modifier.height(8.dp))
                                    val currentLang by L10n.preference.collectAsState()
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                        AppLanguage.entries.forEach { lang ->
                                            val active = lang == currentLang
                                            Surface(
                                                onClick = { L10n.setPreference(context, lang) },
                                                shape = RoundedCornerShape(8.dp),
                                                color = if (active) theme.detailColor.copy(alpha = 0.18f) else theme.textColor.copy(alpha = 0.07f),
                                                modifier = Modifier.weight(1f)
                                            ) {
                                                Text(
                                                    text = lang.displayName(),
                                                    fontSize = 11.sp,
                                                    color = if (active) theme.detailColor else theme.textColor,
                                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                    modifier = Modifier.fillMaxWidth().padding(vertical = 7.dp),
                                                    maxLines = 1
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            DrawerTab.TYPOGRAPHY -> {
                                val scrollState = rememberScrollState()
                                val drawerChipColors = FilterChipDefaults.filterChipColors(
                                    containerColor = theme.textColor.copy(alpha = 0.06f),
                                    labelColor = theme.textColor.copy(alpha = 0.8f),
                                    selectedContainerColor = theme.detailColor.copy(alpha = 0.16f),
                                    selectedLabelColor = theme.detailColor
                                )
                                val sliderColors = SliderDefaults.colors(
                                    thumbColor = theme.detailColor,
                                    activeTrackColor = theme.accentColor,
                                    inactiveTrackColor = theme.textColor.copy(alpha = 0.14f)
                                )
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(max = 410.dp)
                                        .verticalScroll(scrollState)
                                        .padding(horizontal = 18.dp, vertical = 12.dp),
                                    verticalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    // 1. 字号快捷预设（滑块统一使用下方粗胶囊滑块，消除重复）
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                        listOf(
                                            L10n.t("小", "S") to 15,
                                            L10n.t("标准", "M") to 17,
                                            L10n.t("偏大", "L") to 20,
                                            L10n.t("超大", "XL") to 24
                                        ).forEach { (label, size) ->
                                            val active = settings.fontSize == size
                                            Surface(
                                                onClick = { onUpdateSettings(settings.copy(fontSize = size)) },
                                                shape = RoundedCornerShape(8.dp),
                                                color = if (active) theme.detailColor.copy(alpha = 0.16f) else theme.textColor.copy(alpha = 0.06f),
                                                modifier = Modifier.weight(1f)
                                            ) {
                                                Text(
                                                    text = "$label $size",
                                                    fontSize = 11.sp,
                                                    color = if (active) theme.detailColor else theme.textColor.copy(alpha = 0.8f),
                                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                    modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                                                    maxLines = 1
                                                )
                                            }
                                        }
                                    }

                                    // 2. 字体选择（每个按钮用对应真实字体预览）
                                    Text(L10n.t("字体", "Font"), fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
                                    val previewTypefaces = remember {
                                        mapOf(
                                            ReaderFontFamily.WENKAI to runCatching {
                                                androidx.compose.ui.text.font.FontFamily(android.graphics.Typeface.createFromAsset(context.assets, "fonts/LXGWWenKaiLite-Regular.ttf"))
                                            }.getOrDefault(androidx.compose.ui.text.font.FontFamily.Serif),
                                            ReaderFontFamily.SONGTI to runCatching {
                                                androidx.compose.ui.text.font.FontFamily(android.graphics.Typeface.createFromAsset(context.assets, "fonts/FandolSong-Regular.otf"))
                                            }.getOrDefault(androidx.compose.ui.text.font.FontFamily.Serif),
                                            ReaderFontFamily.INTER to androidx.compose.ui.text.font.FontFamily.SansSerif,
                                            ReaderFontFamily.KAITI to runCatching {
                                                androidx.compose.ui.text.font.FontFamily(android.graphics.Typeface.createFromAsset(context.assets, "fonts/FandolKai-Regular.otf"))
                                            }.getOrDefault(androidx.compose.ui.text.font.FontFamily.Serif)
                                        )
                                    }
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                        ReaderFontFamily.entries.forEach { ff ->
                                            val active = ff.key == settings.fontFamily
                                            Surface(
                                                onClick = { onUpdateSettings(settings.copy(fontFamily = ff.key)) },
                                                shape = RoundedCornerShape(10.dp),
                                                color = if (active) theme.detailColor.copy(alpha = 0.18f) else theme.textColor.copy(alpha = 0.08f),
                                                modifier = Modifier.weight(1f)
                                            ) {
                                                Text(
                                                    text = when (ff) {
                                                        ReaderFontFamily.WENKAI -> L10n.t("文楷", "Georgia")
                                                        ReaderFontFamily.SONGTI -> L10n.t("宋体", "Palatino")
                                                        ReaderFontFamily.INTER -> "Inter"
                                                        ReaderFontFamily.KAITI -> L10n.t("楷体", "Baskerville")
                                                    },
                                                    fontFamily = if (L10n.isEnglish) null else previewTypefaces[ff],
                                                    fontSize = 14.sp,
                                                    color = if (active) theme.detailColor else theme.textColor,
                                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                    modifier = Modifier.fillMaxWidth().padding(vertical = 9.dp),
                                                    maxLines = 1
                                                )
                                            }
                                        }
                                    }

                                    // 3. 字重 + 翻页模式
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Text(L10n.t("字重", "Weight"), fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
                                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                                ReaderFontWeight.entries.forEach { w ->
                                                    val active = w.key == settings.fontWeight
                                                    Surface(
                                                        onClick = { onUpdateSettings(settings.copy(fontWeight = w.key)) },
                                                        shape = RoundedCornerShape(8.dp),
                                                        color = if (active) theme.detailColor.copy(alpha = 0.18f) else theme.textColor.copy(alpha = 0.07f),
                                                        modifier = Modifier.weight(1f)
                                                    ) {
                                                        Text(
                                                            text = w.displayName,
                                                            fontSize = 11.sp,
                                                            color = if (active) theme.detailColor else theme.textColor,
                                                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                            modifier = Modifier.fillMaxWidth().padding(vertical = 7.dp),
                                                            maxLines = 1
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                        Column(modifier = Modifier.weight(1.2f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Text(L10n.t("翻页", "Paging"), fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
                                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                                ReaderTurnMode.entries.forEach { m ->
                                                    val active = m.key == settings.turnMode
                                                    Surface(
                                                        onClick = { onUpdateSettings(settings.copy(turnMode = m.key)) },
                                                        shape = RoundedCornerShape(8.dp),
                                                        color = if (active) theme.detailColor.copy(alpha = 0.18f) else theme.textColor.copy(alpha = 0.07f),
                                                        modifier = Modifier.weight(1f)
                                                    ) {
                                                        Text(
                                                            text = if (L10n.isEnglish) m.displayNameEn else m.displayNameZh.take(2),
                                                            fontSize = 11.sp,
                                                            color = if (active) theme.detailColor else theme.textColor,
                                                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                            modifier = Modifier.fillMaxWidth().padding(vertical = 7.dp),
                                                            maxLines = 1
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // 4. 带数字圆球的粗胶囊滑块（字号/边距/行距/段距/亮度）
                                    EchoCapsuleSlider(
                                        label = L10n.t("字号", "Size"),
                                        valueText = "${settings.fontSize}",
                                        value = settings.fontSize.toFloat(),
                                        valueRange = 14f..28f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(fontSize = it.toInt())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = L10n.t("边距", "Margin"),
                                        valueText = "${settings.horizontalPadding}",
                                        value = settings.horizontalPadding.toFloat(),
                                        valueRange = 10f..44f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(horizontalPadding = it.toInt())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = L10n.t("行距", "Line"),
                                        valueText = "%.1f".format(settings.lineHeight),
                                        value = settings.lineHeight.toFloat(),
                                        valueRange = 1.35f..2.25f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(lineHeight = it.toDouble())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = L10n.t("段距", "Para"),
                                        valueText = "%.1f".format(settings.paragraphSpacing),
                                        value = settings.paragraphSpacing.toFloat(),
                                        valueRange = 0.25f..1.6f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(paragraphSpacing = it.toDouble())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = L10n.t("亮度", "Light"),
                                        valueText = if (settings.screenBrightness < 0f) L10n.t("自动", "Auto") else "${(settings.screenBrightness * 100).toInt()}%",
                                        value = if (settings.screenBrightness < 0f) 0.5f else settings.screenBrightness,
                                        valueRange = 0.08f..1.0f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(screenBrightness = it)) }
                                    )

                                    // 5. 划线样式
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                        Text(L10n.t("划线样式", "Highlight"), fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
                                        HighlightStyle.entries.forEach { st ->
                                            val active = st.key == settings.highlightStyle
                                            Surface(
                                                onClick = { onUpdateSettings(settings.copy(highlightStyle = st.key)) },
                                                shape = RoundedCornerShape(8.dp),
                                                color = if (active) theme.detailColor.copy(alpha = 0.18f) else theme.textColor.copy(alpha = 0.07f),
                                                modifier = Modifier.weight(1f)
                                            ) {
                                                Text(
                                                    text = st.displayName,
                                                    fontSize = 11.sp,
                                                    color = if (active) theme.detailColor else theme.textColor,
                                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                    modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                                                    maxLines = 1
                                                )
                                            }
                                        }
                                    }

                                    // 6. 开关 + 恢复默认
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            FilterChip(
                                                selected = settings.firstLineIndent,
                                                onClick = { onUpdateSettings(settings.copy(firstLineIndent = !settings.firstLineIndent)) },
                                                label = { Text(L10n.t("首行缩进", "Indent"), fontSize = 12.sp) },
                                                colors = drawerChipColors,
                                                border = FilterChipDefaults.filterChipBorder(
                                                    enabled = true,
                                                    selected = settings.firstLineIndent,
                                                    borderColor = theme.textColor.copy(alpha = 0.16f),
                                                    selectedBorderColor = theme.detailColor.copy(alpha = 0.45f)
                                                )
                                            )
                                            FilterChip(
                                                selected = settings.speechSpotlightMode,
                                                onClick = { onUpdateSettings(settings.copy(speechSpotlightMode = !settings.speechSpotlightMode)) },
                                                label = { Text(L10n.t("聚光灯听读", "Spotlight"), fontSize = 12.sp) },
                                                colors = drawerChipColors,
                                                border = FilterChipDefaults.filterChipBorder(
                                                    enabled = true,
                                                    selected = settings.speechSpotlightMode,
                                                    borderColor = theme.textColor.copy(alpha = 0.16f),
                                                    selectedBorderColor = theme.detailColor.copy(alpha = 0.45f)
                                                )
                                            )
                                        }
                                        TextButton(
                                            onClick = {
                                                val def = ReaderSettings()
                                                onUpdateSettings(
                                                    settings.copy(
                                                        fontFamily = def.fontFamily,
                                                        fontWeight = def.fontWeight,
                                                        fontSize = def.fontSize,
                                                        lineHeight = def.lineHeight,
                                                        horizontalPadding = def.horizontalPadding,
                                                        paragraphSpacing = def.paragraphSpacing,
                                                        firstLineIndent = def.firstLineIndent,
                                                        turnMode = def.turnMode,
                                                        highlightStyle = def.highlightStyle,
                                                        speechSpotlightMode = def.speechSpotlightMode
                                                    )
                                                )
                                            },
                                            contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp)
                                        ) {
                                            Text(L10n.t("恢复默认", "Reset"), fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.65f))
                                        }
                                    }
                                    TextButton(
                                        onClick = {
                                            activeDrawer = null
                                            showVoiceMenu = true
                                        },
                                        modifier = Modifier.fillMaxWidth()
                                    ) {
                                        Text(
                                            L10n.t("离线语音包（双档可选）· 自定义 TTS 接口  ›", "Offline Voice Packs · Custom TTS API  ›"),
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            color = theme.detailColor
                                        )
                                    }
                                }
                            }
                        }

                        // 5-Icon Bottom Dock: 目录 | 笔记 | 进度 | 主题 | 排版
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 6.dp, vertical = 6.dp),
                            horizontalArrangement = Arrangement.SpaceAround
                        ) {
                            DockItem(Icons.AutoMirrored.Filled.List, L10n.t("目录", "TOC"), false, theme) {
                                activeDrawer = null
                                showTocSheet = true
                            }
                            DockItem(Icons.Default.EditNote, L10n.t("笔记", "Notes"), false, theme) {
                                activeDrawer = null
                                showNotesSheet = true
                            }
                            DockItem(Icons.Default.Tune, L10n.t("进度", "Progress"), activeDrawer == DrawerTab.PROGRESS, theme) {
                                activeDrawer = if (activeDrawer == DrawerTab.PROGRESS) null else DrawerTab.PROGRESS
                            }
                            DockItem(Icons.Default.WbSunny, L10n.t("主题", "Theme"), activeDrawer == DrawerTab.THEME, theme) {
                                activeDrawer = if (activeDrawer == DrawerTab.THEME) null else DrawerTab.THEME
                            }
                            DockItem(Icons.Default.TextFields, L10n.t("排版", "Layout"), activeDrawer == DrawerTab.TYPOGRAPHY, theme) {
                                activeDrawer = if (activeDrawer == DrawerTab.TYPOGRAPHY) null else DrawerTab.TYPOGRAPHY
                            }
                        }
                    }
                }
            }
        }
    }

    // TOC + Bookmarks Bottom Sheet
    if (showTocSheet) {
        ModalBottomSheet(
            onDismissRequest = { showTocSheet = false },
            containerColor = theme.sideColor,
            contentColor = theme.textColor
        ) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    L10n.t("目录 (${totalCount})", "Contents (${totalCount})"),
                    fontSize = 16.sp,
                    fontWeight = if (tocTab == 0) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (tocTab == 0) theme.detailColor else theme.textColor.copy(alpha = 0.55f),
                    modifier = Modifier.clickable { tocTab = 0 }
                )
                Text(
                    L10n.t("书签 (${bookBookmarks.size})", "Bookmarks (${bookBookmarks.size})"),
                    fontSize = 16.sp,
                    fontWeight = if (tocTab == 1) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (tocTab == 1) theme.detailColor else theme.textColor.copy(alpha = 0.55f),
                    modifier = Modifier.clickable { tocTab = 1 }
                )
            }
            HorizontalDivider(color = theme.textColor.copy(alpha = 0.1f))
            if (tocTab == 1) {
                if (bookBookmarks.isEmpty()) {
                    Box(modifier = Modifier.fillMaxWidth().height(160.dp), contentAlignment = Alignment.Center) {
                        Text(L10n.t("点击顶部书签图标即可添加书签", "Tap the bookmark icon above to add a bookmark"), color = theme.textColor.copy(alpha = 0.55f))
                    }
                } else {
                    LazyColumn(modifier = Modifier.fillMaxWidth().heightIn(max = 420.dp)) {
                        items(bookBookmarks, key = { it.id }) { bm ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        if (book.format == "pdf") pdfPageIndex = bm.pdfPage else chapterIndex = bm.chapterIndex
                                        showTocSheet = false
                                    }
                                    .padding(horizontal = 20.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(bm.chapterTitle.ifBlank { L10n.t("第 ${bm.chapterIndex + 1} 章", "Chapter ${bm.chapterIndex + 1}") }, fontSize = 14.sp, fontWeight = FontWeight.Medium, color = theme.textColor)
                                    if (bm.excerpt.isNotBlank()) {
                                        Text(bm.excerpt, fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.6f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                IconButton(onClick = { onDeleteBookmark(bm) }, modifier = Modifier.size(28.dp)) {
                                    Icon(Icons.Default.Delete, contentDescription = L10n.t("删除书签", "Delete bookmark"), tint = theme.textColor.copy(alpha = 0.5f), modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxWidth().heightIn(max = 460.dp)) {
                    if (book.format == "pdf") {
                        items((0 until totalCount).toList()) { idx ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        pdfPageIndex = idx
                                        showTocSheet = false
                                    }
                                    .padding(horizontal = 20.dp, vertical = 12.dp),
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    L10n.t("第 ${idx + 1} 页", "Page ${idx + 1}"),
                                    color = if (idx == pdfPageIndex) theme.detailColor else theme.textColor,
                                    fontWeight = if (idx == pdfPageIndex) FontWeight.SemiBold else FontWeight.Normal
                                )
                                if (idx == pdfPageIndex) Text(L10n.t("当前读到", "Current"), fontSize = 12.sp, color = theme.detailColor)
                            }
                        }
                    } else {
                        items(parsedBook?.chapters.orEmpty()) { chap ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        chapterIndex = chap.index
                                        showTocSheet = false
                                    }
                                    .padding(horizontal = 20.dp, vertical = 12.dp),
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    chap.title,
                                    color = if (chap.index == chapterIndex) theme.detailColor else theme.textColor,
                                    fontWeight = if (chap.index == chapterIndex) FontWeight.SemiBold else FontWeight.Normal,
                                    modifier = Modifier.weight(1f)
                                )
                                if (chap.index == chapterIndex) Text(L10n.t("当前读到", "Current"), fontSize = 12.sp, color = theme.detailColor)
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    // Notes Bottom Sheet (with Multi-Select, Export Selected/All Markdown & Quote Share Card trigger)
    if (showNotesSheet) {
        var isSelectingNotes by remember { mutableStateOf(false) }
        var selectedNoteIds by remember { mutableStateOf(setOf<String>()) }
        ModalBottomSheet(
            onDismissRequest = { showNotesSheet = false },
            containerColor = theme.sideColor,
            contentColor = theme.textColor
        ) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(book.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)
                    Text(
                        L10n.t(
                            "已读 $progressPct% · 阅读 ${(book.readingSeconds / 60).coerceAtLeast(1)} 分钟 · 共 ${bookHighlights.size} 条笔记",
                            "$progressPct% read · ${(book.readingSeconds / 60).coerceAtLeast(1)}m · ${bookHighlights.size} notes"
                        ),
                        fontSize = 12.sp,
                        color = theme.textColor.copy(alpha = 0.6f)
                    )
                }
                if (bookHighlights.isNotEmpty()) {
                    val exportTargets = if (isSelectingNotes) {
                        bookHighlights.filter { it.id in selectedNoteIds }
                    } else {
                        bookHighlights
                    }
                    TextButton(
                        enabled = exportTargets.isNotEmpty(),
                        onClick = {
                            val md = exportNotesToMarkdown(book, exportTargets)
                            val dir = File(context.cacheDir, "exports").also { it.mkdirs() }
                            val file = File(dir, "${book.title}${L10n.t("_笔记.md", "_Notes.md")}")
                            file.writeText(md, Charsets.UTF_8)
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                            val intent = Intent(Intent.ACTION_SEND).apply {
                                type = "text/markdown"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            context.startActivity(Intent.createChooser(intent, L10n.t("导出 Markdown 笔记", "Export Markdown Notes")))
                        }
                    ) {
                        Text(
                            if (isSelectingNotes) L10n.t("导出已选(${exportTargets.size})", "Export(${exportTargets.size})")
                            else L10n.t("导出 MD", "Export MD"),
                            fontSize = 12.sp,
                            color = if (exportTargets.isNotEmpty()) theme.detailColor else theme.textColor.copy(alpha = 0.35f),
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                    TextButton(onClick = {
                        isSelectingNotes = !isSelectingNotes
                        if (!isSelectingNotes) selectedNoteIds = emptySet()
                    }) {
                        Text(
                            if (isSelectingNotes) L10n.t("完成", "Done") else L10n.t("多选", "Select"),
                            fontSize = 12.sp,
                            color = theme.textColor,
                            fontWeight = FontWeight.Medium
                        )
                    }
                }
            }
            if (isSelectingNotes && bookHighlights.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(theme.sideColor.copy(alpha = 0.45f))
                        .padding(horizontal = 16.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    TextButton(onClick = { selectedNoteIds = bookHighlights.map { it.id }.toSet() }) {
                        Text(L10n.t("全选", "All"), fontSize = 12.sp, color = theme.detailColor)
                    }
                    TextButton(onClick = {
                        val allIds = bookHighlights.map { it.id }.toSet()
                        selectedNoteIds = allIds - selectedNoteIds
                    }) {
                        Text(L10n.t("反选", "Invert"), fontSize = 12.sp, color = theme.detailColor)
                    }
                    Spacer(Modifier.weight(1f))
                    TextButton(
                        enabled = selectedNoteIds.isNotEmpty(),
                        onClick = {
                            bookHighlights.filter { it.id in selectedNoteIds }.forEach { onDeleteHighlight(it) }
                            selectedNoteIds = emptySet()
                            isSelectingNotes = false
                        }
                    ) {
                        Text(
                            L10n.t("删除(${selectedNoteIds.size})", "Delete(${selectedNoteIds.size})"),
                            fontSize = 12.sp,
                            color = if (selectedNoteIds.isNotEmpty()) Color(0xFFDC2626) else theme.textColor.copy(alpha = 0.35f),
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            }
            HorizontalDivider(color = theme.textColor.copy(alpha = 0.1f))
            if (bookHighlights.isEmpty()) {
                Box(modifier = Modifier.fillMaxWidth().height(160.dp), contentAlignment = Alignment.Center) {
                    Text(L10n.t("在正文中长按选字即可划线或写想法", "Long-press text while reading to highlight or add a note"), color = theme.textColor.copy(alpha = 0.55f))
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxWidth().heightIn(max = 420.dp)) {
                    items(bookHighlights, key = { it.id }) { hl ->
                        val isSelected = hl.id in selectedNoteIds
                        Surface(
                            color = if (isSelectingNotes && isSelected) theme.detailColor.copy(alpha = 0.16f) else theme.sideColor.copy(alpha = 0.5f),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 6.dp)
                                .clickable {
                                    if (isSelectingNotes) {
                                        selectedNoteIds = if (isSelected) selectedNoteIds - hl.id else selectedNoteIds + hl.id
                                    } else {
                                        chapterIndex = hl.chapterIndex
                                        showNotesSheet = false
                                    }
                                }
                        ) {
                            Column(modifier = Modifier.padding(12.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    if (isSelectingNotes) {
                                        Checkbox(
                                            checked = isSelected,
                                            onCheckedChange = {
                                                selectedNoteIds = if (isSelected) selectedNoteIds - hl.id else selectedNoteIds + hl.id
                                            },
                                            modifier = Modifier.size(24.dp).padding(end = 6.dp)
                                        )
                                    }
                                    Text(
                                        hl.chapterTitle.ifBlank { L10n.t("第 ${hl.chapterIndex + 1} 章", "Chapter ${hl.chapterIndex + 1}") },
                                        fontSize = 11.sp,
                                        color = theme.detailColor,
                                        modifier = Modifier.weight(1f)
                                    )
                                    if (!isSelectingNotes) {
                                        IconButton(onClick = {
                                            showNotesSheet = false
                                            shareCardHighlight = hl
                                        }, modifier = Modifier.size(26.dp)) {
                                            Icon(Icons.Default.Share, contentDescription = L10n.t("分享金句卡片", "Share quote card"), tint = theme.detailColor, modifier = Modifier.size(16.dp))
                                        }
                                        IconButton(onClick = { onDeleteHighlight(hl) }, modifier = Modifier.size(26.dp)) {
                                            Icon(Icons.Default.Delete, contentDescription = L10n.t("删除", "Delete"), tint = theme.textColor.copy(alpha = 0.5f), modifier = Modifier.size(16.dp))
                                        }
                                    }
                                }
                                Text(hl.quote, fontSize = 14.sp, color = theme.textColor)
                                if (hl.note.isNotBlank()) {
                                    Spacer(Modifier.height(6.dp))
                                    Text(L10n.t("想法：${hl.note}", "Note: ${hl.note}"), fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    // Full-Book Search Bottom Sheet (supports both reflowable books and PDF via pdfbox-android)
    if (showSearchSheet) {
        LaunchedEffect(searchQuery, book.id, book.format) {
            if (book.format == "pdf") {
                pdfSearchResults = if (searchQuery.trim().isEmpty()) {
                    emptyList()
                } else {
                    PdfTextExtractor.searchAllPages(context, bookFile, searchQuery)
                }
            }
        }
        val textMatches = remember(searchQuery, parsedBook, book.format) {
            val q = searchQuery.trim()
            if (book.format == "pdf" || q.isEmpty()) emptyList()
            else parsedBook?.chapters.orEmpty().flatMap { chap ->
                val text = chap.plainText
                val out = ArrayList<Triple<Int, String, String>>()
                var from = 0
                while (out.size < 60) {
                    val idx = text.indexOf(q, from, ignoreCase = true)
                    if (idx < 0) break
                    val s = (idx - 16).coerceAtLeast(0)
                    val e = (idx + q.length + 28).coerceAtMost(text.length)
                    out.add(Triple(chap.index, chap.title, text.substring(s, e).replace("\n", " ")))
                    from = idx + q.length
                }
                out
            }
        }
        val matches = if (book.format == "pdf") pdfSearchResults else textMatches
        ModalBottomSheet(
            onDismissRequest = { showSearchSheet = false },
            containerColor = theme.sideColor,
            contentColor = theme.textColor
        ) {
            Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp)) {
                OutlinedTextField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    placeholder = { Text(if (book.format == "pdf") L10n.t("搜索 PDF 全文…", "Search PDF text…") else L10n.t("搜索全书正文…", "Search book…")) },
                    leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                Spacer(Modifier.height(8.dp))
                Text(L10n.t("共命中 ${matches.size} 处", "${matches.size} match(es)"), fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
            }
            LazyColumn(modifier = Modifier.fillMaxWidth().heightIn(max = 380.dp)) {
                items(matches) { (cIdx, cTitle, snippet) ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                if (book.format == "pdf") pdfPageIndex = cIdx else chapterIndex = cIdx
                                showSearchSheet = false
                            }
                            .padding(horizontal = 18.dp, vertical = 10.dp)
                    ) {
                        Text(cTitle, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.detailColor)
                        Text(snippet, fontSize = 13.sp, color = theme.textColor, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    HorizontalDivider(color = theme.textColor.copy(alpha = 0.08f))
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    // PDF Tap-to-Read & Spotlight Sheet (matching iOS "从这里开始朗读" + copy mode)
    if (showPdfTextSheet) {
        var copyMode by remember(pdfPageIndex) { mutableStateOf(false) }
        val sentences = remember(pdfSheetText) {
            ReaderSpeechController.segmentText(pdfSheetText)
        }
        val activeIdx = if (isSpeechBarVisible && spokenLocationIndex == pdfPageIndex) speechState.currentIndex else -1
        ModalBottomSheet(
            onDismissRequest = { showPdfTextSheet = false },
            containerColor = theme.sideColor,
            contentColor = theme.textColor
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 18.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            L10n.t("第 ${pdfPageIndex + 1} 页 · 点句从此处朗读", "Page ${pdfPageIndex + 1} · Tap sentence to read"),
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = theme.textColor
                        )
                        if (sentences.isNotEmpty()) {
                            Text(
                                L10n.t("共 ${sentences.size} 句，轻点任意一句立即开始朗读", "${sentences.size} sentences — tap any to read"),
                                fontSize = 11.sp,
                                color = theme.textColor.copy(alpha = 0.58f)
                            )
                        }
                    }
                    if (pdfSheetText.isNotBlank()) {
                        TextButton(onClick = {
                            showPdfTextSheet = false
                            showSpeechThemeDialog = true
                        }) {
                            Text(L10n.t("主题与排版", "Theme & Layout"), color = theme.detailColor, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                }
                HorizontalDivider(color = theme.textColor.copy(alpha = 0.1f))
                if (pdfSheetText.isBlank()) {
                    Box(modifier = Modifier.fillMaxWidth().height(160.dp), contentAlignment = Alignment.Center) {
                        Text(L10n.t("当前页无可提取文字（可能是扫描版图片 PDF）", "No selectable text on this page (likely scanned image PDF)"), color = theme.textColor.copy(alpha = 0.6f))
                    }
                } else if (copyMode) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        TextButton(onClick = {
                            clipboardManager.setText(AnnotatedString(pdfSheetText))
                            pdfStatusHint = L10n.t("已复制本页文字", "Copied page text")
                            showPdfTextSheet = false
                        }) {
                            Text(L10n.t("复制全部", "Copy All"), color = theme.detailColor, fontSize = 12.sp)
                        }
                    }
                    SelectionContainer {
                        Text(
                            text = pdfSheetText,
                            fontSize = 15.sp,
                            lineHeight = 24.sp,
                            color = theme.textColor,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 400.dp)
                                .verticalScroll(rememberScrollState())
                                .padding(bottom = 12.dp)
                        )
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 440.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                        contentPadding = PaddingValues(bottom = 14.dp)
                    ) {
                        items(sentences.size) { idx ->
                            val isCurrent = idx == activeIdx
                            Surface(
                                onClick = {
                                    speech.nowPlayingBookTitle = book.title
                                    speech.nowPlayingChapterTitle = L10n.t("第 ${pdfPageIndex + 1} 页", "Page ${pdfPageIndex + 1}")
                                    spokenLocationIndex = pdfPageIndex
                                    speech.start(pdfSheetText, startingAtIndex = idx)
                                    showPdfTextSheet = false
                                },
                                shape = RoundedCornerShape(10.dp),
                                color = if (isCurrent) theme.selectedColor else Color.Transparent,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text(
                                    text = sentences[idx],
                                    fontSize = 15.sp,
                                    lineHeight = 24.sp,
                                    color = if (activeIdx >= 0 && !isCurrent && settings.speechSpotlightMode) {
                                        theme.textColor.copy(alpha = 0.42f)
                                    } else {
                                        theme.textColor
                                    },
                                    fontWeight = if (isCurrent) FontWeight.Medium else FontWeight.Normal,
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // Quick Theme & Layout Sheet while listening (since bottom dock is replaced by speech bar)
    if (showSpeechThemeDialog) {
        ModalBottomSheet(onDismissRequest = { showSpeechThemeDialog = false }, containerColor = theme.sideColor) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(L10n.t("主题与排版", "Theme & Layout"), fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                    ReaderTheme.entries.forEach { t ->
                        val selected = t.key == settings.theme
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier
                                .weight(1f)
                                .clickable { onUpdateSettings(settings.copy(theme = t.key)) }
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(38.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(t.bgColor)
                                    .border(
                                        width = if (selected) 2.dp else 0.75.dp,
                                        color = if (selected) theme.detailColor else theme.textColor.copy(alpha = 0.16f),
                                        shape = RoundedCornerShape(12.dp)
                                    )
                            )
                            Spacer(Modifier.height(4.dp))
                            Text(
                                t.displayName,
                                fontSize = 11.sp,
                                color = if (selected) theme.detailColor else theme.textColor.copy(alpha = 0.75f),
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal
                            )
                        }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    ReaderTurnMode.entries.forEach { m ->
                        val active = m.key == settings.turnMode
                        Surface(
                            onClick = { onUpdateSettings(settings.copy(turnMode = m.key)) },
                            shape = RoundedCornerShape(8.dp),
                            color = if (active) theme.detailColor.copy(alpha = 0.18f) else theme.textColor.copy(alpha = 0.08f),
                            modifier = Modifier.weight(1f)
                        ) {
                            Text(
                                text = m.displayName,
                                fontSize = 12.sp,
                                color = if (active) theme.detailColor else theme.textColor,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp)
                            )
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    // Quote Share Card Sheet
    shareCardHighlight?.let { hl ->
        val plain = parsedBook?.chapters?.getOrNull(hl.chapterIndex)?.plainText.orEmpty()
        val pos = plain.indexOf(hl.quote.take(12))
        val before = if (pos > 0) plain.substring((pos - 60).coerceAtLeast(0), pos).trim() else ""
        val after = if (pos >= 0) {
            val end = (pos + hl.quote.length).coerceAtMost(plain.length)
            plain.substring(end, (end + 60).coerceAtMost(plain.length)).trim()
        } else ""
        QuoteShareCardSheet(
            highlight = hl,
            bookTitle = book.title,
            bookAuthor = book.author,
            contextBefore = before,
            contextAfter = after,
            theme = theme,
            onDismiss = { shareCardHighlight = null }
        )
    }

    if (showVoiceMenu) {
        VoiceSettingsSheet(
            theme = theme,
            speech = speech,
            selectedVoiceId = speechState.selectedVoiceId.ifEmpty { settings.speechVoiceName },
            availableSystemVoices = availableVoices,
            onSelectVoice = { id ->
                speech.setVoice(id)
                onUpdateSettings(settings.copy(speechVoiceName = id))
            },
            onDismiss = { showVoiceMenu = false }
        )
    }

    if (showNoteDialog) {
        AlertDialog(
            onDismissRequest = { showNoteDialog = false },
            containerColor = theme.sideColor,
            titleContentColor = theme.textColor,
            textContentColor = theme.textColor,
            title = { Text(L10n.t("写想法", "Add Note")) },
            text = {
                Column {
                    Text("「$selectedText」", fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = draftNote,
                        onValueChange = { draftNote = it },
                        placeholder = { Text(L10n.t("写下你的思考…", "Write your thoughts…")) },
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    onAddHighlight(
                        HighlightRecord(
                            bookId = book.id,
                            chapterIndex = chapterIndex,
                            chapterTitle = currentChapter?.title ?: "",
                            quote = selectedText,
                            note = draftNote.trim(),
                            color = HighlightColor.YELLOW.key
                        )
                    )
                    selectedText = ""
                    showNoteDialog = false
                }) { Text(L10n.t("保存", "Save")) }
            },
            dismissButton = {
                TextButton(onClick = { showNoteDialog = false }) { Text(L10n.t("取消", "Cancel")) }
            }
        )
    }
}

@Composable
private fun SelectionActionChip(label: String, onClick: () -> Unit) {
    Text(
        text = label,
        color = Color.White,
        fontSize = 13.sp,
        fontWeight = FontWeight.Medium,
        modifier = Modifier.clickable(onClick = onClick)
    )
}

@Composable
private fun StatColumn(value: String, label: String, theme: ReaderTheme) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(value, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)
        Text(label, fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.55f))
    }
}

@Composable
private fun DockItem(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    active: Boolean,
    theme: ReaderTheme,
    onClick: () -> Unit
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 4.dp)
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = if (active) theme.detailColor else theme.textColor.copy(alpha = 0.78f),
            modifier = Modifier.size(22.dp)
        )
        Text(
            label,
            fontSize = 10.sp,
            color = if (active) theme.detailColor else theme.textColor.copy(alpha = 0.72f),
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal
        )
    }
}

@Composable
private fun PdfPageViewer(
    file: File,
    pageCount: Int,
    pageIndex: Int,
    theme: ReaderTheme,
    turnMode: ReaderTurnMode,
    clearSelectionToken: Int = 0,
    onPageChanged: (Int) -> Unit,
    onTapCenter: () -> Unit,
    onTextSelected: (text: String, topPx: Float, bottomPx: Float, fullPageText: String, charOffset: Int, totalChars: Int, contextSentence: String) -> Unit = { _, _, _, _, _, _, _ -> }
) {
    val context = LocalContext.current
    val safeCount = pageCount.coerceAtLeast(1)
    val pagerState = rememberPagerState(
        initialPage = pageIndex.coerceIn(0, safeCount - 1),
        pageCount = { safeCount }
    )
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = pageIndex.coerceIn(0, safeCount - 1))
    val scope = rememberCoroutineScope()
    val renderMutex = remember(file.absolutePath) { Mutex() }
    val bitmapCache = remember(file.absolutePath) {
        object : LruCache<Int, Bitmap>(4) {}
    }
    val darkPdfFilter = remember {
        // 柔和深色反色滤镜（与松烟深色主题协调，夜间读 PDF 不刺眼）
        ColorFilter.colorMatrix(
            ColorMatrix(
                floatArrayOf(
                    -0.84f, 0f, 0f, 0f, 224f,
                    0f, -0.84f, 0f, 0f, 220f,
                    0f, 0f, -0.84f, 0f, 212f,
                    0f, 0f, 0f, 1f, 0f
                )
            )
        )
    }

    // Open a single PdfRenderer for the lifetime of this viewer (fast & leak-free)
    val pdfState = remember(file.absolutePath) {
        try {
            val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            val renderer = PdfRenderer(pfd)
            Triple(pfd, renderer, null as String?)
        } catch (e: Exception) {
            Triple(null as ParcelFileDescriptor?, null as PdfRenderer?, e.message ?: L10n.t("PDF 打开失败（可能已加密或文件损坏）", "Failed to open PDF (may be encrypted or corrupted)"))
        }
    }
    DisposableEffect(file.absolutePath) {
        onDispose {
            runCatching { pdfState.second?.close() }
            runCatching { pdfState.first?.close() }
            PdfTextExtractor.closeCachedDocument()
            bitmapCache.evictAll()
        }
    }

    // Sync external page jumps (TOC / slider / bookmark) into active pager/list
    LaunchedEffect(pageIndex, turnMode) {
        val target = pageIndex.coerceIn(0, safeCount - 1)
        if (turnMode == ReaderTurnMode.SCROLL) {
            if (listState.firstVisibleItemIndex != target) {
                listState.scrollToItem(target)
            }
        } else {
            if (pagerState.currentPage != target) {
                pagerState.scrollToPage(target)
            }
        }
    }
    // Report user swipes/scrolls back to ReaderScreen for automatic reading position persistence
    LaunchedEffect(pagerState.currentPage, turnMode) {
        if (turnMode == ReaderTurnMode.PAGINATED && pagerState.currentPage != pageIndex) {
            onPageChanged(pagerState.currentPage)
        }
    }
    LaunchedEffect(listState.firstVisibleItemIndex, turnMode) {
        if (turnMode == ReaderTurnMode.SCROLL && listState.firstVisibleItemIndex != pageIndex) {
            onPageChanged(listState.firstVisibleItemIndex)
        }
    }

    if (pdfState.third != null || pdfState.second == null) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(Unit) { detectTapGestures(onTap = { onTapCenter() }) },
            contentAlignment = Alignment.Center
        ) {
            Text(
                text = pdfState.third ?: L10n.t("无法渲染该 PDF 文件", "Unable to render this PDF file"),
                color = Color.Gray,
                fontSize = 14.sp,
                modifier = Modifier.padding(24.dp)
            )
        }
        return
    }

    val renderer = pdfState.second!!
    suspend fun loadPageBitmap(idx: Int): Bitmap? {
        bitmapCache.get(idx)?.let { return it }
        return withContext(Dispatchers.IO) {
            renderMutex.withLock {
                bitmapCache.get(idx)?.let { return@withLock it }
                if (idx !in 0 until renderer.pageCount) return@withLock null
                try {
                    renderer.openPage(idx).use { page ->
                        val maxDim = 1800f
                        val pw = page.width.coerceAtLeast(1).toFloat()
                        val ph = page.height.coerceAtLeast(1).toFloat()
                        val scale = minOf(maxDim / pw, maxDim / ph, 2.5f)
                        val targetW = (pw * scale).toInt().coerceAtLeast(1)
                        val targetH = (ph * scale).toInt().coerceAtLeast(1)
                        val bmp = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
                        Canvas(bmp).drawColor(android.graphics.Color.WHITE)
                        page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        bitmapCache.put(idx, bmp)
                        bmp
                    }
                } catch (_: Throwable) {
                    null
                }
            }
        }
    }

    fun extractPdfSelectionContext(glyphs: List<PdfGlyphBox>, startGlyphIdx: Int): Triple<Int, Int, String> {
        if (glyphs.isEmpty()) return Triple(0, 0, "")
        val sentenceBreaks = setOf('。', '！', '？', '!', '?', '；', ';', '\n')
        var charOffset = 0
        var totalChars = 0
        for (i in glyphs.indices) {
            val nonWs = glyphs[i].text.count { !it.isWhitespace() }
            if (i < startGlyphIdx) charOffset += nonWs
            totalChars += nonWs
        }
        var sLo = startGlyphIdx.coerceIn(0, glyphs.lastIndex)
        while (sLo > 0 && glyphs[sLo - 1].text.none { it in sentenceBreaks }) {
            sLo--
            if (startGlyphIdx - sLo >= 60) break
        }
        var sHi = startGlyphIdx.coerceIn(0, glyphs.lastIndex)
        while (sHi < glyphs.lastIndex && glyphs[sHi].text.none { it in sentenceBreaks }) {
            sHi++
            if (sHi - startGlyphIdx >= 80) break
        }
        val sentence = glyphs.subList(sLo, sHi + 1).joinToString("") { it.text }.trim()
        return Triple(charOffset, totalChars.coerceAtLeast(1), sentence)
    }

    if (turnMode == ReaderTurnMode.SCROLL) {
        var scrollScale by remember(file.absolutePath) { mutableFloatStateOf(1f) }
        var scrollOffset by remember(file.absolutePath) { mutableStateOf(Offset.Zero) }
        var viewportSize by remember { mutableStateOf(IntSize.Zero) }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(theme.bgColor)
                .clipToBounds()
                .onSizeChanged { viewportSize = it }
                .pointerInput(Unit) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scrollScale > 1.08f) {
                                scrollScale = 1f
                                scrollOffset = Offset.Zero
                            } else {
                                scrollScale = 2.0f
                                scrollOffset = Offset.Zero
                            }
                        },
                        onTap = { onTapCenter() }
                    )
                }
                .pointerInput(Unit) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        do {
                            val event = awaitPointerEvent()
                            val pressedCount = event.changes.count { it.pressed }
                            if (pressedCount >= 2) {
                                val zoomChange = event.calculateZoom()
                                val panChange = event.calculatePan()
                                val nextScale = (scrollScale * zoomChange).coerceIn(1f, 4f)
                                scrollScale = nextScale
                                scrollOffset = if (nextScale > 1.02f) {
                                    val maxX = size.width * (nextScale - 1f) / 2f
                                    val maxY = size.height * (nextScale - 1f) / 2f
                                    Offset(
                                        x = (scrollOffset.x + panChange.x).coerceIn(-maxX, maxX),
                                        y = (scrollOffset.y + panChange.y).coerceIn(-maxY, maxY)
                                    )
                                } else {
                                    Offset.Zero
                                }
                                event.changes.forEach { it.consume() }
                            } else if (scrollScale > 1.02f && pressedCount == 1) {
                                val panChange = event.calculatePan()
                                if (kotlin.math.abs(panChange.x) > kotlin.math.abs(panChange.y) * 1.15f && kotlin.math.abs(panChange.x) > 1.5f) {
                                    val maxX = size.width * (scrollScale - 1f) / 2f
                                    scrollOffset = scrollOffset.copy(
                                        x = (scrollOffset.x + panChange.x).coerceIn(-maxX, maxX)
                                    )
                                    event.changes.forEach { it.consume() }
                                }
                            }
                        } while (event.changes.any { it.pressed })
                    }
                }
        ) {
        LazyColumn(
            state = listState,
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    scaleX = scrollScale
                    scaleY = scrollScale
                    translationX = scrollOffset.x
                    translationY = scrollOffset.y
                },
            contentPadding = PaddingValues(vertical = 10.dp, horizontal = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            items(safeCount) { page ->
                var bmp by remember(file.absolutePath, page) { mutableStateOf<Bitmap?>(bitmapCache.get(page)) }
                var pageLayout by remember(file.absolutePath, page) { mutableStateOf<PdfPageLayout?>(null) }
                var itemSize by remember(page) { mutableStateOf(IntSize.Zero) }
                var selStart by remember(page, clearSelectionToken) { mutableIntStateOf(-1) }
                var selEnd by remember(page, clearSelectionToken) { mutableIntStateOf(-1) }
                LaunchedEffect(file.absolutePath, page) {
                    if (bmp == null) bmp = loadPageBitmap(page)
                    if (pageLayout == null) pageLayout = PdfTextExtractor.extractPageLayout(context, file, page)
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 360.dp)
                        .onSizeChanged { itemSize = it }
                        .pointerInput(page, pageLayout, bmp) {
                            val layout = pageLayout ?: return@pointerInput
                            val curBmp = bmp ?: return@pointerInput
                            if (layout.glyphs.isEmpty()) return@pointerInput
                            var dragCursor = Offset.Zero
                            detectDragGesturesAfterLongPress(
                                onDragStart = { startPos ->
                                    dragCursor = startPos
                                    val w = size.width.toFloat().coerceAtLeast(1f)
                                    val h = size.height.toFloat().coerceAtLeast(1f)
                                    val nx = (startPos.x / w).coerceIn(0f, 1f)
                                    val ny = (startPos.y / h).coerceIn(0f, 1f)
                                    var bestIdx = -1
                                    var bestDist = Float.MAX_VALUE
                                    for (i in layout.glyphs.indices) {
                                        val g = layout.glyphs[i]
                                        val d = hypot(nx - (g.left + g.right) / 2f, (ny - (g.top + g.bottom) / 2f) * 1.4f)
                                        if (d < bestDist) { bestDist = d; bestIdx = i }
                                    }
                                    if (bestIdx >= 0 && bestDist <= 0.16f) {
                                        selStart = bestIdx
                                        selEnd = bestIdx
                                    }
                                },
                                onDrag = { change, dragAmount ->
                                    change.consume()
                                    dragCursor += dragAmount
                                    val w = size.width.toFloat().coerceAtLeast(1f)
                                    val h = size.height.toFloat().coerceAtLeast(1f)
                                    val nx = (dragCursor.x / w).coerceIn(0f, 1f)
                                    val ny = (dragCursor.y / h).coerceIn(0f, 1f)
                                    var bestIdx = -1
                                    var bestDist = Float.MAX_VALUE
                                    for (i in layout.glyphs.indices) {
                                        val g = layout.glyphs[i]
                                        val d = hypot(nx - (g.left + g.right) / 2f, (ny - (g.top + g.bottom) / 2f) * 1.4f)
                                        if (d < bestDist) { bestDist = d; bestIdx = i }
                                    }
                                    if (bestIdx >= 0 && bestDist <= 0.16f && selStart >= 0) {
                                        selEnd = bestIdx
                                    }
                                },
                                onDragEnd = {
                                    if (selStart >= 0 && selEnd >= 0) {
                                        val lo = minOf(selStart, selEnd)
                                        val hi = maxOf(selStart, selEnd)
                                        val effLo = if (lo == hi) (lo - 6).coerceAtLeast(0) else lo
                                        val effHi = if (lo == hi) (hi + 12).coerceAtMost(layout.glyphs.lastIndex) else hi
                                        selStart = effLo
                                        selEnd = effHi
                                        val slice = layout.glyphs.subList(effLo, effHi + 1)
                                        val picked = slice.joinToString("") { it.text }.trim()
                                        if (picked.isNotEmpty()) {
                                            val h = size.height.toFloat()
                                            val (charOff, totalCh, ctxSent) = extractPdfSelectionContext(layout.glyphs, effLo)
                                            onTextSelected(
                                                picked,
                                                (slice.minOf { it.top } * h).coerceAtLeast(80f),
                                                (slice.maxOf { it.bottom } * h).coerceAtLeast(140f),
                                                layout.fullText,
                                                charOff,
                                                totalCh,
                                                ctxSent
                                            )
                                        }
                                    }
                                },
                                onDragCancel = {
                                    selStart = -1
                                    selEnd = -1
                                }
                            )
                        },
                    contentAlignment = Alignment.Center
                ) {
                    val currentBmp = bmp
                    if (currentBmp != null) {
                        Image(
                            bitmap = currentBmp.asImageBitmap(),
                            contentDescription = "PDF 第 ${page + 1} 页",
                            contentScale = ContentScale.FillWidth,
                            colorFilter = if (theme.isDark) darkPdfFilter else null,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(4.dp))
                        )
                        val layout = pageLayout
                        if (layout != null && selStart >= 0 && selEnd >= 0 && itemSize.width > 0 && itemSize.height > 0) {
                            val lo = minOf(selStart, selEnd).coerceIn(0, layout.glyphs.lastIndex)
                            val hi = maxOf(selStart, selEnd).coerceIn(0, layout.glyphs.lastIndex)
                            val highlightColor = theme.detailColor.copy(alpha = 0.34f)
                            ComposeCanvas(modifier = Modifier.matchParentSize()) {
                                for (i in lo..hi) {
                                    val g = layout.glyphs[i]
                                    drawRect(
                                        color = highlightColor,
                                        topLeft = Offset(g.left * size.width, g.top * size.height),
                                        size = Size(
                                            ((g.right - g.left) * size.width).coerceAtLeast(4f),
                                            ((g.bottom - g.top) * size.height).coerceAtLeast(8f)
                                        )
                                    )
                                }
                            }
                        }
                    } else {
                        CircularProgressIndicator(color = theme.detailColor)
                    }
                }
            }
        }
        if (scrollScale > 1.05f) {
            Surface(
                onClick = {
                    scrollScale = 1f
                    scrollOffset = Offset.Zero
                },
                shape = RoundedCornerShape(999.dp),
                color = Color(0xCC1E1E22),
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 12.dp, end = 12.dp)
            ) {
                Text(
                    text = String.format(L10n.t("%.1f× · 复位", "%.1f× · Reset"), scrollScale),
                    color = Color.White,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                )
            }
        }
        }
        return
    }

    HorizontalPager(
        state = pagerState,
        modifier = Modifier
            .fillMaxSize()
            .background(theme.bgColor),
        beyondViewportPageCount = 1
    ) { page ->
        var bmp by remember(file.absolutePath, page) { mutableStateOf<Bitmap?>(bitmapCache.get(page)) }
        var pageLayout by remember(file.absolutePath, page) { mutableStateOf<PdfPageLayout?>(null) }
        var scale by remember(page) { mutableFloatStateOf(1f) }
        var offset by remember(page) { mutableStateOf(Offset.Zero) }
        var boxSize by remember(page) { mutableStateOf(IntSize.Zero) }
        var selStart by remember(page, clearSelectionToken) { mutableIntStateOf(-1) }
        var selEnd by remember(page, clearSelectionToken) { mutableIntStateOf(-1) }

        LaunchedEffect(file.absolutePath, page) {
            if (bmp == null) {
                bmp = loadPageBitmap(page)
            }
            if (pageLayout == null) {
                pageLayout = PdfTextExtractor.extractPageLayout(context, file, page)
            }
        }

        fun computeFitImageRect(bmpW: Int, bmpH: Int, containerW: Float, containerH: Float): Rect {
            if (bmpW <= 0 || bmpH <= 0 || containerW <= 0f || containerH <= 0f) {
                return Rect(0f, 0f, containerW, containerH)
            }
            val fitScale = minOf(containerW / bmpW, containerH / bmpH)
            val drawnW = bmpW * fitScale * scale
            val drawnH = bmpH * fitScale * scale
            val cx = containerW / 2f + offset.x
            val cy = containerH / 2f + offset.y
            return Rect(cx - drawnW / 2f, cy - drawnH / 2f, cx + drawnW / 2f, cy + drawnH / 2f)
        }

        fun findNearestGlyph(glyphs: List<PdfGlyphBox>, imgRect: Rect, point: Offset, containerW: Float, containerH: Float): Int {
            if (glyphs.isEmpty() || imgRect.width <= 0f || imgRect.height <= 0f) return -1
            val cxBox = containerW / 2f
            val cyBox = containerH / 2f
            val unscaledX = cxBox + (point.x - cxBox - offset.x) / scale.coerceAtLeast(0.5f)
            val unscaledY = cyBox + (point.y - cyBox - offset.y) / scale.coerceAtLeast(0.5f)
            val nx = ((unscaledX - imgRect.left) / imgRect.width).coerceIn(0f, 1f)
            val ny = ((unscaledY - imgRect.top) / imgRect.height).coerceIn(0f, 1f)
            var bestIdx = -1
            var bestDist = Float.MAX_VALUE
            for (i in glyphs.indices) {
                val g = glyphs[i]
                val cx = (g.left + g.right) / 2f
                val cy = (g.top + g.bottom) / 2f
                val d = hypot(nx - cx, (ny - cy) * 1.4f)
                if (d < bestDist) {
                    bestDist = d
                    bestIdx = i
                }
            }
            return if (bestDist <= 0.14f) bestIdx else -1
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .onSizeChanged { boxSize = it }
                .pointerInput(page) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scale > 1.05f) {
                                scale = 1f
                                offset = Offset.Zero
                            } else {
                                scale = 2.0f
                            }
                        },
                        onTap = { pos ->
                            if (selStart >= 0 && selEnd >= 0) {
                                selStart = -1
                                selEnd = -1
                                onTapCenter()
                                return@detectTapGestures
                            }
                            if (scale <= 1.05f) {
                                val w = size.width.toFloat().coerceAtLeast(1f)
                                when {
                                    pos.x < w * 0.24f && page > 0 ->
                                        scope.launch { pagerState.animateScrollToPage(page - 1) }
                                    pos.x > w * 0.76f && page + 1 < safeCount ->
                                        scope.launch { pagerState.animateScrollToPage(page + 1) }
                                    else -> onTapCenter()
                                }
                            } else {
                                onTapCenter()
                            }
                        }
                    )
                }
                .pointerInput(page, pageLayout, bmp, scale, offset) {
                    val layout = pageLayout ?: return@pointerInput
                    val curBmp = bmp ?: return@pointerInput
                    if (layout.glyphs.isEmpty()) return@pointerInput
                    var dragCursor = Offset.Zero
                    detectDragGesturesAfterLongPress(
                        onDragStart = { startPos ->
                            dragCursor = startPos
                                val imgRect = computeFitImageRect(curBmp.width, curBmp.height, size.width.toFloat(), size.height.toFloat())
                                val hit = findNearestGlyph(layout.glyphs, imgRect, startPos, size.width.toFloat(), size.height.toFloat())
                                if (hit >= 0) {
                                    selStart = hit
                                    selEnd = hit
                                }
                            },
                            onDrag = { change, dragAmount ->
                                change.consume()
                                dragCursor += dragAmount
                                val imgRect = computeFitImageRect(curBmp.width, curBmp.height, size.width.toFloat(), size.height.toFloat())
                                val hit = findNearestGlyph(layout.glyphs, imgRect, dragCursor, size.width.toFloat(), size.height.toFloat())
                                if (hit >= 0 && selStart >= 0) {
                                    selEnd = hit
                                }
                            },
                            onDragEnd = {
                                if (selStart >= 0 && selEnd >= 0) {
                                    val lo = minOf(selStart, selEnd)
                                    val hi = maxOf(selStart, selEnd)
                                    val effLo = if (lo == hi) (lo - 6).coerceAtLeast(0) else lo
                                    val effHi = if (lo == hi) (hi + 12).coerceAtMost(layout.glyphs.lastIndex) else hi
                                    selStart = effLo
                                    selEnd = effHi
                                    val slice = layout.glyphs.subList(effLo, effHi + 1)
                                    val picked = slice.joinToString("") { it.text }.trim()
                                    val imgRect = computeFitImageRect(curBmp.width, curBmp.height, size.width.toFloat(), size.height.toFloat())
                                    val cyBox = size.height.toFloat() / 2f
                                    val rawTop = imgRect.top + slice.minOf { it.top } * imgRect.height
                                    val rawBot = imgRect.top + slice.maxOf { it.bottom } * imgRect.height
                                    val topPx = cyBox + (rawTop - cyBox) * scale + offset.y
                                    val botPx = cyBox + (rawBot - cyBox) * scale + offset.y
                                    if (picked.isNotEmpty()) {
                                        val (charOff, totalCh, ctxSent) = extractPdfSelectionContext(layout.glyphs, effLo)
                                        onTextSelected(picked, topPx, botPx, layout.fullText, charOff, totalCh, ctxSent)
                                    }
                                }
                            },
                        onDragCancel = {
                            selStart = -1
                            selEnd = -1
                        }
                    )
                }
                .pointerInput(page) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        do {
                            val event = awaitPointerEvent()
                            val pressedCount = event.changes.count { it.pressed }
                            // Only intercept gestures when pinching (2+ fingers) OR already zoomed in.
                            // Single-finger horizontal drags at 1x zoom pass straight through to HorizontalPager!
                            if (pressedCount >= 2 || scale > 1.02f) {
                                val zoomChange = event.calculateZoom()
                                val panChange = event.calculatePan()
                                val nextScale = (scale * zoomChange).coerceIn(1f, 4f)
                                scale = nextScale
                                offset = if (nextScale > 1.02f) {
                                    Offset(
                                        x = (offset.x + panChange.x).coerceIn(-size.width * (nextScale - 1f) / 2f, size.width * (nextScale - 1f) / 2f),
                                        y = (offset.y + panChange.y).coerceIn(-size.height * (nextScale - 1f) / 2f, size.height * (nextScale - 1f) / 2f)
                                    )
                                } else {
                                    Offset.Zero
                                }
                                if (pressedCount >= 2 || scale > 1.02f) {
                                    event.changes.forEach { it.consume() }
                                }
                            }
                        } while (event.changes.any { it.pressed })
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            val currentBmp = bmp
            if (currentBmp != null) {
                Image(
                    bitmap = currentBmp.asImageBitmap(),
                    contentDescription = "PDF 第 ${page + 1} 页",
                    contentScale = ContentScale.Fit,
                    colorFilter = if (theme.isDark) darkPdfFilter else null,
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(4.dp)
                        .graphicsLayer {
                            scaleX = scale
                            scaleY = scale
                            translationX = offset.x
                            translationY = offset.y
                        }
                )
                val layout = pageLayout
                if (layout != null && selStart >= 0 && selEnd >= 0 && boxSize.width > 0 && boxSize.height > 0) {
                    val lo = minOf(selStart, selEnd).coerceIn(0, layout.glyphs.lastIndex)
                    val hi = maxOf(selStart, selEnd).coerceIn(0, layout.glyphs.lastIndex)
                    val imgRect = computeFitImageRect(currentBmp.width, currentBmp.height, boxSize.width.toFloat(), boxSize.height.toFloat())
                    val highlightColor = theme.detailColor.copy(alpha = 0.34f)
                    ComposeCanvas(
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer {
                                scaleX = scale
                                scaleY = scale
                                translationX = offset.x
                                translationY = offset.y
                            }
                    ) {
                        for (i in lo..hi) {
                            val g = layout.glyphs[i]
                            val left = imgRect.left + g.left * imgRect.width
                            val top = imgRect.top + g.top * imgRect.height
                            val w = ((g.right - g.left) * imgRect.width).coerceAtLeast(4f)
                            val h = ((g.bottom - g.top) * imgRect.height).coerceAtLeast(8f)
                            drawRect(
                                color = highlightColor,
                                topLeft = Offset(left, top),
                                size = Size(w, h)
                            )
                        }
                    }
                }
                if (scale > 1.05f) {
                    Surface(
                        onClick = {
                            scale = 1f
                            offset = Offset.Zero
                        },
                        shape = RoundedCornerShape(999.dp),
                        color = Color(0xCC1E1E22),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = 12.dp, end = 12.dp)
                    ) {
                        Text(
                            text = String.format(L10n.t("%.1f× · 复位", "%.1f× · Reset"), scale),
                            color = Color.White,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                        )
                    }
                }
            } else {
                CircularProgressIndicator()
            }
        }
    }
}

@Composable
private fun ComicCanvasViewer(
    chapters: List<BookChapter>,
    pageIndex: Int,
    onPageChanged: (Int) -> Unit,
    onTapCenter: () -> Unit
) {
    val safeCount = chapters.size.coerceAtLeast(1)
    val pagerState = rememberPagerState(
        initialPage = pageIndex.coerceIn(0, safeCount - 1),
        pageCount = { safeCount }
    )
    val scope = rememberCoroutineScope()

    LaunchedEffect(pageIndex) {
        val target = pageIndex.coerceIn(0, safeCount - 1)
        if (pagerState.currentPage != target) {
            pagerState.scrollToPage(target)
        }
    }
    LaunchedEffect(pagerState.currentPage) {
        if (pagerState.currentPage != pageIndex) {
            onPageChanged(pagerState.currentPage)
        }
    }

    HorizontalPager(
        state = pagerState,
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black),
        beyondViewportPageCount = 1
    ) { page ->
        val chapter = chapters.getOrNull(page)
        var scale by remember(page) { mutableFloatStateOf(1f) }
        var offset by remember(page) { mutableStateOf(Offset.Zero) }
        val bmp = remember(chapter?.htmlBody) {
            val html = chapter?.htmlBody ?: return@remember null
            val b64Match = Regex("""base64,([A-Za-z0-9+/=\s]+)""").find(html)
            val b64 = b64Match?.groupValues?.getOrNull(1)?.replace("\n", "")?.replace("\r", "") ?: return@remember null
            try {
                val bytes = android.util.Base64.decode(b64, android.util.Base64.DEFAULT)
                android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            } catch (_: Throwable) {
                null
            }
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .pointerInput(page) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scale > 1.05f) {
                                scale = 1f
                                offset = Offset.Zero
                            } else {
                                scale = 1.85f
                            }
                        },
                        onTap = { pos ->
                            if (scale <= 1.05f) {
                                val w = size.width.toFloat().coerceAtLeast(1f)
                                when {
                                    pos.x < w * 0.24f && page > 0 ->
                                        scope.launch { pagerState.animateScrollToPage(page - 1) }
                                    pos.x > w * 0.76f && page + 1 < safeCount ->
                                        scope.launch { pagerState.animateScrollToPage(page + 1) }
                                    else -> onTapCenter()
                                }
                            } else {
                                onTapCenter()
                            }
                        }
                    )
                }
                .pointerInput(page) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        do {
                            val event = awaitPointerEvent()
                            val pressedCount = event.changes.count { it.pressed }
                            if (pressedCount >= 2 || scale > 1.02f) {
                                val zoomChange = event.calculateZoom()
                                val panChange = event.calculatePan()
                                val nextScale = (scale * zoomChange).coerceIn(1f, 4f)
                                scale = nextScale
                                offset = if (nextScale > 1.02f) {
                                    Offset(
                                        x = (offset.x + panChange.x).coerceIn(-size.width * (nextScale - 1f) / 2f, size.width * (nextScale - 1f) / 2f),
                                        y = (offset.y + panChange.y).coerceIn(-size.height * (nextScale - 1f) / 2f, size.height * (nextScale - 1f) / 2f)
                                    )
                                } else {
                                    Offset.Zero
                                }
                                if (pressedCount >= 2 || scale > 1.02f) {
                                    event.changes.forEach { it.consume() }
                                }
                            }
                        } while (event.changes.any { it.pressed })
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            if (bmp != null) {
                Image(
                    bitmap = bmp.asImageBitmap(),
                    contentDescription = "漫画第 ${page + 1} 页",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            scaleX = scale
                            scaleY = scale
                            translationX = offset.x
                            translationY = offset.y
                        }
                )
            } else {
                CircularProgressIndicator(color = Color.White)
            }
        }
    }
}

/**
 * 对齐 iOS `EchoReaderIOSWKWebView`：屏蔽 Android/华为 EMUI 系统原生浮窗选词菜单（复制/分享/全选），
 * 同时保留系统蓝色选词拖动手柄，让阅声自带的深色 5 键胶囊栏干净悬浮在选区附近、零重叠。
 */
private class EchoReaderWebView(context: Context) : WebView(context) {
    override fun startActionMode(callback: ActionMode.Callback?): ActionMode? {
        return super.startActionMode(wrapSuppressMenuCallback(callback))
    }

    override fun startActionMode(callback: ActionMode.Callback?, type: Int): ActionMode? {
        return super.startActionMode(wrapSuppressMenuCallback(callback), type)
    }

    private fun wrapSuppressMenuCallback(delegate: ActionMode.Callback?): ActionMode.Callback? {
        if (delegate == null) return null
        return if (delegate is ActionMode.Callback2) {
            object : ActionMode.Callback2() {
                override fun onCreateActionMode(mode: ActionMode?, menu: Menu?): Boolean {
                    menu?.clear()
                    return true
                }

                override fun onPrepareActionMode(mode: ActionMode?, menu: Menu?): Boolean {
                    menu?.clear()
                    return false
                }

                override fun onActionItemClicked(mode: ActionMode?, item: MenuItem?): Boolean = false

                override fun onDestroyActionMode(mode: ActionMode?) {
                    delegate.onDestroyActionMode(mode)
                }

                override fun onGetContentRect(mode: ActionMode?, view: View?, outRect: android.graphics.Rect?) {
                    outRect?.set(-10000, -10000, -10000, -10000)
                }
            }
        } else {
            object : ActionMode.Callback {
                override fun onCreateActionMode(mode: ActionMode?, menu: Menu?): Boolean {
                    menu?.clear()
                    return true
                }

                override fun onPrepareActionMode(mode: ActionMode?, menu: Menu?): Boolean {
                    menu?.clear()
                    return false
                }

                override fun onActionItemClicked(mode: ActionMode?, item: MenuItem?): Boolean = false

                override fun onDestroyActionMode(mode: ActionMode?) {
                    delegate.onDestroyActionMode(mode)
                }
            }
        }
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun EpubWebView(
    html: String,
    onWebViewReady: (WebView) -> Unit,
    onPageFinished: () -> Unit,
    onToggleChrome: () -> Unit,
    onSelectionChanged: (String) -> Unit,
    onSelectionRectChanged: (String, Float?, Float?, Int?, Int?, String) -> Unit = { text, _, _, _, _, _ -> onSelectionChanged(text) },
    onScrollFractionChanged: (Double) -> Unit,
    onChapterBoundary: (Boolean) -> Unit,
    onScrolledAwayFromSpoken: (Boolean) -> Unit = {},
    onLinkClick: (String) -> Unit = {}
) {
    val toggleState by rememberUpdatedState(onToggleChrome)
    val selectionState by rememberUpdatedState(onSelectionChanged)
    val selectionRectState by rememberUpdatedState(onSelectionRectChanged)
    val finishedState by rememberUpdatedState(onPageFinished)
    val scrollState by rememberUpdatedState(onScrollFractionChanged)
    val boundaryState by rememberUpdatedState(onChapterBoundary)
    val scrolledAwayState by rememberUpdatedState(onScrolledAwayFromSpoken)
    val linkClickState by rememberUpdatedState(onLinkClick)

    AndroidView(
        modifier = Modifier.fillMaxSize(),
        factory = { ctx ->
            EchoReaderWebView(ctx).apply {
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.allowFileAccess = true
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                addJavascriptInterface(object {
                    @JavascriptInterface
                    fun toggleChrome() {
                        post { toggleState() }
                    }

                    @JavascriptInterface
                    fun onSelection(text: String) {
                        post { selectionState(text.trim()) }
                    }

                    @JavascriptInterface
                    fun onSelectionWithRect(text: String, topPx: Float, bottomPx: Float) {
                        post {
                            val trimmed = text.trim()
                            if (trimmed.isEmpty()) {
                                selectionRectState("", null, null, null, null, "")
                            } else {
                                selectionRectState(trimmed, topPx, bottomPx, null, null, "")
                            }
                        }
                    }

                    @JavascriptInterface
                    fun onSelectionDetail(
                        text: String,
                        topPx: Float,
                        bottomPx: Float,
                        charOffset: Int,
                        totalChars: Int,
                        contextSentence: String
                    ) {
                        post {
                            val trimmed = text.trim()
                            if (trimmed.isEmpty()) {
                                selectionRectState("", null, null, null, null, "")
                            } else {
                                selectionRectState(
                                    trimmed,
                                    topPx,
                                    bottomPx,
                                    if (charOffset >= 0) charOffset else null,
                                    if (totalChars > 0) totalChars else null,
                                    contextSentence.trim()
                                )
                            }
                        }
                    }

                    @JavascriptInterface
                    fun onScrollFraction(frac: Double) {
                        post { scrollState(frac.coerceIn(0.0, 1.0)) }
                    }

                    @JavascriptInterface
                    fun onChapterBoundary(forward: Boolean) {
                        post { boundaryState(forward) }
                    }

                    @JavascriptInterface
                    fun onSpokenVisible(visible: Boolean) {
                        post { scrolledAwayState(!visible) }
                    }
                }, "EchoBridge")
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        view: WebView?,
                        request: android.webkit.WebResourceRequest?
                    ): Boolean {
                        val url = request?.url?.toString() ?: return false
                        return handleInternalWebLink(view, url, linkClickState)
                    }

                    @Deprecated("Deprecated in Java")
                    override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                        if (url.isNullOrBlank()) return false
                        return handleInternalWebLink(view, url, linkClickState)
                    }

                    override fun onPageFinished(view: WebView?, url: String?) {
                        super.onPageFinished(view, url)
                        finishedState()
                    }
                }
                onWebViewReady(this)
            }
        },
        update = { webView ->
            if (webView.tag != html) {
                webView.tag = html
                webView.loadDataWithBaseURL("file:///android_asset/", html, "text/html", "UTF-8", null)
            }
        }
    )
}

private fun handleInternalWebLink(view: WebView?, rawUrl: String, onLinkClick: (String) -> Unit): Boolean {
    if (rawUrl.startsWith("http://", ignoreCase = true) || rawUrl.startsWith("https://", ignoreCase = true)) {
        return true // 离线阅读器不跳出外部网页
    }
    if (rawUrl.startsWith("mailto:", ignoreCase = true) || rawUrl.startsWith("javascript:", ignoreCase = true)) {
        return true
    }
    // 剥离 loadDataWithBaseURL 拼接的 file:///android_asset/ 前缀
    val stripped = rawUrl
        .removePrefix("file:///android_asset/")
        .removePrefix("file:///")
    if (stripped.startsWith("#")) {
        val anchor = stripped.removePrefix("#")
        val esc = escapeJsString(anchor)
        view?.evaluateJavascript(
            "(function(){var el=document.getElementById('$esc')||document.getElementsByName('$esc')[0];if(el)el.scrollIntoView({behavior:'smooth',block:'start'});})();",
            null
        )
        return true
    }
    onLinkClick(stripped)
    return true
}

internal fun resolveEpubLinkChapterIndex(rawHref: String, currentResourcePath: String, chapters: List<BookChapter>): Int? {
    val cleanHref = try {
        java.net.URLDecoder.decode(rawHref.substringBefore("#").substringBefore("?"), "UTF-8")
    } catch (_: Exception) {
        rawHref.substringBefore("#").substringBefore("?")
    }.trim().trimStart('/')
    if (cleanHref.isEmpty()) return null

    // 1. 相对当前章节目录解析路径（处理 ../ 与 ./）
    val baseDir = currentResourcePath.substringBeforeLast('/', "")
    val combined = if (baseDir.isNotEmpty() && !cleanHref.startsWith(baseDir + "/")) "$baseDir/$cleanHref" else cleanHref
    val parts = ArrayList<String>()
    for (seg in combined.split('/')) {
        when (seg) {
            "", "." -> continue
            ".." -> if (parts.isNotEmpty()) parts.removeAt(parts.lastIndex)
            else -> parts.add(seg)
        }
    }
    val resolved = parts.joinToString("/").lowercase()
    val targetBase = cleanHref.substringAfterLast('/').lowercase()

    // 精准路径匹配
    chapters.indexOfFirst { it.resourcePath.lowercase() == resolved }.takeIf { it >= 0 }?.let { return it }
    // 相对路径直接匹配
    chapters.indexOfFirst { it.resourcePath.lowercase() == cleanHref.lowercase() }.takeIf { it >= 0 }?.let { return it }
    // 后缀匹配（如 Text/ch01.xhtml 匹配 OEBPS/Text/ch01.xhtml）
    chapters.indexOfFirst { it.resourcePath.lowercase().endsWith("/$resolved") || it.resourcePath.lowercase().endsWith("/${cleanHref.lowercase()}") }
        .takeIf { it >= 0 }?.let { return it }
    // 文件名匹配兜底（如 ch01.xhtml）
    if (targetBase.isNotEmpty()) {
        chapters.indexOfFirst { it.resourcePath.substringAfterLast('/').lowercase() == targetBase }
            .takeIf { it >= 0 }?.let { return it }
    }
    return null
}

private fun exportNotesToMarkdown(book: BookRecord, highlights: List<HighlightRecord>): String = buildString {
    appendLine(L10n.t("# 《${book.title}》阅读笔记", "# ${book.title} — Reading Notes"))
    appendLine()
    appendLine(L10n.t("- 作者：${book.author}", "- Author: ${book.author}"))
    appendLine(L10n.t("- 笔记数：${highlights.size}", "- Notes: ${highlights.size}"))
    appendLine()
    for (hl in highlights) {
        appendLine("## ${hl.chapterTitle.ifBlank { L10n.t("第 ${hl.chapterIndex + 1} 章", "Chapter ${hl.chapterIndex + 1}") }}")
        appendLine()
        appendLine("> ${hl.quote}")
        if (hl.note.isNotBlank()) {
            appendLine()
            appendLine(L10n.t("想法：${hl.note}", "Note: ${hl.note}"))
        }
        appendLine()
    }
}

private fun escapeJsString(s: String): String =
    s.replace("\\", "\\\\")
        .replace("'", "\\'")
        .replace("\n", "\\n")
        .replace("\r", "")

private fun buildReaderHtml(
    bodyHtml: String,
    theme: ReaderTheme,
    fontFamily: ReaderFontFamily,
    settings: ReaderSettings,
    hasPrevChapter: Boolean = true,
    hasNextChapter: Boolean = true
): String {
    val isEn = L10n.isEnglish
    val indentCss = if (settings.firstLineIndent) "2em" else "0"
    val paragraphBottomEm = if (isEn && !settings.firstLineIndent) maxOf(settings.paragraphSpacing, 0.85) else settings.paragraphSpacing
    val textAlignCss = if (isEn) "left" else "justify"
    val englishTypographyCss = if (isEn) {
        "font-kerning: normal; font-variant-ligatures: common-ligatures; text-rendering: optimizeLegibility; -webkit-hyphens: auto; hyphens: auto; overflow-wrap: break-word;"
    } else {
        "word-break: break-word;"
    }
    val fontWeightCss = ReaderFontWeight.fromKey(settings.fontWeight).cssWeight
    val isPaginated = ReaderTurnMode.fromKey(settings.turnMode) == ReaderTurnMode.PAGINATED
    val hlStyle = HighlightStyle.fromKey(settings.highlightStyle)
    val paginatedCss = if (isPaginated) """
  html, body {
    width: 100%;
    height: 100%;
    overflow: hidden;
  }
  #echo-pager {
    box-sizing: border-box;
    width: 100vw;
    height: 100vh;
    overflow-x: auto;
    overflow-y: hidden;
    -webkit-overflow-scrolling: touch;
  }
  #echo-content {
    box-sizing: border-box;
    height: 100vh;
    padding: 20px ${settings.horizontalPadding}px 44px ${settings.horizontalPadding}px;
    column-width: calc(100vw - ${settings.horizontalPadding * 2}px);
    column-gap: ${settings.horizontalPadding * 2}px;
    column-fill: auto;
    -webkit-column-fill: auto;
    word-break: break-word;
  }
""" else """
  #echo-content {
    box-sizing: border-box;
    padding: 20px ${settings.horizontalPadding}px 96px ${settings.horizontalPadding}px;
    word-break: break-word;
  }
"""
    val markCss = when (hlStyle) {
        HighlightStyle.MARKER -> """
    background: ${theme.selectedHex};
    border-radius: 4px;
    padding: 1px 0;
    box-shadow: inset 0 -2px 0 ${theme.detailHex};
"""
        HighlightStyle.UNDERLINE -> """
    background: transparent;
    text-decoration: underline;
    text-decoration-color: ${theme.detailHex};
    text-decoration-thickness: 2px;
    text-underline-offset: 3px;
"""
        HighlightStyle.WAVY -> """
    background: transparent;
    text-decoration: underline wavy;
    text-decoration-color: ${theme.detailHex};
    text-decoration-thickness: 1.5px;
    text-underline-offset: 3px;
"""
    }
    return """
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
<style>
  @font-face {
    font-family: 'LXGW WenKai Lite';
    src: url('file:///android_asset/fonts/LXGWWenKaiLite-Regular.ttf') format('truetype');
  }
  @font-face {
    font-family: 'FandolKai';
    src: url('file:///android_asset/fonts/FandolKai-Regular.otf') format('opentype');
  }
  @font-face {
    font-family: 'FandolSong';
    src: url('file:///android_asset/fonts/FandolSong-Regular.otf') format('opentype');
  }
  @font-face {
    font-family: 'Inter';
    font-weight: 300;
    src: url('file:///android_asset/fonts/Inter-Light.ttf') format('truetype');
  }
  @font-face {
    font-family: 'Inter';
    font-weight: 400;
    src: url('file:///android_asset/fonts/Inter-Regular.ttf') format('truetype');
  }
  html, body {
    margin: 0;
    padding: 0;
    background: ${theme.bgHex};
    color: ${theme.textHex};
    font-family: ${fontFamily.cssFamily};
    font-weight: $fontWeightCss;
    font-size: ${settings.fontSize}px;
    line-height: ${settings.lineHeight};
    -webkit-font-smoothing: antialiased;
    $englishTypographyCss
  }
  $paginatedCss
  p, div, span, li, blockquote, td, th, h1, h2, h3, h4 {
    font-family: inherit !important;
  }
  p {
    text-indent: $indentCss;
    text-align: $textAlignCss;
    margin: 0 0 ${paragraphBottomEm}em 0;
    transition: opacity 0.22s ease;
  }
  img { max-width: 100%; height: auto; border-radius: 6px; }
  h1, h2, h3, h4 { font-weight: 600; line-height: 1.4; margin: 1.1em 0 0.55em 0; }
  blockquote {
    margin: 0.9em 0;
    padding: 0.45em 0.95em;
    border-left: 3px solid ${theme.detailHex};
    background: ${theme.sideHex}55;
    border-radius: 0 8px 8px 0;
    text-indent: 0;
  }
  pre {
    margin: 0.9em 0;
    padding: 12px 14px;
    background: ${theme.sideHex}88;
    border-radius: 8px;
    overflow-x: auto;
    font-size: 0.86em;
    line-height: 1.55;
  }
  code {
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    font-size: 0.88em;
    background: ${theme.sideHex}77;
    padding: 1px 5px;
    border-radius: 4px;
  }
  pre code { background: transparent; padding: 0; }
  ul, ol { margin: 0.6em 0 0.9em 0; padding-left: 1.5em; }
  li { margin: 0.25em 0; }
  hr { border: none; border-top: 1px solid ${theme.textHex}24; margin: 1.3em 0; }
  mark.echo-tts {
    color: inherit;
    $markCss
  }
  body.echo-spotlight-active p,
  body.echo-spotlight-active li,
  body.echo-spotlight-active blockquote {
    opacity: 0.34;
  }
  body.echo-spotlight-active .echo-tts-host {
    opacity: 1 !important;
  }
</style>
</head>
<body>
<div id="echo-pager"><div id="echo-content">
$bodyHtml
</div></div>
<script>
(function() {
  var touchStartX = 0, touchStartY = 0, touchDidMove = false, lastScrollAt = 0;
  var touchStartAtTop = false, touchStartAtBottom = false;
  var manualPauseUntil = 0;
  var isPaginatedMode = ${if (isPaginated) "true" else "false"};
  var hasPrevChapter = ${if (hasPrevChapter) "true" else "false"};
  var hasNextChapter = ${if (hasNextChapter) "true" else "false"};
  var pagerEl = document.getElementById('echo-pager');
  var boundaryArmedDir = 0;
  var boundaryArmTimer = null;
  var boundaryHintTimer = null;

  function showBoundaryHint(msg) {
    var el = document.getElementById('echo-boundary-hint');
    if (!el) {
      el = document.createElement('div');
      el.id = 'echo-boundary-hint';
      el.style.cssText = 'position:fixed;left:50%;bottom:28px;transform:translateX(-50%);padding:8px 16px;border-radius:999px;background:rgba(28,28,30,0.84);color:#fff;font-size:13px;font-family:sans-serif;z-index:99999;pointer-events:none;white-space:nowrap;box-shadow:0 4px 14px rgba(0,0,0,0.22);opacity:0;transition:opacity 0.2s ease;';
      document.body && document.body.appendChild(el);
    }
    el.textContent = msg;
    el.style.opacity = '1';
    clearTimeout(boundaryHintTimer);
    boundaryHintTimer = setTimeout(function() {
      if (el) el.style.opacity = '0';
    }, 1800);
  }

  function triggerChapterBoundary(forward, force) {
    if (forward && !hasNextChapter) {
      showBoundaryHint('${escapeJsString(L10n.t("已是本书最后一章", "Last chapter of the book"))}');
      return;
    }
    if (!forward && !hasPrevChapter) {
      showBoundaryHint('${escapeJsString(L10n.t("已是本书第一章", "First chapter of the book"))}');
      return;
    }
    var dir = forward ? 1 : -1;
    if (force || boundaryArmedDir === dir) {
      boundaryArmedDir = 0;
      clearTimeout(boundaryArmTimer);
      var el = document.getElementById('echo-boundary-hint');
      if (el) el.style.opacity = '0';
      if (window.EchoBridge && window.EchoBridge.onChapterBoundary) {
        window.EchoBridge.onChapterBoundary(forward);
      }
      return;
    }
    boundaryArmedDir = dir;
    clearTimeout(boundaryArmTimer);
    boundaryArmTimer = setTimeout(function() { boundaryArmedDir = 0; }, 2500);
    if (isPaginatedMode) {
      showBoundaryHint(forward
        ? '${escapeJsString(L10n.t("已到本章末尾 · 再翻一次或用力左滑进入下一章", "End of chapter · Swipe left again for next chapter"))}'
        : '${escapeJsString(L10n.t("已到本章开头 · 再翻一次或用力右滑返回上一章", "Start of chapter · Swipe right again for previous chapter"))}');
    } else {
      showBoundaryHint(forward
        ? '${escapeJsString(L10n.t("已到本章末尾 · 再上拉或用力上滑进入下一章", "End of chapter · Pull up again for next chapter"))}'
        : '${escapeJsString(L10n.t("已到本章开头 · 再下拉或用力下滑返回上一章", "Start of chapter · Pull down again for previous chapter"))}');
    }
  }

  function pageWidth() {
    return (pagerEl && pagerEl.clientWidth) ? pagerEl.clientWidth : (window.innerWidth || 1);
  }

  function maxPagerX() {
    if (!pagerEl) return 0;
    return Math.max(0, pagerEl.scrollWidth - pageWidth());
  }

  function snapToPage(targetPage, smooth) {
    if (!pagerEl) return;
    var pw = pageWidth();
    var maxX = maxPagerX();
    var maxPage = Math.max(0, Math.round(maxX / pw));
    var clamped = Math.max(0, Math.min(maxPage, targetPage));
    var left = Math.min(maxX, clamped * pw);
    if (smooth) {
      pagerEl.scrollTo({ left: left, behavior: 'smooth' });
    } else {
      pagerEl.scrollLeft = left;
    }
    reportProgress();
  }

  function turnPage(forward, forceBoundary) {
    if (!isPaginatedMode || !pagerEl) return;
    var pw = pageWidth();
    var maxX = maxPagerX();
    var curPage = Math.round(pagerEl.scrollLeft / pw);
    var maxPage = Math.max(0, Math.round(maxX / pw));
    if (forward) {
      if (curPage >= maxPage && pagerEl.scrollLeft >= maxX - 8) {
        triggerChapterBoundary(true, !!forceBoundary);
      } else {
        snapToPage(curPage + 1, true);
      }
    } else {
      if (curPage <= 0 && pagerEl.scrollLeft <= 8) {
        triggerChapterBoundary(false, !!forceBoundary);
      } else {
        snapToPage(curPage - 1, true);
      }
    }
  }

  function reportProgress() {
    if (!window.EchoBridge || !window.EchoBridge.onScrollFraction) return;
    if (isPaginatedMode && pagerEl) {
      var maxX = maxPagerX();
      var frac = maxX > 0 ? Math.min(1, Math.max(0, pagerEl.scrollLeft / maxX)) : 1;
      window.EchoBridge.onScrollFraction(frac);
    } else {
      var doc = document.documentElement;
      var maxY = Math.max(0, doc.scrollHeight - window.innerHeight);
      var frac = maxY > 0 ? Math.min(1, Math.max(0, window.scrollY / maxY)) : 0;
      window.EchoBridge.onScrollFraction(frac);
    }
  }

  document.addEventListener('touchstart', function(e) {
    touchDidMove = false;
    if (e.touches && e.touches.length === 1) {
      touchStartX = e.touches[0].clientX;
      touchStartY = e.touches[0].clientY;
      var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
      touchStartAtTop = window.scrollY <= 14;
      touchStartAtBottom = window.scrollY >= maxY - 14;
    } else {
      touchDidMove = true;
      touchStartAtTop = false;
      touchStartAtBottom = false;
    }
  }, { passive: true });

  document.addEventListener('touchmove', function(e) {
    if (!e.touches || e.touches.length !== 1) { touchDidMove = true; return; }
    if (Math.abs(e.touches[0].clientX - touchStartX) > 10 || Math.abs(e.touches[0].clientY - touchStartY) > 10) {
      touchDidMove = true;
      manualPauseUntil = Date.now() + 2500;
    }
  }, { passive: true });

  document.addEventListener('touchend', function(e) {
    if (!e.changedTouches || e.changedTouches.length !== 1) return;
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
    var dx = e.changedTouches[0].clientX - touchStartX;
    var dy = e.changedTouches[0].clientY - touchStartY;
    if (isPaginatedMode) {
      if (Math.abs(dx) > 42 && Math.abs(dx) > Math.abs(dy) * 1.2) {
        turnPage(dx < 0, Math.abs(dx) > 110);
      } else if (pagerEl && touchDidMove) {
        var pw = pageWidth();
        snapToPage(Math.round(pagerEl.scrollLeft / pw), true);
      }
    } else {
      if (touchStartAtBottom && dy < -45 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        triggerChapterBoundary(true, Math.abs(dy) > 105);
      } else if (touchStartAtTop && dy > 45 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        triggerChapterBoundary(false, Math.abs(dy) > 105);
      }
    }
  }, { passive: true });

  function checkSpokenVisibility() {
    var mark = document.querySelector('mark.echo-tts');
    if (!mark) return;
    var r = mark.getBoundingClientRect();
    var vw = window.innerWidth || 1;
    var vh = window.innerHeight || 1;
    var visible = isPaginatedMode
      ? (r.right > 0 && r.left < vw)
      : (r.bottom > 0 && r.top < vh);
    if (window.EchoBridge && window.EchoBridge.onSpokenVisible) {
      window.EchoBridge.onSpokenVisible(visible);
    }
  }

  window.__echoScrollToSpoken = function() {
    manualPauseUntil = 0;
    var mark = document.querySelector('mark.echo-tts');
    if (!mark) return;
    if (isPaginatedMode && pagerEl) {
      var pr = pagerEl.getBoundingClientRect();
      var mr = mark.getBoundingClientRect();
      var pw = pageWidth();
      var targetLeft = pagerEl.scrollLeft + (mr.left - pr.left);
      snapToPage(Math.floor(targetLeft / pw), true);
    } else {
      mark.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
    if (window.EchoBridge && window.EchoBridge.onSpokenVisible) {
      window.EchoBridge.onSpokenVisible(true);
    }
  };

  var scrollTarget = isPaginatedMode && pagerEl ? pagerEl : window;
  var reportTimer = null;
  scrollTarget.addEventListener('scroll', function() {
    lastScrollAt = Date.now();
    clearTimeout(reportTimer);
    reportTimer = setTimeout(function() {
      reportProgress();
      checkSpokenVisibility();
    }, 180);
  }, { passive: true });

  document.addEventListener('click', function(e) {
    if (touchDidMove) { touchDidMove = false; return; }
    if (Date.now() - lastScrollAt < 300) return;
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
    if (isPaginatedMode) {
      var w = pageWidth();
      var ratio = e.clientX / w;
      if (ratio < 0.25) {
        turnPage(false, false);
        return;
      }
      if (ratio > 0.75) {
        turnPage(true, false);
        return;
      }
    }
    if (window.EchoBridge) window.EchoBridge.toggleChrome();
  });

  function extractSelectionContext(range) {
    var root = document.getElementById('echo-content') || document.body;
    var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    var full = '';
    var startPos = -1;
    var node;
    var startContainer = range.startContainer;
    var startOffset = range.startOffset;
    // Normalize element container start to first descendant text node if needed
    if (startContainer && startContainer.nodeType !== 3 && startContainer.childNodes && startContainer.childNodes.length > 0) {
      var child = startContainer.childNodes[Math.min(startOffset, startContainer.childNodes.length - 1)];
      if (child) {
        var sub = document.createTreeWalker(child, NodeFilter.SHOW_TEXT);
        var firstTxt = sub.nextNode();
        if (firstTxt) { startContainer = firstTxt; startOffset = 0; }
      }
    }
    var prevBlock = null;
    while ((node = walker.nextNode())) {
      var blk = node.parentElement && node.parentElement.closest ? node.parentElement.closest('p,h1,h2,h3,h4,h5,h6,li,blockquote,div') : null;
      if (prevBlock && blk && blk !== prevBlock && full.length > 0 && full[full.length - 1] !== '\n') {
        full += '\n';
      }
      prevBlock = blk;
      var v = node.nodeValue || '';
      if (node === startContainer) {
        var before = v.slice(0, startOffset).replace(/\s+/g, '');
        startPos = full.length + before.length;
      }
      full += v.replace(/\s+/g, '');
    }
    if (startPos < 0) return { offset: -1, total: full.length, sentence: '' };
    var breaks = /[。！？!?；;\n]/;
    var lo = startPos;
    while (lo > 0 && !breaks.test(full[lo - 1]) && (startPos - lo) < 80) lo--;
    var hi = startPos;
    while (hi < full.length && !breaks.test(full[hi]) && (hi - startPos) < 120) hi++;
    if (hi < full.length && breaks.test(full[hi]) && full[hi] !== '\n') hi++;
    var sentence = full.slice(lo, hi).replace(/\n+/g, '').trim();
    var nonNlOffset = full.slice(0, startPos).replace(/\n+/g, '').length;
    var nonNlTotal = full.replace(/\n+/g, '').length;
    return { offset: nonNlOffset, total: nonNlTotal, sentence: sentence };
  }

  var selTimer = null;
  document.addEventListener('selectionchange', function() {
    clearTimeout(selTimer);
    selTimer = setTimeout(function() {
      var selObj = window.getSelection();
      var sel = (selObj || '').toString().trim();
      if (!sel || !selObj || selObj.rangeCount === 0) {
        if (window.EchoBridge && window.EchoBridge.onSelectionDetail) {
          window.EchoBridge.onSelectionDetail('', -1, -1, -1, 0, '');
        } else if (window.EchoBridge && window.EchoBridge.onSelectionWithRect) {
          window.EchoBridge.onSelectionWithRect('', -1, -1);
        } else if (window.EchoBridge) {
          window.EchoBridge.onSelection('');
        }
        return;
      }
      var range = selObj.getRangeAt(0);
      var r = range.getBoundingClientRect();
      var dpr = window.devicePixelRatio || 1;
      var ctx = extractSelectionContext(range);
      if (window.EchoBridge && window.EchoBridge.onSelectionDetail) {
        window.EchoBridge.onSelectionDetail(sel, r.top * dpr, r.bottom * dpr, ctx.offset, ctx.total, ctx.sentence);
      } else if (window.EchoBridge && window.EchoBridge.onSelectionWithRect) {
        window.EchoBridge.onSelectionWithRect(sel, r.top * dpr, r.bottom * dpr);
      } else if (window.EchoBridge) {
        window.EchoBridge.onSelection(sel);
      }
    }, 180);
  });

  function clearMarks() {
    var marks = document.querySelectorAll('mark.echo-tts');
    marks.forEach(function(m) {
      var parent = m.parentNode;
      if (!parent) return;
      while (m.firstChild) parent.insertBefore(m.firstChild, m);
      parent.removeChild(m);
      parent.normalize();
    });
    document.querySelectorAll('.echo-tts-host').forEach(function(el) { el.classList.remove('echo-tts-host'); });
  }

  function highlightSentence(sentence) {
    var needle = sentence.replace(/\s+/g, '');
    if (needle.length < 2) return null;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    var nodes = [];
    var norm = '';
    var map = [];
    var n;
    while ((n = walker.nextNode())) {
      var v = n.nodeValue || '';
      for (var i = 0; i < v.length; i++) {
        if (!/\s/.test(v[i])) {
          norm += v[i];
          map.push({ node: n, offset: i });
        }
      }
    }
    var idx = norm.indexOf(needle);
    if (idx < 0 && needle.length > 12) idx = norm.indexOf(needle.slice(0, 12));
    if (idx < 0) return null;
    var endIdx = Math.min(idx + needle.length - 1, map.length - 1);
    var startInfo = map[idx];
    var endInfo = map[endIdx];
    try {
      var range = document.createRange();
      range.setStart(startInfo.node, startInfo.offset);
      range.setEnd(endInfo.node, endInfo.offset + 1);
      var mark = document.createElement('mark');
      mark.className = 'echo-tts';
      range.surroundContents(mark);
      return mark;
    } catch (e) {
      // Fallback for cross-node sentence: highlight start node segment
      try {
        var r2 = document.createRange();
        r2.setStart(startInfo.node, startInfo.offset);
        r2.setEnd(startInfo.node, startInfo.node.nodeValue.length);
        var m2 = document.createElement('mark');
        m2.className = 'echo-tts';
        r2.surroundContents(m2);
        return m2;
      } catch (e2) {
        return null;
      }
    }
  }

  function ensureVisible() {
    if (Date.now() < manualPauseUntil) return;
    var mark = document.querySelector('mark.echo-tts');
    if (!mark) return;
    var r = mark.getBoundingClientRect();
    var bottomMargin = Math.max(110, Math.round(window.innerHeight * 0.18));
    if (r.top < 72 || r.bottom > window.innerHeight - bottomMargin) {
      mark.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
  }

  window.__echoRestoreScroll = function(frac) {
    setTimeout(function() {
      var f = Math.max(0, Math.min(1, Number(frac) || 0));
      if (isPaginatedMode && pagerEl) {
        var maxX = maxPagerX();
        var pw = pageWidth();
        if (maxX > 20) {
          var targetPage = Math.round((maxX * f) / pw);
          snapToPage(targetPage, false);
        }
      } else {
        var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
        if (maxY > 20) window.scrollTo(0, Math.round(maxY * f));
      }
    }, 80);
  };

  window.addEventListener('resize', function() {
    setTimeout(ensureVisible, 140);
  });

  window.__echoHighlightSpoken = function(sentence, spotlight) {
    clearMarks();
    if (!sentence) {
      document.body.classList.remove('echo-spotlight-active');
      return;
    }
    var mark = highlightSentence(sentence);
    if (mark && spotlight) {
      document.body.classList.add('echo-spotlight-active');
      var host = mark.closest ? mark.closest('p, li, blockquote, h1, h2, h3') : null;
      if (host) host.classList.add('echo-tts-host');
    } else {
      document.body.classList.remove('echo-spotlight-active');
    }
    ensureVisible();
  };
})();
</script>
</body>
</html>
""".trimIndent()
}
