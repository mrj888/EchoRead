package app.echoread.android.speech

import android.content.Context
import android.net.Uri
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsKokoroModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsMatchaModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.BufferedInputStream
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.ZipInputStream

sealed class VoicePackStatus {
    data object NotInstalled : VoicePackStatus()
    data class Downloading(val progress: Float, val detail: String) : VoicePackStatus()
    data object Installing : VoicePackStatus()
    data class Installed(val sizeMB: Int) : VoicePackStatus()
    data class Failed(val message: String) : VoicePackStatus()

    val isInstalled: Boolean get() = this is Installed
    val isBusy: Boolean get() = this is Downloading || this is Installing
}

object OfflineVoicePackManager {
    const val PACK_ID = "echoread-matcha-zh-v1"
    const val FEMALE_VOICE_ID = "sherpa:zf_001"
    const val MALE_VOICE_ID = "sherpa:zm_009"
    private const val EXPECTED_SIZE_BYTES = 115L * 1024L * 1024L

    private val MIRROR_URLS = listOf(
        "魔搭国内高速" to "https://modelscope.cn/models/raymo1/echoread-voice-packs/resolve/master/echoread-matcha-zh-v1.zip",
        "GitHub 直连" to "https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-matcha-zh-v1.zip",
        "国内镜像 1" to "https://ghfast.top/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-matcha-zh-v1.zip",
        "国内镜像 2" to "https://gh-proxy.com/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-matcha-zh-v1.zip"
    )

    private val MATCHA_REQUIRED_FILES = listOf(
        "model-steps-3.onnx", "vocos-22khz-univ.onnx", "tokens.txt", "lexicon.txt", "dict"
    )
    private val KOKORO_REQUIRED_FILES = listOf(
        "model.int8.onnx", "voices.bin", "tokens.txt", "lexicon-zh.txt", "espeak-ng-data", "dict"
    )

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var activeJob: Job? = null

    private val _status = MutableStateFlow<VoicePackStatus>(VoicePackStatus.NotInstalled)
    val status: StateFlow<VoicePackStatus> = _status.asStateFlow()

    fun packRootDir(context: Context): File =
        File(File(context.filesDir, "voice_packs"), PACK_ID)

    fun resolvedModelDir(context: Context): File? {
        val root = packRootDir(context)
        if (isValidModelDir(root)) return root
        root.listFiles()?.forEach { child ->
            if (child.isDirectory && isValidModelDir(child)) return child
        }
        return null
    }

    private fun isMatchaModelDir(dir: File): Boolean =
        dir.isDirectory && MATCHA_REQUIRED_FILES.all { File(dir, it).exists() }

    private fun isKokoroModelDir(dir: File): Boolean =
        dir.isDirectory && KOKORO_REQUIRED_FILES.all { File(dir, it).exists() }

    private fun isValidModelDir(dir: File): Boolean =
        isMatchaModelDir(dir) || isKokoroModelDir(dir)

    fun isMultiSpeakerInstalled(context: Context): Boolean {
        val dir = resolvedModelDir(context) ?: return false
        return isKokoroModelDir(dir)
    }

    fun refreshStatus(context: Context) {
        val dir = resolvedModelDir(context)
        if (dir != null) {
            val bytes = dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            val mb = (bytes / 1_048_576L).toInt().coerceAtLeast(1)
            _status.value = VoicePackStatus.Installed(mb)
        } else if (!_status.value.isBusy) {
            _status.value = VoicePackStatus.NotInstalled
        }
    }

    fun startDownload(context: Context) {
        if (_status.value.isBusy) return
        val appCtx = context.applicationContext
        activeJob?.cancel()
        activeJob = scope.launch {
            _status.value = VoicePackStatus.Downloading(0f, "正在并发测速，自动匹配最快线路…")
            val ordered = rankMirrorsBySpeed()
            var lastErr = "下载失败，请检查网络或改用本地导入语音包"
            for ((label, urlStr) in ordered) {
                try {
                    _status.value = VoicePackStatus.Downloading(0f, "连接 $label…")
                    val partFile = File(appCtx.cacheDir, "echoread-voicepack.zip.part")
                    downloadFile(urlStr, label, partFile)
                    installFromZipFile(appCtx, partFile)
                    partFile.delete()
                    return@launch
                } catch (ce: CancellationException) {
                    refreshStatus(appCtx)
                    throw ce
                } catch (e: Exception) {
                    lastErr = "${label}失败：${e.message ?: "网络异常"}"
                }
            }
            _status.value = VoicePackStatus.Failed(lastErr)
        }
    }

