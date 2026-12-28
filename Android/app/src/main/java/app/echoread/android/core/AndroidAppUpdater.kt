package app.echoread.android.core

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import app.echoread.android.BuildConfig
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import java.io.BufferedInputStream
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL

data class AppReleaseInfo(
    val tagName: String,
    val versionName: String,
    val releaseNotes: String,
    val apkUrl: String,
    val apkSizeBytes: Long,
    val htmlUrl: String
)

sealed class AppUpdateState {
    data object Idle : AppUpdateState()
    data object Checking : AppUpdateState()
    data object UpToDate : AppUpdateState()
    data class Available(val info: AppReleaseInfo) : AppUpdateState()
    data class Downloading(val info: AppReleaseInfo, val progress: Float, val detail: String) : AppUpdateState()
    data class ReadyToInstall(val info: AppReleaseInfo, val apkFile: File, val needsPermission: Boolean = false) : AppUpdateState()
    data class Failed(val message: String, val retryInfo: AppReleaseInfo? = null) : AppUpdateState()
}

/**
 * 100% client-side, zero-backend Android in-app auto-updater backed by GitHub Releases
 * with automatic domestic mirror fallback (`ghfast.top` / `gh-proxy.com`).
 */
object AndroidAppUpdater {
    private const val REPO = "mrj888/EchoRead"
    private const val APK_ASSET_NAME = "EchoRead-Android-universal.apk"
    private const val API_LATEST_URL = "https://api.github.com/repos/$REPO/releases/latest"
    private const val WEB_LATEST_URL = "https://github.com/$REPO/releases/latest"
    private const val PREFS_NAME = "echoread_app_updater"
    private const val KEY_SKIPPED_TAG = "skipped_tag"

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val json = Json { ignoreUnknownKeys = true }
    private var activeJob: Job? = null

    private val _state = MutableStateFlow<AppUpdateState>(AppUpdateState.Idle)
    val state: StateFlow<AppUpdateState> = _state.asStateFlow()

    private val _hasBadge = MutableStateFlow(false)
    val hasBadge: StateFlow<Boolean> = _hasBadge.asStateFlow()

    fun currentVersionName(): String = BuildConfig.VERSION_NAME

    fun isNewerVersion(remoteTag: String, currentVersion: String): Boolean {
        val remoteParts = parseVersionParts(remoteTag)
        val localParts = parseVersionParts(currentVersion)
        if (remoteParts.isEmpty() || localParts.isEmpty()) return false
        val maxLen = maxOf(remoteParts.size, localParts.size)
        for (i in 0 until maxLen) {
            val r = remoteParts.getOrElse(i) { 0 }
            val l = localParts.getOrElse(i) { 0 }
            if (r != l) return r > l
        }
        return false
    }

    internal fun parseVersionParts(raw: String): List<Int> {
        val cleaned = raw.trim()
            .removePrefix("v")
            .removePrefix("V")
            .substringBefore('-')
            .substringBefore('+')
            .trim()
        if (cleaned.isEmpty()) return emptyList()
        val parts = cleaned.split('.')
        val nums = ArrayList<Int>(parts.size)
        for (p in parts) {
            val n = p.toIntOrNull() ?: return emptyList()
            nums.add(n)
        }
        return nums
    }

    internal fun parseGitHubReleaseJson(rawJson: String): AppReleaseInfo? {
        return runCatching {
            val obj = json.parseToJsonElement(rawJson).jsonObject
            val tag = obj["tag_name"]?.jsonPrimitive?.content?.trim().orEmpty()
            if (tag.isEmpty()) return null
            val version = tag.removePrefix("v").removePrefix("V")
            val body = obj["body"]?.jsonPrimitive?.content?.trim().orEmpty()
            val htmlUrl = obj["html_url"]?.jsonPrimitive?.content?.trim()
                ?: "https://github.com/$REPO/releases/tag/$tag"
            val assets = obj["assets"]?.jsonArray
            var apkUrl = "https://github.com/$REPO/releases/download/$tag/$APK_ASSET_NAME"
            var apkSize = 55L * 1024L * 1024L
            if (assets != null) {
                for (el in assets) {
                    val a = el.jsonObject
                    val name = a["name"]?.jsonPrimitive?.content.orEmpty()
                    if (name == APK_ASSET_NAME || name.endsWith(".apk", ignoreCase = true)) {
                        val url = a["browser_download_url"]?.jsonPrimitive?.content.orEmpty()
                        if (url.isNotEmpty()) apkUrl = url
                        apkSize = a["size"]?.jsonPrimitive?.longOrNull ?: apkSize
                        if (name == APK_ASSET_NAME) break
                    }
                }
            }
            AppReleaseInfo(
                tagName = tag,
                versionName = version,
                releaseNotes = summarizeReleaseNotes(body),
                apkUrl = apkUrl,
                apkSizeBytes = apkSize,
                htmlUrl = htmlUrl
            )
        }.getOrNull()
    }

