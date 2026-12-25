package app.echoread.android

import app.echoread.android.core.BookRecord
import app.echoread.android.core.BookmarkRecord
import app.echoread.android.core.HighlightRecord
import app.echoread.android.core.LibraryDataManifest
import app.echoread.android.core.LibraryManifestInterop
import app.echoread.android.core.ReaderSettings
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

class ManifestInteropTest {

    @Test
    fun parsesCanonicalCrossPlatformV2Manifest() {
        val canonical = """
            {
              "version": 2,
              "exportedAt": "2026-12-20T08:30:00Z",
              "books": [
                {
                  "id": "11111111-1111-1111-1111-111111111111",
                  "title": "建筑与光",
                  "author": "林微",
                  "format": "epub",
                  "contentHash": "abcdef0123456789",
                  "relativeFilePath": "Books/abcdef0123456789.epub",
                  "coverRelativePath": "Covers/abcdef0123456789.jpg",
                  "collectionName": "设计",
                  "addedAt": "2026-12-01T10:00:00Z",
                  "lastOpenedAt": "2026-12-19T22:15:00Z",
                  "progressFraction": 0.42,
                  "currentChapterIndex": 3,
                  "currentScrollOffset": 120.5,
                  "currentPDFPage": 0,
                  "totalChapters": 10,
                  "readingSeconds": 1800,
                  "lastSpokenChapterIndex": 3,
                  "lastSpokenSentenceIndex": 7
                }
              ],
              "highlights": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "bookID": "11111111-1111-1111-1111-111111111111",
                  "chapterIndex": 3,
                  "chapterTitle": "第四章",
                  "quote": "光影赋予空间秩序。",
                  "note": "极好的论述",
                  "color": "blue",
                  "createdAt": "2026-12-18T14:20:00Z"
                }
              ],
              "bookmarks": [
                {
                  "id": "33333333-3333-3333-3333-333333333333",
                  "bookID": "11111111-1111-1111-1111-111111111111",
                  "chapterIndex": 2,
                  "chapterTitle": "第三章",
                  "excerpt": "晨光穿过廊柱",
                  "scrollOffset": 45.0,
                  "pdfPage": 0,
                  "createdAt": "2026-12-17T09:00:00Z"
                }
              ],
              "collections": [
                {
                  "id": "44444444-4444-4444-4444-444444444444",
                  "name": "默认分组",
                  "createdAt": "2026-12-01T00:00:00Z"
                },
                {
                  "id": "55555555-5555-5555-5555-555555555555",
                  "name": "设计",
                  "createdAt": "2026-12-05T00:00:00Z"
                }
              ],
              "settings": {
                "theme": "olive",
                "fontFamily": "wenkai",
                "fontSize": 20.0,
                "lineHeight": 1.85,
                "horizontalPadding": 24.0,
                "paragraphSpacing": 0.9,
                "firstLineIndent": false,
                "speechSpotlightMode": true,
                "speechSpeed": 1.25,
                "speechVoice": "Yue",
                "futureUnknownField": "ignored"
              }
            }
        """.trimIndent()

        val parsed = LibraryManifestInterop.parseManifestJson(canonical)
        assertEquals(2, parsed.version)
        assertEquals(Instant.parse("2026-12-20T08:30:00Z").toEpochMilli(), parsed.updatedAt)

        assertEquals(1, parsed.books.size)
        val book = parsed.books.first()
        assertEquals("建筑与光", book.title)
        assertEquals("设计", book.collectionName)
        assertEquals(0.42, book.progressFraction, 1e-6)
        assertEquals(3, book.currentChapterIndex)
        assertEquals(1800L, book.readingSeconds)
        assertEquals(7, book.lastSpokenSentenceIndex)
        assertEquals(Instant.parse("2026-12-01T10:00:00Z").toEpochMilli(), book.addedAt)
        assertEquals(Instant.parse("2026-12-19T22:15:00Z").toEpochMilli(), book.lastOpenedAt)

        assertEquals(1, parsed.highlights.size)
        assertEquals(book.id, parsed.highlights.first().bookId)
        assertEquals("blue", parsed.highlights.first().color)

        assertEquals(1, parsed.bookmarks.size)
        assertEquals(book.id, parsed.bookmarks.first().bookId)
        assertEquals("晨光穿过廊柱", parsed.bookmarks.first().excerpt)

        assertEquals(listOf("默认分组", "设计"), parsed.collections)

        assertEquals("olive", parsed.settings.theme)
        assertEquals(20, parsed.settings.fontSize)
        assertEquals(1.85, parsed.settings.lineHeight, 1e-6)
        assertEquals(24, parsed.settings.horizontalPadding)
        assertEquals(false, parsed.settings.firstLineIndent)
        assertEquals(1.25f, parsed.settings.speechSpeed, 1e-4f)
        assertEquals("Yue", parsed.settings.speechVoiceName)
    }

