package app.echoread.android.ui

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import app.echoread.android.core.HighlightRecord
import app.echoread.android.core.L10n
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.io.File
import java.io.FileOutputStream

enum class QuoteCardPalette(
    val displayNameZh: String,
    val displayNameEn: String,
    val bgHex: Int,
    val inkHex: Int,
    val subHex: Int,
    val accentHex: Int
) {
    PAPER("暖白宣纸", "Paper", 0xFFFBF8F1.toInt(), 0xFF2D2822.toInt(), 0xFF8A7F72.toInt(), 0xFFB07D4F.toInt()),
    MALT("麦芽", "Malt", 0xFFF2E9D2.toInt(), 0xFF4A3525.toInt(), 0xFF8F745C.toInt(), 0xFF934E2C.toInt()),
    FOG("雾灰", "Fog", 0xFFEAE6E2.toInt(), 0xFF2A302E.toInt(), 0xFF6B7370.toInt(), 0xFF5D767D.toInt()),
    OLIVE("橄榄", "Olive", 0xFFE6ECE2.toInt(), 0xFF283226.toInt(), 0xFF63705E.toInt(), 0xFF4D6140.toInt()),
    SLATE("灰蓝", "Slate", 0xFFF2F5F8.toInt(), 0xFF263038.toInt(), 0xFF637381.toInt(), 0xFF4A6C8C.toInt()),
    INK("松烟夜读", "Night", 0xFF232220.toInt(), 0xFFE6E0D6.toInt(), 0xFF9B9387.toInt(), 0xFFC5A480.toInt());

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)
    val shortLabel: String get() = if (L10n.isEnglish) displayNameEn else displayNameZh.take(2)
}

enum class QuoteCardAspect(val displayNameZh: String, val displayNameEn: String) {
    SQUARE("1:1 方形", "1:1 Square"),
    PORTRAIT("3:4 竖版", "3:4 Portrait"),
    AUTO("自适应", "Auto");

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)
}

