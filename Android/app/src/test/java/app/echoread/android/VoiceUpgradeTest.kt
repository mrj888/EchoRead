package app.echoread.android

import app.echoread.android.speech.CustomTTSConfig
import app.echoread.android.speech.MiliTtsEngine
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
    fun miliPreprocessSplitsCamelCaseAndNormalizesNumbers() {
        assertEquals(
            "欢迎使用 Echo Read 阅读器",
            MiliTtsEngine.preprocessForMili("欢迎使用 EchoRead 阅读器")
        )
        assertEquals(
            "他存了一千元，在二零二六年增长了百分之九十八点五。",
            MiliTtsEngine.preprocessForMili("他存了1000元，在2026年增长了98.5%。")
        )
        assertEquals(
            "There are one thousand pages in Echo Read",
            MiliTtsEngine.preprocessForMili("There are 1000 pages in EchoRead")
        )
        assertEquals(
            "Chapter sixteen in twenty twenty six: version two point four point three is one hundred percent free.",
            MiliTtsEngine.preprocessForMili("Chapter 16 in 2026: v2.4.3 is 100% free.")
        )
        assertEquals(
            "On the twenty first of May, nineteen eighty four, it cost fifty dollars.",
            MiliTtsEngine.preprocessForMili("On the 21st of May, 1984, it cost $50.")
        )
    }

    @Test
    fun miliLegacyVoiceMigrationAndIndexMapping() {
        assertEquals(MiliTtsEngine.SUQING_VOICE_ID, MiliTtsEngine.migrateLegacyVoiceId("sherpa:zf_001"))
        assertEquals(MiliTtsEngine.LUCHUAN_VOICE_ID, MiliTtsEngine.migrateLegacyVoiceId("sherpa:zm_009"))
        assertEquals(0, MiliTtsEngine.voiceIndex(MiliTtsEngine.SUQING_VOICE_ID))
        assertEquals(1, MiliTtsEngine.voiceIndex(MiliTtsEngine.LINXI_VOICE_ID))
        assertEquals(2, MiliTtsEngine.voiceIndex(MiliTtsEngine.LUCHUAN_VOICE_ID))
    }

    @Test
    fun englishLocalizationCoversBuiltInVoicesAndErrorLabels() {
        val prev = app.echoread.android.core.L10n.preference.value
        try {
            app.echoread.android.core.L10n.setPreferenceForTest(app.echoread.android.core.AppLanguage.EN)
            val hanRegex = Regex("[\\u4E00-\\u9FFF]")
            for (v in MiliTtsEngine.builtInVoices) {
                assertFalse("Chinese leaked in shortName: ${v.shortName}", hanRegex.containsMatchIn(v.shortName))
                assertFalse("Chinese leaked in displayName: ${v.displayName}", hanRegex.containsMatchIn(v.displayName))
                assertFalse("Chinese leaked in subtitle: ${v.subtitle}", hanRegex.containsMatchIn(v.subtitle))
            }
        } finally {
            app.echoread.android.core.L10n.setPreferenceForTest(prev)
        }
    }

    @Test
    fun pcm16WavWriterProducesValidRiffHeaderAndPayload() {
        val samples = floatArrayOf(0f, 0.5f, -0.5f, 1.0f, -1.0f)
        val tmp = File.createTempFile("echoread-wav-test", ".wav")
        try {
            MiliTtsEngine.writePCM16Wav(samples, 24000, tmp)
            val bytes = tmp.readBytes()
            assertEquals(44 + samples.size * 2, bytes.size)
            assertEquals("RIFF", String(bytes, 0, 4, Charsets.US_ASCII))
            assertEquals("WAVE", String(bytes, 8, 4, Charsets.US_ASCII))
        } finally {
            tmp.delete()
        }
    }
}
