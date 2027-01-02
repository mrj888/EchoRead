package app.echoread.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusEvent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.echoread.android.core.L10n
import app.echoread.android.core.ReaderTheme
import app.echoread.android.speech.CustomTTSClient
import app.echoread.android.speech.CustomTTSConfig
import app.echoread.android.speech.CustomTTSConnectionStatus
import app.echoread.android.speech.MiliTtsEngine
import app.echoread.android.speech.ReaderSpeechController
import app.echoread.android.speech.VoiceOption
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun VoiceSettingsSheet(
    theme: ReaderTheme,
    speech: ReaderSpeechController,
    selectedVoiceId: String,
    availableSystemVoices: List<VoiceOption>,
    onSelectVoice: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val savedCustom by speech.customTTSConfig.collectAsState()

    var endpointUrl by remember(savedCustom) { mutableStateOf(savedCustom.endpointUrl) }
    var modelName by remember(savedCustom) { mutableStateOf(savedCustom.model) }
    var voiceName by remember(savedCustom) { mutableStateOf(savedCustom.voice) }
    var apiKey by remember(savedCustom) { mutableStateOf(savedCustom.apiKey) }
    var isTestingCustom by remember { mutableStateOf(false) }
    var customTestMsg by remember { mutableStateOf<String?>(null) }
    var previewingMiliId by remember { mutableStateOf<String?>(null) }
    var miliErrorMsg by remember { mutableStateOf<String?>(null) }

    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scrollState = rememberScrollState()
    val customTtsBringIntoView = remember { BringIntoViewRequester() }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = theme.sideColor,
        contentColor = theme.textColor,
        contentWindowInsets = { WindowInsets(0, 0, 0, 0) }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .imePadding()
                .verticalScroll(scrollState)
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text(
                text = L10n.t("听书音色设置", "Speech Voices"),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = theme.textColor
            )

            // 1. 阅声内置离线自然人声（mili-tts，已内置 8 MB 中英双语模型，零下载开箱即用）
            if (MiliTtsEngine.isAvailable) {
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = theme.bgColor.copy(alpha = 0.72f)
                ) {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                L10n.t("阅声内置离线人声（2女1男）", "EchoRead Built-in Offline Voices"),
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = theme.textColor
                            )
                            Text(
                                L10n.t("已内置 · 零下载", "Built-in · Offline"),
                                fontSize = 11.sp,
                                color = theme.detailColor,
                                fontWeight = FontWeight.Medium
                            )
                        }
                        Text(
                            L10n.t(
                                "内置 8 MB 超轻中英双语神经语音（含智能多音字识别），无需联网或下载语音包，飞行模式开箱即用。",
                                "Built-in 8 MB bilingual ZH/EN neural voices with polyphone support. Zero downloads, works offline in airplane mode."
                            ),
                            fontSize = 12.sp,
                            color = theme.textColor.copy(alpha = 0.68f)
                        )
                        MiliTtsEngine.builtInVoices.forEach { voice ->
                            val isSelected = selectedVoiceId == voice.id
                            val isPreviewing = previewingMiliId == voice.id
                            Surface(
                                onClick = {
                                    onSelectVoice(voice.id)
                                    onDismiss()
                                },
                                shape = RoundedCornerShape(10.dp),
                                color = if (isSelected) theme.detailColor.copy(alpha = 0.16f) else theme.sideColor.copy(alpha = 0.48f),
                                border = BorderStroke(
                                    width = if (isSelected) 1.5.dp else 0.75.dp,
                                    color = if (isSelected) theme.detailColor else theme.textColor.copy(alpha = 0.12f)
                                ),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    Icon(
                                        imageVector = if (isSelected) Icons.Default.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                                        contentDescription = null,
                                        tint = if (isSelected) theme.detailColor else theme.textColor.copy(alpha = 0.42f),
                                        modifier = Modifier.size(20.dp)
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = voice.shortName,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            color = if (isSelected) theme.detailColor else theme.textColor
                                        )
                                        Text(
                                            text = voice.subtitle,
                                            fontSize = 11.sp,
                                            color = theme.textColor.copy(alpha = 0.62f),
                                            maxLines = 1
                                        )
                                    }
                                    OutlinedButton(
                                        enabled = previewingMiliId == null,
                                        onClick = {
                                            previewingMiliId = voice.id
                                            miliErrorMsg = null
                                            scope.launch {
                                                runCatching { speech.previewMiliVoice(voice.id) }
                                                    .onFailure { miliErrorMsg = it.message }
                                                previewingMiliId = null
                                            }
                                        },
                                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                                    ) {
                                        if (isPreviewing) {
                                            CircularProgressIndicator(
                                                modifier = Modifier.size(14.dp),
                                                strokeWidth = 2.dp,
                                                color = theme.detailColor
                                            )
                                        } else {
                                            Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(14.dp), tint = theme.textColor)
                                            Spacer(Modifier.width(3.dp))
                                            Text(L10n.t("试听", "Test"), fontSize = 11.sp, color = theme.textColor)
                                        }
                                    }
                                }
                            }
                        }
                        miliErrorMsg?.let { err ->
                            Text(err, fontSize = 11.sp, color = Color(0xFFD32F2F))
                        }
                    }
                }
            }

            // 2. 自定义 TTS 接口（OpenAI /v1/audio/speech 兼容）
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = theme.bgColor.copy(alpha = 0.72f),
                modifier = Modifier
                    .bringIntoViewRequester(customTtsBringIntoView)
                    .onFocusEvent { state ->
                        if (state.hasFocus) {
                            scope.launch {
                                delay(220)
                                customTtsBringIntoView.bringIntoView()
                            }
                        }
                    }
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text(
                        L10n.t("自定义 TTS 接口（OpenAI /v1/audio/speech）", "Custom TTS API (OpenAI /v1/audio/speech)"),
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.textColor
                    )
                    Text(
                        L10n.t(
                            "支持连接本机/局域网 VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或云端 OpenAI 兼容服务。",
                            "Connect to local/LAN VoiceStudio, CosyVoice, Fish Speech, GPT-SoVITS, or cloud OpenAI-compatible APIs."
                        ),
                        fontSize = 11.sp,
                        color = theme.textColor.copy(alpha = 0.62f)
                    )
                    val fieldColors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = theme.detailColor,
                        unfocusedBorderColor = theme.textColor.copy(alpha = 0.25f),
                        focusedLabelColor = theme.detailColor,
                        unfocusedLabelColor = theme.textColor.copy(alpha = 0.65f),
                        cursorColor = theme.detailColor,
                        focusedTextColor = theme.textColor,
                        unfocusedTextColor = theme.textColor
                    )
                    val actionsRequester = remember { BringIntoViewRequester() }
                    val urlRequester = remember { BringIntoViewRequester() }
                    val modelVoiceRequester = remember { BringIntoViewRequester() }
                    val apiKeyRequester = remember { BringIntoViewRequester() }

                    OutlinedTextField(
                        value = endpointUrl,
                        onValueChange = { endpointUrl = it },
                        label = { Text(L10n.t("接口地址（支持 http://127.0.0.1 或局域网）", "Endpoint URL (supports localhost or LAN)"), fontSize = 11.sp) },
                        singleLine = true,
                        colors = fieldColors,
                        modifier = Modifier
                            .fillMaxWidth()
                            .bringIntoViewRequester(urlRequester)
                            .onFocusEvent { st ->
                                if (st.isFocused) {
                                    scope.launch {
                                        delay(220)
                                        urlRequester.bringIntoView()
                                    }
                                }
                            }
                    )
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.bringIntoViewRequester(modelVoiceRequester)
                    ) {
                        OutlinedTextField(
                            value = modelName,
                            onValueChange = { modelName = it },
                            label = { Text("Model", fontSize = 11.sp) },
                            singleLine = true,
                            colors = fieldColors,
                            modifier = Modifier
                                .weight(1f)
                                .onFocusEvent { st ->
                                    if (st.isFocused) {
                                        scope.launch {
                                            delay(220)
                                            modelVoiceRequester.bringIntoView()
                                        }
                                    }
                                }
                        )
                        OutlinedTextField(
                            value = voiceName,
                            onValueChange = { voiceName = it },
                            label = { Text(L10n.t("Voice 音色名", "Voice Name"), fontSize = 11.sp) },
                            singleLine = true,
                            colors = fieldColors,
                            modifier = Modifier
                                .weight(1f)
                                .onFocusEvent { st ->
                                    if (st.isFocused) {
                                        scope.launch {
                                            delay(220)
                                            modelVoiceRequester.bringIntoView()
                                        }
                                    }
                                }
                        )
                    }
                    OutlinedTextField(
                        value = apiKey,
                        onValueChange = { apiKey = it },
                        label = { Text(L10n.t("API Key（本地服务可留空）", "API Key (optional for local servers)"), fontSize = 11.sp) },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        colors = fieldColors,
                        modifier = Modifier
                            .fillMaxWidth()
                            .bringIntoViewRequester(apiKeyRequester)
                            .onFocusEvent { st ->
                                if (st.isFocused) {
                                    scope.launch {
                                        delay(220)
                                        actionsRequester.bringIntoView()
                                    }
                                }
                            }
                    )

                    val customStatus by speech.customTTSStatus.collectAsState()
                    val isCustomConnected = savedCustom.isEnabled && customStatus == CustomTTSConnectionStatus.CONNECTED
                    val isCustomConnecting = customStatus == CustomTTSConnectionStatus.CONNECTING
                    LaunchedEffect(Unit) {
                        speech.refreshCustomTTSConnection()
                    }
                    val draftConfig = CustomTTSConfig(endpointUrl, modelName, voiceName, apiKey, savedCustom.isEnabled)
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.bringIntoViewRequester(actionsRequester)
                    ) {
                        OutlinedButton(
                            enabled = draftConfig.isConfigured && !isTestingCustom && !isCustomConnecting,
                            onClick = {
                                isTestingCustom = true
                                customTestMsg = null
                                scope.launch {
                                    runCatching {
                                        speech.previewCustomTTS(draftConfig)
                                    }.onSuccess {
                                        customTestMsg = L10n.t("✓ 试听成功，接口正常", "✓ Preview succeeded")
                                    }.onFailure { err ->
                                        customTestMsg = "✕ ${err.message ?: L10n.t("请求失败", "Request failed")}"
                                    }
                                    isTestingCustom = false
                                }
                            }
                        ) {
                            Text(if (isTestingCustom) L10n.t("测试中…", "Testing…") else L10n.t("试听测试", "Test Preview"), fontSize = 12.sp, color = theme.textColor)
                        }

                        Button(
                            enabled = draftConfig.isConfigured && !isCustomConnecting,
                            onClick = {
                                if (isCustomConnected) {
                                    speech.disconnectCustomTTS()
                                    customTestMsg = L10n.t("已断开自定义 TTS，切回内置离线人声", "Disconnected Custom TTS")
                                } else {
                                    customTestMsg = null
                                    scope.launch {
                                        speech.connectCustomTTS(draftConfig)
                                            .onSuccess {
                                                customTestMsg = L10n.t("● 已连接并启用自定义 TTS", "● Connected to Custom TTS")
                                            }
                                            .onFailure { err ->
                                                customTestMsg = "✕ ${err.message ?: L10n.t("无法连接接口", "Unable to connect")}"
                                            }
                                    }
                                }
                            },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = if (isCustomConnected) theme.detailColor else theme.sideColor,
                                contentColor = if (isCustomConnected) theme.bgColor else theme.textColor
                            )
                        ) {
                            Text(
                                when {
                                    isCustomConnecting -> L10n.t("连接中…", "Connecting…")
                                    isCustomConnected -> L10n.t("● 已连接 · 点击断开", "● Connected · Disconnect")
                                    else -> L10n.t("○ 未连接 · 启用此接口", "○ Disconnected · Connect")
                                },
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = if (isCustomConnected) theme.bgColor else theme.textColor
                            )
                        }
                    }

                    customTestMsg?.let { msg ->
                        Text(
                            msg,
                            fontSize = 12.sp,
                            color = if (msg.startsWith("✓")) theme.detailColor else Color(0xFFD32F2F)
                        )
                    }
                }
            }

            // 3. 系统语音与自定义接口快捷切换
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = theme.bgColor.copy(alpha = 0.72f)
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    val activeSummary = when {
                        MiliTtsEngine.isMiliVoiceId(selectedVoiceId) ->
                            MiliTtsEngine.voiceForId(selectedVoiceId)?.displayName ?: L10n.t("阅声内置离线人声", "Built-in Offline")
                        selectedVoiceId == CustomTTSClient.VOICE_ID -> L10n.t("自定义 TTS", "Custom TTS")
                        selectedVoiceId.isEmpty() || selectedVoiceId == ReaderSpeechController.SYSTEM_AUTO_VOICE_ID ->
                            L10n.t("系统自动优选", "System Auto")
                        else -> availableSystemVoices.firstOrNull { it.id == selectedVoiceId }?.label ?: L10n.t("系统音色", "System Voice")
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            L10n.t("系统与其他音色", "System & Other Voices"),
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = theme.textColor
                        )
                        Text(
                            text = L10n.t("当前：$activeSummary", "Active: $activeSummary"),
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                            color = theme.detailColor
                        )
                    }
                    if (savedCustom.isConfigured) {
                        VoiceOptionCardRow(
                            title = L10n.t("自定义 TTS（${savedCustom.voice.ifBlank { savedCustom.model }}）", "Custom TTS (${savedCustom.voice.ifBlank { savedCustom.model }})"),
                            subtitle = savedCustom.endpointUrl,
                            selected = selectedVoiceId == CustomTTSClient.VOICE_ID,
                            theme = theme,
                            onClick = {
                                onSelectVoice(CustomTTSClient.VOICE_ID)
                                onDismiss()
                            }
                        )
                    }
                    val isSystemAuto = selectedVoiceId.isEmpty() || selectedVoiceId == ReaderSpeechController.SYSTEM_AUTO_VOICE_ID
                    VoiceOptionCardRow(
                        title = L10n.t("系统自动优选", "System Auto"),
                        subtitle = L10n.t("手机内置系统语音引擎", "Built-in Android TTS engine"),
                        selected = isSystemAuto,
                        theme = theme,
                        onClick = {
                            onSelectVoice(ReaderSpeechController.SYSTEM_AUTO_VOICE_ID)
                            onDismiss()
                        }
                    )
                    availableSystemVoices.take(8).forEach { v ->
                        VoiceOptionCardRow(
                            title = v.label,
                            subtitle = null,
                            selected = selectedVoiceId == v.id,
                            theme = theme,
                            onClick = {
                                onSelectVoice(v.id)
                                onDismiss()
                            }
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun VoiceOptionCardRow(
    title: String,
    subtitle: String?,
    selected: Boolean,
    theme: ReaderTheme,
    onClick: () -> Unit
) {
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(10.dp),
        color = if (selected) theme.detailColor.copy(alpha = 0.16f) else theme.sideColor.copy(alpha = 0.42f),
        border = BorderStroke(
            width = if (selected) 1.5.dp else 0.75.dp,
            color = if (selected) theme.detailColor else theme.textColor.copy(alpha = 0.12f)
        ),
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Icon(
                imageVector = if (selected) Icons.Default.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                contentDescription = null,
                tint = if (selected) theme.detailColor else theme.textColor.copy(alpha = 0.42f),
                modifier = Modifier.size(20.dp)
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    fontSize = 13.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (selected) theme.detailColor else theme.textColor
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        text = subtitle,
                        fontSize = 11.sp,
                        color = theme.textColor.copy(alpha = 0.6f),
                        maxLines = 1
                    )
                }
            }
            if (selected) {
                Surface(
                    shape = RoundedCornerShape(999.dp),
                    color = theme.detailColor
                ) {
                    Text(
                        text = L10n.t("使用中", "Active"),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.bgColor,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                    )
                }
            }
        }
    }
}
