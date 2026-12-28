package app.echoread.android.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusEvent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.echoread.android.core.L10n
import app.echoread.android.core.ReaderTheme
import app.echoread.android.speech.CustomTTSClient
import app.echoread.android.speech.CustomTTSConfig
import app.echoread.android.speech.OfflineVoicePackManager
import app.echoread.android.speech.OfflineVoicePackTier
import app.echoread.android.speech.ReaderSpeechController
import app.echoread.android.speech.VoiceOption
import app.echoread.android.speech.VoicePackStatus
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
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val packStatus by OfflineVoicePackManager.status.collectAsState()
    val installedTier = remember(packStatus) { OfflineVoicePackManager.installedTier(context) }
    val femaleLabel = remember(packStatus) { OfflineVoicePackManager.installedFemaleLabel(context) }
    var lastRequestedTier by remember { mutableStateOf(OfflineVoicePackTier.FAST_MATCHA) }
    val savedCustom by speech.customTTSConfig.collectAsState()

    var endpointUrl by remember(savedCustom) { mutableStateOf(savedCustom.endpointUrl) }
    var modelName by remember(savedCustom) { mutableStateOf(savedCustom.model) }
    var voiceName by remember(savedCustom) { mutableStateOf(savedCustom.voice) }
    var apiKey by remember(savedCustom) { mutableStateOf(savedCustom.apiKey) }
    var isTestingCustom by remember { mutableStateOf(false) }
    var customTestMsg by remember { mutableStateOf<String?>(null) }

    val importZipLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri != null) {
            OfflineVoicePackManager.importLocalZip(context, uri)
        }
    }

    LaunchedEffect(Unit) {
        OfflineVoicePackManager.refreshStatus(context)
    }

    // Auto-select the newly downloaded/imported offline voice pack so users don't stay stuck on system TTS
    var wasPackBusy by remember { mutableStateOf(false) }
    LaunchedEffect(packStatus) {
        if (packStatus.isBusy) {
            wasPackBusy = true
        } else if (wasPackBusy && packStatus is VoicePackStatus.Installed) {
            wasPackBusy = false
            onSelectVoice(OfflineVoicePackManager.FEMALE_VOICE_ID)
        } else if (packStatus is VoicePackStatus.Failed || packStatus is VoicePackStatus.NotInstalled) {
            wasPackBusy = false
        }
    }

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
                text = L10n.t("听书音色与离线语音包", "Voices & Offline Packs"),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = theme.textColor
            )

            // 1. 阅声离线自然语音包（双档一键可选）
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
                            L10n.t("阅声离线自然语音包（双档可选）", "EchoRead Offline Voice Packs"),
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = theme.textColor
                        )
                        val badge = when (val st = packStatus) {
                            is VoicePackStatus.Installed -> L10n.t("已安装 · ${st.sizeMB} MB", "Installed · ${st.sizeMB} MB")
                            is VoicePackStatus.Downloading -> L10n.t("下载中", "Downloading")
                            is VoicePackStatus.Installing -> L10n.t("解压中", "Installing")
                            else -> L10n.t("离线永久可用", "100% Offline")
                        }
                        Text(badge, fontSize = 11.sp, color = theme.detailColor, fontWeight = FontWeight.Medium)
                    }

                    when (val st = packStatus) {
                        is VoicePackStatus.NotInstalled -> {
                            Text(
                                L10n.t("飞行模式永久离线可用。按手机性能二选一，也可随时互相切换：", "Works offline even in Airplane Mode. Pick a tier or switch anytime:"),
                                fontSize = 12.sp,
                                color = theme.textColor.copy(alpha = 0.68f)
                            )
                            OfflineVoicePackTier.entries.forEach { tier ->
                                Surface(
                                    shape = RoundedCornerShape(10.dp),
                                    color = theme.sideColor.copy(alpha = 0.65f),
                                    modifier = Modifier.fillMaxWidth()
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Column(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                                            Text(tier.title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor)
                                            Spacer(Modifier.height(2.dp))
                                            Text(L10n.t("${tier.subtitle} · 约 ${tier.sizeMBHint} MB", "${tier.subtitle} · ~${tier.sizeMBHint} MB"), fontSize = 11.sp, color = theme.textColor.copy(alpha = 0.64f))
                                        }
                                        Button(
                                            onClick = {
                                                lastRequestedTier = tier
                                                OfflineVoicePackManager.startDownload(context, tier)
                                            },
                                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                                            colors = ButtonDefaults.buttonColors(
                                                containerColor = theme.detailColor,
                                                contentColor = theme.bgColor
                                            )
                                        ) {
                                            Text(L10n.t("下载", "Download"), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.bgColor)
                                        }
                                    }
                                }
                            }
                            OutlinedButton(
                                onClick = { importZipLauncher.launch(arrayOf("application/zip", "*/*")) },
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text(L10n.t("或本地导入语音包 .zip", "Or Import Local Voice Pack (.zip)"), fontSize = 12.sp, color = theme.textColor)
                            }
                        }

                        is VoicePackStatus.Downloading -> {
                            LinearProgressIndicator(
                                progress = { st.progress },
                                modifier = Modifier.fillMaxWidth(),
                                color = theme.detailColor,
                                trackColor = theme.textColor.copy(alpha = 0.12f)
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(st.detail, fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f), modifier = Modifier.weight(1f))
                                OutlinedButton(
                                    onClick = { OfflineVoicePackManager.cancelDownload(context) },
                                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp)
                                ) {
                                    Text(L10n.t("取消", "Cancel"), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.detailColor)
                                }
                            }
                        }

                        is VoicePackStatus.Installing -> {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(18.dp),
                                    strokeWidth = 2.dp,
                                    color = theme.detailColor
                                )
                                Text(L10n.t("正在解压并校验离线模型…", "Extracting & verifying offline model…"), fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
                            }
                        }

                        is VoicePackStatus.Installed -> {
                            Text(
                                text = L10n.t("当前已装：${installedTier?.title ?: femaleLabel}", "Installed: ${installedTier?.title ?: femaleLabel}"),
                                fontSize = 12.sp,
                                color = theme.textColor.copy(alpha = 0.72f)
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                val femaleSelected = selectedVoiceId == OfflineVoicePackManager.FEMALE_VOICE_ID
                                FilterChip(
                                    selected = femaleSelected,
                                    onClick = {
                                        onSelectVoice(OfflineVoicePackManager.FEMALE_VOICE_ID)
                                        onDismiss()
                                    },
                                    leadingIcon = if (femaleSelected) {
                                        { Icon(Icons.Default.CheckCircle, contentDescription = null, modifier = Modifier.size(16.dp), tint = theme.detailColor) }
                                    } else null,
                                    label = {
                                        Text(
                                            if (femaleSelected) L10n.t("$femaleLabel · 已选用", "$femaleLabel · Active") else femaleLabel,
                                            fontSize = 12.sp,
                                            fontWeight = if (femaleSelected) FontWeight.SemiBold else FontWeight.Normal
                                        )
                                    },
                                    border = FilterChipDefaults.filterChipBorder(
                                        enabled = true,
                                        selected = femaleSelected,
                                        borderColor = theme.textColor.copy(alpha = 0.22f),
                                        selectedBorderColor = theme.detailColor,
                                        selectedBorderWidth = 1.5.dp
                                    ),
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = theme.detailColor.copy(alpha = 0.22f),
                                        selectedLabelColor = theme.detailColor,
                                        labelColor = theme.textColor
                                    )
                                )
                                if (OfflineVoicePackManager.isMultiSpeakerInstalled(context)) {
                                    val maleSelected = selectedVoiceId == OfflineVoicePackManager.MALE_VOICE_ID
                                    FilterChip(
                                        selected = maleSelected,
                                        onClick = {
                                            onSelectVoice(OfflineVoicePackManager.MALE_VOICE_ID)
                                            onDismiss()
                                        },
                                        leadingIcon = if (maleSelected) {
                                            { Icon(Icons.Default.CheckCircle, contentDescription = null, modifier = Modifier.size(16.dp), tint = theme.detailColor) }
                                        } else null,
                                        label = {
                                            Text(
                                                if (maleSelected) L10n.t("沉稳男声 · 已选用", "Male · Active") else L10n.t("沉稳男声", "Male Voice"),
                                                fontSize = 12.sp,
                                                fontWeight = if (maleSelected) FontWeight.SemiBold else FontWeight.Normal
                                            )
                                        },
                                        border = FilterChipDefaults.filterChipBorder(
                                            enabled = true,
                                            selected = maleSelected,
                                            borderColor = theme.textColor.copy(alpha = 0.22f),
                                            selectedBorderColor = theme.detailColor,
                                            selectedBorderWidth = 1.5.dp
                                        ),
                                        colors = FilterChipDefaults.filterChipColors(
                                            selectedContainerColor = theme.detailColor.copy(alpha = 0.22f),
                                            selectedLabelColor = theme.detailColor,
                                            labelColor = theme.textColor
                                        )
                                    )
                                }
                            }
                            val otherTier = if (installedTier == OfflineVoicePackTier.HD_KOKORO) {
                                OfflineVoicePackTier.FAST_MATCHA
                            } else {
                                OfflineVoicePackTier.HD_KOKORO
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                OutlinedButton(
                                    onClick = {
                                        lastRequestedTier = otherTier
                                        OfflineVoicePackManager.startDownload(context, otherTier)
                                    },
                                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                                ) {
                                    Text(
                                        if (otherTier == OfflineVoicePackTier.HD_KOKORO) {
                                            L10n.t("切换高清双语版 (Kokoro)", "Switch to HD Bilingual (Kokoro)")
                                        } else {
                                            L10n.t("切换极速双语版 (Matcha)", "Switch to Fast Bilingual (Matcha)")
                                        },
                                        fontSize = 11.sp,
                                        color = theme.detailColor
                                    )
                                }
                                Spacer(Modifier.weight(1f))
                                TextButton(onClick = {
                                    if (selectedVoiceId == OfflineVoicePackManager.FEMALE_VOICE_ID ||
                                        selectedVoiceId == OfflineVoicePackManager.MALE_VOICE_ID
                                    ) {
                                        onSelectVoice("")
                                    }
                                    OfflineVoicePackManager.deleteVoicePack(context)
                                }) {
                                    Text(L10n.t("删除", "Delete"), fontSize = 12.sp, color = Color(0xFFD32F2F))
                                }
                            }
                        }

                        is VoicePackStatus.Failed -> {
                            Text(st.message, fontSize = 12.sp, color = Color(0xFFD32F2F))
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                Button(
                                    onClick = { OfflineVoicePackManager.startDownload(context, lastRequestedTier) },
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = theme.detailColor,
                                        contentColor = theme.bgColor
                                    )
                                ) {
                                    Text(L10n.t("重试下载", "Retry"), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.bgColor)
                                }
                                OutlinedButton(
                                    onClick = { importZipLauncher.launch(arrayOf("application/zip", "*/*")) }
                                ) {
                                    Text(L10n.t("本地导入 .zip", "Import .zip"), fontSize = 12.sp, color = theme.textColor)
                                }
                            }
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
                            "支持连接本机/局域网 Kokoro-FastAPI、VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或云端 API。",
                            "Connect to local/LAN Kokoro-FastAPI, VoiceStudio, CosyVoice, Fish Speech, GPT-SoVITS, or cloud APIs."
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

                    val draftConfig = CustomTTSConfig(endpointUrl, modelName, voiceName, apiKey)
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.bringIntoViewRequester(actionsRequester)
                    ) {
                        OutlinedButton(
                            enabled = draftConfig.isConfigured && !isTestingCustom,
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
                            enabled = draftConfig.isConfigured,
                            onClick = {
                                speech.updateCustomTTSConfig(draftConfig)
                                onSelectVoice(CustomTTSClient.VOICE_ID)
                                onDismiss()
                            },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = theme.detailColor,
                                contentColor = theme.bgColor
                            )
                        ) {
                            Text(
                                if (selectedVoiceId == CustomTTSClient.VOICE_ID) L10n.t("当前已启用", "Active") else L10n.t("保存并启用", "Save & Use"),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = theme.bgColor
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

            // 3. 声音选择（已下载离线自然语音直接置于顶部，高亮选中卡片 + 「使用中」徽章，一目了然）
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = theme.bgColor.copy(alpha = 0.72f)
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    val activeSummary = when (selectedVoiceId) {
                        OfflineVoicePackManager.FEMALE_VOICE_ID -> femaleLabel
                        OfflineVoicePackManager.MALE_VOICE_ID -> L10n.t("沉稳男声", "Male Voice")
                        CustomTTSClient.VOICE_ID -> L10n.t("自定义 TTS", "Custom TTS")
                        "" -> L10n.t("系统自动优选", "System Auto")
                        else -> availableSystemVoices.firstOrNull { it.id == selectedVoiceId }?.label ?: L10n.t("系统音色", "System Voice")
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            L10n.t("声音选择", "Select Voice"),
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
                    if (packStatus.isInstalled) {
                        VoiceOptionCardRow(
                            title = femaleLabel,
                            subtitle = L10n.t("已下载 · 离线自然语音包", "Downloaded · Offline Neural Voice"),
                            selected = selectedVoiceId == OfflineVoicePackManager.FEMALE_VOICE_ID,
                            theme = theme,
                            onClick = {
                                onSelectVoice(OfflineVoicePackManager.FEMALE_VOICE_ID)
                                onDismiss()
                            }
                        )
                        if (OfflineVoicePackManager.isMultiSpeakerInstalled(context)) {
                            VoiceOptionCardRow(
                                title = L10n.t("沉稳男声（24kHz 中英）", "Male Voice (24kHz ZH+EN)"),
                                subtitle = L10n.t("已下载 · 离线自然语音包", "Downloaded · Offline Neural Voice"),
                                selected = selectedVoiceId == OfflineVoicePackManager.MALE_VOICE_ID,
                                theme = theme,
                                onClick = {
                                    onSelectVoice(OfflineVoicePackManager.MALE_VOICE_ID)
                                    onDismiss()
                                }
                            )
                        }
                        HorizontalDivider(color = theme.textColor.copy(alpha = 0.1f))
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
                    VoiceOptionCardRow(
                        title = L10n.t("系统自动优选", "System Auto"),
                        subtitle = L10n.t("手机内置系统语音引擎", "Built-in Android TTS engine"),
                        selected = selectedVoiceId.isEmpty(),
                        theme = theme,
                        onClick = {
                            onSelectVoice("")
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
