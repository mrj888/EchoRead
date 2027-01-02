package app.echoread.android.speech

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import app.echoread.android.core.ChinesePolyphoneEngine
import app.echoread.android.core.L10n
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

enum class CustomTTSConnectionStatus {
    DISCONNECTED, CONNECTING, CONNECTED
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
    private val audioManager: AudioManager? =
        context.applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private var pausedByTransientFocusLoss = false

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        mainHandler.post {
            when (focusChange) {
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                    if (_uiState.value.state == SpeechPlayState.PLAYING) {
                        pausedByTransientFocusLoss = true
                        pauseInternal(abandonFocus = false)
                    }
                }
                AudioManager.AUDIOFOCUS_GAIN -> {
                    if (pausedByTransientFocusLoss && _uiState.value.state == SpeechPlayState.PAUSED) {
                        pausedByTransientFocusLoss = false
                        resume()
                    }
                }
                AudioManager.AUDIOFOCUS_LOSS -> {
                    pausedByTransientFocusLoss = false
                    if (_uiState.value.state == SpeechPlayState.PLAYING) {
                        pauseInternal(abandonFocus = true)
                    }
                }
            }
        }
    }

    private fun requestPlaybackAudioFocus() {
        val am = audioManager ?: return
        if (hasAudioFocus) return
        val granted = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = audioFocusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .setAcceptsDelayedFocusGain(false)
                    .setOnAudioFocusChangeListener(audioFocusListener, mainHandler)
                    .build()
                    .also { audioFocusRequest = it }
                am.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            } else {
                @Suppress("DEPRECATION")
                am.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN
                ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
        } catch (_: Exception) {
            false
        }
        hasAudioFocus = granted
    }

    private fun abandonPlaybackAudioFocus() {
        val am = audioManager ?: return
        if (!hasAudioFocus) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(audioFocusListener)
            }
        } catch (_: Exception) {
        } finally {
            hasAudioFocus = false
        }
    }

    private var segments: List<String> = emptyList()
    private var currentIdx = 0
    private var isEnglishBook = false
    private var speedMultiplier = 1.0f
    private var selectedVoiceName: String = if (MiliTtsEngine.isAvailable) MiliTtsEngine.SUQING_VOICE_ID else ""
    private var sleepEndTimeMs: Long? = null

    private val _customTTSConfig = MutableStateFlow(CustomTTSConfig.load(context))
    val customTTSConfig: StateFlow<CustomTTSConfig> = _customTTSConfig.asStateFlow()

    private val _customTTSStatus = MutableStateFlow(CustomTTSConnectionStatus.DISCONNECTED)
    val customTTSStatus: StateFlow<CustomTTSConnectionStatus> = _customTTSStatus.asStateFlow()

    private var customProbeJob: Job? = null

    val isCustomTTSReady: Boolean
        get() = _customTTSConfig.value.isConfigured &&
            _customTTSConfig.value.isEnabled &&
            _customTTSStatus.value == CustomTTSConnectionStatus.CONNECTED

    private val _availableVoices = MutableStateFlow<List<VoiceOption>>(emptyList())
    val availableVoices: StateFlow<List<VoiceOption>> = _availableVoices.asStateFlow()

    var nowPlayingBookTitle: String = L10n.t("阅声", "EchoRead")
    var nowPlayingChapterTitle: String = ""
    var onSentenceChanged: ((Int) -> Unit)? = null
    var onChapterFinished: (() -> Unit)? = null

    private val _uiState = MutableStateFlow(SpeechUiState(selectedVoiceId = selectedVoiceName))
    val uiState: StateFlow<SpeechUiState> = _uiState.asStateFlow()

    init {
        SpeechForegroundService.activeController = this
        if (MiliTtsEngine.isMiliVoiceId(selectedVoiceName)) {
            MiliTtsEngine.warmUpIfNeeded(context)
        }
        if (selectedVoiceName == CustomTTSClient.VOICE_ID && !_customTTSConfig.value.isEnabled) {
            selectedVoiceName = fallbackVoiceId()
            _uiState.value = _uiState.value.copy(selectedVoiceId = selectedVoiceName)
        }
        if (_customTTSConfig.value.isConfigured && _customTTSConfig.value.isEnabled) {
            refreshCustomTTSConnection()
        }
        initTts()
    }

    private fun fallbackVoiceId(): String =
        if (MiliTtsEngine.isAvailable) MiliTtsEngine.SUQING_VOICE_ID else ""

    fun refreshCustomTTSConnection() {
        customProbeJob?.cancel()
        val cfg = _customTTSConfig.value
        if (!cfg.isConfigured || !cfg.isEnabled) {
            _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
            if (selectedVoiceName == CustomTTSClient.VOICE_ID) {
                setVoice(fallbackVoiceId())
            }
            return
        }
        _customTTSStatus.value = CustomTTSConnectionStatus.CONNECTING
        customProbeJob = scope.launch {
            runCatching { CustomTTSClient.checkReachability(cfg) }
                .onSuccess {
                    _customTTSStatus.value = CustomTTSConnectionStatus.CONNECTED
                }
                .onFailure {
                    _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
                    if (selectedVoiceName == CustomTTSClient.VOICE_ID) {
                        setVoice(fallbackVoiceId())
                    }
                }
        }
    }

    suspend fun connectCustomTTS(draftConfig: CustomTTSConfig): Result<Unit> {
        customProbeJob?.cancel()
        if (!draftConfig.isConfigured) {
            _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
            return Result.failure(IllegalArgumentException(L10n.t("请先填写有效的自定义 TTS 接口地址", "Please enter a valid Custom TTS endpoint URL")))
        }
        _customTTSStatus.value = CustomTTSConnectionStatus.CONNECTING
        return runCatching {
            CustomTTSClient.checkReachability(draftConfig)
        }.onSuccess {
            val enabledCfg = draftConfig.copy(isEnabled = true)
            updateCustomTTSConfig(enabledCfg)
            _customTTSStatus.value = CustomTTSConnectionStatus.CONNECTED
            setVoice(CustomTTSClient.VOICE_ID)
        }.onFailure {
            val disabledCfg = draftConfig.copy(isEnabled = false)
            updateCustomTTSConfig(disabledCfg)
            _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
            if (selectedVoiceName == CustomTTSClient.VOICE_ID) {
                setVoice(fallbackVoiceId())
            }
        }
    }

    fun disconnectCustomTTS() {
        customProbeJob?.cancel()
        val disabledCfg = _customTTSConfig.value.copy(isEnabled = false)
        updateCustomTTSConfig(disabledCfg)
        _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
        if (selectedVoiceName == CustomTTSClient.VOICE_ID) {
            setVoice(fallbackVoiceId())
        }
    }

    private fun isExternalVoice(voiceId: String): Boolean =
        MiliTtsEngine.isMiliVoiceId(voiceId) ||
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
            text = L10n.t("你好，这里是阅声自定义语音试听测试，祝你阅读愉快。", "Hello, this is an EchoRead custom voice test. Enjoy reading."),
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

    suspend fun previewMiliVoice(voiceId: String) {
        val file = MiliTtsEngine.synthesizeSingleClauseToWavFile(
            context = context,
            clause = L10n.t("你好，欢迎使用阅声内置离线语音，飞行模式也能自然朗读。", "Hello, welcome to EchoRead built-in offline voice. Enjoy reading anytime."),
            voiceId = voiceId,
            cacheName = "preview_mili_${System.currentTimeMillis()}.wav"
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
                                _uiState.value = _uiState.value.copy(errorMessage = L10n.t("系统离线语音引擎暂时不可用", "System offline TTS engine is temporarily unavailable"))
                            }
                        }
                    })
                    pendingStart?.invoke()
                    pendingStart = null
                } else if (!isExternalVoice(selectedVoiceName)) {
                    _uiState.value = _uiState.value.copy(errorMessage = L10n.t("未检测到系统离线语音引擎，可改用阅声内置离线人声", "System TTS unavailable — switch to EchoRead Built-in Offline Voices"))
                }
            }
        }
    }

    fun start(
        text: String,
        startingAtIndex: Int? = null,
        startingAtSnippet: String? = null,
        startingCharOffset: Int? = null,
        startingTotalChars: Int? = null,
        startingContext: String? = null
    ) {
        val action = {
            val segs = segmentText(text)
            if (segs.isEmpty()) {
                _uiState.value = _uiState.value.copy(
                    state = SpeechPlayState.IDLE,
                    currentSentence = "",
                    errorMessage = L10n.t("当前章节没有可朗读的文字", "No readable text in this chapter")
                )
            } else {
                clearPrefetchCache()
                segments = segs
                isEnglishBook = detectEnglishBook(text)
                currentIdx = when {
                    !startingAtSnippet.isNullOrBlank() || !startingContext.isNullOrBlank() || startingCharOffset != null ->
                        findStartingSegmentIndex(
                            segments = segs,
                            snippet = startingAtSnippet.orEmpty(),
                            charOffset = startingCharOffset,
                            totalChars = startingTotalChars,
                            contextSnippet = startingContext
                        )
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
        pausedByTransientFocusLoss = false
        pauseInternal(abandonFocus = true)
    }

    private fun pauseInternal(abandonFocus: Boolean) {
        if (_uiState.value.state != SpeechPlayState.PLAYING) return
        generation.incrementAndGet()
        tts?.stop()
        stopMediaPlayerOnly()
        if (abandonFocus) {
            abandonPlaybackAudioFocus()
        }
        _uiState.value = _uiState.value.copy(state = SpeechPlayState.PAUSED)
        SpeechForegroundService.sync(context, nowPlayingBookTitle, nowPlayingChapterTitle, false)
    }

    fun resume() {
        if (_uiState.value.state != SpeechPlayState.PAUSED) return
        pausedByTransientFocusLoss = false
        speakCurrent()
    }

    fun stop() {
        pausedByTransientFocusLoss = false
        generation.incrementAndGet()
        tts?.stop()
        stopMediaPlayerOnly()
        clearPrefetchCache()
        abandonPlaybackAudioFocus()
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
                    val lang = if (v.locale.language == "zh") L10n.t("中文", "Chinese") else L10n.t("英文", "English")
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
        val migrated = MiliTtsEngine.migrateLegacyVoiceId(voiceName)
        val prevState = _uiState.value.state
        val hadError = _uiState.value.errorMessage != null
        selectedVoiceName = migrated
        // 立即取消旧音色在途合成与网络请求，防止切音色后卡死在旧连接
        generation.incrementAndGet()
        activeSynthJob?.cancel()
        activeSynthJob = null
        clearPrefetchCache()
        _uiState.value = _uiState.value.copy(selectedVoiceId = migrated, errorMessage = null)
        if (MiliTtsEngine.isMiliVoiceId(migrated)) {
            MiliTtsEngine.warmUpIfNeeded(context)
        } else if (migrated.isNotEmpty() && migrated != SYSTEM_AUTO_VOICE_ID && !isExternalVoice(migrated)) {
            try {
                val match = tts?.voices?.firstOrNull { it.name == migrated }
                if (match != null) tts?.voice = match
            } catch (_: Exception) {
            }
        }
        if (prevState == SpeechPlayState.PLAYING || (hadError && segments.isNotEmpty())) {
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

    fun onVoicePackChanged() {
        mainHandler.post {
            clearPrefetchCache()
            if (_uiState.value.state == SpeechPlayState.PLAYING) {
                speakCurrent()
            }
        }
    }

    private fun clearPrefetchCache() {
        inFlightPrefetchDeferred?.cancel()
        inFlightPrefetchDeferred = null
        inFlightPrefetchKey = null
        inFlightPrefetchVoice = null
        MiliTtsEngine.invalidatePendingSynthesis()
        prefetchedFiles.values.forEach { runCatching { it.delete() } }
        prefetchedFiles.clear()
    }

    private fun clausesForSentence(sentenceIdx: Int, voiceId: String): List<String> {
        if (sentenceIdx !in segments.indices) return emptyList()
        val raw = segments[sentenceIdx]
        val spoken = if (isEnglishBook) raw else polyphones.prepareForSpeech(raw)
        if (voiceId == CustomTTSClient.VOICE_ID) return listOf(spoken)
        val prepared = MiliTtsEngine.preprocessForMili(spoken)
        val clauses = MiliTtsEngine.splitClausesForMili(prepared)
        return clauses.ifEmpty { listOf(prepared) }
    }

    private suspend fun synthesizeClauseAudio(
        clauseText: String,
        voiceId: String,
        key: ClauseKey,
        isPrefetch: Boolean = false
    ): File {
        return if (voiceId == CustomTTSClient.VOICE_ID) {
            CustomTTSClient.synthesizeToFile(
                context = context,
                text = clauseText,
                speed = 1.0f,
                config = _customTTSConfig.value,
                cacheName = "custom_${key.sentenceIdx}_${System.nanoTime()}.mp3"
            )
        } else {
            MiliTtsEngine.synthesizeSingleClauseToWavFile(
                context = context,
                clause = clauseText,
                voiceId = voiceId,
                cacheName = "mili_${MiliTtsEngine.voiceIndex(voiceId)}_${key.sentenceIdx}_${key.clauseIdx}_${System.nanoTime()}.wav",
                isPrefetch = isPrefetch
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
        requestPlaybackAudioFocus()

        _uiState.value = _uiState.value.copy(
            state = SpeechPlayState.PLAYING,
            currentSentence = sentence,
            currentIndex = currentIdx,
            totalSentences = segments.size,
            errorMessage = null
        )
        onSentenceChanged?.invoke(currentIdx)
        SpeechForegroundService.sync(context, nowPlayingBookTitle, nowPlayingChapterTitle, true)

        if (selectedVoiceName == CustomTTSClient.VOICE_ID && !isCustomTTSReady) {
            _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
            val fb = fallbackVoiceId()
            selectedVoiceName = fb
            _uiState.value = _uiState.value.copy(selectedVoiceId = fb)
        }

        val voiceId = selectedVoiceName
        if (isExternalVoice(voiceId)) {
            speakCurrentExternal(spokenText, voiceId, currentIdx, token)
            return
        }

        val engine = tts ?: return
        val customVoice = if (voiceId.isNotEmpty() && voiceId != SYSTEM_AUTO_VOICE_ID) {
            try { engine.voices?.firstOrNull { it.name == voiceId } } catch (_: Exception) { null }
        } else null
        val customMatchesLang = customVoice != null && (
            if (isEnglishBook) customVoice.locale?.language.equals("en", ignoreCase = true)
            else customVoice.locale?.language.equals("zh", ignoreCase = true)
        )
        if (customVoice != null && customMatchesLang) {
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
                if (voiceId == CustomTTSClient.VOICE_ID) {
                    _customTTSStatus.value = CustomTTSConnectionStatus.DISCONNECTED
                    val fb = fallbackVoiceId()
                    if (fb.isNotEmpty() && fb != voiceId) {
                        setVoice(fb)
                        return@launch
                    }
                }
                _uiState.value = _uiState.value.copy(
                    state = SpeechPlayState.PAUSED,
                    errorMessage = e.message ?: L10n.t("语音合成失败", "Speech synthesis failed")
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
        val deferred = scope.async { synthesizeClauseAudio(target.second, voiceId, target.first, isPrefetch = true) }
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
                                errorMessage = L10n.t("音频播放失败", "Audio playback failed")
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
                errorMessage = L10n.t("音频解码失败：${e.message}", "Audio decode failed: ${e.message}")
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
        const val SYSTEM_AUTO_VOICE_ID = "system:auto"

        private val standalonePageNumRegex = Regex(
            """^\s*(?:[-—–·•\[\(（【]\s*\d{1,5}\s*[-—–·•\]\)）】]|\d{1,5}|\d{1,5}\s*/\s*\d{1,5}|第\s*\d{1,5}\s*页(?:\s*/\s*共?\s*\d{1,5}\s*页)?|[Pp]age\s+\d{1,5}(?:\s+of\s+\d{1,5})?|[ivxlcdmIVXLCDM]{1,6})\s*$"""
        )
        private val footnoteLineRegex = Regex(
            """^\s*(?:\[\d{1,3}\]|〔\d{1,3}〕|（\d{1,3}）|\(\d{1,3}\)|[①-⑳]|[†‡※*＊]|(?:\d{1,3}\s*[.、)）]\s*)?(?:原?[注註]|[注註][释釋]|译[注註]|譯[注註]|编者?[注註]|編者?[注註]|校[注註]|按[语語]?|出处|出處|引自|参见|參見|参考(?:文献|资料)|參考(?:文獻|資料)|[Ff]ootnote|[Nn]ote|[Ss]ource|[Ii]bid\.?)\s*[:：.]?)\s*.*$"""
        )
        private val urlReferenceLineRegex = Regex(
            """^\s*(?:(?:https?://|www\.)\S+\s*$|(?:(?:\d{1,3}\s*[.、)）]|\[\d{1,3}\])\s*.*(?:https?://|www\.[A-Za-z0-9\-]+\.[A-Za-z]{2,})).*)$"""
        )
        private val inlineCitationRegex = Regex("""(?:\[\d{1,3}\]|〔\d{1,3}〕|[①-⑳†‡])""")

        private val decorativeDividerRegex = Regex("""^\s*[=\-*_~—–·•#]{3,}\s*$""")

        fun isNonBodySpeechLine(line: String): Boolean {
            val t = line.trim()
            if (t.isEmpty()) return true
            if (decorativeDividerRegex.matches(t)) return true
            if (standalonePageNumRegex.matches(t)) return true
            if (footnoteLineRegex.matches(t)) return true
            if (urlReferenceLineRegex.matches(t)) return true
            return false
        }

        fun stripInlineCitations(text: String): String =
            inlineCitationRegex.replace(text, "").replace(Regex("""\s{2,}"""), " ").trim()

        private val sentenceEndChars = setOf('。', '！', '？', '!', '?', '；', ';', '：', ':', '.', '”', '’', '」', '』', '）', ')')

        private val englishAbbrevSet = setOf(
            "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc",
            "e.g", "i.e", "no", "fig", "ch", "vol", "eq", "p", "pp", "v",
            "u.s", "u.k", "a.m", "p.m"
        )

        internal fun splitEnglishPeriods(segment: String): List<String> {
            if (!segment.contains('.')) return listOf(segment)
            val result = ArrayList<String>()
            var start = 0
            val n = segment.length
            var i = 0
            while (i < n) {
                if (segment[i] == '.') {
                    var end = i + 1
                    while (end < n && segment[end] in charArrayOf('"', '\'', '”', '’', ')', ']')) end++
                    val nextNonSpace = run {
                        var k = end
                        while (k < n && segment[k].isWhitespace()) k++
                        if (k < n) segment[k] else null
                    }
                    val followedBySpace = end < n && segment[end].isWhitespace()
                    val isDecimal = i > 0 && segment[i - 1].isDigit() && i + 1 < n && segment[i + 1].isDigit()
                    val isEllipsis = (i > 0 && segment[i - 1] == '.') || (i + 1 < n && segment[i + 1] == '.')
                    val prevWord = run {
                        var w = i - 1
                        while (w >= start && (segment[w].isLetter() || segment[w] == '.')) w--
                        segment.substring(w + 1, i).lowercase()
                    }
                    val isSingleInitial = prevWord.length == 1 && prevWord[0].isLetter()
                    val isAbbrev = prevWord in englishAbbrevSet || isSingleInitial
                    val nextStartsSentence = nextNonSpace != null &&
                        (nextNonSpace.isUpperCase() || nextNonSpace in charArrayOf('"', '\'', '“', '‘', '(', '「', '『') || nextNonSpace.code >= 0x4E00)
                    if (followedBySpace && !isDecimal && !isEllipsis && !isAbbrev && nextStartsSentence) {
                        val piece = segment.substring(start, end).trim()
                        if (piece.isNotEmpty()) result.add(piece)
                        start = end
                        while (start < n && segment[start].isWhitespace()) start++
                        i = start
                        continue
                    }
                }
                i++
            }
            val tail = segment.substring(start).trim()
            if (tail.isNotEmpty()) result.add(tail)
            return if (result.isEmpty()) listOf(segment) else result
        }

        internal fun mergeSoftLineBreaks(text: String): String {
            val rawLines = text.replace("\r\n", "\n").lines()
            val out = StringBuilder()
            var prevEndedSentence = true
            var prevLastChar: Char? = null
            for (raw in rawLines) {
                val t = raw.trim()
                if (t.isEmpty()) {
                    if (out.isNotEmpty() && !prevEndedSentence) {
                        out.append('\n')
                    }
                    prevEndedSentence = true
                    prevLastChar = null
                    continue
                }
                if (isNonBodySpeechLine(t)) continue
                if (out.isEmpty()) {
                    out.append(t)
                } else if (prevEndedSentence) {
                    out.append('\n').append(t)
                } else {
                    val last = prevLastChar
                    val first = t.first()
                    val needsSpace = last != null && last.code < 128 && first.code < 128 && last != '-'
                    if (needsSpace) out.append(' ')
                    out.append(t)
                }
                prevLastChar = t.last()
                prevEndedSentence = prevLastChar in sentenceEndChars
            }
            return out.toString()
        }

        fun segmentText(text: String): List<String> {
            val merged = mergeSoftLineBreaks(text)
            return merged
                .split(Regex("""(?<=[。！？!?；;])|\n+"""))
                .flatMap { splitEnglishPeriods(it) }
                .map { stripInlineCitations(it) }
                .filter { it.isNotEmpty() && !isNonBodySpeechLine(it) }
        }

        private val matchNoiseRegex = Regex("""[\s\p{P}\p{S}]+""")

        internal fun normalizeForMatch(s: String): String =
            matchNoiseRegex.replace(stripInlineCitations(s), "").lowercase()

        fun findStartingSegmentIndex(
            segments: List<String>,
            snippet: String,
            charOffset: Int? = null,
            totalChars: Int? = null,
            contextSnippet: String? = null
        ): Int {
            if (segments.isEmpty()) return 0
            val normSegs = segments.map { normalizeForMatch(it) }
            val segStarts = IntArray(normSegs.size)
            val segEnds = IntArray(normSegs.size)
            var cursor = 0
            for (i in normSegs.indices) {
                segStarts[i] = cursor
                cursor += normSegs[i].length
                segEnds[i] = cursor
            }
            val totalNormLen = cursor

            val expectedPos: Int? = if (charOffset != null && charOffset >= 0 && totalNormLen > 0) {
                if (totalChars != null && totalChars > 0) {
                    ((charOffset.toDouble() / totalChars.toDouble()) * totalNormLen)
                        .toInt()
                        .coerceIn(0, totalNormLen)
                } else {
                    charOffset.coerceIn(0, totalNormLen)
                }
            } else null

            fun pickClosest(candidates: List<Int>): Int {
                if (candidates.size == 1 || expectedPos == null) return candidates.first()
                return candidates.minBy { idx ->
                    val s = segStarts[idx]
                    val e = segEnds[idx]
                    when {
                        expectedPos in s..e -> 0
                        expectedPos < s -> s - expectedPos
                        else -> expectedPos - e
                    }
                }
            }

            // 1. Exact enclosing sentence / context match (disambiguates repeated words & 1-char selections!)
            val normCtx = contextSnippet?.let { normalizeForMatch(it) }.orEmpty()
            if (normCtx.length >= 4) {
                val exactHits = normSegs.indices.filter { i ->
                    val seg = normSegs[i]
                    seg.isNotEmpty() && (seg == normCtx || seg.contains(normCtx) || (seg.length >= 4 && normCtx.contains(seg)))
                }
                if (exactHits.isNotEmpty()) return pickClosest(exactHits)

                for (len in listOf(18, 12, 8)) {
                    val probe = normCtx.take(len)
                    if (probe.length < 4) continue
                    val hits = normSegs.indices.filter { normSegs[it].contains(probe) }
                    if (hits.isNotEmpty()) return pickClosest(hits)
                }
            }

            val needle = normalizeForMatch(snippet)
            if (needle.isNotEmpty()) {
                // 2. Match selected snippet across all candidate segments, disambiguated by charOffset!
                val fullHits = normSegs.indices.filter { normSegs[it].contains(needle) }
                if (fullHits.isNotEmpty()) {
                    if (needle.length >= 2 || expectedPos != null) return pickClosest(fullHits)
                }

                for (len in listOf(18, 12, 8, 5, 3)) {
                    val probe = needle.take(len)
                    if (probe.length < 2) continue
                    val hits = normSegs.indices.filter { normSegs[it].contains(probe) }
                    if (hits.isNotEmpty()) return pickClosest(hits)
                }

                // 3. Large block selection containing an entire sentence
                val contained = normSegs.indices.filter { i ->
                    val seg = normSegs[i]
                    seg.length >= 4 && needle.contains(seg.take(8))
                }
                if (contained.isNotEmpty()) return pickClosest(contained)
            }

            // 4. Direct character-offset mapping fallback (handles 1-char / symbol selection)
            if (expectedPos != null) {
                val byPos = normSegs.indices.firstOrNull { expectedPos < segEnds[it] }
                if (byPos != null) return byPos
            }

            // 5. Best character-bigram overlap fallback
            val probeForBigrams = if (normCtx.length >= 2) normCtx else needle
            if (probeForBigrams.length >= 2) {
                val needleBigrams = (0 until probeForBigrams.length - 1).map { probeForBigrams.substring(it, it + 2) }.toSet()
                var bestIdx = 0
                var bestScore = 0
                for (i in normSegs.indices) {
                    val seg = normSegs[i]
                    if (seg.length < 2) continue
                    var score = 0
                    for (bg in needleBigrams) {
                        if (seg.contains(bg)) score++
                    }
                    if (score > bestScore) {
                        bestScore = score
                        bestIdx = i
                    }
                }
                if (bestScore > 0) return bestIdx
            }
            return 0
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
