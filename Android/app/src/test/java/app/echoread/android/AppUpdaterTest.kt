package app.echoread.android

import app.echoread.android.core.AndroidAppUpdater
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppUpdaterTest {

    @Test
    fun comparesSemanticVersionsAccurately() {
        assertTrue(AndroidAppUpdater.isNewerVersion("v2.4.4", "2.4.3"))
        assertTrue(AndroidAppUpdater.isNewerVersion("2.10.0", "2.4.9"))
        assertTrue(AndroidAppUpdater.isNewerVersion("v3.0.0", "2.9.9"))
        assertFalse(AndroidAppUpdater.isNewerVersion("v2.4.3", "2.4.3"))
        assertFalse(AndroidAppUpdater.isNewerVersion("v2.4.2", "2.4.3"))
        assertFalse(AndroidAppUpdater.isNewerVersion("voice-packs-v1", "2.4.3"))
    }

    @Test
    fun parsesGitHubLatestReleaseJsonAndMirrorOrder() {
        val sample = """
            {
              "tag_name": "v2.4.4",
              "html_url": "https://github.com/mrj888/EchoRead/releases/tag/v2.4.4",
              "body": "### 更新内容\n- 新增安卓应用内自动更新\n- 优化离线语音包体验",
              "assets": [
                {
                  "name": "EchoRead-Windows-x64-Setup.exe",
                  "size": 85000000,
                  "browser_download_url": "https://github.com/mrj888/EchoRead/releases/download/v2.4.4/EchoRead-Windows-x64-Setup.exe"
                },
                {
                  "name": "EchoRead-Android-universal.apk",
                  "size": 55242728,
                  "browser_download_url": "https://github.com/mrj888/EchoRead/releases/download/v2.4.4/EchoRead-Android-universal.apk"
                }
              ]
            }
        """.trimIndent()

        val info = AndroidAppUpdater.parseGitHubReleaseJson(sample)
        assertNotNull(info)
        assertEquals("v2.4.4", info!!.tagName)
        assertEquals("2.4.4", info.versionName)
        assertEquals(55242728L, info.apkSizeBytes)
        assertTrue(info.apkUrl.endsWith("EchoRead-Android-universal.apk"))
        assertTrue(info.releaseNotes.contains("自动更新"))

        val cnMirrors = AndroidAppUpdater.buildMirrorCandidates(info.apkUrl, preferDomestic = true)
        assertEquals(3, cnMirrors.size)
        assertTrue(cnMirrors[0].second.startsWith("https://ghfast.top/"))
        assertEquals(info.apkUrl, cnMirrors[2].second)

        val enMirrors = AndroidAppUpdater.buildMirrorCandidates(info.apkUrl, preferDomestic = false)
        assertEquals(info.apkUrl, enMirrors[0].second)
    }
}
