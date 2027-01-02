package app.echoread.android.speech

import android.content.Context
import android.os.Process
import app.echoread.android.core.L10n
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger

data class BuiltInMiliVoice(
    val id: String,
    val voiceIndex: Int,
    val shortNameZh: String,
    val shortNameEn: String,
    val displayNameZh: String,
    val displayNameEn: String,
    val subtitleZh: String,
    val subtitleEn: String
) {
    val shortName: String get() = L10n.t(shortNameZh, shortNameEn)
    val displayName: String get() = L10n.t(displayNameZh, displayNameEn)
    val subtitle: String get() = L10n.t(subtitleZh, subtitleEn)
}

object MiliTtsEngine {
    const val SUQING_VOICE_ID = "mili:suqing"
    const val LINXI_VOICE_ID = "mili:linxi"
    const val LUCHUAN_VOICE_ID = "mili:luchuan"
    const val SAMPLE_RATE = 24_000

    private const val MODEL_VERSION_MARKER = ".mili_v0.3.0"
    private val MODEL_FILES = listOf(
        "mili-tts-zh-en-v0.3.0-trunk-pn1p0-q8_0.gguf",
        "mili-yomi-zh-q8_0.gguf",
        "mili-tts-zh-en-v0.3.0-suqing-pn1p0-q8_0.film.gguf",
        "mili-tts-zh-en-v0.3.0-linxi-pn1p0-q8_0.film.gguf",
        "mili-tts-zh-en-v0.3.0-luchuan-pn1p0-q8_0.film.gguf"
    )

    val builtInVoices: List<BuiltInMiliVoice> = listOf(
        BuiltInMiliVoice(
            id = SUQING_VOICE_ID,
            voiceIndex = 0,
            shortNameZh = "苏晴",
            shortNameEn = "Suqing",
            displayNameZh = "阅声内置 · 苏晴（女声）",
            displayNameEn = "EchoRead Built-in · Suqing (Female)",
            subtitleZh = "温润自然女声 · 中英双语",
            subtitleEn = "Warm natural female · ZH/EN"
        ),
        BuiltInMiliVoice(
            id = LINXI_VOICE_ID,
            voiceIndex = 1,
            shortNameZh = "林溪",
            shortNameEn = "Linxi",
            displayNameZh = "阅声内置 · 林溪（女声）",
            displayNameEn = "EchoRead Built-in · Linxi (Female)",
            subtitleZh = "清朗柔和女声 · 中英双语",
            subtitleEn = "Clear gentle female · ZH/EN"
        ),
        BuiltInMiliVoice(
            id = LUCHUAN_VOICE_ID,
            voiceIndex = 2,
            shortNameZh = "陆川",
            shortNameEn = "Luchuan",
            displayNameZh = "阅声内置 · 陆川（男声）",
            displayNameEn = "EchoRead Built-in · Luchuan (Male)",
            subtitleZh = "沉稳磁性男声 · 中英双语",
            subtitleEn = "Calm rich male · ZH/EN"
        )
    )

    fun isMiliVoiceId(id: String): Boolean = id.startsWith("mili:")

    fun migrateLegacyVoiceId(id: String): String = when (id) {
        "sherpa:zf_001" -> SUQING_VOICE_ID
        "sherpa:zm_009" -> LUCHUAN_VOICE_ID
        else -> id
    }

    fun voiceIndex(voiceId: String): Int = when (voiceId) {
        LINXI_VOICE_ID -> 1
        LUCHUAN_VOICE_ID -> 2
        else -> 0
    }

    fun voiceForId(voiceId: String): BuiltInMiliVoice? =
        builtInVoices.firstOrNull { it.id == voiceId }

    val isAvailable: Boolean get() = MiliTtsNative.isNativeLoaded

    private val lock = Any()
    private val cancelToken = AtomicInteger(0)
    private val warmupScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Volatile
    private var nativeHandle: Long = 0L

    fun invalidatePendingSynthesis() {
        cancelToken.incrementAndGet()
    }

    fun release() {
        synchronized(lock) {
            if (nativeHandle != 0L) {
                if (MiliTtsNative.isNativeLoaded) {
                    MiliTtsNative.nativeDestroy(nativeHandle)
                }
                nativeHandle = 0L
            }
        }
    }

    fun warmUpIfNeeded(context: Context) {
        if (!isAvailable) return
        val appCtx = context.applicationContext
        warmupScope.launch {
            runCatching { ensureEngineHandleLocked(appCtx) }
        }
    }

