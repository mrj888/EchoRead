package app.echoread.android.core

import androidx.compose.ui.graphics.Color
import kotlinx.serialization.Serializable
import java.util.UUID

enum class ReaderTheme(
    val key: String,
    val displayNameZh: String,
    val displayNameEn: String,
    val bgHex: String,
    val textHex: String,
    val accentHex: String,
    val sideHex: String,
    val selectedHex: String,
    val popupHex: String,
    val detailHex: String,
    val isDark: Boolean = false
) {
    FOG("fog", "雾灰", "Fog", "#EAE6E2", "#313735", "#7A8E93", "#D1C6BF", "#BAC0BD", "#CFD3D0", "#313735", false),
    MALT("malt", "麦芽", "Malt", "#F2E9D2", "#5D4433", "#AA8963", "#E0D4BD", "#E3CB99", "#E9D6AD", "#934E2C", false),
    OLIVE("olive", "橄榄", "Olive", "#E6ECE2", "#2E382C", "#6B7E5C", "#D3DDD0", "#C3D0BD", "#DCE5D7", "#4D6140", false),
    SLATE("slate", "灰蓝", "Slate", "#F5F6F7", "#2F2F2F", "#4A6C8C", "#E5E5E5", "#C4D3E0", "#DCE5ED", "#2F2F2F", false),
    DARK("dark", "松烟", "Night", "#232220", "#D5CFC5", "#B39A82", "#1B1A18", "#35312C", "#2E2B27", "#B39A82", true);

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)

    val bgColor: Color get() = parseHexColor(bgHex)
    val textColor: Color get() = parseHexColor(textHex)
    val accentColor: Color get() = parseHexColor(accentHex)
    val sideColor: Color get() = parseHexColor(sideHex)
    val selectedColor: Color get() = parseHexColor(selectedHex)
    val popupColor: Color get() = parseHexColor(popupHex)
    val detailColor: Color get() = parseHexColor(detailHex)

    companion object {
        fun fromKey(key: String?): ReaderTheme =
            entries.firstOrNull { it.key == key } ?: MALT
    }
}

enum class ReaderFontFamily(
    val key: String,
    val displayNameZh: String,
    val displayNameEn: String,
    val subtitleZh: String,
    val subtitleEn: String,
    val cssFamilyZh: String,
    val cssFamilyEn: String
) {
    WENKAI("wenkai", "霞鹜文楷", "Georgia", "温润书卷", "Literary Serif", "'LXGW WenKai Lite', serif", "Georgia, 'Noto Serif', 'Droid Serif', serif"),
    SONGTI("songti", "书卷宋体", "Palatino", "精装印刷", "Classic Print", "'FandolSong', 'Noto Serif CJK SC', 'Songti SC', Georgia, serif", "'Palatino Linotype', 'Book Antiqua', 'Noto Serif', Georgia, serif"),
    INTER("pingfang", "Inter 现代", "Inter", "清爽混排", "Clean Sans", "'Inter', 'Noto Sans CJK SC', sans-serif", "'Inter', 'Roboto', sans-serif"),
    KAITI("kaiti", "清秀楷体", "Baskerville", "传统手书", "Editorial", "'FandolKai', 'Kaiti SC', 'LXGW WenKai Lite', serif", "'Baskerville', 'Times New Roman', 'Noto Serif', serif");

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)
    val subtitle: String get() = L10n.t(subtitleZh, subtitleEn)
    val cssFamily: String get() = if (L10n.isEnglish) cssFamilyEn else cssFamilyZh

    companion object {
        fun fromKey(key: String?): ReaderFontFamily =
            entries.firstOrNull { it.key == key || (key == "inter" && it == INTER) } ?: WENKAI
    }
}

enum class ReaderFontWeight(
    val key: String,
    val displayNameZh: String,
    val displayNameEn: String,
    val cssWeight: Int
) {
    LIGHT("light", "轻盈", "Light", 300),
    REGULAR("regular", "标准", "Regular", 400);

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)

    companion object {
        fun fromKey(key: String?): ReaderFontWeight =
            entries.firstOrNull { it.key == key } ?: REGULAR
    }
}

enum class ReaderTurnMode(
    val key: String,
    val displayNameZh: String,
    val displayNameEn: String
) {
    SCROLL("scroll", "上下滚动", "Vertical"),
    PAGINATED("paginated", "左右翻页", "Paged");

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)

    companion object {
        fun fromKey(key: String?): ReaderTurnMode =
            entries.firstOrNull { it.key == key } ?: SCROLL
    }
}

