package app.echoread.android.speech

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import app.echoread.android.core.ChinesePolyphoneEngine
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong

enum class SpeechPlayState {
    IDLE, PLAYING, PAUSED
}

data class VoiceOption(
    val id: String,
    val label: String,
    val locale: Locale
)

data class SpeechUiState(
    val state: SpeechPlayState = SpeechPlayState.IDLE,
    val currentSentence: String = "",
    val currentIndex: Int = 0,
    val totalSentences: Int = 0,
    val speed: Float = 1.0f,
    val selectedVoiceId: String = "",
    val sleepRemainingMinutes: Int? = null,
    val errorMessage: String? = null
)

class ReaderSpeechController(private val context: Context) {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val polyphones = ChinesePolyphoneEngine.getInstance(context)
    private val generation = AtomicLong(0)

    private var tts: TextToSpeech? = null
    private var isReady = false
    private var pendingStart: (() -> Unit)? = null

    private var segments: List<String> = emptyList()
    private var currentIdx = 0
    private var isEnglishBook = false
    private var speedMultiplier = 1.0f
    private var selectedVoiceName: String = ""
    private var sleepEndTimeMs: Long? = null

    private val _availableVoices = MutableStateFlow<List<VoiceOption>>(emptyList())
    val availableVoices: StateFlow<List<VoiceOption>> = _availableVoices.asStateFlow()

    var nowPlayingBookTitle: String = "阅声"
    var nowPlayingChapterTitle: String = ""
    var onSentenceChanged: ((Int) -> Unit)? = null
    var onChapterFinished: (() -> Unit)? = null

    private val _uiState = MutableStateFlow(SpeechUiState())
    val uiState: StateFlow<SpeechUiState> = _uiState.asStateFlow()

    init {
        SpeechForegroundService.activeController = this
        initTts()
    }

