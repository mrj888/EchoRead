package app.echoread.android.speech

import android.content.Context
import app.echoread.android.core.L10n
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException

data class CustomTTSConfig(
    val endpointUrl: String = "",
    val model: String = "kokoro",
    val voice: String = "zf_001",
    val apiKey: String = "",
    val isEnabled: Boolean = false
) {
    val isConfigured: Boolean
        get() = normalizedSpeechUrl() != null

    fun normalizedSpeechUrl(): String? {
        var raw = endpointUrl.trim()
        if (raw.isEmpty()) return null
        if (!raw.startsWith("http://", ignoreCase = true) && !raw.startsWith("https://", ignoreCase = true)) {
            raw = "http://$raw"
        }
        raw = raw.trimEnd('/')
        val lower = raw.lowercase()
        if (!lower.endsWith("/audio/speech")) {
            if (lower.endsWith("/v1")) {
                raw += "/audio/speech"
            } else {
                val parsed = runCatching { URL(raw) }.getOrNull() ?: return null
                if (parsed.path.isNullOrEmpty() || parsed.path == "/") {
                    raw += "/v1/audio/speech"
                }
            }
        }
        return runCatching {
            val u = URL(raw)
            if (u.host.isNullOrBlank()) null else u.toString()
        }.getOrNull()
    }

    companion object {
        const val VOICE_ID = "custom:openai"
        private const val PREFS = "echoread_custom_tts"

        fun load(context: Context): CustomTTSConfig {
            val sp = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            return CustomTTSConfig(
                endpointUrl = sp.getString("endpoint", "") ?: "",
                model = sp.getString("model", "kokoro") ?: "kokoro",
                voice = sp.getString("voice", "zf_001") ?: "zf_001",
                apiKey = sp.getString("apiKey", "") ?: "",
                isEnabled = sp.getBoolean("enabled", false)
            )
        }

        fun save(context: Context, config: CustomTTSConfig) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("endpoint", config.endpointUrl.trim())
                .putString("model", config.model.trim().ifEmpty { "kokoro" })
                .putString("voice", config.voice.trim().ifEmpty { "zf_001" })
                .putString("apiKey", config.apiKey.trim())
                .putBoolean("enabled", config.isEnabled)
                .apply()
        }
    }
}

object CustomTTSClient {
    const val VOICE_ID = CustomTTSConfig.VOICE_ID

    fun isPrivateOrLocalHost(host: String): Boolean {
        val h = host.lowercase().trim().trim('[', ']')
        if (h == "localhost" || h == "::1" || h.endsWith(".local") || h.endsWith(".lan")) return true
        val parts = h.split('.').mapNotNull { it.toIntOrNull() }
        if (parts.size != 4) return false
        if (parts[0] == 127 || parts[0] == 10) return true
        if (parts[0] == 192 && parts[1] == 168) return true
        if (parts[0] == 172 && parts[1] in 16..31) return true
        if (parts[0] == 169 && parts[1] == 254) return true
        return false
    }

    suspend fun checkReachability(config: CustomTTSConfig): Unit = withContext(Dispatchers.IO) {
        val urlStr = config.normalizedSpeechUrl()
            ?: throw IllegalArgumentException(L10n.t("请先填写有效的自定义 TTS 接口地址", "Please enter a valid Custom TTS endpoint URL"))
        val parsed = URL(urlStr)
        val host = parsed.host.orEmpty()
        val isLan = isPrivateOrLocalHost(host)
        val port = if (parsed.port > 0) parsed.port else if (parsed.protocol.equals("https", true)) 443 else 80
        val timeoutMs = if (isLan) 2_200 else 3_000
        val socket = Socket()
        val cancelHandle = coroutineContext[Job]?.invokeOnCompletion { cause ->
            if (cause != null) runCatching { socket.close() }
        }
        try {
            socket.connect(InetSocketAddress(host, port), timeoutMs)
        } catch (ce: CancellationException) {
            throw ce
        } catch (e: Exception) {
            throw IllegalStateException(
                if (isLan) {
                    L10n.t(
                        "无法连接局域网 TTS 服务（当前可能未在同一局域网）",
                        "Cannot reach LAN TTS server (you may be off the local network)"
                    )
                } else {
                    L10n.t("自定义 TTS 接口无法连接或超时", "Custom TTS endpoint unreachable or timed out")
                },
                e
            )
        } finally {
            cancelHandle?.dispose()
            runCatching { socket.close() }
        }
    }

