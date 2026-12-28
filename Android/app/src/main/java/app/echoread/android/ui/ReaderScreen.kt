package app.echoread.android.ui

import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.LruCache
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.content.FileProvider
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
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
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.echoread.android.core.*
import app.echoread.android.speech.CustomTTSClient
import app.echoread.android.speech.OfflineVoicePackManager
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
    DisposableEffect(parsedBook, chapterIndex) {
        speech.nowPlayingBookTitle = book.title
        speech.nowPlayingChapterTitle = parsedBook?.chapters?.getOrNull(chapterIndex)?.title ?: book.title
        speech.onSentenceChanged = { idx ->
            latestSpokenIdx = idx
            val now = System.currentTimeMillis()
            if (now - lastSpokenPersistAtMs >= 15_000L) {
                lastSpokenPersistAtMs = now
                persistCurrentProgress(spokenSentIdx = idx)
            }
        }
        speech.onChapterFinished = {
            val chapters = parsedBook?.chapters.orEmpty()
            if (chapterIndex + 1 < chapters.size) {
                chapterIndex += 1
                val nextChap = chapters[chapterIndex]
                speech.nowPlayingChapterTitle = nextChap.title
                speech.start(nextChap.plainText)
            } else {
                speech.stop()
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
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = theme.textColor)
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
                                text = if (book.format == "pdf") "第 ${pdfPageIndex + 1} / $totalCount 页"
                                else (currentChapter?.title ?: ""),
                                fontSize = 11.sp,
                                color = theme.textColor.copy(alpha = 0.6f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (book.format != "pdf") {
                            IconButton(onClick = { showSearchSheet = true }) {
                                Icon(Icons.Default.Search, contentDescription = "全书搜索", tint = theme.textColor)
                            }
                        }
                        IconButton(onClick = {
                            val excerpt = if (book.format == "pdf") {
                                "PDF 第 ${pdfPageIndex + 1} 页"
                            } else {
                                currentChapter?.plainText?.take(48).orEmpty()
                            }
                            onToggleBookmark(
                                BookmarkRecord(
                                    bookId = book.id,
                                    chapterIndex = chapterIndex,
                                    chapterTitle = currentChapter?.title ?: "第 ${chapterIndex + 1} 章",
                                    excerpt = excerpt,
                                    pdfPage = pdfPageIndex
                                )
                            )
                        }) {
                            Icon(
                                if (isCurrentBookmarked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                                contentDescription = "书签",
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
                        onPageChanged = { newPage -> pdfPageIndex = newPage },
                        onTapCenter = { showChrome = !showChrome }
                    )
                } else if (book.format == "cbz" || book.format == "cbr") {
                    ComicCanvasViewer(
                        chapters = parsedBook?.chapters.orEmpty(),
                        pageIndex = chapterIndex,
                        onPageChanged = { newPage -> chapterIndex = newPage },
                        onTapCenter = { showChrome = !showChrome }
                    )
                } else if (currentChapter != null) {
                    val htmlDoc = remember(
                        currentChapter.index,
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
                            settings = settings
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
                        }
                    )
                }

                // Compact Dark Selection Action Bar
                if (selectedText.isNotBlank() && book.format != "pdf") {
                    Surface(
                        color = Color(0xF52B2B2E),
                        shape = RoundedCornerShape(14.dp),
                        shadowElevation = 8.dp,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = 16.dp, start = 16.dp, end = 16.dp)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(16.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            SelectionActionChip("划线") {
                                onAddHighlight(
                                    HighlightRecord(
                                        bookId = book.id,
                                        chapterIndex = chapterIndex,
                                        chapterTitle = currentChapter?.title ?: "",
                                        quote = selectedText,
                                        color = HighlightColor.YELLOW.key
                                    )
                                )
                                selectedText = ""
                            }
                            SelectionActionChip("写想法") {
                                draftNote = ""
                                showNoteDialog = true
                            }
                            SelectionActionChip("从这里听") {
                                val snippet = selectedText
                                selectedText = ""
                                currentChapter?.let {
                                    speech.nowPlayingBookTitle = book.title
                                    speech.nowPlayingChapterTitle = it.title
                                    speech.start(it.plainText, startingAtSnippet = snippet)
                                }
                            }
                            SelectionActionChip("取消") { selectedText = "" }
                        }
                    }
                }

                // Floating circular "听" button (when chrome is visible, drawer is closed, and speech bar isn't open; hidden for PDF & pure-image comics)
                if (showChrome && !isSpeechBarVisible && activeDrawer == null && book.format != "pdf" && book.format != "cbz" && book.format != "cbr") {
                    Surface(
                        onClick = {
                            activeDrawer = null
                            currentChapter?.let {
                                val resume = if (book.lastSpokenChapterIndex == chapterIndex && book.lastSpokenSentenceIndex > 0) {
                                    book.lastSpokenSentenceIndex
                                } else null
                                speech.nowPlayingBookTitle = book.title
                                speech.nowPlayingChapterTitle = it.title
                                speech.start(it.plainText, startingAtIndex = resume)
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
                            Text("听", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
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
                                    val voiceLabel = when (settings.speechVoiceName) {
                                        OfflineVoicePackManager.FEMALE_VOICE_ID -> "离线 · 温润女声"
                                        OfflineVoicePackManager.MALE_VOICE_ID -> "离线 · 沉稳男声"
                                        CustomTTSClient.VOICE_ID -> "自定义 TTS"
                                        else -> availableVoices.firstOrNull { it.id == settings.speechVoiceName }?.label?.take(10)
                                            ?: "音色：系统离线"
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
                                        text = speechState.sleepRemainingMinutes?.let { "定时 ${it}分" } ?: "定时关闭",
                                        fontSize = 11.sp,
                                        color = if (speechState.sleepRemainingMinutes != null) theme.detailColor else theme.textColor.copy(alpha = 0.85f),
                                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                                    )
                                }
                                DropdownMenu(expanded = showSleepMenu, onDismissRequest = { showSleepMenu = false }) {
                                    listOf(null to "关闭定时", 15 to "15 分钟后停止", 30 to "30 分钟后停止", 60 to "60 分钟后停止").forEach { (mins, label) ->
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
                            DrawerTab.PROGRESS -> {
                                Column(modifier = Modifier.padding(horizontal = 18.dp, vertical = 14.dp)) {
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                                        StatColumn("$progressPct%", "阅读进度", theme)
                                        StatColumn("${(book.readingSeconds / 60).coerceAtLeast(1)}分钟", "阅读时长", theme)
                                        StatColumn("${bookHighlights.size}条", "笔记", theme)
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
                                    Text("阅读配色", fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.65f))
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
                                    // 1. 字号 A- / Slider / A+ + 快捷预设
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text("字号", fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f), modifier = Modifier.width(34.dp))
                                        Surface(
                                            onClick = { onUpdateSettings(settings.copy(fontSize = (settings.fontSize - 1).coerceAtLeast(14))) },
                                            shape = RoundedCornerShape(8.dp),
                                            color = theme.textColor.copy(alpha = 0.08f)
                                        ) {
                                            Text("A-", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = theme.textColor, modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp))
                                        }
                                        Slider(
                                            value = settings.fontSize.toFloat(),
                                            onValueChange = { onUpdateSettings(settings.copy(fontSize = it.toInt())) },
                                            valueRange = 14f..28f,
                                            modifier = Modifier.weight(1f),
                                            colors = sliderColors
                                        )
                                        Surface(
                                            onClick = { onUpdateSettings(settings.copy(fontSize = (settings.fontSize + 1).coerceAtMost(28))) },
                                            shape = RoundedCornerShape(8.dp),
                                            color = theme.textColor.copy(alpha = 0.08f)
                                        ) {
                                            Text("A+", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = theme.textColor, modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp))
                                        }
                                        Text("${settings.fontSize}", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.detailColor, modifier = Modifier.width(22.dp))
                                    }
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                        listOf("小" to 15, "标准" to 17, "偏大" to 20, "超大" to 24).forEach { (label, size) ->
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

                                    // 2. 字体选择
                                    Text("字体", fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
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
                                                        ReaderFontFamily.WENKAI -> "文楷"
                                                        ReaderFontFamily.SONGTI -> "宋体"
                                                        ReaderFontFamily.INTER -> "Inter"
                                                        ReaderFontFamily.KAITI -> "楷体"
                                                    },
                                                    fontSize = 12.sp,
                                                    color = if (active) theme.detailColor else theme.textColor,
                                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                                                    modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
                                                    maxLines = 1
                                                )
                                            }
                                        }
                                    }

                                    // 3. 字重 + 翻页模式
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Text("字重", fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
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
                                            Text("翻页", fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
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
                                                            text = m.displayName.take(2),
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
                                        label = "字号",
                                        valueText = "${settings.fontSize}",
                                        value = settings.fontSize.toFloat(),
                                        valueRange = 14f..28f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(fontSize = it.toInt())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = "边距",
                                        valueText = "${settings.horizontalPadding}",
                                        value = settings.horizontalPadding.toFloat(),
                                        valueRange = 10f..44f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(horizontalPadding = it.toInt())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = "行距",
                                        valueText = "%.1f".format(settings.lineHeight),
                                        value = settings.lineHeight.toFloat(),
                                        valueRange = 1.35f..2.25f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(lineHeight = it.toDouble())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = "段距",
                                        valueText = "%.1f".format(settings.paragraphSpacing),
                                        value = settings.paragraphSpacing.toFloat(),
                                        valueRange = 0.25f..1.6f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(paragraphSpacing = it.toDouble())) }
                                    )
                                    EchoCapsuleSlider(
                                        label = "亮度",
                                        valueText = if (settings.screenBrightness < 0f) "自动" else "${(settings.screenBrightness * 100).toInt()}%",
                                        value = if (settings.screenBrightness < 0f) 0.5f else settings.screenBrightness,
                                        valueRange = 0.08f..1.0f,
                                        theme = theme,
                                        onValueChange = { onUpdateSettings(settings.copy(screenBrightness = it)) }
                                    )

                                    // 5. 划线样式
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                        Text("划线样式", fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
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
                                                label = { Text("首行缩进", fontSize = 12.sp) },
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
                                                label = { Text("聚光灯听读", fontSize = 12.sp) },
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
                                            Text("恢复默认", fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.65f))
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
                                            "离线语音包（1男1女）· 自定义 TTS 接口  ›",
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            color = theme.detailColor
                                        )
                                    }
                                }
                            }
                            null -> Unit
                        }

                        // 5-Icon Bottom Dock: 目录 | 笔记 | 进度 | 主题 | 排版
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 6.dp, vertical = 6.dp),
                            horizontalArrangement = Arrangement.SpaceAround
                        ) {
                            DockItem(Icons.AutoMirrored.Filled.List, "目录", false, theme) {
                                activeDrawer = null
                                showTocSheet = true
                            }
                            DockItem(Icons.Default.EditNote, "笔记", false, theme) {
                                activeDrawer = null
                                showNotesSheet = true
                            }
                            DockItem(Icons.Default.Tune, "进度", activeDrawer == DrawerTab.PROGRESS, theme) {
                                activeDrawer = if (activeDrawer == DrawerTab.PROGRESS) null else DrawerTab.PROGRESS
                            }
                            DockItem(Icons.Default.WbSunny, "主题", activeDrawer == DrawerTab.THEME, theme) {
                                activeDrawer = if (activeDrawer == DrawerTab.THEME) null else DrawerTab.THEME
                            }
                            DockItem(Icons.Default.TextFields, "排版", activeDrawer == DrawerTab.TYPOGRAPHY, theme) {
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
        ModalBottomSheet(onDismissRequest = { showTocSheet = false }, containerColor = theme.bgColor) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "目录 (${totalCount})",
                    fontSize = 16.sp,
                    fontWeight = if (tocTab == 0) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (tocTab == 0) theme.detailColor else theme.textColor.copy(alpha = 0.55f),
                    modifier = Modifier.clickable { tocTab = 0 }
                )
                Text(
                    "书签 (${bookBookmarks.size})",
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
                        Text("点击顶部书签图标即可添加书签", color = theme.textColor.copy(alpha = 0.55f))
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
                                    Text(bm.chapterTitle.ifBlank { "第 ${bm.chapterIndex + 1} 章" }, fontSize = 14.sp, fontWeight = FontWeight.Medium, color = theme.textColor)
                                    if (bm.excerpt.isNotBlank()) {
                                        Text(bm.excerpt, fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.6f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                IconButton(onClick = { onDeleteBookmark(bm) }, modifier = Modifier.size(28.dp)) {
                                    Icon(Icons.Default.Delete, contentDescription = "删除书签", tint = theme.textColor.copy(alpha = 0.5f), modifier = Modifier.size(16.dp))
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
                                    "第 ${idx + 1} 页",
                                    color = if (idx == pdfPageIndex) theme.detailColor else theme.textColor,
                                    fontWeight = if (idx == pdfPageIndex) FontWeight.SemiBold else FontWeight.Normal
                                )
                                if (idx == pdfPageIndex) Text("当前读到", fontSize = 12.sp, color = theme.detailColor)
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
                                if (chap.index == chapterIndex) Text("当前读到", fontSize = 12.sp, color = theme.detailColor)
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    // Notes Bottom Sheet (with Markdown Export & Quote Share Card trigger)
    if (showNotesSheet) {
        ModalBottomSheet(onDismissRequest = { showNotesSheet = false }, containerColor = theme.bgColor) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(book.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)
                    Text(
                        "已读 $progressPct% · 阅读 ${(book.readingSeconds / 60).coerceAtLeast(1)} 分钟 · 共 ${bookHighlights.size} 条笔记",
                        fontSize = 12.sp,
                        color = theme.textColor.copy(alpha = 0.6f)
                    )
                }
                if (bookHighlights.isNotEmpty()) {
                    TextButton(onClick = {
                        val md = exportNotesToMarkdown(book, bookHighlights)
                        val dir = File(context.cacheDir, "exports").also { it.mkdirs() }
                        val file = File(dir, "${book.title}_笔记.md")
                        file.writeText(md, Charsets.UTF_8)
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/markdown"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        context.startActivity(Intent.createChooser(intent, "导出 Markdown 笔记"))
                    }) {
                        Text("导出 MD", fontSize = 12.sp, color = theme.detailColor, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            HorizontalDivider(color = theme.textColor.copy(alpha = 0.1f))
            if (bookHighlights.isEmpty()) {
                Box(modifier = Modifier.fillMaxWidth().height(160.dp), contentAlignment = Alignment.Center) {
                    Text("在正文中长按选字即可划线或写想法", color = theme.textColor.copy(alpha = 0.55f))
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxWidth().heightIn(max = 420.dp)) {
                    items(bookHighlights, key = { it.id }) { hl ->
                        Surface(
                            color = theme.sideColor.copy(alpha = 0.5f),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 6.dp)
                                .clickable {
                                    chapterIndex = hl.chapterIndex
                                    showNotesSheet = false
                                }
                        ) {
                            Column(modifier = Modifier.padding(12.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        hl.chapterTitle.ifBlank { "第 ${hl.chapterIndex + 1} 章" },
                                        fontSize = 11.sp,
                                        color = theme.detailColor,
                                        modifier = Modifier.weight(1f)
                                    )
                                    IconButton(onClick = {
                                        showNotesSheet = false
                                        shareCardHighlight = hl
                                    }, modifier = Modifier.size(26.dp)) {
                                        Icon(Icons.Default.Share, contentDescription = "分享金句卡片", tint = theme.detailColor, modifier = Modifier.size(16.dp))
                                    }
                                    IconButton(onClick = { onDeleteHighlight(hl) }, modifier = Modifier.size(26.dp)) {
                                        Icon(Icons.Default.Delete, contentDescription = "删除", tint = theme.textColor.copy(alpha = 0.5f), modifier = Modifier.size(16.dp))
                                    }
                                }
                                Text(hl.quote, fontSize = 14.sp, color = theme.textColor)
                                if (hl.note.isNotBlank()) {
                                    Spacer(Modifier.height(6.dp))
                                    Text("想法：${hl.note}", fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    // Full-Book Search Bottom Sheet
    if (showSearchSheet) {
        val matches = remember(searchQuery, parsedBook) {
            val q = searchQuery.trim()
            if (q.length < 1) emptyList()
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
        ModalBottomSheet(onDismissRequest = { showSearchSheet = false }, containerColor = theme.bgColor) {
            Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp)) {
                OutlinedTextField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    placeholder = { Text("搜索全书正文…") },
                    leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                Spacer(Modifier.height(8.dp))
                Text("共命中 ${matches.size} 处", fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.6f))
            }
            LazyColumn(modifier = Modifier.fillMaxWidth().heightIn(max = 380.dp)) {
                items(matches) { (cIdx, cTitle, snippet) ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                chapterIndex = cIdx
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
            onDismiss = { shareCardHighlight = null }
        )
    }

    if (showVoiceMenu) {
        VoiceSettingsSheet(
            theme = theme,
            speech = speech,
            selectedVoiceId = settings.speechVoiceName,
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
            title = { Text("写想法") },
            text = {
                Column {
                    Text("「$selectedText」", fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = draftNote,
                        onValueChange = { draftNote = it },
                        placeholder = { Text("写下你的思考…") },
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
                }) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { showNoteDialog = false }) { Text("取消") }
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
    onPageChanged: (Int) -> Unit,
    onTapCenter: () -> Unit
) {
    val safeCount = pageCount.coerceAtLeast(1)
    val pagerState = rememberPagerState(
        initialPage = pageIndex.coerceIn(0, safeCount - 1),
        pageCount = { safeCount }
    )
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = pageIndex.coerceIn(0, safeCount - 1))
    val scope = rememberCoroutineScope()
    val renderMutex = remember(file.absolutePath) { Mutex() }
    val bitmapCache = remember(file.absolutePath) {
        object : LruCache<Int, Bitmap>(6) {}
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
            Triple(null as ParcelFileDescriptor?, null as PdfRenderer?, e.message ?: "PDF 打开失败（可能已加密或文件损坏）")
        }
    }
    DisposableEffect(file.absolutePath) {
        onDispose {
            runCatching { pdfState.second?.close() }
            runCatching { pdfState.first?.close() }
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
                text = pdfState.third ?: "无法渲染该 PDF 文件",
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
                        val maxDim = 2048f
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

    if (turnMode == ReaderTurnMode.SCROLL) {
        LazyColumn(
            state = listState,
            modifier = Modifier
                .fillMaxSize()
                .background(theme.bgColor)
                .pointerInput(Unit) { detectTapGestures(onTap = { onTapCenter() }) },
            contentPadding = PaddingValues(vertical = 10.dp, horizontal = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            items(safeCount) { page ->
                var bmp by remember(file.absolutePath, page) { mutableStateOf<Bitmap?>(bitmapCache.get(page)) }
                LaunchedEffect(file.absolutePath, page) {
                    if (bmp == null) bmp = loadPageBitmap(page)
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 360.dp),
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
                    } else {
                        CircularProgressIndicator(color = theme.detailColor)
                    }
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
        var scale by remember(page) { mutableFloatStateOf(1f) }
        var offset by remember(page) { mutableStateOf(Offset.Zero) }

        LaunchedEffect(file.absolutePath, page) {
            if (bmp == null) {
                bmp = loadPageBitmap(page)
            }
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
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
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(1f, 4f)
                        scale = nextScale
                        offset = if (nextScale > 1.02f) {
                            Offset(
                                x = (offset.x + pan.x).coerceIn(-size.width * (nextScale - 1f) / 2f, size.width * (nextScale - 1f) / 2f),
                                y = (offset.y + pan.y).coerceIn(-size.height * (nextScale - 1f) / 2f, size.height * (nextScale - 1f) / 2f)
                            )
                        } else {
                            Offset.Zero
                        }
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
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(1f, 4f)
                        scale = nextScale
                        offset = if (nextScale > 1.02f) {
                            Offset(
                                x = (offset.x + pan.x).coerceIn(-size.width * (nextScale - 1f) / 2f, size.width * (nextScale - 1f) / 2f),
                                y = (offset.y + pan.y).coerceIn(-size.height * (nextScale - 1f) / 2f, size.height * (nextScale - 1f) / 2f)
                            )
                        } else {
                            Offset.Zero
                        }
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

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun EpubWebView(
    html: String,
    onWebViewReady: (WebView) -> Unit,
    onPageFinished: () -> Unit,
    onToggleChrome: () -> Unit,
    onSelectionChanged: (String) -> Unit,
    onScrollFractionChanged: (Double) -> Unit,
    onChapterBoundary: (Boolean) -> Unit
) {
    val toggleState by rememberUpdatedState(onToggleChrome)
    val selectionState by rememberUpdatedState(onSelectionChanged)
    val finishedState by rememberUpdatedState(onPageFinished)
    val scrollState by rememberUpdatedState(onScrollFractionChanged)
    val boundaryState by rememberUpdatedState(onChapterBoundary)

    AndroidView(
        modifier = Modifier.fillMaxSize(),
        factory = { ctx ->
            WebView(ctx).apply {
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
                    fun onScrollFraction(frac: Double) {
                        post { scrollState(frac.coerceIn(0.0, 1.0)) }
                    }

                    @JavascriptInterface
                    fun onChapterBoundary(forward: Boolean) {
                        post { boundaryState(forward) }
                    }
                }, "EchoBridge")
                webViewClient = object : WebViewClient() {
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

private fun exportNotesToMarkdown(book: BookRecord, highlights: List<HighlightRecord>): String = buildString {
    appendLine("# 《${book.title}》阅读笔记")
    appendLine()
    appendLine("- 作者：${book.author}")
    appendLine("- 笔记数：${highlights.size}")
    appendLine()
    for (hl in highlights) {
        appendLine("## ${hl.chapterTitle.ifBlank { "第 ${hl.chapterIndex + 1} 章" }}")
        appendLine()
        appendLine("> ${hl.quote}")
        if (hl.note.isNotBlank()) {
            appendLine()
            appendLine("想法：${hl.note}")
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
    settings: ReaderSettings
): String {
    val indentCss = if (settings.firstLineIndent) "2em" else "0"
    val fontWeightCss = ReaderFontWeight.fromKey(settings.fontWeight).cssWeight
    val isPaginated = ReaderTurnMode.fromKey(settings.turnMode) == ReaderTurnMode.PAGINATED
    val hlStyle = HighlightStyle.fromKey(settings.highlightStyle)
    val paginatedCss = if (isPaginated) """
  body {
    column-width: calc(100vw - ${settings.horizontalPadding * 2}px);
    column-gap: ${settings.horizontalPadding * 2}px;
    height: calc(100vh - 40px);
    overflow-x: auto;
    overflow-y: hidden;
    -webkit-overflow-scrolling: touch;
  }
""" else ""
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
  }
  body {
    padding: 20px ${settings.horizontalPadding}px 96px ${settings.horizontalPadding}px;
    word-break: break-word;
  }
  $paginatedCss
  p {
    text-indent: $indentCss;
    margin: 0 0 ${settings.paragraphSpacing}em 0;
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
$bodyHtml
<script>
(function() {
  var touchStartX = 0, touchStartY = 0, touchDidMove = false, lastScrollAt = 0;
  var manualPauseUntil = 0;

  document.addEventListener('touchstart', function(e) {
    touchDidMove = false;
    if (e.touches && e.touches.length === 1) {
      touchStartX = e.touches[0].clientX;
      touchStartY = e.touches[0].clientY;
    } else {
      touchDidMove = true;
    }
  }, { passive: true });

  document.addEventListener('touchmove', function(e) {
    if (!e.touches || e.touches.length !== 1) { touchDidMove = true; return; }
    if (Math.abs(e.touches[0].clientX - touchStartX) > 8 || Math.abs(e.touches[0].clientY - touchStartY) > 8) {
      touchDidMove = true;
      manualPauseUntil = Date.now() + 2500;
    }
  }, { passive: true });

  window.addEventListener('scroll', function() {
    lastScrollAt = Date.now();
  }, { passive: true });

  var isPaginatedMode = ${if (isPaginated) "true" else "false"};
  document.addEventListener('click', function(e) {
    if (touchDidMove) { touchDidMove = false; return; }
    if (Date.now() - lastScrollAt < 350) return;
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
    if (isPaginatedMode) {
      var w = window.innerWidth || 1;
      var ratio = e.clientX / w;
      var maxX = Math.max(0, document.documentElement.scrollWidth - w);
      if (ratio < 0.25) {
        if (window.scrollX <= 4) {
          if (window.EchoBridge && window.EchoBridge.onChapterBoundary) window.EchoBridge.onChapterBoundary(false);
        } else {
          window.scrollTo({ left: Math.max(0, window.scrollX - w), behavior: 'smooth' });
        }
        return;
      }
      if (ratio > 0.75) {
        if (window.scrollX >= maxX - 4) {
          if (window.EchoBridge && window.EchoBridge.onChapterBoundary) window.EchoBridge.onChapterBoundary(true);
        } else {
          window.scrollTo({ left: Math.min(maxX, window.scrollX + w), behavior: 'smooth' });
        }
        return;
      }
    }
    if (window.EchoBridge) window.EchoBridge.toggleChrome();
  });

  var selTimer = null;
  document.addEventListener('selectionchange', function() {
    clearTimeout(selTimer);
    selTimer = setTimeout(function() {
      var sel = (window.getSelection() || '').toString().trim();
      if (window.EchoBridge) window.EchoBridge.onSelection(sel);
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

  var scrollTimer = null;
  function reportScroll() {
    if (!window.EchoBridge || !window.EchoBridge.onScrollFraction) return;
    var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
    var maxX = Math.max(0, document.documentElement.scrollWidth - window.innerWidth);
    var frac = 0;
    if (maxY > 20) frac = window.scrollY / maxY;
    else if (maxX > 20) frac = window.scrollX / maxX;
    window.EchoBridge.onScrollFraction(Math.max(0, Math.min(1, frac)));
  }
  window.addEventListener('scroll', function() {
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(reportScroll, 450);
  }, { passive: true });
  window.__echoRestoreScroll = function(frac) {
    setTimeout(function() {
      var f = Math.max(0, Math.min(1, Number(frac) || 0));
      var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
      var maxX = Math.max(0, document.documentElement.scrollWidth - window.innerWidth);
      if (maxY > 20) window.scrollTo(0, Math.round(maxY * f));
      else if (maxX > 20) window.scrollTo(Math.round(maxX * f), 0);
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