    internal fun buildMirrorCandidates(apkUrl: String, preferDomestic: Boolean): List<Pair<String, String>> {
        val domestic = listOf(
            L10n.t("国内镜像 1", "Mirror 1") to "https://ghfast.top/$apkUrl",
            L10n.t("国内镜像 2", "Mirror 2") to "https://gh-proxy.com/$apkUrl"
        )
        val direct = listOf(L10n.t("GitHub 直连", "GitHub Direct") to apkUrl)
        return if (preferDomestic) domestic + direct else direct + domestic
    }

    private fun summarizeReleaseNotes(body: String): String {
        if (body.isBlank()) return ""
        val lines = body.lines()
            .map { it.trim() }
            .filter { it.isNotEmpty() && !it.startsWith(">") && !it.startsWith("---") }
            .take(12)
        return lines.joinToString("\n").take(600)
    }

    fun checkForUpdates(context: Context, manual: Boolean) {
        if (_state.value is AppUpdateState.Downloading || _state.value is AppUpdateState.Checking) return
        val appCtx = context.applicationContext
        activeJob?.cancel()
        activeJob = scope.launch {
            if (manual) _state.value = AppUpdateState.Checking
            try {
                val info = fetchLatestReleaseInfo()
                if (info == null) {
                    if (manual) {
                        _state.value = AppUpdateState.Failed(
                            L10n.t("暂时无法连接更新服务器，请检查网络后重试", "Unable to reach update server. Check network and retry.")
                        )
                    }
                    return@launch
                }
                if (isNewerVersion(info.tagName, currentVersionName())) {
                    _hasBadge.value = true
                    val skipped = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .getString(KEY_SKIPPED_TAG, null)
                    if (manual || skipped != info.tagName) {
                        _state.value = AppUpdateState.Available(info)
                    }
                } else {
                    _hasBadge.value = false
                    if (manual) {
                        _state.value = AppUpdateState.UpToDate
                    }
                }
            } catch (_: CancellationException) {
                if (manual) _state.value = AppUpdateState.Idle
            } catch (e: Exception) {
                if (manual) {
                    _state.value = AppUpdateState.Failed(
                        L10n.t("检查更新失败：${e.message ?: "网络异常"}", "Update check failed: ${e.message ?: "Network error"}")
                    )
                }
            }
        }
    }

