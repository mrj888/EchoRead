package app.echoread.android.speech

import android.content.Context
import android.net.Uri
import app.echoread.android.core.L10n
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsKokoroModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsMatchaModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsVitsModelConfig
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

enum class OfflineVoicePackTier(
    val id: String,
    val titleZh: String,
    val titleEn: String,
    val shortNameZh: String,
    val shortNameEn: String,
    val subtitleZh: String,
    val subtitleEn: String,
    val sizeMBHint: Int,
    val expectedBytes: Long,
    val mirrorUrls: List<Pair<String, String>>
) {
    FAST_MATCHA(
        id = "echoread-matcha-zh-en-v1",
        titleZh = "极速双语版 · Matcha 16kHz（中英女声）",
        titleEn = "Fast Bilingual · Matcha 16kHz (ZH+EN Female)",
        shortNameZh = "极速双语女声（16kHz 中英）",
        shortNameEn = "Fast Bilingual Female (16kHz)",
        subtitleZh = "适合老款/全机型，0.3 秒极速出声、2.0× 不卡，支持中英双语",
        subtitleEn = "Great for all devices, 0.3s startup, smooth 2.0x, ZH+EN",
        sizeMBHint = 116,
        expectedBytes = 116L * 1024L * 1024L,
        mirrorUrls = listOf(
            "魔搭国内高速" to "https://modelscope.cn/models/raymo1/echoread-voice-packs/resolve/master/echoread-matcha-zh-en-v1.zip",
            "GitHub Direct" to "https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-matcha-zh-en-v1.zip",
            "国内镜像 1" to "https://ghfast.top/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-matcha-zh-en-v1.zip",
            "国内镜像 2" to "https://gh-proxy.com/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-matcha-zh-en-v1.zip"
        )
    ),
    HD_KOKORO(
        id = "echoread-kokoro-zh-v1.1-2spks",
        titleZh = "高清双语版 · Kokoro 24kHz（女声+男声）",
        titleEn = "HD Bilingual · Kokoro 24kHz (Female + Male)",
        shortNameZh = "高清双语女声（24kHz 中英）",
        shortNameEn = "HD Bilingual Female (24kHz)",
        subtitleZh = "推荐近 3 年主流机型，24kHz 同声中英双语 + 沉稳男声",
        subtitleEn = "Best for recent devices, 24kHz studio ZH+EN female & male",
        sizeMBHint = 101,
        expectedBytes = 101L * 1024L * 1024L,
        mirrorUrls = listOf(
            "魔搭国内高速" to "https://modelscope.cn/models/raymo1/echoread-voice-packs/resolve/master/echoread-kokoro-zh-v1.1-2spks.zip",
            "GitHub Direct" to "https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip",
            "国内镜像 1" to "https://ghfast.top/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip",
            "国内镜像 2" to "https://gh-proxy.com/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip"
        )
    );

    val title: String get() = L10n.t(titleZh, titleEn)
    val shortName: String get() = L10n.t(shortNameZh, shortNameEn)
    val subtitle: String get() = L10n.t(subtitleZh, subtitleEn)
}

object OfflineVoicePackManager {
    const val PACK_ID = "echoread-matcha-zh-v1"
    const val FEMALE_VOICE_ID = "sherpa:zf_001"
    const val MALE_VOICE_ID = "sherpa:zm_009"

    private val MELO_VITS_REQUIRED_FILES = listOf(
        "tokens.txt", "lexicon.txt"
    )
    private val MATCHA_ZH_EN_REQUIRED_FILES = listOf(
        "model-steps-3.onnx", "vocos-16khz-univ.onnx", "tokens.txt", "lexicon.txt"
    )
    private val MATCHA_ZH_REQUIRED_FILES = listOf(
        "model-steps-3.onnx", "vocos-22khz-univ.onnx", "tokens.txt", "lexicon.txt", "dict"
    )
    private val KOKORO_REQUIRED_FILES = listOf(
        "model.int8.onnx", "voices.bin", "tokens.txt", "lexicon-zh.txt", "dict"
    )