    private suspend fun rankMirrorsBySpeed(): List<Pair<String, String>> = coroutineScope {
        val probes = MIRROR_URLS.mapIndexed { idx, (_, urlStr) ->
            async(Dispatchers.IO) {
                val t0 = System.currentTimeMillis()
                runCatching {
                    val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                        instanceFollowRedirects = true
                        connectTimeout = 4_000
                        readTimeout = 4_000
                        setRequestProperty("Range", "bytes=0-65535")
                    }
                    try {
                        val code = conn.responseCode
                        if (code in 200..299) {
                            val buf = ByteArray(16 * 1024)
                            val read = conn.inputStream.read(buf)
                            if (read > 0) idx to (System.currentTimeMillis() - t0) else null
                        } else null
                    } finally {
                        conn.disconnect()
                    }
                }.getOrNull()
            }
        }.awaitAll().filterNotNull().sortedBy { it.second }

        val winnerIndices = probes.map { it.first }
        val remaining = MIRROR_URLS.indices.filter { it !in winnerIndices }
        (winnerIndices + remaining).map { MIRROR_URLS[it] }
    }

    fun importLocalZip(context: Context, uri: Uri) {
        if (_status.value.isBusy) return
        val appCtx = context.applicationContext
        activeJob?.cancel()
        activeJob = scope.launch {
            try {
                _status.value = VoicePackStatus.Installing
                val tempZip = File(appCtx.cacheDir, "echoread-import-voicepack.zip")
                appCtx.contentResolver.openInputStream(uri)?.use { input ->
                    tempZip.outputStream().use { output -> input.copyTo(output) }
                } ?: throw IllegalStateException("无法读取所选压缩包")
                installFromZipFile(appCtx, tempZip)
                tempZip.delete()
            } catch (ce: CancellationException) {
                refreshStatus(appCtx)
                throw ce
            } catch (e: Exception) {
                _status.value = VoicePackStatus.Failed(e.message ?: "导入语音包失败")
            }
        }
    }

    fun cancelDownload(context: Context) {
        activeJob?.cancel()
        activeJob = null
        _status.value = VoicePackStatus.NotInstalled
        refreshStatus(context)
    }

    fun deleteVoicePack(context: Context) {
        activeJob?.cancel()
        activeJob = null
        SherpaOnnxEngine.release()
        File(context.cacheDir, "echoread-voicepack.zip.part").delete()
        packRootDir(context).deleteRecursively()
        _status.value = VoicePackStatus.NotInstalled
    }

    private fun downloadFile(urlStr: String, label: String, outFile: File) {
        val existingBytes = if (outFile.exists()) outFile.length() else 0L
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            instanceFollowRedirects = true
            connectTimeout = 15_000
            readTimeout = 30_000
            if (existingBytes > 0L) {
                setRequestProperty("Range", "bytes=$existingBytes-")
            }
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299 && code != 416) throw IllegalStateException("HTTP $code")
            if (code == 416 && existingBytes > 50_000_000L) {
                return
            }
            val isResuming = (code == 206 && existingBytes > 0L)
            val baseOffset = if (isResuming) existingBytes else 0L
            val contentLen = conn.contentLengthLong
            val total = if (contentLen > 0) baseOffset + contentLen else EXPECTED_SIZE_BYTES
            var downloaded = baseOffset
            val startMs = System.currentTimeMillis()
            var lastEmit = 0L
            val buf = ByteArray(64 * 1024)
            BufferedInputStream(conn.inputStream).use { input ->
                FileOutputStream(outFile, isResuming).use { output ->
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                        downloaded += read
                        val now = System.currentTimeMillis()
                        if (now - lastEmit >= 250L) {
                            lastEmit = now
                            val frac = (downloaded.toFloat() / total.toFloat()).coerceIn(0f, 0.99f)
                            val recvMB = downloaded / 1_048_576.0
                            val totMB = total / 1_048_576.0
                            val elapsedSec = ((now - startMs).coerceAtLeast(200L)) / 1000.0
                            val speedMBs = ((downloaded - baseOffset) / 1_048_576.0) / elapsedSec
                            _status.value = VoicePackStatus.Downloading(
                                frac,
                                String.format("%s · %.1f / %.0f MB · %.1f MB/s", label, recvMB, totMB, speedMBs)
                            )
                        }
                    }
                }
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun installFromZipFile(context: Context, zipFile: File) {
        _status.value = VoicePackStatus.Installing
        val staging = File(context.cacheDir, "voice_staging_${System.currentTimeMillis()}").apply { mkdirs() }
        try {
            val canonicalStaging = staging.canonicalPath
            ZipInputStream(BufferedInputStream(zipFile.inputStream())).use { zis ->
                val buf = ByteArray(64 * 1024)
                var entry = zis.nextEntry
                while (entry != null) {
                    val out = File(staging, entry.name)
                    if (!out.canonicalPath.startsWith(canonicalStaging)) {
                        throw SecurityException("非法压缩包路径")
                    }
                    if (entry.isDirectory) {
                        out.mkdirs()
                    } else {
                        out.parentFile?.mkdirs()
                        FileOutputStream(out).use { fos ->
                            while (true) {
                                val r = zis.read(buf)
                                if (r <= 0) break
                                fos.write(buf, 0, r)
                            }
                        }
                    }
                    zis.closeEntry()
                    entry = zis.nextEntry
                }
            }

            val validDir = when {
                isValidModelDir(staging) -> staging
                else -> staging.listFiles()?.firstOrNull { it.isDirectory && isValidModelDir(it) }
            } ?: throw IllegalStateException("压缩包内缺少 Kokoro 离线模型文件，请确认选择的是正确的阅声离线语音包 (.zip)")

            SherpaOnnxEngine.release()
            val target = packRootDir(context)
            target.deleteRecursively()
            target.parentFile?.mkdirs()
            if (!validDir.renameTo(target)) {
                validDir.copyRecursively(target, overwrite = true)
            }
            refreshStatus(context)
        } finally {
            staging.deleteRecursively()
        }
    }
}

