package app.echoread.android.speech

import android.content.Context
import app.echoread.android.core.L10n
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

data class CustomTTSConfig(
    val endpointUrl: String = "",
    val model: String = "kokoro",
    val voice: String = "zf_001",
    val apiKey: String = ""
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
                apiKey = sp.getString("apiKey", "") ?: ""
            )
        }

        fun save(context: Context, config: CustomTTSConfig) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("endpoint", config.endpointUrl.trim())
                .putString("model", config.model.trim().ifEmpty { "kokoro" })
                .putString("voice", config.voice.trim().ifEmpty { "zf_001" })
                .putString("apiKey", config.apiKey.trim())
                .apply()
        }
    }
}

object CustomTTSClient {
    const val VOICE_ID = CustomTTSConfig.VOICE_ID

    suspend fun synthesizeToFile(
        context: Context,
        text: String,
        speed: Float = 1.0f,
        config: CustomTTSConfig,
        cacheName: String
    ): File = withContext(Dispatchers.IO) {
        val urlStr = config.normalizedSpeechUrl()
            ?: throw IllegalArgumentException(L10n.t("请先填写有效的自定义 TTS 接口地址", "Please enter a valid Custom TTS endpoint URL"))

        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 15_000
            readTimeout = 45_000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "audio/mpeg, audio/wav, audio/*;q=0.9, */*;q=0.5")
            val key = config.apiKey.trim()
            if (key.isNotEmpty()) {
                setRequestProperty("Authorization", "Bearer $key")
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
        } finally {
            conn.disconnect()
        }
    }
}