enum class QuoteCardFont(val displayNameZh: String, val displayNameEn: String) {
    WENKAI("文楷", "Serif"),
    SONGTI("宋体", "Song"),
    KAITI("楷体", "Kai"),
    HEITI("黑体", "Sans");

    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QuoteShareCardSheet(
    highlight: HighlightRecord,
    bookTitle: String,
    bookAuthor: String,
    contextBefore: String = "",
    contextAfter: String = "",
    theme: app.echoread.android.core.ReaderTheme = app.echoread.android.core.ReaderTheme.MALT,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    var palette by remember { mutableStateOf(QuoteCardPalette.PAPER) }
    var aspect by remember { mutableStateOf(QuoteCardAspect.SQUARE) }
    var cardFont by remember { mutableStateOf(QuoteCardFont.WENKAI) }
    var showContextFade by remember { mutableStateOf(true) }
    var showQrCode by remember { mutableStateOf(true) }
    var statusText by remember { mutableStateOf<String?>(null) }

    val previewBitmap = remember(highlight.id, palette, aspect, cardFont, showContextFade, showQrCode) {
        renderQuoteCardBitmap(
            context = context,
            quote = highlight.quote,
            note = highlight.note,
            bookTitle = bookTitle,
            bookAuthor = bookAuthor,
            chapterTitle = highlight.chapterTitle,
            contextBefore = if (showContextFade) contextBefore else "",
            contextAfter = if (showContextFade) contextAfter else "",
            palette = palette,
            aspect = aspect,
            cardFont = cardFont,
            includeQr = showQrCode
        )
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = theme.sideColor,
        contentColor = theme.textColor
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(L10n.t("金句分享卡片", "Quote Share Card"), fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)

            // Live HD preview
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 360.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(theme.bgColor),
                contentAlignment = Alignment.Center
            ) {
                Image(
                    bitmap = previewBitmap.asImageBitmap(),
                    contentDescription = L10n.t("金句卡片预览", "Quote card preview"),
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxWidth().padding(10.dp)
                )
            }

            // 6 Palettes
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                QuoteCardPalette.entries.forEach { p ->
                    val selected = p == palette
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier
                            .weight(1f)
                            .clickable { palette = p }
                    ) {
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(Color(p.bgHex))
                                .border(
                                    width = if (selected) 2.5.dp else 1.dp,
                                    color = if (selected) Color(0xFF934E2C) else Color(0x33000000),
                                    shape = CircleShape
                                )
                        )
                        Spacer(Modifier.height(3.dp))
                        Text(
                            text = p.shortLabel,
                            fontSize = 10.sp,
                            color = if (selected) Color(0xFF934E2C) else Color(0xFF6A6054),
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                            maxLines = 1
                        )
                    }
                }
            }

            // Font selector (real bundled fonts preview)
            val cardPreviewFonts = remember {
                mapOf(
                    QuoteCardFont.WENKAI to runCatching {
                        androidx.compose.ui.text.font.FontFamily(Typeface.createFromAsset(context.assets, "fonts/LXGWWenKaiLite-Regular.ttf"))
                    }.getOrDefault(androidx.compose.ui.text.font.FontFamily.Serif),
                    QuoteCardFont.SONGTI to runCatching {
                        androidx.compose.ui.text.font.FontFamily(Typeface.createFromAsset(context.assets, "fonts/FandolSong-Regular.otf"))
                    }.getOrDefault(androidx.compose.ui.text.font.FontFamily.Serif),
                    QuoteCardFont.KAITI to runCatching {
                        androidx.compose.ui.text.font.FontFamily(Typeface.createFromAsset(context.assets, "fonts/FandolKai-Regular.otf"))
                    }.getOrDefault(androidx.compose.ui.text.font.FontFamily.Serif),
                    QuoteCardFont.HEITI to androidx.compose.ui.text.font.FontFamily.SansSerif
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                QuoteCardFont.entries.forEach { cf ->
                    val selected = cf == cardFont
                    Surface(
                        onClick = { cardFont = cf },
                        shape = RoundedCornerShape(10.dp),
                        color = if (selected) Color(0xFF934E2C).copy(alpha = 0.16f) else Color(0x14000000),
                        modifier = Modifier.weight(1f)
                    ) {
                        Text(
                            text = cf.displayName,
                            fontFamily = if (L10n.isEnglish) null else cardPreviewFonts[cf],
                            fontSize = 14.sp,
                            color = if (selected) Color(0xFF934E2C) else Color(0xFF3E362E),
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                            modifier = Modifier.padding(vertical = 8.dp).fillMaxWidth(),
                            textAlign = androidx.compose.ui.text.style.TextAlign.Center
                        )
                    }
                }
            }

            // Aspect ratio selector
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                QuoteCardAspect.entries.forEach { ar ->
                    val selected = ar == aspect
                    Surface(
                        onClick = { aspect = ar },
                        shape = RoundedCornerShape(10.dp),
                        color = if (selected) Color(0xFF934E2C).copy(alpha = 0.16f) else Color(0x14000000),
                        modifier = Modifier.weight(1f)
                    ) {
                        Text(
                            text = ar.displayName,
                            fontSize = 12.sp,
                            color = if (selected) Color(0xFF934E2C) else Color(0xFF3E362E),
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                            modifier = Modifier.padding(vertical = 8.dp).fillMaxWidth(),
                            textAlign = androidx.compose.ui.text.style.TextAlign.Center
                        )
                    }
                }
            }

            // Toggles
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FilterChip(
                    selected = showContextFade,
                    onClick = { showContextFade = !showContextFade },
                    label = { Text(L10n.t("上下文淡显", "Context Fade"), fontSize = 12.sp) }
                )
                FilterChip(
                    selected = showQrCode,
                    onClick = { showQrCode = !showQrCode },
                    label = { Text(L10n.t("二维码", "QR Code"), fontSize = 12.sp) }
                )
            }

            statusText?.let {
                Text(it, fontSize = 12.sp, color = Color(0xFF4D6140))
            }

            // Share / Export HD PNG
            Button(
                onClick = {
                    val saved = saveQuoteCardPng(context, previewBitmap, "echoread_quote_${System.currentTimeMillis()}.png")
                    if (saved != null) {
                        statusText = L10n.t("已生成高清 PNG，正在打开系统分享…", "HD PNG ready, opening share sheet…")
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", saved)
                        val shareIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        context.startActivity(Intent.createChooser(shareIntent, L10n.t("分享金句卡片", "Share Quote Card")))
                    } else {
                        statusText = L10n.t("导出失败，请重试", "Export failed, please retry")
                    }
                },
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF934E2C), contentColor = Color.White),
                modifier = Modifier.fillMaxWidth().height(46.dp),
                shape = RoundedCornerShape(12.dp)
            ) {
                Icon(Icons.Default.Share, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(L10n.t("导出高清 PNG / 分享", "Export HD PNG / Share"), fontWeight = FontWeight.SemiBold)
            }

            Spacer(Modifier.height(14.dp))
        }
    }
}

