package app.echoread.android.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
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
import app.echoread.android.core.ReaderTheme
import app.echoread.android.speech.CustomTTSClient
import app.echoread.android.speech.CustomTTSConfig
import app.echoread.android.speech.OfflineVoicePackManager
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
                text = "听书音色与离线语音包",
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = theme.textColor
            )

            // 1. 阅声离线自然语音包（Kokoro v1.1 精简双音色 · Apache-2.0 · 飞行模式永久可用）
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
                            "阅声极速离线自然女声（Matcha）",
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = theme.textColor
                        )
                        val badge = when (val st = packStatus) {
                            is VoicePackStatus.Installed -> "已安装 · ${st.sizeMB} MB"
                            is VoicePackStatus.Downloading -> "下载中"
                            is VoicePackStatus.Installing -> "解压中"
                            else -> "约 115 MB"
                        }
                        Text(badge, fontSize = 11.sp, color = theme.detailColor, fontWeight = FontWeight.Medium)
                    }

                    when (val st = packStatus) {
                        is VoicePackStatus.NotInstalled -> {
                            Text(
                                "基于 Apache-2.0 开源 Matcha 移动端极速模型（手机 CPU 0.3 秒出声、2.0x 倍速不卡），下载后飞行模式永久离线可用。",
                                fontSize = 12.sp,
                                color = theme.textColor.copy(alpha = 0.68f)
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                Button(
                                    onClick = { OfflineVoicePackManager.startDownload(context) },
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = theme.detailColor,
                                        contentColor = theme.bgColor
                                    )
                                ) {
                                    Text("一键下载", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.bgColor)
                                }
                                OutlinedButton(
                                    onClick = { importZipLauncher.launch(arrayOf("application/zip", "*/*")) }
                                ) {
                                    Text("本地导入 .zip", fontSize = 12.sp, color = theme.textColor)
                                }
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
                                Text(st.detail, fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
                                OutlinedButton(
                                    onClick = { OfflineVoicePackManager.cancelDownload(context) },
                                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp)
                                ) {
                                    Text("取消", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.detailColor)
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
                                Text("正在解压并校验离线模型…", fontSize = 12.sp, color = theme.textColor.copy(alpha = 0.72f))
                            }
                        }

                        is VoicePackStatus.Installed -> {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                FilterChip(
                                    selected = selectedVoiceId == OfflineVoicePackManager.FEMALE_VOICE_ID,
                                    onClick = {
                                        onSelectVoice(OfflineVoicePackManager.FEMALE_VOICE_ID)
                                        onDismiss()
                                    },
                                    label = { Text("极速自然女声", fontSize = 12.sp) },
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = theme.detailColor.copy(alpha = 0.2f),
                                        selectedLabelColor = theme.detailColor,
                                        labelColor = theme.textColor
                                    )
                                )
                                if (OfflineVoicePackManager.isMultiSpeakerInstalled(context)) {
                                    FilterChip(
                                        selected = selectedVoiceId == OfflineVoicePackManager.MALE_VOICE_ID,
                                        onClick = {
                                            onSelectVoice(OfflineVoicePackManager.MALE_VOICE_ID)
                                            onDismiss()
                                        },
                                        label = { Text("沉稳男声", fontSize = 12.sp) },
                                        colors = FilterChipDefaults.filterChipColors(
                                            selectedContainerColor = theme.detailColor.copy(alpha = 0.2f),
                                            selectedLabelColor = theme.detailColor,
                                            labelColor = theme.textColor
                                        )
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
                                    Text("删除", fontSize = 12.sp, color = Color(0xFFD32F2F))
                                }
                            }
                        }

                        is VoicePackStatus.Failed -> {
                            Text(st.message, fontSize = 12.sp, color = Color(0xFFD32F2F))
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                Button(
                                    onClick = { OfflineVoicePackManager.startDownload(context) },
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = theme.detailColor,
                                        contentColor = theme.bgColor
                                    )
                                ) {
                                    Text("重试下载", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.bgColor)
                                }
                                OutlinedButton(
                                    onClick = { importZipLauncher.launch(arrayOf("application/zip", "*/*")) }
                                ) {
                                    Text("本地导入 .zip", fontSize = 12.sp, color = theme.textColor)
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
                        "自定义 TTS 接口（OpenAI /v1/audio/speech）",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.textColor
                    )
                    Text(
                        "支持连接本机/局域网 Kokoro-FastAPI、VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或云端 API。",
                        fontSize = 11.sp,
                        color = theme.textColor.copy(alpha = 0.62f)
                    )
                    OutlinedTextField(
                        value = endpointUrl,
                        onValueChange = { endpointUrl = it },
                        label = { Text("接口地址（支持 http://127.0.0.1 或局域网）", fontSize = 11.sp) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = modelName,
                            onValueChange = { modelName = it },
                            label = { Text("Model", fontSize = 11.sp) },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        OutlinedTextField(
                            value = voiceName,
                            onValueChange = { voiceName = it },
                            label = { Text("Voice 音色名", fontSize = 11.sp) },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                    }
                    OutlinedTextField(
                        value = apiKey,
                        onValueChange = { apiKey = it },
                        label = { Text("API Key（本地服务可留空）", fontSize = 11.sp) },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.fillMaxWidth()
                    )

                    val draftConfig = CustomTTSConfig(endpointUrl, modelName, voiceName, apiKey)
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.CenterVertically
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
                                        customTestMsg = "✓ 试听成功，接口正常"
                                    }.onFailure { err ->
                                        customTestMsg = "✕ ${err.message ?: "请求失败"}"
                                    }
                                    isTestingCustom = false
                                }
                            }
                        ) {
                            Text(if (isTestingCustom) "测试中…" else "试听测试", fontSize = 12.sp, color = theme.textColor)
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
                                if (selectedVoiceId == CustomTTSClient.VOICE_ID) "当前已启用" else "保存并启用",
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

            // 3. 系统离线语音
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = theme.bgColor.copy(alpha = 0.72f)
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Text(
                        "Android 系统本地语音",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.textColor
                    )
                    TextButton(
                        onClick = {
                            onSelectVoice("")
                            onDismiss()
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            text = (if (selectedVoiceId.isEmpty()) "✓ " else "") + "系统自动优选",
                            color = if (selectedVoiceId.isEmpty()) theme.detailColor else theme.textColor,
                            modifier = Modifier.fillMaxWidth()
                        )
                    }
                    availableSystemVoices.take(8).forEach { v ->
                        val active = selectedVoiceId == v.id
                        TextButton(
                            onClick = {
                                onSelectVoice(v.id)
                                onDismiss()
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(
                                text = (if (active) "✓ " else "") + v.label,
                                color = if (active) theme.detailColor else theme.textColor.copy(alpha = 0.85f),
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                    }
                }
            }
        }
    }
}