    fun skipVersion(context: Context, tagName: String) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_SKIPPED_TAG, tagName)
            .apply()
        _state.value = AppUpdateState.Idle
    }

    fun dismissDialog() {
        if (_state.value !is AppUpdateState.Downloading) {
            _state.value = AppUpdateState.Idle
        }
    }

    fun cancelDownload() {
        activeJob?.cancel()
        activeJob = null
        _state.value = AppUpdateState.Idle
    }

    fun startDownload(context: Context, info: AppReleaseInfo) {
        val appCtx = context.applicationContext
        activeJob?.cancel()
        activeJob = scope.launch {
            val updatesDir = File(appCtx.cacheDir, "updates").apply { mkdirs() }
            val targetApk = File(updatesDir, "echoread-${info.versionName}.apk")
            val partFile = File(updatesDir, "echoread-${info.versionName}.apk.part")

            // Reuse already downloaded valid APK if present
            if (targetApk.exists() && isValidApkFile(targetApk)) {
                launchInstallerOrPrompt(appCtx, info, targetApk)
                return@launch
            }

            // Clean old cached APKs
            updatesDir.listFiles()?.forEach { old ->
                if (old.name != targetApk.name) runCatching { old.delete() }
            }

            val mirrors = buildMirrorCandidates(info.apkUrl, preferDomestic = !L10n.isEnglish)
            var lastError: String? = null
            var downloaded = false

            for ((mirrorName, mirrorUrl) in mirrors) {
                if (partFile.exists()) partFile.delete()
                _state.value = AppUpdateState.Downloading(
                    info = info,
                    progress = 0f,
                    detail = L10n.t("正在连接 $mirrorName…", "Connecting to $mirrorName…")
                )
                try {
                    downloadToFile(mirrorUrl, partFile, info.apkSizeBytes) { frac, doneMB, totalMB ->
                        val msg = if (totalMB > 0) {
                            "$mirrorName · ${"%.1f".format(doneMB)} / ${"%.1f".format(totalMB)} MB (${(frac * 100).toInt()}%)"
                        } else {
                            "$mirrorName · ${"%.1f".format(doneMB)} MB"
                        }
                        _state.value = AppUpdateState.Downloading(info, frac.coerceIn(0f, 1f), msg)
                    }
                    if (!isValidApkFile(partFile)) {
                        throw IllegalStateException(L10n.t("安装包校验失败", "APK integrity check failed"))
                    }
                    if (targetApk.exists()) targetApk.delete()
                    if (!partFile.renameTo(targetApk)) {
                        partFile.copyTo(targetApk, overwrite = true)
                        partFile.delete()
                    }
                    downloaded = true
                    break
                } catch (ce: CancellationException) {
                    runCatching { partFile.delete() }
                    throw ce
                } catch (e: Exception) {
                    runCatching { partFile.delete() }
                    lastError = "$mirrorName: ${e.message ?: e.javaClass.simpleName}"
                }
            }

            if (!downloaded) {
                _state.value = AppUpdateState.Failed(
                    message = L10n.t(
                        "下载更新包失败，请重试或在浏览器打开 GitHub 下载。\n${lastError.orEmpty()}",
                        "Download failed. Retry or open GitHub in browser.\n${lastError.orEmpty()}"
                    ).trim(),
                    retryInfo = info
                )
                return@launch
            }

            launchInstallerOrPrompt(appCtx, info, targetApk)
        }
    }

    fun triggerInstall(context: Context, info: AppReleaseInfo, apkFile: File) {
        if (!apkFile.exists() || !isValidApkFile(apkFile)) {
            _state.value = AppUpdateState.Failed(
                L10n.t("安装包文件已失效，请重新下载", "Downloaded APK missing or invalid, please download again"),
                retryInfo = info
            )
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !context.packageManager.canRequestPackageInstalls()) {
            _state.value = AppUpdateState.ReadyToInstall(info, apkFile, needsPermission = true)
            runCatching {
                val permIntent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(permIntent)
            }
            return
        }
        _state.value = AppUpdateState.ReadyToInstall(info, apkFile, needsPermission = false)
        runCatching {
            val contentUri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                apkFile
            )
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(installIntent)
        }.onFailure { err ->
            _state.value = AppUpdateState.Failed(
                L10n.t("无法调起系统安装器：${err.message}", "Failed to launch installer: ${err.message}"),
                retryInfo = info
            )
        }
    }

    private suspend fun launchInstallerOrPrompt(context: Context, info: AppReleaseInfo, apkFile: File) {
        withContext(Dispatchers.Main) {
            triggerInstall(context, info, apkFile)
        }
    }

    private fun fetchLatestReleaseInfo(): AppReleaseInfo? {
        // 1. Try GitHub API directly (provides tag, release notes, exact asset size & URL)
        runCatching {
            val conn = (URL(API_LATEST_URL).openConnection() as HttpURLConnection).apply {
                connectTimeout = 10_000
                readTimeout = 10_000
                instanceFollowRedirects = true
                setRequestProperty("Accept", "application/vnd.github+json")
                setRequestProperty("User-Agent", "EchoRead-Android/${currentVersionName()}")
            }
            try {
                if (conn.responseCode == HttpURLConnection.HTTP_OK) {
                    val body = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                    parseGitHubReleaseJson(body)?.let { return it }
                }
            } finally {
                conn.disconnect()
            }
        }

        // 2. Fallback: resolve latest tag via releases/latest redirect (direct + domestic mirrors)
        val probeUrls = listOf(
            WEB_LATEST_URL,
            "https://ghfast.top/$WEB_LATEST_URL",
            "https://gh-proxy.com/$WEB_LATEST_URL"
        )
        for (urlStr in probeUrls) {
            runCatching {
                val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 10_000
                    readTimeout = 10_000
                    instanceFollowRedirects = true
                    setRequestProperty("User-Agent", "EchoRead-Android/${currentVersionName()}")
                }
                try {
                    val finalUrl = conn.url.toString()
                    val match = Regex("""/releases/tag/(v?\d+(?:\.\d+)+)""").find(finalUrl)
                    val tag = match?.groupValues?.get(1) ?: run {
                        val html = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText().take(32_768) }
                        Regex("""/mrj888/EchoRead/releases/tag/(v?\d+(?:\.\d+)+)""").find(html)?.groupValues?.get(1)
                    }
                    if (!tag.isNullOrBlank()) {
                        val version = tag.removePrefix("v").removePrefix("V")
                        return AppReleaseInfo(
                            tagName = tag,
                            versionName = version,
                            releaseNotes = "",
                            apkUrl = "https://github.com/$REPO/releases/download/$tag/$APK_ASSET_NAME",
                            apkSizeBytes = 55L * 1024L * 1024L,
                            htmlUrl = "https://github.com/$REPO/releases/tag/$tag"
                        )
                    }
                } finally {
                    conn.disconnect()
                }
            }
        }
        return null
    }

    private fun downloadToFile(
        urlStr: String,
        dest: File,
        expectedBytes: Long,
        onProgress: (Float, Float, Float) -> Unit
    ) {
        var currentUrl = urlStr
        var redirects = 0
        var conn: HttpURLConnection
        while (true) {
            conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 25_000
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", "EchoRead-Android/${currentVersionName()}")
            }
            val code = conn.responseCode
            if (code in 301..308) {
                val loc = conn.getHeaderField("Location")
                conn.disconnect()
                if (loc.isNullOrBlank() || redirects >= 6) throw IllegalStateException("Too many redirects")
                currentUrl = URL(URL(currentUrl), loc).toString()
                redirects++
            } else if (code == HttpURLConnection.HTTP_OK) {
                break
            } else {
                conn.disconnect()
                throw IllegalStateException("HTTP $code")
            }
        }

        try {
            val contentLength = conn.contentLengthLong.takeIf { it > 0 } ?: expectedBytes
            val totalMB = if (contentLength > 0) contentLength / (1024f * 1024f) else 0f
            BufferedInputStream(conn.inputStream, 32 * 1024).use { input ->
                FileOutputStream(dest).use { output ->
                    val buf = ByteArray(32 * 1024)
                    var downloaded = 0L
                    var lastEmit = 0L
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                        downloaded += read
                        val now = System.currentTimeMillis()
                        if (now - lastEmit >= 120L) {
                            lastEmit = now
                            val frac = if (contentLength > 0) downloaded.toFloat() / contentLength.toFloat() else 0f
                            onProgress(frac, downloaded / (1024f * 1024f), totalMB)
                        }
                    }
                    output.flush()
                    val finalMB = downloaded / (1024f * 1024f)
                    onProgress(1f, finalMB, if (totalMB > 0) totalMB else finalMB)
                }
            }
        } finally {
            conn.disconnect()
        }
    }

    internal fun isValidApkFile(file: File): Boolean {
        if (!file.exists() || file.length() < 5L * 1024L * 1024L) return false
        return runCatching {
            file.inputStream().use { ins ->
                val header = ByteArray(4)
                val read = ins.read(header)
                read == 4 && header[0] == 0x50.toByte() && header[1] == 0x4B.toByte() &&
                    header[2] == 0x03.toByte() && header[3] == 0x04.toByte()
            }
        }.getOrDefault(false)
    }
}