    private fun initTts() {
        tts = TextToSpeech(context.applicationContext) { status ->
            mainHandler.post {
                if (status == TextToSpeech.SUCCESS) {
                    isReady = true
                    loadLocalVoices()
                    tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {}
                        override fun onDone(utteranceId: String?) {
                            val token = utteranceId?.toLongOrNull() ?: return
                            mainHandler.post {
                                if (generation.get() != token) return@post
                                if (_uiState.value.state != SpeechPlayState.PLAYING) return@post
                                if (checkSleepExpired()) {
                                    stop()
                                    return@post
                                }
                                currentIdx += 1
                                speakCurrent()
                            }
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onError(utteranceId: String?) {
                            mainHandler.post {
                                _uiState.value = _uiState.value.copy(errorMessage = "系统离线语音引擎暂时不可用")
                            }
                        }
                    })
                    pendingStart?.invoke()
                    pendingStart = null
                } else {
                    _uiState.value = _uiState.value.copy(errorMessage = "未检测到系统离线语音引擎，请在系统设置中启用文字转语音")
                }
            }
        }
    }

    fun start(text: String, startingAtIndex: Int? = null, startingAtSnippet: String? = null) {
        val action = {
            val segs = segmentText(text)
            if (segs.isEmpty()) {
                _uiState.value = _uiState.value.copy(
                    state = SpeechPlayState.IDLE,
                    currentSentence = "",
                    errorMessage = "当前章节没有可朗读的文字"
                )
            } else {
                segments = segs
                isEnglishBook = detectEnglishBook(text)
                currentIdx = when {
                    !startingAtSnippet.isNullOrBlank() -> {
                        val needle = startingAtSnippet.filter { !it.isWhitespace() }.take(16)
                        segs.indexOfFirst { it.filter { c -> !c.isWhitespace() }.contains(needle) }.coerceAtLeast(0)
                    }
                    startingAtIndex != null -> startingAtIndex.coerceIn(0, segs.lastIndex)
                    else -> 0
                }
                speakCurrent()
            }
        }
        if (isReady) action() else pendingStart = action
    }

    fun togglePlayPause() {
        when (_uiState.value.state) {
            SpeechPlayState.PLAYING -> pause()
            SpeechPlayState.PAUSED -> resume()
            SpeechPlayState.IDLE -> Unit
        }
    }

    fun pause() {
        if (_uiState.value.state != SpeechPlayState.PLAYING) return
        generation.incrementAndGet()
        tts?.stop()
        _uiState.value = _uiState.value.copy(state = SpeechPlayState.PAUSED)
        SpeechForegroundService.sync(context, nowPlayingBookTitle, nowPlayingChapterTitle, false)
    }

    fun resume() {
        if (_uiState.value.state != SpeechPlayState.PAUSED) return
        speakCurrent()
    }

    fun stop() {
        generation.incrementAndGet()
        tts?.stop()
        sleepEndTimeMs = null
        _uiState.value = SpeechUiState(speed = speedMultiplier)
        SpeechForegroundService.stopService(context)
    }

    fun previousSentence() {
        if (segments.isEmpty()) return
        currentIdx = (currentIdx - 1).coerceAtLeast(0)
        speakCurrent()
    }

    fun nextSentence() {
        if (segments.isEmpty()) return
        currentIdx = (currentIdx + 1).coerceAtMost(segments.lastIndex)
        speakCurrent()
    }

    fun setSpeed(speed: Float) {
        speedMultiplier = speed.coerceIn(0.6f, 2.2f)
        _uiState.value = _uiState.value.copy(speed = speedMultiplier)
        if (_uiState.value.state == SpeechPlayState.PLAYING) {
            speakCurrent()
        }
    }

    private fun loadLocalVoices() {
        val engine = tts ?: return
        val list = try {
            engine.voices
                ?.filter { !it.isNetworkConnectionRequired }
                ?.filter { it.locale.language == "zh" || it.locale.language == "en" }
                ?.sortedWith(compareBy({ if (it.locale.language == "zh") 0 else 1 }, { it.name }))
                ?.mapIndexed { idx, v ->
                    val lang = if (v.locale.language == "zh") "中文" else "英文"
                    val region = v.locale.country.ifBlank { "" }
                    val friendly = "$lang${if (region.isNotEmpty()) "·$region" else ""} ${idx + 1} (${v.name.takeLast(10)})"
                    VoiceOption(v.name, friendly, v.locale)
                }
                ?.take(24)
                .orEmpty()
        } catch (_: Exception) {
            emptyList()
        }
        _availableVoices.value = list
    }

    fun setVoice(voiceName: String) {
        selectedVoiceName = voiceName
        _uiState.value = _uiState.value.copy(selectedVoiceId = voiceName)
        if (voiceName.isNotEmpty()) {
            try {
                val match = tts?.voices?.firstOrNull { it.name == voiceName }
                if (match != null) tts?.voice = match
            } catch (_: Exception) {
            }
        }
        if (_uiState.value.state == SpeechPlayState.PLAYING) {
            speakCurrent()
        }
    }

    fun setSleepTimerMinutes(minutes: Int?) {
        sleepEndTimeMs = minutes?.let { System.currentTimeMillis() + it * 60_000L }
        _uiState.value = _uiState.value.copy(sleepRemainingMinutes = minutes)
    }

    private fun checkSleepExpired(): Boolean {
        val end = sleepEndTimeMs ?: return false
        val remMs = end - System.currentTimeMillis()
        if (remMs <= 0) {
            sleepEndTimeMs = null
            return true
        }
        _uiState.value = _uiState.value.copy(sleepRemainingMinutes = ((remMs + 59_999L) / 60_000L).toInt())
        return false
    }

    private fun speakCurrent() {
        if (currentIdx < 0 || currentIdx >= segments.size) {
            onChapterFinished?.invoke()
            return
        }
        val token = generation.incrementAndGet()
        val sentence = segments[currentIdx]
        val spokenText = if (isEnglishBook) sentence else polyphones.prepareForSpeech(sentence)

        val engine = tts ?: return
        val customVoice = if (selectedVoiceName.isNotEmpty()) {
            try { engine.voices?.firstOrNull { it.name == selectedVoiceName } } catch (_: Exception) { null }
        } else null
        if (customVoice != null) {
            engine.voice = customVoice
        } else {
            engine.language = if (isEnglishBook) Locale.US else Locale.SIMPLIFIED_CHINESE
        }
        engine.setSpeechRate(speedMultiplier)
        engine.speak(spokenText, TextToSpeech.QUEUE_FLUSH, null, token.toString())

        _uiState.value = _uiState.value.copy(
            state = SpeechPlayState.PLAYING,
            currentSentence = sentence,
            currentIndex = currentIdx,
            totalSentences = segments.size,
            errorMessage = null
        )
        onSentenceChanged?.invoke(currentIdx)
        SpeechForegroundService.sync(context, nowPlayingBookTitle, nowPlayingChapterTitle, true)
    }

    fun release() {
        stop()
        tts?.shutdown()
        tts = null
        if (SpeechForegroundService.activeController === this) {
            SpeechForegroundService.activeController = null
        }
    }

    companion object {
        fun segmentText(text: String): List<String> {
            return text
                .replace("\r\n", "\n")
                .split(Regex("""(?<=[。！？!?；;\n])"""))
                .map { it.trim() }
                .filter { it.isNotEmpty() }
        }

        fun detectEnglishBook(text: String): Boolean {
            var han = 0
            var latin = 0
            for (ch in text.take(3000)) {
                val c = ch.code
                if (c in 0x4E00..0x9FFF) han++
                else if (c in 65..90 || c in 97..122) latin++
            }
            return latin >= 40 && han * 10 < latin
        }
    }
}
