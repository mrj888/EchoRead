package app.echoread.android.core

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest

/**
 * Single-folder, 100% offline BookStore compatible with EchoRead's cross-platform layout:
 *   <baseDir>/Books/<hash>.<ext>
 *   <baseDir>/Covers/<hash>.jpg
 *   <baseDir>/library-data.json
 */
class BookStore(private val context: Context) {

    private val json = Json {
        prettyPrint = true
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    val baseDir: File
        get() = (context.getExternalFilesDir(null) ?: context.filesDir).also { it.mkdirs() }

    val booksDir: File
        get() = File(baseDir, "Books").also { it.mkdirs() }

    val coversDir: File
        get() = File(baseDir, "Covers").also { it.mkdirs() }

    val manifestFile: File
        get() = File(baseDir, "library-data.json")

    fun loadManifest(): LibraryDataManifest {
        if (!manifestFile.exists()) return LibraryDataManifest()
        return try {
            json.decodeFromString(LibraryDataManifest.serializer(), manifestFile.readText(Charsets.UTF_8))
        } catch (_: Exception) {
            LibraryDataManifest()
        }
    }

    fun saveManifest(manifest: LibraryDataManifest) {
        val updated = manifest.copy(updatedAt = System.currentTimeMillis())
        val tmp = File(baseDir, "library-data.json.tmp")
        tmp.writeText(json.encodeToString(updated), Charsets.UTF_8)
        tmp.renameTo(manifestFile)
    }

    fun resolveBookFile(book: BookRecord): File = File(baseDir, book.relativeFilePath)

    fun resolveCoverFile(book: BookRecord): File? =
        book.coverRelativePath?.let { File(baseDir, it) }?.takeIf { it.exists() }

    suspend fun importUri(uri: Uri, currentManifest: LibraryDataManifest): Pair<LibraryDataManifest, BookRecord?> =
        withContext(Dispatchers.IO) {
            val displayName = queryDisplayName(uri) ?: "未命名书籍.epub"
            val ext = displayName.substringAfterLast('.', "epub").lowercase()
            val format = when (ext) {
                "epub", "pdf", "txt" -> ext
                else -> "txt"
            }
            val fallbackTitle = displayName.substringBeforeLast('.').ifBlank { "未命名书籍" }

            val tmpFile = File(context.cacheDir, "import_${System.currentTimeMillis()}.$format")
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(tmpFile).use { out -> input.copyTo(out) }
            } ?: return@withContext currentManifest to null

            val hash = sha256(tmpFile).take(16)
            val existing = currentManifest.books.firstOrNull { it.contentHash == hash }
            if (existing != null) {
                tmpFile.delete()
                return@withContext currentManifest to existing
            }

            val relBookPath = "Books/$hash.$format"
            val destFile = File(baseDir, relBookPath)
            destFile.parentFile?.mkdirs()
            tmpFile.copyTo(destFile, overwrite = true)
            tmpFile.delete()

            val parsed = BookParser.parseBook(destFile, format, fallbackTitle)
            val relCoverPath = "Covers/$hash.jpg"
            val coverFile = File(baseDir, relCoverPath)
            val hasCover = BookParser.extractCover(destFile, format, coverFile)

            val record = BookRecord(
                contentHash = hash,
                title = parsed.title,
                author = parsed.author,
                format = format,
                relativeFilePath = relBookPath,
                coverRelativePath = if (hasCover) relCoverPath else null,
                totalChapters = if (format == "pdf") parsed.pdfPageCount.coerceAtLeast(1) else parsed.chapters.size.coerceAtLeast(1)
            )
            val next = currentManifest.copy(books = listOf(record) + currentManifest.books)
            saveManifest(next)
            next to record
        }

    fun deleteBook(book: BookRecord, deleteLocalFile: Boolean, currentManifest: LibraryDataManifest): LibraryDataManifest {
        if (deleteLocalFile) {
            resolveBookFile(book).delete()
            resolveCoverFile(book)?.delete()
        }
        val next = currentManifest.copy(
            books = currentManifest.books.filterNot { it.id == book.id },
            highlights = currentManifest.highlights.filterNot { it.bookId == book.id },
            bookmarks = currentManifest.bookmarks.filterNot { it.bookId == book.id }
        )
        saveManifest(next)
        return next
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (_: Exception) {
            uri.lastPathSegment
        }
    }

    private fun sha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(16 * 1024)
            while (true) {
                val read = input.read(buf)
                if (read <= 0) break
                md.update(buf, 0, read)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}
