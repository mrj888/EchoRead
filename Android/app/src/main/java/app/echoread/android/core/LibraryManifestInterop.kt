package app.echoread.android.core

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.UUID

/**
 * Bidirectional interoperability layer for EchoRead's cross-platform `library-data.json` v2 manifest.
 *
 * Canonical v2 schema (shared with macOS / iOS / iPadOS / Windows):
 * - `version`: 2
 * - `exportedAt`: ISO-8601 UTC string
 * - `books[]`: `addedAt` / `lastOpenedAt` as ISO-8601 strings
 * - `highlights[]`: `bookID` (uppercase ID), `createdAt` as ISO-8601 string
 * - `bookmarks[]`: `bookID` (uppercase ID), `createdAt` as ISO-8601 string
 * - `collections[]`: `{ id, name, createdAt }` objects
 * - `settings`: `fontSize` / `horizontalPadding` / `speechSpeed` as doubles, `speechVoice` as string
 *
 * Also accepts Android's earlier simple format (`bookId`, epoch millis longs, string `collections`, `updatedAt`, `speechVoiceName`).
 */
object LibraryManifestInterop {

    private val prettyJson = Json {
        prettyPrint = true
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    private val lenientJson = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }

    fun parseManifestJson(raw: String): LibraryDataManifest {
        val root = lenientJson.parseToJsonElement(raw).jsonObject
        val version = root["version"]?.intOrNull ?: 2
        val updatedAt = parseTimestamp(root["exportedAt"] ?: root["updatedAt"]) ?: System.currentTimeMillis()

        val books = root["books"]?.jsonArrayOrNull?.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val contentHash = obj["contentHash"]?.stringOrNull ?: return@mapNotNull null
            val relPath = obj["relativeFilePath"]?.stringOrNull ?: return@mapNotNull null
            BookRecord(
                id = obj["id"]?.stringOrNull ?: UUID.randomUUID().toString(),
                contentHash = contentHash,
                title = obj["title"]?.stringOrNull ?: "未命名书籍",
                author = obj["author"]?.stringOrNull ?: "未知作者",
                format = obj["format"]?.stringOrNull ?: "epub",
                relativeFilePath = relPath,
                coverRelativePath = obj["coverRelativePath"]?.stringOrNull,
                collectionName = obj["collectionName"]?.stringOrNull ?: "默认分组",
                currentChapterIndex = obj["currentChapterIndex"]?.intOrNull ?: 0,
                currentScrollOffset = obj["currentScrollOffset"]?.doubleOrNull ?: 0.0,
                currentPDFPage = obj["currentPDFPage"]?.intOrNull ?: 0,
                totalChapters = (obj["totalChapters"]?.intOrNull ?: 1).coerceAtLeast(1),
                progressFraction = (obj["progressFraction"]?.doubleOrNull ?: 0.0).coerceIn(0.0, 1.0),
                readingSeconds = obj["readingSeconds"]?.longOrNull ?: 0L,
                lastSpokenChapterIndex = obj["lastSpokenChapterIndex"]?.intOrNull ?: 0,
                lastSpokenSentenceIndex = obj["lastSpokenSentenceIndex"]?.intOrNull ?: 0,
                isPinned = obj["isPinned"]?.booleanOrNull ?: false,
                addedAt = parseTimestamp(obj["addedAt"]) ?: System.currentTimeMillis(),
                lastOpenedAt = parseTimestamp(obj["lastOpenedAt"])
            )
        } ?: emptyList()