    private fun ensureModelsExtracted(context: Context): File {
        val dir = File(context.filesDir, "mili-tts")
        val marker = File(dir, MODEL_VERSION_MARKER)
        if (marker.exists() && MODEL_FILES.all { File(dir, it).exists() }) {
            return dir
        }
        dir.mkdirs()
        for (name in MODEL_FILES) {
            val out = File(dir, name)
            val tmp = File(dir, "$name.tmp")
            context.assets.open("mili-tts/$name").use { input ->
                FileOutputStream(tmp).use { output -> input.copyTo(output) }
            }
            if (!tmp.renameTo(out)) {
                tmp.copyTo(out, overwrite = true)
                tmp.delete()
            }
        }
        marker.writeText("0.3.0")
        return dir
    }

    private fun ensureEngineHandleLocked(context: Context): Long {
        synchronized(lock) {
            if (nativeHandle != 0L) return nativeHandle
            if (!MiliTtsNative.isNativeLoaded) {
                throw IllegalStateException(L10n.t("当前设备架构未加载内置离线语音库。", "Built-in offline TTS native library not loaded."))
            }
            val modelsDir = ensureModelsExtracted(context)
            val h = MiliTtsNative.nativeCreate(modelsDir.absolutePath, null)
            if (h == 0L) {
                throw IllegalStateException(L10n.t("内置离线语音引擎初始化失败。", "Failed to initialize built-in offline TTS engine."))
            }
            nativeHandle = h
            return h
        }
    }