    private val BAKER_POLYPHONE_PATCHES: Map<String, String> = linkedMapOf(
        "项目的" to "xiang4 mu4 de",
        "盲目的" to "mang2 mu4 de",
        "的确切" to "de que4 qie4",
        "的确定" to "de que4 ding4",
        "类似的" to "lei4 si4 de",
        "水泊梁山" to "shui3 po1 liang2 shan1",
        "好恶心" to "hao3 e3 xin1",
        "让人" to "rang4 ren2",
        "说客" to "shui4 ke4",
        "宁死不降" to "ning4 si3 bu4 xiang2",
        "不降" to "bu4 xiang2",
        "降兵" to "xiang2 bing1",
        "塞翁" to "sai4 weng1",
        "忠告" to "zhong1 gao4",
        "度势" to "duo2 shi4",
        "倒是" to "dao4 shi4",
        "系上" to "ji4 shang4",
        "系好" to "ji4 hao3",
        "系领带" to "ji4 ling3 dai4",
        "系扣子" to "ji4 kou4 zi",
        "粗心" to "cu1 xin1",
        "矿藏" to "kuang4 zang4",
        "来自" to "lai2 zi4",
        "大藏经" to "da4 zang4 jing1",
        "复杂" to "fu4 za2",
        "硕果累累" to "shuo4 guo3 lei2 lei2",
        "累赘" to "lei2 zhui",
        "切磋" to "qie1 cuo1",
        "桂冠" to "gui4 guan1",
        "下载" to "xia4 zai4",
        "加载" to "jia1 zai4",
        "分辨率" to "fen1 bian4 lv4",
        "结伴同行" to "jie2 ban4 tong2 xing2",
        "不得外传" to "bu4 de2 wai4 chuan2",
        "外传" to "wai4 chuan2",
        "口角微扬" to "kou3 jiao3 wei1 yang2",
        "都是" to "dou1 shi4",
        "增加" to "zeng1 jia1",
        "朝鲜" to "chao2 xian3",
        "盛开" to "sheng4 kai1",
        "打折" to "da3 zhe2",
        "旋转" to "xuan2 zhuan3",
        "审校" to "shen3 jiao4",
        "着落" to "zhuo2 luo4",
        "衣着" to "yi1 zhuo2",
        "水泊" to "shui3 po1",
        "深恶" to "shen1 wu4",
        "茅塞" to "mao2 se4",
        "不省" to "bu4 xing3",
        "千载" to "qian1 zai3"
    )

    private val KOKORO_EN_PATCHES: Map<String, String> = linkedMapOf(
        "iphone" to "ˈ I f O n",
        "ipad" to "ˈ I p æ d",
        "epub" to "ˈ i p ʌ b",
        "pdf" to "p i d i ˈ ɛ f",
        "txt" to "t i ˈ ɛ k s t i",
        "html" to "ˌ A ʧ t i ɛ m ˈ ɛ l",
        "macos" to "m ˈ æ k ˌ O ˈ ɛ s",
        "github" to "ɡ ˈ ɪ t h ʌ b",
        "tts" to "t i t i ˈ ɛ s",
        "md" to "ˌ ɛ m d ˈ i",
        "echoread" to "ˈ ɛ k O ɹ ˈ i d"
    )

    fun ensureKokoroEnglishPatched(dir: File) {
        if (!isKokoroModelDir(dir)) return
        val marker = File(dir, ".kokoro_en_v1")
        if (marker.exists()) return
        val lexFile = File(dir, "lexicon-us-en.txt")
        if (!lexFile.exists()) return
        runCatching {
            val existing = lexFile.readText(Charsets.UTF_8)
            val sb = StringBuilder(existing)
            if (sb.isNotEmpty() && sb.last() != '\n') sb.append('\n')
            for ((k, v) in KOKORO_EN_PATCHES) {
                sb.append(k).append(' ').append(v).append('\n')
            }
            lexFile.writeText(sb.toString(), Charsets.UTF_8)
            marker.writeText("1")
        }
    }

    fun ensureBakerPolyphonePatched(dir: File) {
        if (!isMatchaZhModelDir(dir)) return
        val marker = File(dir, ".baker_polyphones_v1")
        if (marker.exists()) return
        val lexFile = File(dir, "lexicon.txt")
        if (!lexFile.exists()) return
        runCatching {
            val map = LinkedHashMap<String, String>(70_000)
            lexFile.bufferedReader(Charsets.UTF_8).useLines { lines ->
                for (raw in lines) {
                    val s = raw.trim()
                    if (s.isEmpty()) continue
                    val idx = s.indexOf(' ')
                    if (idx <= 0) continue
                    map[s.substring(0, idx)] = s.substring(idx + 1)
                }
            }
            for ((k, v) in BAKER_POLYPHONE_PATCHES) {
                map[k] = v
            }
            val tmp = File(dir, "lexicon.txt.tmp")
            tmp.bufferedWriter(Charsets.UTF_8).use { w ->
                for ((k, v) in map) {
                    w.write(k)
                    w.write(' '.code)
                    w.write(v)
                    w.newLine()
                }
            }
            if (!tmp.renameTo(lexFile)) {
                tmp.copyTo(lexFile, overwrite = true)
                tmp.delete()
            }
            marker.writeText("1")
        }
    }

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

    private fun isMeloVitsModelDir(dir: File): Boolean =
        dir.isDirectory &&
            (File(dir, "model.int8.onnx").exists() || File(dir, "model.onnx").exists()) &&
            !File(dir, "voices.bin").exists() &&
            !File(dir, "model-steps-3.onnx").exists() &&
            MELO_VITS_REQUIRED_FILES.all { File(dir, it).exists() }

