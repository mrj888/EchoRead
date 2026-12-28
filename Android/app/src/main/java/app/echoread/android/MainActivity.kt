package app.echoread.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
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

                // Auto-scan local Books/ folder on startup
                LaunchedEffect(Unit) {
                    val (updated, addedCount) = store.scanLocalLibraryFolder(manifest)
                    if (addedCount > 0) {
                        manifest = updated
                        statusMessage = L10n.t("已自动发现并导入 $addedCount 本本地书籍", "Auto-imported $addedCount local book(s)")
                    }
                }

                // Apply persisted screen brightness
                LaunchedEffect(manifest.settings.screenBrightness) {
                    applyBrightness(manifest.settings.screenBrightness)
                }

                // Restore persisted speech voice if available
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
                            statusMessage = L10n.t("已移至「$targetGroup」", "Moved to \"$targetGroup\"")
                        },
                        statusMessage = statusMessage
                    )
                }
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