    suspend fun synthesizeSingleClauseToWavFile(
        context: Context,
        clause: String,
        voiceId: String,
        cacheName: String,
        isPrefetch: Boolean = false
    ): File = withContext(Dispatchers.IO) {
        val prevPriority = runCatching { Process.getThreadPriority(Process.myTid()) }.getOrNull()
        if (isPrefetch) {
            // 后台预合成切至低功耗后台优先级，优先调度到能效小核，降低长时听书发热与掉电
            runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND) }
        }
        try {
            val myToken = cancelToken.get()
            val trimmed = clause.trim()
            if (trimmed.isEmpty()) {
                throw IllegalArgumentException("Empty clause text")
            }
            val vIdx = voiceIndex(voiceId)
            val pcm: ShortArray = synchronized(lock) {
                if (cancelToken.get() != myToken) throw CancellationException("Cancelled")
                val handle = ensureEngineHandleLocked(context.applicationContext)
                if (cancelToken.get() != myToken) throw CancellationException("Cancelled")
                MiliTtsNative.nativeSynthesizePcm16(handle, trimmed, vIdx, 1.0f)
                    ?: throw IllegalStateException(L10n.t("内置离线语音合成失败。", "Offline speech synthesis failed."))
            }
            if (cancelToken.get() != myToken) throw CancellationException("Cancelled")
            if (pcm.isEmpty()) {
                throw IllegalStateException(L10n.t("内置离线语音合成返回空音频。", "Offline TTS returned empty audio."))
            }
            val cacheDir = File(context.cacheDir, "mili_tts").apply { mkdirs() }
            val outFile = File(cacheDir, cacheName)
            writePCM16Wav(pcm, SAMPLE_RATE, outFile)
            outFile
        } finally {
            if (isPrefetch && prevPriority != null) {
                runCatching { Process.setThreadPriority(prevPriority) }
            }
        }
    }

    // MARK: - Text preprocessing & clause splitting

    private val camelRegex = Regex("([a-z])([A-Z])")
    private val pctRegex = Regex("""(?<![0-9A-Za-z])(\d+(?:\.\d+)?)%""")
    private val yearRegex = Regex("""(?<![0-9])(19\d{2}|20\d{2})(?=年)""")
    private val numRegex = Regex("""(?<![0-9A-Za-z\.])([1-9]\d{0,7}(?:\.\d+)?|0\.\d+)(?![0-9A-Za-z\.])""")

    fun preprocessForMili(text: String): String {
        var result = camelRegex.replace(text, "$1 $2")
        val hasHan = result.any { it.code in 0x4E00..0x9FFF }
        if (!hasHan) {
            return expandEnglishNumbers(result)
        }
        result = pctRegex.replace(result) { m -> "百分之" + chineseNumberString(m.groupValues[1]) }
        result = yearRegex.replace(result) { m -> m.groupValues[1].map { digitToHan(it) }.joinToString("") }
        result = numRegex.replace(result) { m -> chineseNumberString(m.groupValues[1]) }
        return result
    }

    fun splitClausesForMili(text: String, maxChars: Int = 44, firstClauseMaxChars: Int = 28): List<String> {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return emptyList()
        if (trimmed.length <= firstClauseMaxChars) return listOf(trimmed)

        val breakChars = setOf('，', ',', '；', ';', '：', ':', '、', '—', '…', '。', '！', '？', '.', '!', '?')
        val rawPieces = mutableListOf<String>()
        val cur = StringBuilder()
        for (ch in trimmed) {
            cur.append(ch)
            if (ch in breakChars && cur.length >= 8) {
                rawPieces.add(cur.toString())
                cur.clear()
            }
        }
        if (cur.isNotEmpty()) rawPieces.add(cur.toString())

        val merged = mutableListOf<String>()
        val buf = StringBuilder()
        fun currentLimit(): Int = if (merged.isEmpty()) firstClauseMaxChars else maxChars

        for (piece in rawPieces) {
            if (buf.isNotEmpty() && buf.length + piece.length > currentLimit()) {
                merged.add(buf.toString())
                buf.clear()
            }
            val limit = currentLimit()
            if (piece.length > limit) {
                if (buf.isNotEmpty()) {
                    merged.add(buf.toString())
                    buf.clear()
                }
                var i = 0
                while (i < piece.length) {
                    val step = if (merged.isEmpty()) firstClauseMaxChars else maxChars
                    val end = (i + step).coerceAtMost(piece.length)
                    merged.add(piece.substring(i, end))
                    i = end
                }
            } else {
                buf.append(piece)
            }
        }
        if (buf.isNotEmpty()) merged.add(buf.toString())

        val cleaned = merged.filter { it.isNotBlank() }.toMutableList()
        if (cleaned.size >= 2 && cleaned.last().length <= 6 &&
            cleaned[cleaned.size - 2].length + cleaned.last().length <= maxChars + 6
        ) {
            cleaned[cleaned.size - 2] = cleaned[cleaned.size - 2] + cleaned.last()
            cleaned.removeAt(cleaned.lastIndex)
        }
        return cleaned
    }

    private val enVersionRegex = Regex("""\bv(\d+(?:\.\d+)+)\b""", RegexOption.IGNORE_CASE)
    private val enDecimalRegex = Regex("""(?<![0-9.])(\d+\.\d+(?:\.\d+)*)(?![0-9.])""")
    private val enPctRegex = Regex("""(?<![0-9])(\d{1,3}(?:,\d{3})*|\d+)%""")
    private val enUsdRegex = Regex("""\$(\d{1,3}(?:,\d{3})*|\d+)""")
    private val enOrdinalRegex = Regex("""\b(\d{1,4})(st|nd|rd|th)\b""", RegexOption.IGNORE_CASE)
    private val enYearRegex = Regex("""(?<![0-9,])(19\d{2}|20\d{2})(?![0-9])(?!,\d)""")
    private val enIntRegex = Regex("""(?<![0-9])(\d{1,3}(?:,\d{3})+|\d{1,9})(?![0-9])""")

    fun expandEnglishNumbers(text: String): String {
        if (text.none { it in '0'..'9' }) return text
        var out = text
        out = enVersionRegex.replace(out) { m -> "version " + englishDecimalToWords(m.groupValues[1]) }
        out = enDecimalRegex.replace(out) { m -> englishDecimalToWords(m.groupValues[1]) }
        out = enPctRegex.replace(out) { m ->
            val n = m.groupValues[1].replace(",", "").toLongOrNull() ?: return@replace m.value
            "${englishIntToWords(n)} percent"
        }
        out = enUsdRegex.replace(out) { m ->
            val n = m.groupValues[1].replace(",", "").toLongOrNull() ?: return@replace m.value
            "${englishIntToWords(n)} ${if (n == 1L) "dollar" else "dollars"}"
        }
        out = enOrdinalRegex.replace(out) { m ->
            val n = m.groupValues[1].toIntOrNull() ?: return@replace m.value
            if (n !in 1..9999) return@replace m.value
            val parts = englishIntToWords(n.toLong()).split(" ").toMutableList()
            val last = parts.lastOrNull() ?: return@replace m.value
            val special = mapOf(
                "one" to "first", "two" to "second", "three" to "third", "five" to "fifth",
                "eight" to "eighth", "nine" to "ninth", "twelve" to "twelfth"
            )
            parts[parts.lastIndex] = special[last] ?: if (last.endsWith("y")) last.dropLast(1) + "ieth" else last + "th"
            parts.joinToString(" ")
        }
        out = enYearRegex.replace(out) { m ->
            val y = m.groupValues[1].toIntOrNull() ?: return@replace m.value
            val hi = y / 100
            val lo = y % 100
            when {
                y == 2000 -> "two thousand"
                y in 2001..2009 -> "two thousand ${englishIntToWords(lo.toLong())}"
                lo == 0 -> "${englishIntToWords(hi.toLong())} hundred"
                lo < 10 -> "${englishIntToWords(hi.toLong())} oh ${englishIntToWords(lo.toLong())}"
                else -> "${englishIntToWords(hi.toLong())} ${englishIntToWords(lo.toLong())}"
            }
        }
        out = enIntRegex.replace(out) { m ->
            val n = m.groupValues[1].replace(",", "").toLongOrNull() ?: return@replace m.value
            englishIntToWords(n)
        }
        return out
    }

    private fun englishIntToWords(nInput: Long): String {
        if (nInput == 0L) return "zero"
        if (nInput < 0L) return "minus " + englishIntToWords(-nInput)
        val ones = arrayOf(
            "", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
            "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
            "seventeen", "eighteen", "nineteen"
        )
        val tens = arrayOf("", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety")
        fun under1000(num: Int): String {
            val parts = mutableListOf<String>()
            val h = num / 100
            val rem = num % 100
            if (h > 0) parts.add("${ones[h]} hundred")
            if (rem >= 20) {
                val t = tens[rem / 10]
                val o = ones[rem % 10]
                parts.add(if (o.isEmpty()) t else "$t $o")
            } else if (rem > 0) {
                parts.add(ones[rem])
            }
            return parts.joinToString(" ")
        }
        val scales = arrayOf("", "thousand", "million", "billion")
        var n = nInput
        var idx = 0
        val groups = mutableListOf<String>()
        while (n > 0L && idx < scales.size) {
            val chunk = (n % 1000L).toInt()
            if (chunk > 0) {
                val w = under1000(chunk)
                groups.add(if (scales[idx].isEmpty()) w else "$w ${scales[idx]}")
            }
            n /= 1000L
            idx++
        }
        return groups.reversed().joinToString(" ")
    }

    private fun englishDecimalToWords(raw: String): String {
        val segs = raw.split(".")
        val first = englishIntToWords(segs.firstOrNull()?.toLongOrNull() ?: 0L)
        val rest = segs.drop(1).map { part ->
            if (segs.size > 2) {
                englishIntToWords(part.toLongOrNull() ?: 0L)
            } else {
                part.mapNotNull { ch -> ch.digitToIntOrNull()?.let { englishIntToWords(it.toLong()) } }
                    .joinToString(" ")
            }
        }
        return (listOf(first) + rest).joinToString(" point ")
    }

    private fun digitToHan(ch: Char): String = when (ch) {
        '0' -> "零"; '1' -> "一"; '2' -> "二"; '3' -> "三"; '4' -> "四"
        '5' -> "五"; '6' -> "六"; '7' -> "七"; '8' -> "八"; '9' -> "九"
        else -> ch.toString()
    }

    private fun chineseNumberString(raw: String): String {
        val parts = raw.split(".", limit = 2)
        val intPart = parts[0].toIntOrNull() ?: 0
        val out = StringBuilder(intToChinese(intPart))
        if (parts.size == 2 && parts[1].isNotEmpty()) {
            out.append("点")
            parts[1].forEach { out.append(digitToHan(it)) }
        }
        return out.toString()
    }

    private fun intToChinese(n: Int): String {
        if (n == 0) return "零"
        val digits = arrayOf("零", "一", "二", "三", "四", "五", "六", "七", "八", "九")
        fun section(value: Int): String {
            var v = value
            val units = arrayOf("", "十", "百", "千")
            var res = ""
            var unitPos = 0
            var zero = true
            while (v > 0) {
                val d = v % 10
                if (d == 0) {
                    if (!zero) {
                        zero = true
                        res = "零$res"
                    }
                } else {
                    zero = false
                    res = digits[d] + units[unitPos] + res
                }
                unitPos++
                v /= 10
            }
            return res
        }
        val wan = n / 10_000
        val rest = n % 10_000
        val sb = StringBuilder()
        if (wan > 0) {
            sb.append(section(wan)).append("万")
            if (rest in 1..999) sb.append("零")
        }
        if (rest > 0) sb.append(section(rest))
        val str = sb.toString()
        return if (str.startsWith("一十")) str.drop(1) else str
    }

    fun writePCM16Wav(samples: ShortArray, sampleRate: Int, outFile: File) {
        val dataSize = samples.size * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray(Charsets.US_ASCII))
            putInt(36 + dataSize)
            put("WAVE".toByteArray(Charsets.US_ASCII))
            put("fmt ".toByteArray(Charsets.US_ASCII))
            putInt(16)
            putShort(1)
            putShort(1)
            putInt(sampleRate)
            putInt(sampleRate * 2)
            putShort(2)
            putShort(16)
            put("data".toByteArray(Charsets.US_ASCII))
            putInt(dataSize)
        }
        val payload = ByteBuffer.allocate(dataSize).order(ByteOrder.LITTLE_ENDIAN)
        for (s in samples) {
            payload.putShort(s)
        }
        FileOutputStream(outFile).use { fos ->
            fos.write(header.array())
            fos.write(payload.array())
        }
    }

    fun writePCM16Wav(samples: FloatArray, sampleRate: Int, outFile: File) {
        val pcm = ShortArray(samples.size) { i ->
            (samples[i].coerceIn(-1f, 1f) * 32767f).toInt().toShort()
        }
        writePCM16Wav(pcm, sampleRate, outFile)
    }
}