private fun saveQuoteCardPng(context: Context, bitmap: Bitmap, fileName: String): File? {
    return try {
        val dir = File(context.cacheDir, "quote_cards").also { it.mkdirs() }
        val file = File(dir, fileName)
        FileOutputStream(file).use { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        }
        file
    } catch (_: Exception) {
        null
    }
}

private fun loadCardTypeface(context: Context, cardFont: QuoteCardFont): Typeface {
    if (L10n.isEnglish) {
        return if (cardFont == QuoteCardFont.HEITI) Typeface.SANS_SERIF else Typeface.SERIF
    }
    return when (cardFont) {
        QuoteCardFont.WENKAI -> runCatching {
            Typeface.createFromAsset(context.assets, "fonts/LXGWWenKaiLite-Regular.ttf")
        }.getOrDefault(Typeface.SERIF)
        QuoteCardFont.SONGTI -> runCatching {
            Typeface.createFromAsset(context.assets, "fonts/FandolSong-Regular.otf")
        }.getOrDefault(Typeface.SERIF)
        QuoteCardFont.KAITI -> runCatching {
            Typeface.createFromAsset(context.assets, "fonts/FandolKai-Regular.otf")
        }.getOrDefault(Typeface.SERIF)
        QuoteCardFont.HEITI -> Typeface.SANS_SERIF
    }
}

