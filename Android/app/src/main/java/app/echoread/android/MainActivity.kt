package app.echoread.android

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import app.echoread.android.core.*
import app.echoread.android.speech.ReaderSpeechController
import app.echoread.android.ui.LibraryScreen
import app.echoread.android.ui.ReaderScreen
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {

    private lateinit var store: BookStore
    private lateinit var speech: ReaderSpeechController

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        L10n.init(this)
        store = BookStore(this)
        speech = ReaderSpeechController(this)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
            }
        }

        setContent {
            val langVersion by L10n.version.collectAsState()
            MaterialTheme {
                var manifest by remember { mutableStateOf(store.loadManifest()) }
                var activeBookId by remember { mutableStateOf<String?>(null) }
                var statusMessage by remember { mutableStateOf<String?>(null) }
                val scope = rememberCoroutineScope()

                // Auto-scan local Books/ folder & silently check for updates on startup
                LaunchedEffect(Unit) {
                    val (updated, addedCount) = store.scanLocalLibraryFolder(manifest)
                    if (addedCount > 0) {
                        manifest = updated
                        statusMessage = L10n.t("已自动发现并导入 $addedCount 本本地书籍", "Auto-imported $addedCount local book(s)")
                    }
                    AndroidAppUpdater.checkForUpdates(this@MainActivity, manual = false)
                }

                val updateState by AndroidAppUpdater.state.collectAsState()
                val hasUpdateBadge by AndroidAppUpdater.hasBadge.collectAsState()

                // Apply persisted screen brightness
                LaunchedEffect(manifest.settings.screenBrightness) {
                    applyBrightness(manifest.settings.screenBrightness)
                }

                // Restore persisted speech voice if available (auto-migrating legacy sherpa IDs)
                LaunchedEffect(manifest.settings.speechVoiceName) {
                    if (manifest.settings.speechVoiceName.isNotEmpty()) {
                        speech.setVoice(manifest.settings.speechVoiceName)
                    }
                }

                val importLauncher = rememberLauncherForActivityResult(
                    contract = ActivityResultContracts.OpenMultipleDocuments()
                ) { uris ->
                    if (uris.isEmpty()) return@rememberLauncherForActivityResult
                    scope.launch {
                        var current = manifest
                        var importedCount = 0
                        for (uri in uris) {
                            val (next, record) = store.importUri(uri, current)
                            current = next
                            if (record != null) importedCount++
                        }
                        manifest = current
                        statusMessage = if (importedCount > 0) {
                            L10n.t("已导入 $importedCount 本书", "Imported $importedCount book(s)")
                        } else {
                            L10n.t("未能识别所选文件", "Unsupported file format")
                        }
                    }
                }

                key(langVersion) {
                val activeBook = manifest.books.firstOrNull { it.id == activeBookId }
                if (activeBook != null) {
                    ReaderScreen(
                        book = activeBook,
                        bookFile = store.resolveBookFile(activeBook),
                        manifest = manifest,
                        speech = speech,
                        onUpdateBook = { updated ->
                            val next = manifest.copy(
                                books = manifest.books.map { if (it.id == updated.id) updated else it }
                            )
                            manifest = next
                            store.saveManifest(next)
                        },
                        onUpdateSettings = { newSettings ->
                            val next = manifest.copy(settings = newSettings)
                            manifest = next
                            store.saveManifest(next)
                        },
                        onAddHighlight = { hl ->
                            val next = manifest.copy(highlights = listOf(hl) + manifest.highlights)
                            manifest = next
                            store.saveManifest(next)
                        },
                        onDeleteHighlight = { hl ->
                            val next = manifest.copy(highlights = manifest.highlights.filterNot { it.id == hl.id })
                            manifest = next
                            store.saveManifest(next)
                        },
                        onToggleBookmark = { bm ->
                            val exists = manifest.bookmarks.firstOrNull {
                                it.bookId == bm.bookId && it.chapterIndex == bm.chapterIndex && it.pdfPage == bm.pdfPage
                            }
                            val nextBookmarks = if (exists != null) {
                                manifest.bookmarks.filterNot { it.id == exists.id }
                            } else {
                                listOf(bm) + manifest.bookmarks
                            }
                            val next = manifest.copy(bookmarks = nextBookmarks)
                            manifest = next
                            store.saveManifest(next)
                        },
                        onDeleteBookmark = { bm ->
                            val next = manifest.copy(bookmarks = manifest.bookmarks.filterNot { it.id == bm.id })
                            manifest = next
                            store.saveManifest(next)
                        },
                        onToggleChromeFullscreen = { fullscreen ->
                            applyFullscreen(fullscreen)
                        },
                        onClose = {
                            applyFullscreen(false)
                            activeBookId = null
                        }
                    )
                } else {
                    LibraryScreen(
                        manifest = manifest,
                        resolveCover = { store.resolveCoverFile(it) },
                        onImportClick = {
                            importLauncher.launch(arrayOf("*/*"))
                        },
                        onScanLocalClick = {
                            scope.launch {
                                val (updated, addedCount) = store.scanLocalLibraryFolder(manifest)
                                manifest = updated
                                statusMessage = if (addedCount > 0) {
                                    L10n.t("已自动导入 $addedCount 本本地书籍", "Auto-imported $addedCount local book(s)")
                                } else {
                                    L10n.t("本地书库已是最新", "Local library is up to date")
                                }
                            }
                        },
                        onOpenBook = { book ->
                            statusMessage = null
                            activeBookId = book.id
                        },
                        onDeleteBook = { book, deleteFile ->
                            manifest = store.deleteBook(book, deleteFile, manifest)
                            statusMessage = L10n.t("已移出《${book.title}》", "Removed \"${book.title}\"")
                        },
                        onCreateCollection = { name ->
                            if (name !in manifest.collections) {
                                val next = manifest.copy(collections = manifest.collections + name)
                                manifest = next
                                store.saveManifest(next)
                                statusMessage = L10n.t("已创建分组「$name」", "Created group \"$name\"")
                            }
                        },
                        onRenameCollection = { oldName, newName ->
                            val next = manifest.copy(
                                collections = manifest.collections.map { if (it == oldName) newName else it }.distinct(),
                                books = manifest.books.map { if (it.collectionName == oldName) it.copy(collectionName = newName) else it }
                            )
                            manifest = next
                            store.saveManifest(next)
                            statusMessage = L10n.t("已重命名为「$newName」", "Renamed to \"$newName\"")
                        },
                        onDeleteCollection = { name ->
                            val next = manifest.copy(
                                collections = manifest.collections.filterNot { it == name }.ifEmpty { listOf("默认分组") },
                                books = manifest.books.map { if (it.collectionName == name) it.copy(collectionName = "默认分组") else it }
                            )
                            manifest = next
                            store.saveManifest(next)
                            statusMessage = L10n.t("已删除分组「$name」", "Deleted group \"$name\"")
                        },
                        onMoveBookToCollection = { book, targetGroup ->
                            val next = manifest.copy(
                                books = manifest.books.map { if (it.id == book.id) it.copy(collectionName = targetGroup) else it }
                            )
                            manifest = next
                            store.saveManifest(next)
                            val label = if (targetGroup == "默认分组" || targetGroup.isBlank()) L10n.t("未分组", "Ungrouped") else targetGroup
                            statusMessage = L10n.t("已移至「$label」", "Moved to \"$label\"")
                        },
                        onUpdateBookMeta = { updated ->
                            val next = manifest.copy(
                                books = manifest.books.map { if (it.id == updated.id) updated else it }
                            )
                            manifest = next
                            store.saveManifest(next)
                        },
                        onReplaceBookCover = { book, uri ->
                            scope.launch {
                                manifest = store.replaceCover(book, uri, manifest)
                                statusMessage = L10n.t("已更新《${book.title}》封面", "Updated cover for \"${book.title}\"")
                            }
                        },
                        onBatchMoveBooks = { ids, targetGroup ->
                            val next = manifest.copy(
                                books = manifest.books.map { if (it.id in ids) it.copy(collectionName = targetGroup) else it }
                            )
                            manifest = next
                            store.saveManifest(next)
                            val label = if (targetGroup == "默认分组" || targetGroup.isBlank()) L10n.t("未分组", "Ungrouped") else targetGroup
                            statusMessage = L10n.t("已将 ${ids.size} 本书移至「$label」", "Moved ${ids.size} book(s) to \"$label\"")
                        },
                        onBatchDeleteBooks = { ids, deleteFiles ->
                            var cur = manifest
                            val targets = cur.books.filter { it.id in ids }
                            for (b in targets) {
                                cur = store.deleteBook(b, deleteFiles, cur)
                            }
                            manifest = cur
                            statusMessage = L10n.t("已删除 ${targets.size} 本书籍", "Deleted ${targets.size} book(s)")
                        },
                        statusMessage = statusMessage,
                        hasUpdateBadge = hasUpdateBadge,
                        onCheckUpdateClick = {
                            AndroidAppUpdater.checkForUpdates(this@MainActivity, manual = true)
                        }
                    )
                }

                val currentTheme = ReaderTheme.fromKey(manifest.settings.theme)
                AppUpdateDialog(
                    state = updateState,
                    theme = currentTheme,
                    onDownload = { info -> AndroidAppUpdater.startDownload(this@MainActivity, info) },
                    onInstall = { info, file -> AndroidAppUpdater.triggerInstall(this@MainActivity, info, file) },
                    onOpenBrowser = { url ->
                        runCatching {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                        }
                    },
                    onSkip = { tag -> AndroidAppUpdater.skipVersion(this@MainActivity, tag) },
                    onCancelDownload = { AndroidAppUpdater.cancelDownload() },
                    onDismiss = { AndroidAppUpdater.dismissDialog() }
                )
                }
            }
        }
    }

    private fun applyBrightness(brightness: Float) {
        val lp = window.attributes
        lp.screenBrightness = if (brightness < 0f) -1f else brightness.coerceIn(0.05f, 1.0f)
        window.attributes = lp
    }

    private fun applyFullscreen(fullscreen: Boolean) {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (fullscreen) {
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        speech.release()
    }
}

