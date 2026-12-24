package app.echoread.android.core

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.InputStream
import java.text.Normalizer

/**
 * 100% offline, zero-latency Chinese polyphone correction engine backed by the shared
 * `Sources/Resources/Dict/zh-polyphones.json` (synced into `assets/dict/zh-polyphones.json`).
 *
 * Guarantees:
 * 1. Phrase-level only (2-4+ char phrases; single-char rules are rejected).
 * 2. Longest-match-first via an in-memory Trie (single O(n) pass).
 * 3. Exact 1:1 equal-length homophone replacement so Spotlight highlighting stays aligned.
 * 4. Embedded Latin normalization (fullwidth -> ASCII, strip diacritics, collapse PDF-spaced letters).
 */
class ChinesePolyphoneEngine(rawEntries: List<Entry>) {

    @Serializable
    data class Entry(
        val word: String,
        val replace: String,
        val pinyin: String = "",
        val beforeExclude: String? = null,
        val afterExclude: String? = null
    )

    @Serializable
    data class DictionaryFile(
        val version: Int = 1,
        val description: String? = null,
        val entries: List<Entry> = emptyList()
    )

    private class TrieNode {
        val children = HashMap<Char, TrieNode>()
        var entry: CompiledEntry? = null
    }

    private data class CompiledEntry(
        val word: String,
        val replace: String,
        val beforeExclude: Set<Char>,
        val afterExclude: Set<Char>
    )

    private val root = TrieNode()
    val entries: List<Entry>

    init {
        val valid = ArrayList<Entry>()
        for (e in rawEntries) {
            if (e.word.length < 2 || e.word.length != e.replace.length) continue
            valid.add(e)
            var node = root
            for (ch in e.word) {
                node = node.children.getOrPut(ch) { TrieNode() }
            }
            node.entry = CompiledEntry(
                word = e.word,
                replace = e.replace,
                beforeExclude = e.beforeExclude?.toSet() ?: emptySet(),
                afterExclude = e.afterExclude?.toSet() ?: emptySet()
            )
        }
        entries = valid
    }

    fun applyPolyphones(text: String): String {
        if (entries.isEmpty() || text.length < 2) return text
        val n = text.length
        val out = StringBuilder(n)
        var i = 0
        while (i < n) {
            var node = root
            var best: CompiledEntry? = null
            var j = i
            while (j < n) {
                val next = node.children[text[j]] ?: break
                node = next
                j += 1
                val candidate = node.entry
                if (candidate != null) {
                    val prevOk = (i == 0) || !candidate.beforeExclude.contains(text[i - 1])
                    val nextOk = (j >= n) || !candidate.afterExclude.contains(text[j])
                    if (prevOk && nextOk) {
                        best = candidate
                    }
                }
            }
            if (best != null) {
                out.append(best.replace)
                i += best.word.length
            } else {
                out.append(text[i])
                i += 1
            }
        }
        return out.toString()
    }

    fun prepareForSpeech(text: String): String {
        val latinNormalized = normalizeEmbeddedLatin(text)
        return applyPolyphones(latinNormalized)
    }

    fun applyWithOffsetMap(text: String): Pair<String, IntArray> {
        val spoken = applyPolyphones(text)
        val map = IntArray(spoken.length) { it }
        return spoken to map
    }

    companion object {
        private val json = Json { ignoreUnknownKeys = true }
        private val accentedLatinWord = Regex("""[A-Za-z\u00C0-\u024F\u1E00-\u1EFF]+""")
        private val diacriticsRegex = Regex("""[\u0300-\u036F]+""")
        private val spacedLatinLetters = Regex("""(?<![A-Za-z])(?:[A-Za-z][ \t]){2,}[A-Za-z](?![A-Za-z])""")

        @Volatile
        private var cached: ChinesePolyphoneEngine? = null

        fun getInstance(context: Context): ChinesePolyphoneEngine {
            return cached ?: synchronized(this) {
                cached ?: run {
                    val loaded = try {
                        context.assets.open("dict/zh-polyphones.json").use { fromStream(it) }
                    } catch (_: Exception) {
                        ChinesePolyphoneEngine(emptyList())
                    }
                    cached = loaded
                    loaded
                }
            }
        }

        fun fromStream(stream: InputStream): ChinesePolyphoneEngine {
            val raw = stream.bufferedReader(Charsets.UTF_8).readText()
            val dict = json.decodeFromString(DictionaryFile.serializer(), raw)
            return ChinesePolyphoneEngine(dict.entries)
        }

        fun normalizeEmbeddedLatin(text: String): String {
            // 1. Fullwidth Latin letters -> ASCII
            val sb = StringBuilder(text.length)
            for (ch in text) {
                val code = ch.code
                if (code in 0xFF21..0xFF3A || code in 0xFF41..0xFF5A) {
                    sb.append((code - 0xFEE0).toChar())
                } else {
                    sb.append(ch)
                }
            }
            var result = sb.toString()

            // 2. Strip diacritics on accented Latin words (e.g. Sirén -> Siren)
            result = accentedLatinWord.replace(result) { match ->
                val word = match.value
                if (word.any { it.code >= 0x00C0 }) {
                    val decomposed = Normalizer.normalize(word, Normalizer.Form.NFD)
                    diacriticsRegex.replace(decomposed, "")
                } else {
                    word
                }
            }

            // 3. Collapse PDF-spaced single letters (e.g. "E n c h a n t e d" -> "Enchanted")
            result = spacedLatinLetters.replace(result) { match ->
                match.value.replace(" ", "").replace("\t", "")
            }

            return result
        }
    }
}