private fun renderQuoteCardBitmap(
    context: Context,
    quote: String,
    note: String,
    bookTitle: String,
    bookAuthor: String,
    chapterTitle: String,
    contextBefore: String,
    contextAfter: String,
    palette: QuoteCardPalette,
    aspect: QuoteCardAspect,
    cardFont: QuoteCardFont,
    includeQr: Boolean
): Bitmap {
    val width = 1080
    val pad = 92
    val innerW = width - pad * 2
    val wenkai = loadCardTypeface(context, cardFont)

    val mainPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.inkHex
        textSize = if (quote.length > 100) 40f else 48f
        typeface = wenkai
    }
    val fadePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = (palette.inkHex and 0x00FFFFFF) or 0x42000000
        textSize = 36f
        typeface = wenkai
    }
    val notePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.subHex
        textSize = 32f
        typeface = wenkai
    }

    val beforeLayout = contextBefore.takeIf { it.isNotBlank() }?.let {
        StaticLayout.Builder.obtain(it.takeLast(60), 0, it.takeLast(60).length, fadePaint, innerW)
            .setLineSpacing(14f, 1.0f).build()
    }
    val quoteLayout = StaticLayout.Builder.obtain(quote, 0, quote.length, mainPaint, innerW)
        .setLineSpacing(22f, 1.0f).build()
    val afterLayout = contextAfter.takeIf { it.isNotBlank() }?.let {
        StaticLayout.Builder.obtain(it.take(60), 0, it.take(60).length, fadePaint, innerW)
            .setLineSpacing(14f, 1.0f).build()
    }
    val noteLayout = note.takeIf { it.isNotBlank() }?.let {
        val text = L10n.t("想法：$it", "Note: $it")
        StaticLayout.Builder.obtain(text, 0, text.length, notePaint, innerW)
            .setLineSpacing(10f, 1.0f).build()
    }

    val contentH = (beforeLayout?.height ?: 0) +
        (if (beforeLayout != null) 26 else 0) +
        quoteLayout.height +
        (if (afterLayout != null) 26 + afterLayout.height else 0) +
        (if (noteLayout != null) 42 + noteLayout.height else 0)

    val height = when (aspect) {
        QuoteCardAspect.SQUARE -> 1080
        QuoteCardAspect.PORTRAIT -> 1440
        QuoteCardAspect.AUTO -> (contentH + 460).coerceIn(920, 2200)
    }

    val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bmp)
    canvas.drawColor(palette.bgHex)

    // Subtle hairline frame
    val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = (palette.accentHex and 0x00FFFFFF) or 0x33000000
    }
    canvas.drawRoundRect(RectF(36f, 36f, width - 36f, height - 36f), 28f, 28f, borderPaint)

    // Accent bar + brand mark
    val accentPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.accentHex }
    canvas.drawRoundRect(RectF(pad.toFloat(), 88f, pad + 56f, 96f), 4f, 4f, accentPaint)

    val quoteMarkPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = (palette.accentHex and 0x00FFFFFF) or 0x88000000.toInt()
        textSize = 96f
        typeface = wenkai
    }
    canvas.drawText("“", pad.toFloat() - 8f, 190f, quoteMarkPaint)

    // Vertically center text block
    val footerTop = height - 210f
    var y = (200f + ((footerTop - 220f - contentH).coerceAtLeast(0f) * 0.42f))

    beforeLayout?.let {
        canvas.save()
        canvas.translate(pad.toFloat(), y)
        it.draw(canvas)
        canvas.restore()
        y += it.height + 26f
    }
    canvas.save()
    canvas.translate(pad.toFloat(), y)
    quoteLayout.draw(canvas)
    canvas.restore()
    y += quoteLayout.height + 26f

    afterLayout?.let {
        canvas.save()
        canvas.translate(pad.toFloat(), y)
        it.draw(canvas)
        canvas.restore()
        y += it.height + 26f
    }

    noteLayout?.let {
        y += 16f
        canvas.save()
        canvas.translate(pad.toFloat(), y)
        it.draw(canvas)
        canvas.restore()
    }

    // Footer divider
    val divPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = (palette.subHex and 0x00FFFFFF) or 0x44000000
        strokeWidth = 2f
    }
    canvas.drawLine(pad.toFloat(), footerTop, width - pad.toFloat(), footerTop, divPaint)

    // Book metadata
    val titlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.inkHex
        textSize = 34f
        typeface = wenkai
    }
    val metaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.subHex
        textSize = 26f
        typeface = wenkai
    }
    canvas.drawText(if (L10n.isEnglish) bookTitle else "《$bookTitle》", pad.toFloat(), footerTop + 56f, titlePaint)
    val subLine = listOf(bookAuthor, chapterTitle).filter { it.isNotBlank() }.joinToString(" · ")
        .ifBlank { L10n.t("阅声 · 纯本地离线阅读", "EchoRead · 100% Local Offline Reading") }
    canvas.drawText(subLine.take(28), pad.toFloat(), footerTop + 100f, metaPaint)
    canvas.drawText(L10n.t("阅声 EchoRead", "EchoRead"), pad.toFloat(), footerTop + 142f, metaPaint)

    // Real offline QR code via ZXing
    if (includeQr) {
        val qrPayload = L10n.t("阅声《$bookTitle》：${quote.take(80)}", "EchoRead \"$bookTitle\": ${quote.take(80)}")
        val qrBmp = generateQrBitmap(qrPayload, 132, palette.inkHex, palette.bgHex)
        if (qrBmp != null) {
            canvas.drawBitmap(qrBmp, width - pad - 132f, footerTop + 26f, null)
        }
    }

    return bmp
}

private fun generateQrBitmap(text: String, size: Int, dark: Int, light: Int): Bitmap? {
    return try {
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size)
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        for (x in 0 until size) {
            for (y in 0 until size) {
                bmp.setPixel(x, y, if (matrix.get(x, y)) dark else light)
            }
        }
        bmp
    } catch (_: Exception) {
        null
    }
}
