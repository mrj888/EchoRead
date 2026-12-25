package app.echoread.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.echoread.android.core.ReaderTheme
import kotlin.math.roundToInt

/**
 * Thick rounded capsule slider with an inline numeric circle badge matching EchoRead iOS v2.4.1.
 */
@Composable
fun EchoCapsuleSlider(
    label: String,
    valueText: String,
    value: Float,
    valueRange: ClosedFloatingPointRange<Float>,
    theme: ReaderTheme,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier
) {
    val latestOnChange by rememberUpdatedState(onValueChange)
    var trackWidthPx by remember { mutableIntStateOf(1) }
    val density = LocalDensity.current
    val thumbSizeDp = 28.dp
    val thumbSizePx = with(density) { thumbSizeDp.toPx() }

    val fraction = ((value - valueRange.start) / (valueRange.endInclusive - valueRange.start).coerceAtLeast(0.0001f))
        .coerceIn(0f, 1f)

    fun updateFromX(x: Float) {
        val usable = (trackWidthPx - thumbSizePx).coerceAtLeast(1f)
        val frac = ((x - thumbSizePx / 2f) / usable).coerceIn(0f, 1f)
        latestOnChange(valueRange.start + frac * (valueRange.endInclusive - valueRange.start))
    }

    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Text(
            text = label,
            fontSize = 12.sp,
            color = theme.textColor.copy(alpha = 0.78f),
            fontWeight = FontWeight.Medium,
            modifier = Modifier.width(34.dp)
        )
        Box(
            modifier = Modifier
                .weight(1f)
                .height(34.dp)
                .onSizeChanged { trackWidthPx = it.width.coerceAtLeast(1) }
                .pointerInput(valueRange) {
                    detectTapGestures { offset -> updateFromX(offset.x) }
                }
                .pointerInput(valueRange) {
                    detectHorizontalDragGestures { change, _ ->
                        change.consume()
                        updateFromX(change.position.x)
                    }
                },
            contentAlignment = Alignment.CenterStart
        ) {
            // Capsule background track
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(22.dp)
                    .clip(CircleShape)
                    .background(theme.textColor.copy(alpha = 0.12f))
            )
            // Filled capsule track
            val fillWidthDp = with(density) {
                (thumbSizePx + fraction * (trackWidthPx - thumbSizePx).coerceAtLeast(0f)).toDp()
            }
            Box(
                modifier = Modifier
                    .width(fillWidthDp)
                    .height(22.dp)
                    .clip(CircleShape)
                    .background(theme.accentColor.copy(alpha = 0.55f))
            )
            // Numeric circle thumb
            val offsetX = (fraction * (trackWidthPx - thumbSizePx).coerceAtLeast(0f)).roundToInt()
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = theme.detailColor,
                shadowElevation = 3.dp,
                modifier = Modifier
                    .offset { IntOffset(offsetX, 0) }
                    .height(28.dp)
                    .defaultMinSize(minWidth = 28.dp)
            ) {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier.padding(horizontal = 6.dp)
                ) {
                    Text(
                        text = valueText,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (theme.isDark) Color(0xFF1B1A18) else theme.bgColor,
                        maxLines = 1
                    )
                }
            }
        }
    }
}
