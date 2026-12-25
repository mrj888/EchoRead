package app.echoread.android.speech

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import app.echoread.android.core.ChinesePolyphoneEngine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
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
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private data class ClauseKey(val sentenceIdx: Int, val clauseIdx: Int)

    private var tts: TextToSpeech? = null
    private var mediaPlayer: MediaPlayer? = null
    private var activeSynthJob: Job? = null
    private var inFlightPrefetchKey: ClauseKey? = null
    private var inFlightPrefetchVoice: String? = null
    private var inFlightPrefetchDeferred: Deferred<File>? = null
    private val prefetchedFiles = ConcurrentHashMap<ClauseKey, File>()
    private var currentClauses: List<String> = emptyList()
    private var currentClauseIdx: Int = 0

    private var isReady = false
    private var pendingStart: (() -> Unit)? = null

    private var segments: List<String> = emptyList()
    private var currentIdx = 0
    private var isEnglishBook = false
    private var speedMultiplier = 1.0f
    private var selectedVoiceName: String = ""
    private var sleepEndTimeMs: Long? = null

    private val _customTTSConfig = MutableStateFlow(CustomTTSConfig.load(context))
    val customTTSConfig: StateFlow<CustomTTSConfig> = _customTTSConfig.asStateFlow()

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
        OfflineVoicePackManager.refreshStatus(context)
        initTts()
    }

    private fun isExternalVoice(voiceId: String): Boolean =
        voiceId == OfflineVoicePackManager.FEMALE_VOICE_ID ||
            voiceId == OfflineVoicePackManager.MALE_VOICE_ID ||
            voiceId == CustomTTSClient.VOICE_ID

    fun updateCustomTTSConfig(config: CustomTTSConfig) {
        CustomTTSConfig.save(context, config)
        _customTTSConfig.value = config
        clearPrefetchCache()
    }

    suspend fun previewCustomTTS(config: CustomTTSConfig) {
        updateCustomTTSConfig(config)
        val file = CustomTTSClient.synthesizeToFile(
            context = context,
            text = "你好，这里是阅声自定义语音试听测试，祝你阅读愉快。",
            speed = speedMultiplier,
            config = config,
            cacheName = "preview_custom_${System.currentTimeMillis()}.mp3"
        )
        withContext(Dispatchers.Main) {
            stopMediaPlayerOnly()
            val mp = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                setDataSource(file.absolutePath)
                prepare()
                runCatching { playbackParams = PlaybackParams().setSpeed(speedMultiplier.coerceIn(0.5f, 2.0f)) }
                setOnCompletionListener {
                    it.release()
                    if (mediaPlayer === it) mediaPlayer = null
                    file.delete()
                }
                start()
            }
            mediaPlayer = mp
        }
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
                } else if (!isExternalVoice(selectedVoiceName)) {
                    _uiState.value = _uiState.value.copy(errorMessage = "未检测到系统离线语音引擎，可改用阅声离线自然语音包")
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
                clearPrefetchCache()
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
        if (isReady || isExternalVoice(selectedVoiceName)) action() else pendingStart = action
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
        stopMediaPlayerOnly()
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
        stopMediaPlayerOnly()
        clearPrefetchCache()
        sleepEndTimeMs = null
        _uiState.value = SpeechUiState(speed = speedMultiplier, selectedVoiceId = selectedVoiceName)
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
        val mp = mediaPlayer
        if (mp != null && _uiState.value.state == SpeechPlayState.PLAYING) {
            runCatching {
                mp.playbackParams = PlaybackParams().setSpeed(speedMultiplier.coerceIn(0.5f, 2.0f))
            }
        } else if (_uiState.value.state == SpeechPlayState.PLAYING) {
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
        clearPrefetchCache()
        _uiState.value = _uiState.value.copy(selectedVoiceId = voiceName, errorMessage = null)
        if (voiceName == OfflineVoicePackManager.FEMALE_VOICE_ID || voiceName == OfflineVoicePackManager.MALE_VOICE_ID) {
            SherpaOnnxEngine.warmUpIfNeeded(context)
        } else if (voiceName.isNotEmpty() && !isExternalVoice(voiceName)) {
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

    private fun stopMediaPlayerOnly() {
        activeSynthJob?.cancel()
        activeSynthJob = null
        mediaPlayer?.let { mp ->
            runCatching {
                if (mp.isPlaying) mp.stop()
                mp.release()
            }
        }
        mediaPlayer = null
    }

    private fun clearPrefetchCache() {
        inFlightPrefetchDeferred?.cancel()
        inFlightPrefetchDeferred = null
        inFlightPrefetchKey = null
        inFlightPrefetchVoice = null
        SherpaOnnxEngine.invalidatePendingSynthesis()
        prefetchedFiles.values.forEach { runCatching { it.delete() } }
        prefetchedFiles.clear()
    }

    private fun clausesForSentence(sentenceIdx: Int, voiceId: String): List<String> {
        if (sentenceIdx !in segments.indices) return emptyList()
        val raw = segments[sentenceIdx]
        val spoken = if (isEnglishBook) raw else polyphones.prepareForSpeech(raw)
        if (voiceId == CustomTTSClient.VOICE_ID) return listOf(spoken)
        val prepared = SherpaOnnxEngine.preprocessForKokoro(spoken)
        val clauses = SherpaOnnxEngine.splitClausesForKokoro(prepared)
        return clauses.ifEmpty { listOf(prepared) }
    }

    private suspend fun synthesizeClauseAudio(clauseText: String, voiceId: String, key: ClauseKey): File {
        return if (voiceId == CustomTTSClient.VOICE_ID) {
            CustomTTSClient.synthesizeToFile(
                context = context,
                text = clauseText,
                speed = 1.0f,
                config = _customTTSConfig.value,
                cacheName = "custom_${key.sentenceIdx}_${System.nanoTime()}.mp3"
            )
        } else {
            val sid = if (voiceId == OfflineVoicePackManager.MALE_VOICE_ID && OfflineVoicePackManager.isMultiSpeakerInstalled(context)) 1 else 0
            SherpaOnnxEngine.synthesizeSingleClauseToWavFile(
                context = context,
                clause = clauseText,
                speakerId = sid,
                cacheName = "sherpa_${sid}_${key.sentenceIdx}_${key.clauseIdx}_${System.nanoTime()}.wav"
            )
        }
    }

    private fun speakCurrent() {
        if (currentIdx < 0 || currentIdx >= segments.size) {
            onChapterFinished?.invoke()
            return
        }
        val token = generation.incrementAndGet()
        val sentence = segments[currentIdx]
        val spokenText = if (isEnglishBook) sentence else polyphones.prepareForSpeech(sentence)

        tts?.stop()
        stopMediaPlayerOnly()

        _uiState.value = _uiState.value.copy(
            state = SpeechPlayState.PLAYING,
            currentSentence = sentence,
            currentIndex = currentIdx,
            totalSentences = segments.size,
            errorMessage = null
        )
        onSentenceChanged?.invoke(currentIdx)
        SpeechForegroundService.sync(context, nowPlayingBookTitle, nowPlayingChapterTitle, true)

        val voiceId = selectedVoiceName
        if (isExternalVoice(voiceId)) {
            speakCurrentExternal(spokenText, voiceId, currentIdx, token)
            return
        }

        val engine = tts ?: return
        val customVoice = if (voiceId.isNotEmpty()) {
            try { engine.voices?.firstOrNull { it.name == voiceId } } catch (_: Exception) { null }
        } else null
        if (customVoice != null) {
            engine.voice = customVoice
        } else {
            engine.language = if (isEnglishBook) Locale.US else Locale.SIMPLIFIED_CHINESE
        }
        engine.setSpeechRate(speedMultiplier)
        engine.speak(spokenText, TextToSpeech.QUEUE_FLUSH, null, token.toString())
    }

    private fun speakCurrentExternal(spokenText: String, voiceId: String, idx: Int, token: Long) {
        currentClauses = clausesForSentence(idx, voiceId)
        currentClauseIdx = 0
        speakClause(idx, 0, voiceId, token)
    }

    private fun speakClause(sentenceIdx: Int, clauseIdx: Int, voiceId: String, token: Long) {
        if (clauseIdx !in currentClauses.indices) return
        val key = ClauseKey(sentenceIdx, clauseIdx)
        val clauseText = currentClauses[clauseIdx]

        val cached = prefetchedFiles.remove(key)
        if (cached != null && cached.exists()) {
            playAudioFile(cached, sentenceIdx, clauseIdx, voiceId, token)
            scheduleNextClausePrefetch(key, voiceId)
            return
        }

        val reuseDeferred = if (inFlightPrefetchKey == key && inFlightPrefetchVoice == voiceId) {
            val d = inFlightPrefetchDeferred
            inFlightPrefetchDeferred = null
            inFlightPrefetchKey = null
            inFlightPrefetchVoice = null
            d
        } else null

        activeSynthJob = scope.launch {
            try {
                val file = reuseDeferred?.await() ?: synthesizeClauseAudio(clauseText, voiceId, key)
                if (generation.get() != token || _uiState.value.state != SpeechPlayState.PLAYING) {
                    file.delete()
                    return@launch
                }
                playAudioFile(file, sentenceIdx, clauseIdx, voiceId, token)
                scheduleNextClausePrefetch(key, voiceId)
            } catch (ce: CancellationException) {
                throw ce
            } catch (e: Exception) {
                if (generation.get() != token) return@launch
                _uiState.value = _uiState.value.copy(
                    state = SpeechPlayState.PAUSED,
                    errorMessage = e.message ?: "语音合成失败"
                )
                SpeechForegroundService.sync(context, nowPlayingBookTitle, nowPlayingChapterTitle, false)
            }
        }
    }

    private fun nextClauseTargets(after: ClauseKey, voiceId: String): List<Pair<ClauseKey, String>> {
        val out = mutableListOf<Pair<ClauseKey, String>>()
        var s = after.sentenceIdx
        var c = after.clauseIdx + 1
        while (out.size < 5 && s < segments.size) {
            val list = if (s == after.sentenceIdx && currentClauses.isNotEmpty()) currentClauses else clausesForSentence(s, voiceId)
            while (c < list.size && out.size < 5) {
                out.add(ClauseKey(s, c) to list[c])
                c++
            }
            s++
            c = 0
        }
        return out
    }

    private fun scheduleNextClausePrefetch(after: ClauseKey, voiceId: String) {
        val target = nextClauseTargets(after, voiceId).firstOrNull { !prefetchedFiles.containsKey(it.first) } ?: return
        if (inFlightPrefetchKey == target.first && inFlightPrefetchVoice == voiceId) return
        inFlightPrefetchDeferred?.cancel()
        val deferred = scope.async { synthesizeClauseAudio(target.second, voiceId, target.first) }
        inFlightPrefetchKey = target.first
        inFlightPrefetchVoice = voiceId
        inFlightPrefetchDeferred = deferred
        scope.launch {
            try {
                val file = deferred.await()
                if (selectedVoiceName == voiceId && _uiState.value.state != SpeechPlayState.IDLE) {
                    if (inFlightPrefetchKey == target.first) {
                        inFlightPrefetchKey = null
                        inFlightPrefetchVoice = null
                        inFlightPrefetchDeferred = null
                    }
                    prefetchedFiles[target.first] = file
                    if (_uiState.value.state == SpeechPlayState.PLAYING) {
                        scheduleNextClausePrefetch(ClauseKey(currentIdx, currentClauseIdx), voiceId)
                    }
                } else {
                    file.delete()
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun playAudioFile(file: File, idx: Int, clauseIdx: Int, voiceId: String, token: Long) {
        if (generation.get() != token) {
            file.delete()
            return
        }
        try {
            val mp = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                setDataSource(file.absolutePath)
                prepare()
                runCatching {
                    playbackParams = PlaybackParams().setSpeed(speedMultiplier.coerceIn(0.5f, 2.0f))
                }
                setOnCompletionListener { player ->
                    player.release()
                    if (mediaPlayer === player) mediaPlayer = null
                    file.delete()
                    mainHandler.post {
                        if (generation.get() != token) return@post
                        if (_uiState.value.state != SpeechPlayState.PLAYING) return@post
                        if (checkSleepExpired()) {
                            stop()
                            return@post
                        }
                        if (clauseIdx + 1 < currentClauses.size) {
                            currentClauseIdx = clauseIdx + 1
                            speakClause(idx, currentClauseIdx, voiceId, token)
                        } else {
                            currentIdx = idx + 1
                            speakCurrent()
                        }
                    }
                }
                setOnErrorListener { player, _, _ ->
                    player.release()
                    if (mediaPlayer === player) mediaPlayer = null
                    file.delete()
                    mainHandler.post {
                        if (generation.get() == token) {
                            _uiState.value = _uiState.value.copy(
                                state = SpeechPlayState.PAUSED,
                                errorMessage = "音频播放失败"
                            )
                        }
                    }
                    true
                }
                start()
            }
            mediaPlayer = mp
        } catch (e: Exception) {
            file.delete()
            _uiState.value = _uiState.value.copy(
                state = SpeechPlayState.PAUSED,
                errorMessage = "音频解码失败：${e.message}"
            )
        }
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
