package app.echoread.android

import app.echoread.android.speech.CustomTTSConfig
import app.echoread.android.speech.SherpaOnnxEngine
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class VoiceUpgradeTest {

    @Test
    fun customTtsUrlNormalizationWorksForLocalAndFullEndpoints() {
        assertEquals(
            "http://127.0.0.1:8880/v1/audio/speech",
            CustomTTSConfig(endpointUrl = "http://127.0.0.1:8880").normalizedSpeechUrl()
        )
        assertEquals(
            "http://192.168.1.10:8880/v1/audio/speech",
            CustomTTSConfig(endpointUrl = "192.168.1.10:8880/v1/").normalizedSpeechUrl()
        )
        assertEquals(
            "https://api.openai.com/v1/audio/speech",
            CustomTTSConfig(endpointUrl = "https://api.openai.com/v1/audio/speech").normalizedSpeechUrl()
        )
        assertNull(CustomTTSConfig(endpointUrl = "   ").normalizedSpeechUrl())
    }

    @Test
    fun kokoroPreprocessSplitsCamelCaseAndNormalizesChineseNumbers() {
        assertEquals(
            "欢迎使用 Echo Read 阅读器",
            SherpaOnnxEngine.preprocessForKokoro("欢迎使用 EchoRead 阅读器")
        )
        assertEquals(
            "他存了一千元，在二零二六年增长了百分之九十八点五。",
            SherpaOnnxEngine.preprocessForKokoro("他存了1000元，在2026年增长了98.5%。")
        )
        assertEquals(
            "There are 1000 pages in Echo Read",
            SherpaOnnxEngine.preprocessForKokoro("There are 1000 pages in EchoRead")
        )
    }

    @Test
    fun pcm16WavWriterProducesValidRiffHeaderAndPayload() {
        val samples = floatArrayOf(0f, 0.5f, -0.5f, 1.0f, -1.0f)
        val tmp = File.createTempFile("echoread-wav-test", ".wav")
        try {
            SherpaOnnxEngine.writePCM16Wav(samples, 24000, tmp)
            val bytes = tmp.readBytes()
            assertEquals(44 + samples.size * 2, bytes.size)
            assertEquals("RIFF", String(bytes, 0, 4, Charsets.US_ASCII))
            assertEquals("WAVE", String(bytes, 8, 4, Charsets.US_ASCII))
        } finally {
            tmp.delete()
        }
    }
}