object SherpaOnnxEngine {
    private val lock = Any()
    private val cancelToken = AtomicInteger(0)
    private var tts: OfflineTts? = null
    private var loadedDir: String? = null

    fun invalidatePendingSynthesis() {
        cancelToken.incrementAndGet()
    }
    private val camelCaseRegex = Regex("([a-z])([A-Z])")
    private val pctRegex = Regex("(?<![0-9A-Za-z])(\\d+(?:\\.\\d+)?)%")
    private val yearRegex = Regex("(?<![0-9])(19\\d{2}|20\\d{2})(?=年)")
    private val numRegex = Regex("(?<![0-9A-Za-z.])([1-9]\\d{0,7}(?:\\.\\d+)?|0\\.\\d+)(?![0-9A-Za-z.])")

    fun warmUpIfNeeded(context: Context) {
        val dir = OfflineVoicePackManager.resolvedModelDir(context) ?: return
        Thread {
            synchronized(lock) {
                runCatching { ensureLoadedLocked(dir) }
            }
        }.start()
    }

    fun preprocessForKokoro(text: String): String {
        var result = camelCaseRegex.replace(text, "$1 $2")
        val hasHan = result.any { it.code in 0x4E00..0x9FFF }
        if (!hasHan) return result
        result = pctRegex.replace(result) { "百分之" + chineseNumberString(it.groupValues[1]) }
        result = yearRegex.replace(result) { m -> m.groupValues[1].map { digitToHan(it) }.joinToString("") }
        result = numRegex.replace(result) { chineseNumberString(it.groupValues[1]) }
        return result
    }

    private fun digitToHan(ch: Char): String = when (ch) {
        '0' -> "零"; '1' -> "一"; '2' -> "二"; '3' -> "三"; '4' -> "四"
        '5' -> "五"; '6' -> "六"; '7' -> "七"; '8' -> "八"; '9' -> "九"
        else -> ch.toString()
    }

    private fun chineseNumberString(raw: String): String {
        val parts = raw.split(".", limit = 2)
        val intPart = parts[0].toIntOrNull() ?: 0
        val head = intToChinese(intPart)
        return if (parts.size == 2 && parts[1].isNotEmpty()) {
            head + "点" + parts[1].map { digitToHan(it) }.joinToString("")
        } else head
    }

    private fun intToChinese(n: Int): String {
        if (n == 0) return "零"
        val digits = arrayOf("零", "一", "二", "三", "四", "五", "六", "七", "八", "九")
        fun section(value: Int): String {
            var v = value
            val units = arrayOf("", "十", "百", "千")
            val sb = StringBuilder()
            var pos = 0
            var zero = true
            while (v > 0) {
                val d = v % 10
                if (d == 0) {
                    if (!zero) {
                        zero = true
                        sb.insert(0, "零")
                    }
                } else {
                    zero = false
                    sb.insert(0, digits[d] + units[pos])
                }
                pos++
                v /= 10
            }
            return sb.toString()
        }
        val wan = n / 10_000
        val rest = n % 10_000
        val sb = StringBuilder()
        if (wan > 0) {
            sb.append(section(wan)).append("万")
            if (rest in 1..999) sb.append("零")
        }
        if (rest > 0) sb.append(section(rest))
        var out = sb.toString()
        if (out.startsWith("一十")) out = out.removePrefix("一")
        return out
    }

