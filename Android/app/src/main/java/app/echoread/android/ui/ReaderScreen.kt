package app.echoread.android.ui

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.echoread.android.core.*
import app.echoread.android.speech.ReaderSpeechController
import app.echoread.android.speech.SpeechPlayState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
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
    onToggleChromeFullscreen: (Boolean) -> Unit,
    onClose: () -> Unit
) {
    val context = LocalContext.current
    val settings = manifest.settings
    val theme = ReaderTheme.fromKey(settings.theme)
    val fontFamily = ReaderFontFamily.fromKey(settings.fontFamily)
    val speechState by speech.uiState.collectAsState()

    var parsedBook by remember(book.id) { mutableStateOf<ParsedBook?>(null) }
    var chapterIndex by remember(book.id) { mutableIntStateOf(book.currentChapterIndex) }
    var pdfPageIndex by remember(book.id) { mutableIntStateOf(book.currentPDFPage) }
    var showChrome by remember { mutableStateOf(true) }
    var activeDrawer by remember { mutableStateOf<DrawerTab?>(null) }
    var showTocSheet by remember { mutableStateOf(false) }
    var showNotesSheet by remember { mutableStateOf(false) }
    var selectedText by remember { mutableStateOf("") }
    var showNoteDialog by remember { mutableStateOf(false) }
    var draftNote by remember { mutableStateOf("") }
    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var webPageLoaded by remember { mutableStateOf(false) }

    val bookHighlights = remember(manifest.highlights, book.id) {
        manifest.highlights.filter { it.bookId == book.id }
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

    // Track reading time every 15s
    LaunchedEffect(book.id) {
        while (true) {
            delay(15_000)
            onUpdateBook(
                book.copy(
                    readingSeconds = book.readingSeconds + 15,
                    lastOpenedAt = System.currentTimeMillis()
                )
            )
        }
    }

    // Persist chapter/page progress
    fun persistCurrentProgress(spokenSentIdx: Int? = null) {
        val p = parsedBook ?: return
        val total = if (book.format == "pdf") p.pdfPageCount.coerceAtLeast(1) else p.chapters.size.coerceAtLeast(1)
        val cur = if (book.format == "pdf") pdfPageIndex else chapterIndex
        val frac = ((cur + 1).toDouble() / total.toDouble()).coerceIn(0.0, 1.0)
        onUpdateBook(
            book.copy(
                currentChapterIndex = chapterIndex,
                currentPDFPage = pdfPageIndex,
                totalChapters = total,
                progressFraction = frac,
                lastSpokenChapterIndex = if (spokenSentIdx != null) chapterIndex else book.lastSpokenChapterIndex,
                lastSpokenSentenceIndex = spokenSentIdx ?: book.lastSpokenSentenceIndex,
                lastOpenedAt = System.currentTimeMillis()
            )
        )
    }

    LaunchedEffect(chapterIndex, pdfPageIndex, parsedBook) {
        if (parsedBook != null) persistCurrentProgress()
    }

    // Wire speech callbacks
    DisposableEffect(parsedBook, chapterIndex) {
        speech.nowPlayingBookTitle = book.title
        speech.nowPlayingChapterTitle = parsedBook?.chapters?.getOrNull(chapterIndex)?.title ?: book.title
        speech.onSentenceChanged = { idx -> persistCurrentProgress(spokenSentIdx = idx) }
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
        onDispose { }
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
                        pageIndex = pdfPageIndex,
                        onTap = { showChrome = !showChrome }
                    )
                } else if (currentChapter != null) {
                    val htmlDoc = remember(currentChapter.index, theme.key, fontFamily.key, settings.fontSize, settings.lineHeight, settings.horizontalPadding, settings.firstLineIndent, settings.speechSpotlightMode) {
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
                            if (speechState.currentSentence.isNotEmpty()) {
                                val escaped = escapeJsString(speechState.currentSentence)
                                val spot = if (settings.speechSpotlightMode) "true" else "false"
                                webViewRef?.evaluateJavascript("window.__echoHighlightSpoken('$escaped', $spot);", null)
                            }
                        },
                        onToggleChrome = { showChrome = !showChrome },
                        onSelectionChanged = { selectedText = it }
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

                // Floating circular "听" button (when chrome is visible and speech bar isn't open)
                if (showChrome && !isSpeechBarVisible && book.format != "pdf") {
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
                                        colors = SliderDefaults.colors(thumbColor = theme.detailColor, activeTrackColor = theme.accentColor)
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
                                Column(modifier = Modifier.padding(horizontal = 18.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text("字号 ${settings.fontSize}pt", fontSize = 12.sp, color = theme.textColor, modifier = Modifier.width(72.dp))
                                        Slider(
                                            value = settings.fontSize.toFloat(),
                                            onValueChange = { onUpdateSettings(settings.copy(fontSize = it.toInt())) },
                                            valueRange = 14f..28f,
                                            modifier = Modifier.weight(1f),
                                            colors = SliderDefaults.colors(thumbColor = theme.detailColor, activeTrackColor = theme.accentColor)
                                        )
                                    }
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text("行距 ${"%.2f".format(settings.lineHeight)}", fontSize = 12.sp, color = theme.textColor, modifier = Modifier.width(72.dp))
                                        Slider(
                                            value = settings.lineHeight.toFloat(),
                                            onValueChange = { onUpdateSettings(settings.copy(lineHeight = it.toDouble())) },
                                            valueRange = 1.35f..2.25f,
                                            modifier = Modifier.weight(1f),
                                            colors = SliderDefaults.colors(thumbColor = theme.detailColor, activeTrackColor = theme.accentColor)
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
                                                    text = ff.displayName.take(4),
                                                    fontSize = 11.sp,
                                                    color = if (active) theme.detailColor else theme.textColor,
                                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                                    modifier = Modifier.padding(vertical = 8.dp),
                                                    maxLines = 1
                                                )
                                            }
                                        }
                                    }
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        FilterChip(
                                            selected = settings.firstLineIndent,
                                            onClick = { onUpdateSettings(settings.copy(firstLineIndent = !settings.firstLineIndent)) },
                                            label = { Text("首行缩进", fontSize = 12.sp) }
                                        )
                                        FilterChip(
                                            selected = settings.speechSpotlightMode,
                                            onClick = { onUpdateSettings(settings.copy(speechSpotlightMode = !settings.speechSpotlightMode)) },
                                            label = { Text("聚光灯听读", fontSize = 12.sp) }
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

    // TOC Bottom Sheet
    if (showTocSheet) {
        ModalBottomSheet(onDismissRequest = { showTocSheet = false }, containerColor = theme.bgColor) {
            Text(
                "全书目录",
                fontSize = 18.sp,
                fontWeight = FontWeight.SemiBold,
                color = theme.textColor,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp)
            )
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
            Spacer(Modifier.height(16.dp))
        }
    }

    // Notes Bottom Sheet
    if (showNotesSheet) {
        ModalBottomSheet(onDismissRequest = { showNotesSheet = false }, containerColor = theme.bgColor) {
            Column(modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
                Text(book.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)
                Text(
                    "已读 $progressPct% · 阅读 ${(book.readingSeconds / 60).coerceAtLeast(1)} 分钟 · 共 ${bookHighlights.size} 条笔记",
                    fontSize = 12.sp,
                    color = theme.textColor.copy(alpha = 0.6f)
                )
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
                                    IconButton(onClick = { onDeleteHighlight(hl) }, modifier = Modifier.size(24.dp)) {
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
private fun PdfPageViewer(file: File, pageIndex: Int, onTap: () -> Unit) {
    var bitmap by remember(file.absolutePath, pageIndex) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(file.absolutePath, pageIndex) {
        bitmap = withContext(Dispatchers.IO) {
            try {
                ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                    PdfRenderer(pfd).use { renderer ->
                        if (pageIndex in 0 until renderer.pageCount) {
                            renderer.openPage(pageIndex).use { page ->
                                val targetW = 1440
                                val scale = targetW.toFloat() / page.width.coerceAtLeast(1)
                                val targetH = (page.height * scale).toInt().coerceAtLeast(1)
                                val bmp = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
                                Canvas(bmp).drawColor(android.graphics.Color.WHITE)
                                page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                bmp
                            }
                        } else null
                    }
                }
            } catch (_: Exception) {
                null
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .pointerInput(Unit) { detectTapGestures(onTap = { onTap() }) },
        contentAlignment = Alignment.Center
    ) {
        bitmap?.let { bmp ->
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = "PDF 第 ${pageIndex + 1} 页",
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize().padding(8.dp)
            )
        } ?: CircularProgressIndicator()
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun EpubWebView(
    html: String,
    onWebViewReady: (WebView) -> Unit,
    onPageFinished: () -> Unit,
    onToggleChrome: () -> Unit,
    onSelectionChanged: (String) -> Unit
) {
    val toggleState by rememberUpdatedState(onToggleChrome)
    val selectionState by rememberUpdatedState(onSelectionChanged)
    val finishedState by rememberUpdatedState(onPageFinished)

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
    src: url('file:///android_asset/fonts/Inter-Regular.ttf') format('truetype');
  }
  html, body {
    margin: 0;
    padding: 0;
    background: ${theme.bgHex};
    color: ${theme.textHex};
    font-family: ${fontFamily.cssFamily};
    font-size: ${settings.fontSize}px;
    line-height: ${settings.lineHeight};
    -webkit-font-smoothing: antialiased;
  }
  body {
    padding: 20px ${settings.horizontalPadding}px 96px ${settings.horizontalPadding}px;
    word-break: break-word;
  }
  p {
    text-indent: $indentCss;
    margin: 0 0 ${settings.paragraphSpacing}em 0;
    transition: opacity 0.22s ease;
  }
  img { max-width: 100%; height: auto; border-radius: 6px; }
  mark.echo-tts {
    background: ${theme.selectedHex};
    color: inherit;
    border-radius: 4px;
    padding: 1px 0;
    box-shadow: inset 0 -2px 0 ${theme.detailHex};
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

  document.addEventListener('click', function(e) {
    if (touchDidMove) { touchDidMove = false; return; }
    if (Date.now() - lastScrollAt < 350) return;
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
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