    private fun isMatchaZhEnModelDir(dir: File): Boolean =
        dir.isDirectory && MATCHA_ZH_EN_REQUIRED_FILES.all { File(dir, it).exists() }

    private fun isMatchaZhModelDir(dir: File): Boolean =
        dir.isDirectory && MATCHA_ZH_REQUIRED_FILES.all { File(dir, it).exists() }

    private fun isKokoroModelDir(dir: File): Boolean =
        dir.isDirectory && KOKORO_REQUIRED_FILES.all { File(dir, it).exists() }

    private fun isValidModelDir(dir: File): Boolean =
        isMeloVitsModelDir(dir) || isMatchaZhEnModelDir(dir) || isMatchaZhModelDir(dir) || isKokoroModelDir(dir)

    private fun hasEnglishCompanion(dir: File): Boolean {
        val enDir = File(dir, "en")
        return enDir.isDirectory &&
            File(enDir, "model-steps-3.onnx").exists() &&
            File(enDir, "tokens.txt").exists() &&
            File(enDir, "lexicon.txt").exists() &&
            File(dir, "vocos-22khz-univ.onnx").exists()
    }

    fun supportsEnglish(context: Context): Boolean {
        val dir = resolvedModelDir(context) ?: return false
        return isMeloVitsModelDir(dir) || hasEnglishCompanion(dir) || isMatchaZhEnModelDir(dir) || isKokoroModelDir(dir)
    }

    fun hasDualTrackEnglish(dir: File): Boolean = hasEnglishCompanion(dir)

    fun installedTier(context: Context): OfflineVoicePackTier? {
        val dir = resolvedModelDir(context) ?: return null
        return when {
            isKokoroModelDir(dir) -> OfflineVoicePackTier.HD_KOKORO
            isMatchaZhEnModelDir(dir) || isMatchaZhModelDir(dir) -> OfflineVoicePackTier.FAST_MATCHA
            else -> null
        }
    }

    fun installedFemaleLabel(context: Context): String {
        val dir = resolvedModelDir(context) ?: return L10n.t("离线自然女声", "Offline Natural Female")
        return when {
            isKokoroModelDir(dir) -> OfflineVoicePackTier.HD_KOKORO.shortName
            isMatchaZhEnModelDir(dir) -> OfflineVoicePackTier.FAST_MATCHA.shortName
            isMatchaZhModelDir(dir) && !hasEnglishCompanion(dir) -> L10n.t("极速自然女声（22kHz 纯中文）", "Fast Natural Female (22kHz ZH)")
            supportsEnglish(context) -> L10n.t("中英双语自然女声", "Bilingual Natural Female")
            else -> L10n.t("极速自然女声", "Fast Natural Female")
        }
    }

    fun isMatchaZhEnInstalled(dir: File): Boolean = isMatchaZhEnModelDir(dir)

    fun isMultiSpeakerInstalled(context: Context): Boolean {
        val dir = resolvedModelDir(context) ?: return false
        return isKokoroModelDir(dir)
    }