    fun release() {
        synchronized(lock) {
            runCatching { tts?.release() }
            tts = null
            loadedDir = null
        }
    }

    fun splitClausesForKokoro(text: String, maxChars: Int = 20, firstClauseMaxChars: Int = 16): List<String> {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return emptyList()
        if (trimmed.length <= firstClauseMaxChars) return listOf(trimmed)

        val breakChars = setOf('，', ',', '；', ';', '：', ':', '、', '—', '…')
        val rawPieces = mutableListOf<String>()
        val cur = StringBuilder()
        for (ch in trimmed) {
            cur.append(ch)
            if (ch in breakChars && cur.length >= 6) {
                rawPieces.add(cur.toString())
                cur.clear()
            }
        }
        if (cur.isNotEmpty()) rawPieces.add(cur.toString())

        val merged = mutableListOf<String>()
        val buf = StringBuilder()
        fun limit(): Int = if (merged.isEmpty()) firstClauseMaxChars else maxChars

        for (piece in rawPieces) {
            if (buf.isNotEmpty() && buf.length + piece.length > limit()) {
                merged.add(buf.toString())
                buf.clear()
            }
            val activeLimit = limit()
            if (piece.length > activeLimit) {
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
        if (cleaned.size >= 2) {
            val last = cleaned.last()
            if (last.length <= 4 && cleaned[cleaned.size - 2].length + last.length <= maxChars + 4) {
                cleaned[cleaned.size - 2] = cleaned[cleaned.size - 2] + last
                cleaned.removeAt(cleaned.lastIndex)
            }
        }
        return cleaned
    }

    suspend fun synthesizeSingleClauseToWavFile(
        context: Context,
        clause: String,
        speakerId: Int,
        cacheName: String
    ): File = withContext(Dispatchers.IO) {
        val modelDir = OfflineVoicePackManager.resolvedModelDir(context)
            ?: throw IllegalStateException("尚未下载阅声离线自然语音包，请在「音色」中一键下载或本地导入")
        val myToken = cancelToken.get()
        val (samples, sampleRate) = synchronized(lock) {
            if (cancelToken.get() != myToken) throw CancellationException("Superseded")
            val engine = ensureLoadedLocked(modelDir)
            val audio = engine.generate(text = clause, sid = speakerId, speed = 1.0f)
            audio.samples to audio.sampleRate
        }
        if (samples.isEmpty() || sampleRate <= 0) {
            throw IllegalStateException("离线语音合成失败")
        }
        val trimmed = trimEdgeSilence(samples, sampleRate)
        val outDir = File(context.cacheDir, "tts_audio").apply { mkdirs() }
        val outFile = File(outDir, cacheName)
        writePCM16Wav(trimmed, sampleRate, outFile)
        outFile
    }

    suspend fun synthesizeToWavFile(
        context: Context,
        text: String,
        speakerId: Int,
        cacheName: String
    ): File = withContext(Dispatchers.IO) {
        val modelDir = OfflineVoicePackManager.resolvedModelDir(context)
            ?: throw IllegalStateException("尚未下载阅声离线自然语音包，请在「音色」中一键下载或本地导入")
        val prepared = preprocessForKokoro(text)
        val clauses = splitClausesForKokoro(prepared)
        val myToken = cancelToken.get()
        var sampleRate = 24000
        val chunks = mutableListOf<FloatArray>()
        var totalSamples = 0
        synchronized(lock) {
            if (cancelToken.get() != myToken) throw CancellationException("Superseded")
            val engine = ensureLoadedLocked(modelDir)
            clauses.forEachIndexed { idx, clause ->
                if (cancelToken.get() != myToken) throw CancellationException("Superseded")
                val audio = engine.generate(text = clause, sid = speakerId, speed = 1.0f)
                if (audio.samples.isNotEmpty() && audio.sampleRate > 0) {
                    sampleRate = audio.sampleRate
                    chunks.add(audio.samples)
                    totalSamples += audio.samples.size
                    if (idx + 1 < clauses.size) {
                        val pauseSamples = (sampleRate * 0.045).toInt()
                        chunks.add(FloatArray(pauseSamples))
                        totalSamples += pauseSamples
                    }
                }
            }
        }
        if (totalSamples == 0) {
            throw IllegalStateException("离线语音合成失败")
        }
        val combined = FloatArray(totalSamples)
        var offset = 0
        for (chunk in chunks) {
            System.arraycopy(chunk, 0, combined, offset, chunk.size)
            offset += chunk.size
        }
        val trimmed = trimEdgeSilence(combined, sampleRate)
        val outDir = File(context.cacheDir, "tts_audio").apply { mkdirs() }
        val outFile = File(outDir, cacheName)
        writePCM16Wav(trimmed, sampleRate, outFile)
        outFile
    }

    private fun trimEdgeSilence(samples: FloatArray, sampleRate: Int, threshold: Float = 0.008f): FloatArray {
        if (samples.size <= sampleRate / 10) return samples
        var start = 0
        while (start < samples.size && kotlin.math.abs(samples[start]) < threshold) start++
        var end = samples.size - 1
        while (end > start && kotlin.math.abs(samples[end]) < threshold) end--
        if (start >= end) return samples
        val leadKeep = (sampleRate * 0.015).toInt()
        val tailKeep = (sampleRate * 0.045).toInt()
        val lo = (start - leadKeep).coerceAtLeast(0)
        val hi = (end + 1 + tailKeep).coerceAtMost(samples.size)
        return samples.copyOfRange(lo, hi)
    }

    private fun ensureLoadedLocked(dir: File): OfflineTts {
        val path = dir.absolutePath
        val existing = tts
        if (existing != null && loadedDir == path) return existing
        runCatching { existing?.release() }

        val threads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(2, 4)
        val config = if (File(dir, "model-steps-3.onnx").exists() && File(dir, "vocos-22khz-univ.onnx").exists()) {
            val matcha = OfflineTtsMatchaModelConfig(
                acousticModel = File(dir, "model-steps-3.onnx").absolutePath,
                vocoder = File(dir, "vocos-22khz-univ.onnx").absolutePath,
                lexicon = File(dir, "lexicon.txt").absolutePath,
                tokens = File(dir, "tokens.txt").absolutePath,
                dictDir = File(dir, "dict").absolutePath,
                lengthScale = 1.0f
            )
            val fsts = listOf("date.fst", "number.fst")
                .map { File(dir, it) }
                .filter { it.exists() }
                .joinToString(",") { it.absolutePath }
            OfflineTtsConfig(
                model = OfflineTtsModelConfig(
                    matcha = matcha,
                    numThreads = threads,
                    debug = false,
                    provider = "cpu"
                ),
                ruleFsts = fsts,
                maxNumSentences = 1
            )
        } else {
            val kokoro = OfflineTtsKokoroModelConfig(
                model = File(dir, "model.int8.onnx").absolutePath,
                voices = File(dir, "voices.bin").absolutePath,
                tokens = File(dir, "tokens.txt").absolutePath,
                dataDir = File(dir, "espeak-ng-data").absolutePath,
                lexicon = "${File(dir, "lexicon-us-en.txt").absolutePath},${File(dir, "lexicon-zh.txt").absolutePath}",
                dictDir = File(dir, "dict").absolutePath,
                lengthScale = 1.0f
            )
            OfflineTtsConfig(
                model = OfflineTtsModelConfig(
                    kokoro = kokoro,
                    numThreads = threads,
                    debug = false,
                    provider = "cpu"
                ),
                ruleFsts = listOf("date-zh.fst", "number-zh.fst")
                    .map { File(dir, it).absolutePath }
                    .joinToString(","),
                maxNumSentences = 1
            )
        }
        val created = OfflineTts(assetManager = null, config = config)
        tts = created
        loadedDir = path
        return created
    }

    fun writePCM16Wav(samples: FloatArray, sampleRate: Int, outFile: File) {
        val dataBytes = samples.size * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray(Charsets.US_ASCII))
            putInt(36 + dataBytes)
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
            putInt(dataBytes)
        }.array()

        val pcm = ByteBuffer.allocate(dataBytes).order(ByteOrder.LITTLE_ENDIAN)
        for (s in samples) {
            val clamped = s.coerceIn(-1.0f, 1.0f)
            pcm.putShort((clamped * 32767.0f).toInt().toShort())
        }
        FileOutputStream(outFile).use { fos ->
            fos.write(header)
            fos.write(pcm.array())
        }
    }
}
