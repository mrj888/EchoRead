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
        store = BookStore(this)
        speech = ReaderSpeechController(this)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
            }
        }

        setContent {
            MaterialTheme {
                var manifest by remember { mutableStateOf(store.loadManifest()) }
                var activeBookId by remember { mutableStateOf<String?>(null) }
                var statusMessage by remember { mutableStateOf<String?>(null) }
                val scope = rememberCoroutineScope()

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
                        statusMessage = if (importedCount > 0) "已导入 $importedCount 本书" else "未能识别所选文件"
                    }
                }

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
                            importLauncher.launch(
                                arrayOf(
                                    "application/epub+zip",
                                    "application/pdf",
                                    "text/plain",
                                    "application/octet-stream",
                                    "*/*"
                                )
                            )
                        },
                        onOpenBook = { book ->
                            statusMessage = null
                            activeBookId = book.id
                        },
                        onDeleteBook = { book, deleteFile ->
                            manifest = store.deleteBook(book, deleteFile, manifest)
                            statusMessage = "已移出《${book.title}》"
                        },
                        statusMessage = statusMessage
                    )
                }
            }
        }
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