    @Test
    fun encodesCanonicalV2SchemaAndRoundTrips() {
        val ts = Instant.parse("2026-12-24T08:00:00Z").toEpochMilli()
        val original = LibraryDataManifest(
            version = 2,
            updatedAt = ts,
            books = listOf(
                BookRecord(
                    id = "book-1",
                    contentHash = "hash1234567890ab",
                    title = "测试书籍",
                    author = "作者甲",
                    format = "epub",
                    relativeFilePath = "Books/hash1234567890ab.epub",
                    collectionName = "文学",
                    currentChapterIndex = 1,
                    totalChapters = 5,
                    progressFraction = 0.4,
                    readingSeconds = 320,
                    addedAt = ts,
                    lastOpenedAt = ts
                )
            ),
            highlights = listOf(
                HighlightRecord(
                    id = "hl-1",
                    bookId = "book-1",
                    chapterIndex = 1,
                    chapterTitle = "第一章",
                    quote = "原文摘录",
                    note = "批注",
                    color = "green",
                    createdAt = ts
                )
            ),
            bookmarks = listOf(
                BookmarkRecord(
                    id = "bm-1",
                    bookId = "book-1",
                    chapterIndex = 1,
                    chapterTitle = "第一章",
                    excerpt = "书签摘要",
                    createdAt = ts
                )
            ),
            collections = listOf("默认分组", "文学"),
            settings = ReaderSettings(
                theme = "fog",
                fontFamily = "songti",
                fontWeight = "light",
                fontSize = 19,
                lineHeight = 1.8,
                horizontalPadding = 20,
                paragraphSpacing = 0.9,
                turnMode = "paginated",
                highlightStyle = "wavy",
                speechSpeed = 1.5f,
                speechVoiceName = "default-zh"
            )
        )

        val encoded = LibraryManifestInterop.encodeManifestJson(original)
        val jsonObj = Json.parseToJsonElement(encoded).jsonObject
        assertEquals("2", jsonObj["version"]?.jsonPrimitive?.content)
        assertNotNull(jsonObj["exportedAt"])
        assertEquals("book-1", jsonObj["highlights"]?.jsonArray?.first()?.jsonObject?.get("bookID")?.jsonPrimitive?.content)
        assertEquals("book-1", jsonObj["bookmarks"]?.jsonArray?.first()?.jsonObject?.get("bookID")?.jsonPrimitive?.content)
        assertTrue(jsonObj["collections"]?.jsonArray?.first()?.jsonObject?.containsKey("name") == true)
        assertEquals("default-zh", jsonObj["settings"]?.jsonObject?.get("speechVoice")?.jsonPrimitive?.content)

        val decoded = LibraryManifestInterop.parseManifestJson(encoded)
        assertEquals(original.books, decoded.books)
        assertEquals(original.highlights, decoded.highlights)
        assertEquals(original.bookmarks, decoded.bookmarks)
        assertEquals(original.collections, decoded.collections)
        assertEquals(original.settings, decoded.settings)
    }

    @Test
    fun parsesLegacyAndroidManifestFormat() {
        val legacy = """
            {
              "version": 2,
              "updatedAt": 1700000000000,
              "books": [
                {
                  "id": "legacy-1",
                  "contentHash": "1234567890abcdef",
                  "title": "旧版书目",
                  "relativeFilePath": "Books/1234567890abcdef.txt",
                  "addedAt": 1700000000000
                }
              ],
              "highlights": [
                {
                  "id": "h-1",
                  "bookId": "legacy-1",
                  "chapterIndex": 0,
                  "quote": "旧版划线",
                  "createdAt": 1700000000000
                }
              ],
              "collections": ["默认分组", "历史"],
              "settings": {
                "fontSize": 17,
                "horizontalPadding": 18,
                "speechVoiceName": "zh-CN"
              }
            }
        """.trimIndent()

        val parsed = LibraryManifestInterop.parseManifestJson(legacy)
        assertEquals(1700000000000L, parsed.updatedAt)
        assertEquals("旧版书目", parsed.books.first().title)
        assertEquals("legacy-1", parsed.highlights.first().bookId)
        assertEquals(listOf("默认分组", "历史"), parsed.collections)
        assertEquals(17, parsed.settings.fontSize)
        assertEquals("zh-CN", parsed.settings.speechVoiceName)
    }
}