enum class HighlightStyle(
    val key: String,
    val displayNameZh: String,
    val displayNameEn: String
) {
    MARKER("marker", "荧光", "Marker"),
    UNDERLINE("underline", "直线", "Line"),
    WAVY("wavy", "波浪", "Wavy");

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)

    companion object {
        fun fromKey(key: String?): HighlightStyle =
            entries.firstOrNull { it.key == key } ?: MARKER
    }
}

enum class HighlightColor(
    val key: String,
    val displayNameZh: String,
    val displayNameEn: String,
    val hex: String,
    val cssRgba: String
) {
    YELLOW("yellow", "明黄", "Yellow", "#D8B565", "rgba(216, 181, 101, 0.36)"),
    BLUE("blue", "阅读蓝", "Blue", "#6B8EAD", "rgba(107, 142, 173, 0.28)"),
    GREEN("green", "青绿", "Green", "#6E9C7B", "rgba(110, 156, 123, 0.30)"),
    PINK("pink", "浅粉", "Pink", "#C8828E", "rgba(200, 130, 142, 0.30)");

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)

    val color: Color get() = parseHexColor(hex)

    companion object {
        fun fromKey(key: String?): HighlightColor =
            entries.firstOrNull { it.key == key } ?: YELLOW
    }
}

fun parseHexColor(hex: String): Color {
    val cleaned = hex.removePrefix("#")
    val rgb = cleaned.toLongOrNull(16) ?: 0x2F2F2FL
    return Color(
        red = ((rgb shr 16) and 0xFF).toInt(),
        green = ((rgb shr 8) and 0xFF).toInt(),
        blue = (rgb and 0xFF).toInt()
    )
}

@Serializable
data class BookRecord(
    val id: String = UUID.randomUUID().toString(),
    val contentHash: String,
    val title: String,
    val author: String = "未知作者",
    val format: String = "epub", // "epub" | "pdf" | "txt"
    val relativeFilePath: String,
    val coverRelativePath: String? = null,
    val collectionName: String = "默认分组",
    val isPinned: Boolean = false,
    val currentChapterIndex: Int = 0,
    val currentScrollOffset: Double = 0.0,
    val currentPDFPage: Int = 0,
    val totalChapters: Int = 1,
    val progressFraction: Double = 0.0,
    val readingSeconds: Long = 0,
    val lastSpokenChapterIndex: Int = 0,
    val lastSpokenSentenceIndex: Int = 0,
    val addedAt: Long = System.currentTimeMillis(),
    val lastOpenedAt: Long? = null
)

@Serializable
data class HighlightRecord(
    val id: String = UUID.randomUUID().toString(),
    val bookId: String,
    val chapterIndex: Int,
    val chapterTitle: String = "",
    val quote: String,
    val note: String = "",
    val color: String = "yellow",
    val createdAt: Long = System.currentTimeMillis()
)

@Serializable
data class BookmarkRecord(
    val id: String = UUID.randomUUID().toString(),
    val bookId: String,
    val chapterIndex: Int,
    val chapterTitle: String = "",
    val excerpt: String = "",
    val scrollOffset: Double = 0.0,
    val pdfPage: Int = 0,
    val createdAt: Long = System.currentTimeMillis()
)

@Serializable
data class ReaderSettings(
    val theme: String = ReaderTheme.MALT.key,
    val fontFamily: String = ReaderFontFamily.WENKAI.key,
    val fontWeight: String = ReaderFontWeight.REGULAR.key,
    val fontSize: Int = 18,
    val lineHeight: Double = 1.75,
    val horizontalPadding: Int = 22,
    val paragraphSpacing: Double = 0.75,
    val firstLineIndent: Boolean = true,
    val turnMode: String = ReaderTurnMode.SCROLL.key,
    val highlightStyle: String = HighlightStyle.MARKER.key,
    val speechSpotlightMode: Boolean = true,
    val speechSpeed: Float = 1.0f,
    val speechVoiceName: String = "",
    val screenBrightness: Float = -1f // -1f = follow system
)

@Serializable
data class LibraryDataManifest(
    val version: Int = 2,
    val updatedAt: Long = System.currentTimeMillis(),
    val books: List<BookRecord> = emptyList(),
    val highlights: List<HighlightRecord> = emptyList(),
    val bookmarks: List<BookmarkRecord> = emptyList(),
    val collections: List<String> = listOf("默认分组"),
    val settings: ReaderSettings = ReaderSettings()
)

data class BookChapter(
    val index: Int,
    val title: String,
    val htmlBody: String,
    val plainText: String,
    val resourcePath: String = ""
)

data class ParsedBook(
    val format: String,
    val title: String,
    val author: String,
    val chapters: List<BookChapter>,
    val pdfPageCount: Int = 0
)