    suspend fun synthesizeToFile(
        context: Context,
        text: String,
        speed: Float = 1.0f,
        config: CustomTTSConfig,
        cacheName: String
    ): File = withContext(Dispatchers.IO) {
        val urlStr = config.normalizedSpeechUrl()
            ?: throw IllegalArgumentException(L10n.t("请先填写有效的自定义 TTS 接口地址", "Please enter a valid Custom TTS endpoint URL"))

        val parsedUrl = URL(urlStr)
        val isLan = isPrivateOrLocalHost(parsedUrl.host.orEmpty())

        val conn = (parsedUrl.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            // 局域网地址 2.5s 快速连接超时，不在局域网时立刻报错停止转圈，绝不长时间卡死
            connectTimeout = if (isLan) 2_500 else 6_000
            readTimeout = if (isLan) 10_000 else 20_000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "audio/mpeg, audio/wav, audio/*;q=0.9, */*;q=0.5")
            val key = config.apiKey.trim()
            if (key.isNotEmpty()) {
                setRequestProperty("Authorization", "Bearer $key")
            }
        }

        // 切换音色或取消任务时立即断开底层 socket，防止线程阻塞拖死新音色
        val cancelHandle = coroutineContext[Job]?.invokeOnCompletion { cause ->
            if (cause != null) {
                runCatching { conn.disconnect() }
            }
        }

        val payload = JSONObject().apply {
            put("model", config.model.trim().ifEmpty { "kokoro" })
            put("input", text)
            put("voice", config.voice.trim().ifEmpty { "zf_001" })
            put("response_format", "mp3")
            put("speed", speed.coerceIn(0.25f, 4.0f).toDouble())
        }

        try {
            conn.outputStream.use { os ->
                os.write(payload.toString().toByteArray(Charsets.UTF_8))
            }
            val code = conn.responseCode
            if (code !in 200..299) {
                val errBody = runCatching {
                    conn.errorStream?.bufferedReader()?.readText()?.take(100)
                }.getOrNull().orEmpty()
                throw IllegalStateException(
                    L10n.t(
                        "自定义 TTS 请求失败（HTTP $code${if (errBody.isNotEmpty()) "：$errBody" else ""}）",
                        "Custom TTS request failed (HTTP $code${if (errBody.isNotEmpty()) ": $errBody" else ""})"
                    )
                )
            }
            val outDir = File(context.cacheDir, "tts_audio").apply { mkdirs() }
            val outFile = File(outDir, cacheName)
            conn.inputStream.use { input ->
                outFile.outputStream().use { output -> input.copyTo(output) }
            }
            if (outFile.length() < 64L) {
                outFile.delete()
                throw IllegalStateException(L10n.t("接口未返回有效音频数据", "Endpoint did not return valid audio data"))
            }
            outFile
        } catch (ce: CancellationException) {
            throw ce
        } catch (e: Exception) {
            if (e is SocketTimeoutException || e is ConnectException || e is UnknownHostException) {
                throw IllegalStateException(
                    if (isLan) {
                        L10n.t(
                            "无法连接局域网 TTS 服务（当前可能未在同一局域网），已停止加载；可切回内置离线人声继续听书。",
                            "Cannot reach LAN TTS server (you may be off the local network). Switch to Built-in Offline Voices."
                        )
                    } else {
                        L10n.t("自定义 TTS 连接超时或不可达", "Custom TTS timed out or is unreachable")
                    },
                    e
                )
            }
            throw e
        } finally {
            cancelHandle?.dispose()
            conn.disconnect()
        }
    }
}