@Composable
private fun AppUpdateDialog(
    state: AppUpdateState,
    theme: ReaderTheme,
    onDownload: (AppReleaseInfo) -> Unit,
    onInstall: (AppReleaseInfo, java.io.File) -> Unit,
    onOpenBrowser: (String) -> Unit,
    onSkip: (String) -> Unit,
    onCancelDownload: () -> Unit,
    onDismiss: () -> Unit
) {
    when (state) {
        is AppUpdateState.Idle -> Unit

        is AppUpdateState.Checking -> {
            AlertDialog(
                onDismissRequest = onDismiss,
                containerColor = theme.sideColor,
                titleContentColor = theme.textColor,
                textContentColor = theme.textColor,
                title = { Text(L10n.t("检查更新", "Check for Updates")) },
                text = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = theme.detailColor)
                        Text(L10n.t("正在查询最新版本…", "Checking for latest release…"), fontSize = 13.sp)
                    }
                },
                confirmButton = {
                    TextButton(onClick = onDismiss) { Text(L10n.t("后台运行", "Close")) }
                }
            )
        }

        is AppUpdateState.UpToDate -> {
            AlertDialog(
                onDismissRequest = onDismiss,
                containerColor = theme.sideColor,
                titleContentColor = theme.textColor,
                textContentColor = theme.textColor,
                title = { Text(L10n.t("已是最新版本", "Up to Date")) },
                text = {
                    Text(
                        L10n.t(
                            "当前已是阅声最新版 v${AndroidAppUpdater.currentVersionName()}。",
                            "EchoRead v${AndroidAppUpdater.currentVersionName()} is the latest version."
                        ),
                        fontSize = 13.sp
                    )
                },
                confirmButton = {
                    TextButton(onClick = onDismiss) { Text(L10n.t("好的", "OK")) }
                }
            )
        }

        is AppUpdateState.Available -> {
            val info = state.info
            val sizeMB = "%.1f".format(info.apkSizeBytes / (1024f * 1024f))
            AlertDialog(
                onDismissRequest = onDismiss,
                containerColor = theme.sideColor,
                titleContentColor = theme.textColor,
                textContentColor = theme.textColor,
                title = { Text(L10n.t("发现新版本 ${info.tagName}", "Update Available: ${info.tagName}")) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            L10n.t(
                                "当前版本 v${AndroidAppUpdater.currentVersionName()} → 新版本 ${info.tagName}（约 $sizeMB MB）",
                                "Current v${AndroidAppUpdater.currentVersionName()} → ${info.tagName} (~$sizeMB MB)"
                            ),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            color = theme.detailColor
                        )
                        if (info.releaseNotes.isNotBlank()) {
                            Text(
                                text = info.releaseNotes,
                                fontSize = 12.sp,
                                lineHeight = 18.sp,
                                modifier = Modifier
                                    .heightIn(max = 220.dp)
                                    .verticalScroll(rememberScrollState())
                            )
                        }
                        Text(
                            L10n.t("直接覆盖更新，书库、笔记与离线语音包均会完整保留。", "In-place update preserves your books, notes, and offline voice packs."),
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.65f)
                        )
                    }
                },
                confirmButton = {
                    Button(
                        onClick = { onDownload(info) },
                        colors = ButtonDefaults.buttonColors(containerColor = theme.detailColor, contentColor = theme.bgColor)
                    ) {
                        Text(L10n.t("立即更新", "Update Now"), color = theme.bgColor)
                    }
                },
                dismissButton = {
                    Row {
                        TextButton(onClick = { onSkip(info.tagName) }) {
                            Text(L10n.t("跳过此版", "Skip"))
                        }
                        TextButton(onClick = onDismiss) {
                            Text(L10n.t("稍后", "Later"))
                        }
                    }
                }
            )
        }

        is AppUpdateState.Downloading -> {
            AlertDialog(
                onDismissRequest = {},
                containerColor = theme.sideColor,
                titleContentColor = theme.textColor,
                textContentColor = theme.textColor,
                title = { Text(L10n.t("正在下载 ${state.info.tagName}", "Downloading ${state.info.tagName}")) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        LinearProgressIndicator(
                            progress = { state.progress },
                            modifier = Modifier.fillMaxWidth(),
                            color = theme.detailColor
                        )
                        Text(state.detail, fontSize = 12.sp)
                    }
                },
                confirmButton = {
                    TextButton(onClick = onCancelDownload) {
                        Text(L10n.t("取消下载", "Cancel"))
                    }
                }
            )
        }

        is AppUpdateState.ReadyToInstall -> {
            AlertDialog(
                onDismissRequest = onDismiss,
                containerColor = theme.sideColor,
                titleContentColor = theme.textColor,
                textContentColor = theme.textColor,
                title = { Text(L10n.t("更新包已就绪", "Update Ready to Install")) },
                text = {
                    Text(
                        if (state.needsPermission) {
                            L10n.t(
                                "请在系统设置中开启「允许来自此来源的应用」权限，返回后点击下方「立即安装」即可完成覆盖升级。",
                                "Please enable \"Install unknown apps\" for EchoRead in Settings, then return and tap \"Install Now\"."
                            )
                        } else {
                            L10n.t(
                                "已下载 ${state.info.tagName} 安装包，点击「立即安装」即可原地升级。",
                                "${state.info.tagName} is downloaded. Tap \"Install Now\" to update."
                            )
                        },
                        fontSize = 13.sp
                    )
                },
                confirmButton = {
                    Button(
                        onClick = { onInstall(state.info, state.apkFile) },
                        colors = ButtonDefaults.buttonColors(containerColor = theme.detailColor, contentColor = theme.bgColor)
                    ) {
                        Text(L10n.t("立即安装", "Install Now"), color = theme.bgColor)
                    }
                },
                dismissButton = {
                    TextButton(onClick = onDismiss) { Text(L10n.t("稍后", "Later")) }
                }
            )
        }

        is AppUpdateState.Failed -> {
            AlertDialog(
                onDismissRequest = onDismiss,
                containerColor = theme.sideColor,
                titleContentColor = theme.textColor,
                textContentColor = theme.textColor,
                title = { Text(L10n.t("更新提示", "Update Notice")) },
                text = { Text(state.message, fontSize = 12.sp) },
                confirmButton = {
                    val info = state.retryInfo
                    if (info != null) {
                        Button(
                            onClick = { onDownload(info) },
                            colors = ButtonDefaults.buttonColors(containerColor = theme.detailColor, contentColor = theme.bgColor)
                        ) {
                            Text(L10n.t("重试下载", "Retry"), color = theme.bgColor)
                        }
                    } else {
                        TextButton(onClick = onDismiss) { Text(L10n.t("知道了", "OK")) }
                    }
                },
                dismissButton = {
                    Row {
                        state.retryInfo?.let { info ->
                            TextButton(onClick = { onOpenBrowser(info.htmlUrl) }) {
                                Text(L10n.t("浏览器下载", "Browser"))
                            }
                        }
                        TextButton(onClick = onDismiss) { Text(L10n.t("关闭", "Close")) }
                    }
                }
            )
        }
    }
}
