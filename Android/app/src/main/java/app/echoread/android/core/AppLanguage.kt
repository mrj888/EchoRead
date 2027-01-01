package app.echoread.android.core

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.Locale

/**
 * Mirrors Apple's `Sources/Reader/AppLanguage.swift`:
 * Follow System / 简体中文 / English, persisted locally in SharedPreferences.
 */
enum class AppLanguage(val rawValue: String) {
    SYSTEM("system"),
    ZH_HANS("zhHans"),
    EN("en");

    fun displayName(): String = when (this) {
        SYSTEM -> L10n.t("跟随系统", "Follow System")
        ZH_HANS -> "简体中文"
        EN -> "English"
    }

    companion object {
        fun fromRaw(raw: String?): AppLanguage =
            entries.firstOrNull { it.rawValue == raw } ?: SYSTEM
    }
}

object L10n {
    private const val PREFS_NAME = "echoread_language"
    private const val KEY_LANG = "echoread.language"

    private val _preference = MutableStateFlow(AppLanguage.SYSTEM)
    val preference: StateFlow<AppLanguage> = _preference.asStateFlow()

    private val _version = MutableStateFlow(0)
    val version: StateFlow<Int> = _version.asStateFlow()

    fun init(context: Context) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        _preference.value = AppLanguage.fromRaw(prefs.getString(KEY_LANG, null))
        _version.value += 1
    }

    fun setPreference(context: Context, language: AppLanguage) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_LANG, language.rawValue).apply()
        _preference.value = language
        _version.value += 1
    }

    fun toggleQuick(context: Context) {
        setPreference(context, if (isEnglish) AppLanguage.ZH_HANS else AppLanguage.EN)
    }

    internal fun setPreferenceForTest(language: AppLanguage) {
        _preference.value = language
        _version.value += 1
    }

    val isEnglish: Boolean
        get() = when (_preference.value) {
            AppLanguage.EN -> true
            AppLanguage.ZH_HANS -> false
            AppLanguage.SYSTEM -> !Locale.getDefault().language.lowercase(Locale.ROOT).startsWith("zh")
        }

    fun t(zh: String, en: String): String = if (isEnglish) en else zh

    /**
     * Composable helper that subscribes to language changes so Compose screens recompose immediately
     * when the user taps the `🌐 中文 / EN` button.
     */
    @Composable
    fun tr(zh: String, en: String): String {
        val pref by preference.collectAsState()
        val eng = when (pref) {
            AppLanguage.EN -> true
            AppLanguage.ZH_HANS -> false
            AppLanguage.SYSTEM -> !Locale.getDefault().language.lowercase(Locale.ROOT).startsWith("zh")
        }
        return if (eng) en else zh
    }
}