        val highlights = root["highlights"]?.jsonArrayOrNull?.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val bookId = obj["bookID"]?.stringOrNull ?: obj["bookId"]?.stringOrNull ?: return@mapNotNull null
            val quote = obj["quote"]?.stringOrNull ?: return@mapNotNull null
            HighlightRecord(
                id = obj["id"]?.stringOrNull ?: UUID.randomUUID().toString(),
                bookId = bookId,
                chapterIndex = obj["chapterIndex"]?.intOrNull ?: 0,
                chapterTitle = obj["chapterTitle"]?.stringOrNull ?: "",
                quote = quote,
                note = obj["note"]?.stringOrNull ?: "",
                color = obj["color"]?.stringOrNull ?: "yellow",
                createdAt = parseTimestamp(obj["createdAt"]) ?: System.currentTimeMillis()
            )
        } ?: emptyList()

        val bookmarks = root["bookmarks"]?.jsonArrayOrNull?.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val bookId = obj["bookID"]?.stringOrNull ?: obj["bookId"]?.stringOrNull ?: return@mapNotNull null
            BookmarkRecord(
                id = obj["id"]?.stringOrNull ?: UUID.randomUUID().toString(),
                bookId = bookId,
                chapterIndex = obj["chapterIndex"]?.intOrNull ?: 0,
                chapterTitle = obj["chapterTitle"]?.stringOrNull ?: "",
                excerpt = obj["excerpt"]?.stringOrNull ?: "",
                scrollOffset = obj["scrollOffset"]?.doubleOrNull ?: 0.0,
                pdfPage = obj["pdfPage"]?.intOrNull ?: 0,
                createdAt = parseTimestamp(obj["createdAt"]) ?: System.currentTimeMillis()
            )
        } ?: emptyList()

        val collections = root["collections"]?.jsonArrayOrNull?.mapNotNull { elem ->
            when (elem) {
                is JsonPrimitive -> elem.contentOrNull?.takeIf { it.isNotBlank() }
                is JsonObject -> elem["name"]?.stringOrNull?.takeIf { it.isNotBlank() }
                else -> null
            }
        }?.distinct()?.ifEmpty { listOf("默认分组") } ?: listOf("默认分组")

        val settingsObj = root["settings"] as? JsonObject
        val settings = if (settingsObj != null) {
            ReaderSettings(
                theme = settingsObj["theme"]?.stringOrNull ?: ReaderTheme.MALT.key,
                fontFamily = settingsObj["fontFamily"]?.stringOrNull ?: ReaderFontFamily.WENKAI.key,
                fontWeight = settingsObj["fontWeight"]?.stringOrNull ?: ReaderFontWeight.REGULAR.key,
                fontSize = settingsObj["fontSize"]?.doubleOrNull?.toInt()?.coerceIn(12, 36) ?: 18,
                lineHeight = settingsObj["lineHeight"]?.doubleOrNull ?: 1.75,
                horizontalPadding = settingsObj["horizontalPadding"]?.doubleOrNull?.toInt()?.coerceIn(0, 80) ?: 22,
                paragraphSpacing = settingsObj["paragraphSpacing"]?.doubleOrNull ?: 0.75,
                firstLineIndent = settingsObj["firstLineIndent"]?.booleanOrNull ?: true,
                turnMode = settingsObj["turnMode"]?.stringOrNull ?: ReaderTurnMode.SCROLL.key,
                highlightStyle = settingsObj["highlightStyle"]?.stringOrNull ?: HighlightStyle.MARKER.key,
                speechSpotlightMode = settingsObj["speechSpotlightMode"]?.booleanOrNull ?: true,
                speechSpeed = settingsObj["speechSpeed"]?.doubleOrNull?.toFloat()?.coerceIn(0.5f, 2.5f) ?: 1.0f,
                speechVoiceName = settingsObj["speechVoice"]?.stringOrNull
                    ?: settingsObj["speechVoiceName"]?.stringOrNull
                    ?: "",
                screenBrightness = settingsObj["screenBrightness"]?.doubleOrNull?.toFloat() ?: -1f
            )
        } else {
            ReaderSettings()
        }

        return LibraryDataManifest(
            version = version,
            updatedAt = updatedAt,
            books = books,
            highlights = highlights,
            bookmarks = bookmarks,
            collections = collections,
            settings = settings
        )
    }

    fun encodeManifestJson(manifest: LibraryDataManifest): String {
        val nowIso = formatIso8601(manifest.updatedAt)
        val obj = buildJsonObject {
            put("version", 2)
            put("exportedAt", nowIso)
            putJsonArray("books") {
                for (b in manifest.books) {
                    addJsonObject {
                        put("id", b.id)
                        put("title", b.title)
                        put("author", b.author)
                        put("format", b.format)
                        put("contentHash", b.contentHash)
                        put("relativeFilePath", b.relativeFilePath)
                        if (b.coverRelativePath != null) put("coverRelativePath", b.coverRelativePath)
                        put("collectionName", b.collectionName)
                        put("addedAt", formatIso8601(b.addedAt))
                        if (b.lastOpenedAt != null) put("lastOpenedAt", formatIso8601(b.lastOpenedAt))
                        put("progressFraction", b.progressFraction)
                        put("currentChapterIndex", b.currentChapterIndex)
                        put("currentScrollOffset", b.currentScrollOffset)
                        put("currentPDFPage", b.currentPDFPage)
                        put("totalChapters", b.totalChapters)
                        put("readingSeconds", b.readingSeconds)
                        put("lastSpokenChapterIndex", b.lastSpokenChapterIndex)
                        put("lastSpokenSentenceIndex", b.lastSpokenSentenceIndex)
                        if (b.isPinned) put("isPinned", true)
                    }
                }
            }
            putJsonArray("highlights") {
                for (h in manifest.highlights) {
                    addJsonObject {
                        put("id", h.id)
                        put("bookID", h.bookId)
                        put("chapterIndex", h.chapterIndex)
                        put("chapterTitle", h.chapterTitle)
                        put("quote", h.quote)
                        put("note", h.note)
                        put("color", h.color)
                        put("createdAt", formatIso8601(h.createdAt))
                    }
                }
            }
            putJsonArray("bookmarks") {
                for (bm in manifest.bookmarks) {
                    addJsonObject {
                        put("id", bm.id)
                        put("bookID", bm.bookId)
                        put("chapterIndex", bm.chapterIndex)
                        put("chapterTitle", bm.chapterTitle)
                        put("excerpt", bm.excerpt)
                        put("scrollOffset", bm.scrollOffset)
                        put("pdfPage", bm.pdfPage)
                        put("createdAt", formatIso8601(bm.createdAt))
                    }
                }
            }
            putJsonArray("collections") {
                for (name in manifest.collections) {
                    addJsonObject {
                        val deterministicId = UUID.nameUUIDFromBytes("echoread.collection:$name".toByteArray(Charsets.UTF_8)).toString()
                        put("id", deterministicId)
                        put("name", name)
                        put("createdAt", nowIso)
                    }
                }
            }
            putJsonObject("settings") {
                val s = manifest.settings
                put("theme", s.theme)
                put("fontFamily", s.fontFamily)
                put("fontWeight", s.fontWeight)
                put("fontSize", s.fontSize.toDouble())
                put("lineHeight", s.lineHeight)
                put("horizontalPadding", s.horizontalPadding.toDouble())
                put("paragraphSpacing", s.paragraphSpacing)
                put("firstLineIndent", s.firstLineIndent)
                put("turnMode", s.turnMode)
                put("highlightStyle", s.highlightStyle)
                put("speechSpotlightMode", s.speechSpotlightMode)
                put("speechSpeed", s.speechSpeed.toDouble())
                if (s.speechVoiceName.isNotEmpty()) put("speechVoice", s.speechVoiceName)
                if (s.screenBrightness >= 0f) put("screenBrightness", s.screenBrightness.toDouble())
            }
        }
        return prettyJson.encodeToString(JsonObject.serializer(), obj)
    }

    internal fun formatIso8601(epochMillis: Long): String =
        DateTimeFormatter.ISO_INSTANT.format(Instant.ofEpochMilli(epochMillis))

    internal fun parseTimestamp(element: JsonElement?): Long? {
        val prim = element as? JsonPrimitive ?: return null
        if (prim.isString) {
            val s = prim.content.trim()
            if (s.isEmpty()) return null
            return try {
                Instant.parse(s).toEpochMilli()
            } catch (_: Exception) {
                s.toLongOrNull()
            }
        }
        return prim.longOrNull ?: prim.doubleOrNull?.toLong()
    }

    private val JsonElement.stringOrNull: String?
        get() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content

    private val JsonElement.intOrNull: Int?
        get() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.toIntOrNull()

    private val JsonElement.longOrNull: Long?
        get() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.toLongOrNull()

    private val JsonElement.doubleOrNull: Double?
        get() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.toDoubleOrNull()

    private val JsonElement.booleanOrNull: Boolean?
        get() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.toBooleanStrictOrNull()

    private val JsonElement.jsonArrayOrNull: JsonArray?
        get() = this as? JsonArray
}