    fun isKokoroInstalled(context: Context): Boolean {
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

    fun startDownload(context: Context, tier: OfflineVoicePackTier = OfflineVoicePackTier.FAST_MATCHA) {
        if (_status.value.isBusy) return
        val appCtx = context.applicationContext
        activeJob?.cancel()
        activeJob = scope.launch {
            _status.value = VoicePackStatus.Downloading(0f, "正在测速匹配最快线路（${tier.title}）…")
            val ordered = rankMirrorsBySpeed(tier.mirrorUrls)
            var lastErr = "下载失败，请检查网络或改用本地导入语音包"
            for ((label, urlStr) in ordered) {
                try {
                    _status.value = VoicePackStatus.Downloading(0f, "连接 $label…")
                    val partFile = File(appCtx.cacheDir, "echoread-voicepack-${tier.id}.zip.part")
                    downloadFile(urlStr, label, partFile, tier.expectedBytes)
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

    private suspend fun rankMirrorsBySpeed(mirrors: List<Pair<String, String>>): List<Pair<String, String>> = coroutineScope {
        val probes = mirrors.mapIndexed { idx, (_, urlStr) ->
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
        val remaining = mirrors.indices.filter { it !in winnerIndices }
        (winnerIndices + remaining).map { mirrors[it] }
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
        OfflineVoicePackTier.entries.forEach {
            File(context.cacheDir, "echoread-voicepack-${it.id}.zip.part").delete()
        }
        packRootDir(context).deleteRecursively()
        _status.value = VoicePackStatus.NotInstalled
    }

    private fun downloadFile(urlStr: String, label: String, outFile: File, expectedBytes: Long) {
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
            val total = if (contentLen > 0) baseOffset + contentLen else expectedBytes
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
            ensureBakerPolyphonePatched(target)
            ensureKokoroEnglishPatched(target)
            SpeechForegroundService.activeController?.onVoicePackChanged()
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
    private var enTts: OfflineTts? = null
    private var loadedDir: String? = null

    fun invalidatePendingSynthesis() {
        cancelToken.incrementAndGet()
    }
    private val camelCaseRegex = Regex("([a-z])([A-Z])")
    private val nonLatinBeforeWordRegex = Regex("([^A-Za-z0-9'\\s])([A-Za-z])")
    private val wordBeforeNonLatinRegex = Regex("([A-Za-z])([^A-Za-z0-9'\\s])")
    private val multiSpaceRegex = Regex("\\s{2,}")
    private val pctRegex = Regex("(?<![0-9A-Za-z])(\\d+(?:\\.\\d+)?)%")
    private val yearRegex = Regex("(?<![0-9])(19\\d{2}|20\\d{2})(?=年)")
    private val numRegex = Regex("(?<![0-9A-Za-z.])([1-9]\\d{0,7}(?:\\.\\d+)?|0\\.\\d+)(?![0-9A-Za-z.])")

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
                parts.add(if (o.isNotEmpty()) "$t $o" else t)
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
                val words = under1000(chunk)
                groups.add(if (scales[idx].isNotEmpty()) "$words ${scales[idx]}" else words)
            }
            n /= 1000L
            idx++
        }
        return groups.reversed().joinToString(" ")
    }

    private fun englishOrdinalToWords(num: Int): String {
        val base = englishIntToWords(num.toLong())
        val special = mapOf(
            "one" to "first", "two" to "second", "three" to "third", "five" to "fifth",
            "eight" to "eighth", "nine" to "ninth", "twelve" to "twelfth"
        )
        val parts = base.split(" ").toMutableList()
        val last = parts.lastOrNull() ?: return base
        parts[parts.lastIndex] = special[last] ?: when {
            last.endsWith("y") -> last.dropLast(1) + "ieth"
            else -> last + "th"
        }
        return parts.joinToString(" ")
    }

    private fun englishDecimalToWords(raw: String): String {
        val segs = raw.split(".")
        val first = englishIntToWords(segs[0].toLongOrNull() ?: 0L)
        val rest = segs.drop(1).map { part ->
            if (segs.size > 2) {
                englishIntToWords(part.toLongOrNull() ?: 0L)
            } else {
                part.map { c -> englishIntToWords((c - '0').toLong()) }.joinToString(" ")
            }
        }
        return (listOf(first) + rest).joinToString(" point ")
    }

    /**
     * Expand Arabic numerals in English-only sentences into English words before sherpa-onnx
     * sees them, preventing Chinese ruleFsts (number-zh.fst / date-zh.fst) from reading
     * English numbers like "16", "2026", "2.4.3", or "100%" in Chinese.
     */
    fun expandEnglishNumbers(text: String): String {
        if (!text.any { it.isDigit() }) return text
        var out = text
        // Version / multi-dot numbers: v2.4.3 or 2.4.3
        out = Regex("\\bv(\\d+(?:\\.\\d+)+)\\b", RegexOption.IGNORE_CASE).replace(out) {
            "version " + englishDecimalToWords(it.groupValues[1])
        }
        out = Regex("(?<![0-9.])(\\d+\\.\\d+(?:\\.\\d+)*)(?![0-9.])").replace(out) {
            englishDecimalToWords(it.groupValues[1])
        }
        // Percentages: 100%
        out = Regex("(?<![0-9])(\\d{1,3}(?:,\\d{3})*|\\d+)%").replace(out) {
            val n = it.groupValues[1].replace(",", "").toLongOrNull()
            if (n != null) "${englishIntToWords(n)} percent" else it.value
        }
        // USD currency: $50
        out = Regex("\\$(\\d{1,3}(?:,\\d{3})*|\\d+)").replace(out) {
            val n = it.groupValues[1].replace(",", "").toLongOrNull()
            if (n != null) "${englishIntToWords(n)} ${if (n == 1L) "dollar" else "dollars"}" else it.value
        }
        // Ordinals: 1st, 2nd, 3rd, 21st
        out = Regex("\\b(\\d{1,4})(st|nd|rd|th)\\b", RegexOption.IGNORE_CASE).replace(out) {
            val n = it.groupValues[1].toIntOrNull()
            if (n != null && n in 1..9999) englishOrdinalToWords(n) else it.value
        }
        // Years 1900-2099
        out = Regex("(?<![0-9,])(19\\d{2}|20\\d{2})(?![0-9])(?!,\\d)").replace(out) {
            val y = it.groupValues[1].toInt()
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
        // Comma-formatted & plain integers
        out = Regex("(?<![0-9])(\\d{1,3}(?:,\\d{3})+|\\d{1,9})(?![0-9])").replace(out) {
            val n = it.groupValues[1].replace(",", "").toLongOrNull()
            if (n != null) englishIntToWords(n) else it.value
        }
        return multiSpaceRegex.replace(out, " ").trim()
    }

    fun warmUpIfNeeded(context: Context) {
        val dir = OfflineVoicePackManager.resolvedModelDir(context) ?: return
        Thread {
            synchronized(lock) {
                runCatching { ensureLoadedLocked(dir) }
                if (OfflineVoicePackManager.hasDualTrackEnglish(dir)) {
                    runCatching { ensureEnglishLoadedLocked(dir) }
                }
            }
        }.start()
    }

    fun preprocessForKokoro(text: String): String {
        val rawHasHan = text.any { it.code in 0x4E00..0x9FFF }
        var result = text
            .replace('（', '(')
            .replace('）', ')')
            .replace('、', if (rawHasHan) '，' else ',')
            .replace('·', ' ')
            .replace('/', if (rawHasHan) '，' else ' ')
        result = camelCaseRegex.replace(result, "$1 $2")
        if (rawHasHan) {
            // Isolate English words from adjacent CJK characters and punctuation (e.g. "（Mac", "Windows）", "EPUB/PDF", "「Markdown」")
            // so sherpa-onnx v2.x lexicon tokenizer never glues punctuation to English words as OOV.
            result = nonLatinBeforeWordRegex.replace(result, "$1 $2")
            result = wordBeforeNonLatinRegex.replace(result, "$1 $2")
        }
        result = multiSpaceRegex.replace(result, " ").trim()
        val hasHan = result.any { it.code in 0x4E00..0x9FFF }
        if (!hasHan) return expandEnglishNumbers(result)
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
            runCatching { enTts?.release() }
            tts = null
            enTts = null
            loadedDir = null
        }
    }

    /**
     * Splits mixed Chinese/English text into contiguous (isEnglish, chunk) runs so 22kHz Baker ZH
     * handles all Chinese with studio clarity and 22kHz LJSpeech EN handles all English words/sentences,
     * keeping adjacent English words separated by spaces/slashes/commas grouped into a single natural EN run.
     */
    fun splitBilingualRuns(text: String): List<Pair<Boolean, String>> {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return emptyList()
        val hasHan = trimmed.any { it.code in 0x4E00..0x9FFF }
        val hasLatin = trimmed.any { it in 'A'..'Z' || it in 'a'..'z' }
        if (!hasLatin) return listOf(false to trimmed)
        if (!hasHan) return listOf(true to trimmed)

        val rawRuns = mutableListOf<Pair<Boolean, String>>()
        val buf = StringBuilder()
        var curIsEn: Boolean? = null

        fun flush() {
            val s = buf.toString().trim()
            if (s.isNotEmpty() && curIsEn != null) {
                if (rawRuns.isNotEmpty() && rawRuns.last().first == curIsEn) {
                    val prev = rawRuns.removeAt(rawRuns.lastIndex).second
                    val joiner = if (curIsEn == true) " " else ""
                    rawRuns.add(curIsEn!! to (prev + joiner + s))
                } else {
                    rawRuns.add(curIsEn!! to s)
                }
            }
            buf.clear()
        }

        val n = trimmed.length
        for (i in 0 until n) {
            val ch = trimmed[i]
            val isEnChar = ch in 'A'..'Z' || ch in 'a'..'z'
            val isZhChar = ch.code in 0x4E00..0x9FFF
            when {
                isEnChar -> {
                    if (curIsEn == false) flush()
                    curIsEn = true
                    buf.append(ch)
                }
                isZhChar -> {
                    if (curIsEn == true) flush()
                    curIsEn = false
                    buf.append(ch)
                }
                else -> {
                    // Neutral char (space, punctuation, digits): keep inside current run unless we are in EN
                    // and the next letter/Han ahead is Han (so Chinese punctuation stays attached to ZH).
                    if (curIsEn == true) {
                        var nextIsEn = false
                        for (k in i + 1 until n) {
                            val c2 = trimmed[k]
                            if (c2 in 'A'..'Z' || c2 in 'a'..'z') { nextIsEn = true; break }
                            if (c2.code in 0x4E00..0x9FFF) { nextIsEn = false; break }
                        }
                        if (nextIsEn) {
                            // Replace '/' between English words (e.g. "Mac / iPhone / Windows") with ", " for natural pacing.
                            buf.append(if (ch == '/') ',' else ch)
                        } else {
                            flush()
                            curIsEn = false
                            buf.append(ch)
                        }
                    } else {
                        if (curIsEn == null) curIsEn = false
                        buf.append(ch)
                    }
                }
            }
        }
        flush()
        return rawRuns.mapNotNull { (isEn, s) ->
            val cleaned = if (isEn) {
                s.replace('/', ',').replace(Regex("""[^\w\s',.!?-]"""), " ").replace(multiSpaceRegex, " ").trim()
            } else {
                s.trim()
            }
            val hasSpeakable = if (isEn) cleaned.any { it.isLetterOrDigit() } else cleaned.any { it.code in 0x4E00..0x9FFF || it.isDigit() }
            if (hasSpeakable) isEn to cleaned else null
        }
    }

    private fun trimInnerEdge(samples: FloatArray, sampleRate: Int): FloatArray {
        if (samples.size <= sampleRate / 12) return samples
        var start = 0
        while (start < samples.size && kotlin.math.abs(samples[start]) < 0.003f) start++
        var end = samples.size - 1
        while (end > start && kotlin.math.abs(samples[end]) < 0.003f) end--
        if (start >= end) return samples
        val lo = (start - (sampleRate * 0.015).toInt()).coerceAtLeast(0)
        val hi = (end + 1 + (sampleRate * 0.040).toInt()).coerceAtMost(samples.size)
        return samples.copyOfRange(lo, hi)
    }

    private fun resampleLinear(samples: FloatArray, fromRate: Int, toRate: Int): FloatArray {
        if (fromRate == toRate || samples.size < 2) return samples
        val outLen = ((samples.size.toLong() * toRate) / fromRate).toInt().coerceAtLeast(1)
        val out = FloatArray(outLen)
        val ratio = fromRate.toDouble() / toRate.toDouble()
        for (i in 0 until outLen) {
            val pos = i * ratio
            val idx = pos.toInt().coerceIn(0, samples.lastIndex - 1)
            val frac = (pos - idx).toFloat()
            out[i] = samples[idx] * (1f - frac) + samples[idx + 1] * frac
        }
        return out
    }

    private fun matchRmsGain(samples: FloatArray, targetRms: Float): FloatArray {
        if (samples.isEmpty() || targetRms <= 0.005f) return samples
        var sumSq = 0.0
        for (s in samples) sumSq += (s * s).toDouble()
        val rms = kotlin.math.sqrt(sumSq / samples.size).toFloat()
        if (rms <= 0.005f) return samples
        val gain = (targetRms / rms).coerceIn(0.65f, 1.55f)
        if (kotlin.math.abs(gain - 1f) < 0.06f) return samples
        return FloatArray(samples.size) { i -> (samples[i] * gain).coerceIn(-0.98f, 0.98f) }
    }

    private val dupHanRegex = Regex("([\\u4E00-\\u9FFF])\\1")

    /**
     * 16kHz Matcha-zh-en uses whole-syllable tokens without blank insertion between identical
     * consecutive syllables (e.g. 暗暗=[an4,an4], 目的地=[mu4,di4,di4]), which can collapse or stutter.
     * Inserting a short word-boundary space token separates them cleanly while preserving polyphone idioms.
     */
    fun separateConsecutiveSyllablesForMatchaZhEn(text: String): String {
        var result = text.replace("目的地", "目的 地")
        result = dupHanRegex.replace(result) { m ->
            val ch = m.groupValues[1][0]
            if (ch == '便' || ch == '累') m.value else "$ch $ch"
        }
        return result
    }

    private fun generateDualOrSingleLocked(
        modelDir: File,
        clause: String,
        speakerId: Int,
        myToken: Int
    ): Pair<FloatArray, Int> {
        val zhEngine = ensureLoadedLocked(modelDir)
        val hasEn = OfflineVoicePackManager.hasDualTrackEnglish(modelDir)
        val effectiveClause = if (OfflineVoicePackManager.isMatchaZhEnInstalled(modelDir)) {
            separateConsecutiveSyllablesForMatchaZhEn(clause)
        } else {
            clause
        }
        val runs = if (hasEn) splitBilingualRuns(effectiveClause) else listOf(false to effectiveClause)
        if (!hasEn || (runs.size == 1 && !runs[0].first)) {
            val audio = zhEngine.generate(text = effectiveClause, sid = speakerId, speed = 1.0f)
            return audio.samples to audio.sampleRate
        }
        val enEngine = ensureEnglishLoadedLocked(modelDir)
        if (runs.size == 1 && runs[0].first) {
            val audio = enEngine.generate(text = runs[0].second, sid = 0, speed = 1.0f)
            return audio.samples to audio.sampleRate
        }

        val pieces = mutableListOf<FloatArray>()
        var baseRate = 22050
        var zhRmsRef = 0.12f
        var zhRateSet = false

        runs.forEachIndexed { idx, (isEn, pieceText) ->
            if (cancelToken.get() != myToken) throw CancellationException("Superseded")
            val audio = if (isEn) {
                enEngine.generate(text = pieceText, sid = 0, speed = 1.0f)
            } else {
                zhEngine.generate(text = pieceText, sid = speakerId, speed = 1.0f)
            }
            if (audio.samples.isNotEmpty() && audio.sampleRate > 0) {
                if (!zhRateSet && !isEn) {
                    baseRate = audio.sampleRate
                    zhRateSet = true
                    var sq = 0.0
                    for (s in audio.samples) sq += (s * s).toDouble()
                    val r = kotlin.math.sqrt(sq / audio.samples.size).toFloat()
                    if (r > 0.02f) zhRmsRef = r
                } else if (!zhRateSet && pieces.isEmpty()) {
                    baseRate = audio.sampleRate
                }
                var pcm = trimInnerEdge(audio.samples, audio.sampleRate)
                if (audio.sampleRate != baseRate) {
                    pcm = resampleLinear(pcm, audio.sampleRate, baseRate)
                }
                if (isEn) {
                    pcm = matchRmsGain(pcm, zhRmsRef)
                }
                if (pieces.isNotEmpty()) {
                    pieces.add(FloatArray((baseRate * 0.035).toInt()))
                }
                pieces.add(pcm)
            }
        }
        val total = pieces.sumOf { it.size }
        val merged = FloatArray(total)
        var off = 0
        for (p in pieces) {
            System.arraycopy(p, 0, merged, off, p.size)
            off += p.size
        }
        return merged to baseRate
    }

    fun splitClausesForKokoro(text: String, maxChars: Int = 120, firstClauseMaxChars: Int = 120): List<String> {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return emptyList()
        if (trimmed.length <= firstClauseMaxChars) return listOf(trimmed)

        val breakChars = setOf('。', '！', '？', '!', '?', '；', ';', '，', ',', '：', ':')
        val minBreakLen = if (maxChars <= 40) 6 else 36
        val rawPieces = mutableListOf<String>()
        val cur = StringBuilder()
        for (ch in trimmed) {
            cur.append(ch)
            if (ch in breakChars && cur.length >= minBreakLen) {
                rawPieces.add(cur.toString())
                cur.clear()
            }
        }
        if (cur.isNotEmpty()) {
            if (rawPieces.isNotEmpty() && cur.length < if (maxChars <= 40) 4 else 12) {
                rawPieces[rawPieces.lastIndex] = rawPieces.last() + cur.toString()
            } else {
                rawPieces.add(cur.toString())
            }
        }
        return rawPieces.filter { it.isNotBlank() }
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
            generateDualOrSingleLocked(modelDir, clause, speakerId, myToken)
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
                val (genSamples, genRate) = generateDualOrSingleLocked(modelDir, clause, speakerId, myToken)
                if (genSamples.isNotEmpty() && genRate > 0) {
                    sampleRate = genRate
                    chunks.add(genSamples)
                    totalSamples += genSamples.size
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

    private fun trimEdgeSilence(samples: FloatArray, sampleRate: Int, threshold: Float = 0.002f): FloatArray {
        if (samples.size <= sampleRate / 10) return samples
        var start = 0
        while (start < samples.size && kotlin.math.abs(samples[start]) < threshold) start++
        var end = samples.size - 1
        while (end > start && kotlin.math.abs(samples[end]) < threshold) end--
        if (start >= end) return samples
        val leadKeep = (sampleRate * 0.030).toInt()
        val tailKeep = (sampleRate * 0.160).toInt()
        val lo = (start - leadKeep).coerceAtLeast(0)
        val hi = (end + 1 + tailKeep).coerceAtMost(samples.size)
        val body = samples.copyOfRange(lo, hi)
        // Append 120ms trailing silence so Android/EMUI MediaPlayer fade-out never clips final syllables (e.g. "朴素").
        val padSamples = (sampleRate * 0.120).toInt()
        val padded = FloatArray(body.size + padSamples)
        System.arraycopy(body, 0, padded, 0, body.size)
        return padded
    }

    private fun ensureEnglishLoadedLocked(dir: File): OfflineTts {
        val existing = enTts
        if (existing != null && loadedDir == dir.absolutePath) return existing
        runCatching { existing?.release() }

        val enDir = File(dir, "en")
        val threads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(2, 4)
        val matcha = OfflineTtsMatchaModelConfig(
            acousticModel = File(enDir, "model-steps-3.onnx").absolutePath,
            vocoder = File(dir, "vocos-22khz-univ.onnx").absolutePath,
            lexicon = File(enDir, "lexicon.txt").absolutePath,
            tokens = File(enDir, "tokens.txt").absolutePath,
            dataDir = "",
            dictDir = "",
            noiseScale = 0.667f,
            lengthScale = 1.0f
        )
        val config = OfflineTtsConfig(
            model = OfflineTtsModelConfig(
                matcha = matcha,
                numThreads = threads,
                debug = false,
                provider = "cpu"
            ),
            ruleFsts = "",
            maxNumSentences = 1
        )
        val created = OfflineTts(assetManager = null, config = config)
        enTts = created
        return created
    }

    private fun ensureLoadedLocked(dir: File): OfflineTts {
        val path = dir.absolutePath
        val existing = tts
        if (existing != null && loadedDir == path) return existing
        runCatching { existing?.release() }
        runCatching { enTts?.release() }
        enTts = null
        OfflineVoicePackManager.ensureBakerPolyphonePatched(dir)
        OfflineVoicePackManager.ensureKokoroEnglishPatched(dir)

        val threads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(2, 4)
        val vocos16 = File(dir, "vocos-16khz-univ.onnx")
        val vocos22 = File(dir, "vocos-22khz-univ.onnx")
        val vitsInt8 = File(dir, "model.int8.onnx")
        val vitsFp32 = File(dir, "model.onnx")
        val config = if ((vitsInt8.exists() || vitsFp32.exists()) && !File(dir, "voices.bin").exists() && !File(dir, "model-steps-3.onnx").exists()) {
            val vitsModelFile = if (vitsInt8.exists()) vitsInt8 else vitsFp32
            val dictDir = File(dir, "dict").takeIf { it.isDirectory }?.absolutePath.orEmpty()
            val vits = OfflineTtsVitsModelConfig(
                model = vitsModelFile.absolutePath,
                lexicon = File(dir, "lexicon.txt").absolutePath,
                tokens = File(dir, "tokens.txt").absolutePath,
                dataDir = "",
                dictDir = dictDir,
                noiseScale = 0.667f,
                noiseScaleW = 0.8f,
                lengthScale = 1.0f
            )
            val fsts = listOf("phone.fst", "date.fst", "number.fst", "new_heteronym.fst")
                .map { File(dir, it) }
                .filter { it.exists() }
                .joinToString(",") { it.absolutePath }
            OfflineTtsConfig(
                model = OfflineTtsModelConfig(
                    vits = vits,
                    numThreads = threads,
                    debug = false,
                    provider = "cpu"
                ),
                ruleFsts = fsts,
                maxNumSentences = 1
            )
        } else if (File(dir, "model-steps-3.onnx").exists() && (vocos16.exists() || vocos22.exists())) {
            val isBilingualZhEn = vocos16.exists()
            val vocoderFile = if (isBilingualZhEn) vocos16 else vocos22
            val dictDir = File(dir, "dict").takeIf { it.isDirectory }?.absolutePath.orEmpty()
            val lexiconPaths = listOfNotNull(
                File(dir, "lexicon.txt").takeIf { it.exists() }?.absolutePath,
                File(dir, "lexicon-us-en.txt").takeIf { it.exists() }?.absolutePath
            ).joinToString(",")
            val matcha = OfflineTtsMatchaModelConfig(
                acousticModel = File(dir, "model-steps-3.onnx").absolutePath,
                vocoder = vocoderFile.absolutePath,
                lexicon = lexiconPaths,
                tokens = File(dir, "tokens.txt").absolutePath,
                dataDir = "",
                dictDir = dictDir,
                noiseScale = if (isBilingualZhEn) 0.55f else 0.667f,
                lengthScale = if (isBilingualZhEn) 1.12f else 1.05f
            )
            val fstCandidates = if (isBilingualZhEn) {
                listOf("phone-zh.fst", "date-zh.fst", "number-zh.fst")
            } else {
                listOf("date.fst", "number.fst")
            }
            val fsts = fstCandidates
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
            val kokoroLexicons = listOfNotNull(
                File(dir, "lexicon-us-en.txt").takeIf { it.exists() }?.absolutePath,
                File(dir, "lexicon-zh.txt").takeIf { it.exists() }?.absolutePath
            ).joinToString(",")
            val kokoro = OfflineTtsKokoroModelConfig(
                model = File(dir, "model.int8.onnx").absolutePath,
                voices = File(dir, "voices.bin").absolutePath,
                tokens = File(dir, "tokens.txt").absolutePath,
                dataDir = "",
                lexicon = kokoroLexicons,
                dictDir = File(dir, "dict").takeIf { it.isDirectory }?.absolutePath.orEmpty(),
                lengthScale = 1.0f
            )
            val kokoroFsts = listOf("date-zh.fst", "number-zh.fst")
                .map { File(dir, it) }
                .filter { it.exists() }
                .joinToString(",") { it.absolutePath }
            OfflineTtsConfig(
                model = OfflineTtsModelConfig(
                    kokoro = kokoro,
                    numThreads = threads,
                    debug = false,
                    provider = "cpu"
                ),
                ruleFsts = kokoroFsts,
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
