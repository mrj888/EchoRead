import Foundation

/// 100% offline, zero-latency Chinese polyphone correction engine backed by the shared
/// `Dict/zh-polyphones.json` dictionary (macOS / iOS / iPadOS / Windows single source of truth).
///
/// Guarantees:
/// 1. Phrase-level matching only (2-4+ char phrases; single-char rules are rejected).
/// 2. Longest-match-first via an in-memory Trie (single O(n) pass, no secondary re-replacement).
/// 3. Exact equal-length homophone replacement (`word.count == replace.count`) so Spotlight /
///    word-progress character alignment stays 1:1 with the original displayed sentence.
public final class ChinesePolyphoneEngine: @unchecked Sendable {
    public struct Entry: Decodable, Sendable, Equatable {
        public let word: String
        public let replace: String
        public let pinyin: String
        public let beforeExclude: String?
        public let afterExclude: String?

        public init(
            word: String,
            replace: String,
            pinyin: String = "",
            beforeExclude: String? = nil,
            afterExclude: String? = nil
        ) {
            self.word = word
            self.replace = replace
            self.pinyin = pinyin
            self.beforeExclude = beforeExclude
            self.afterExclude = afterExclude
        }
    }

    public struct DictionaryFile: Decodable, Sendable {
        public let version: Int
        public let description: String?
        public let entries: [Entry]
    }

    private final class TrieNode {
        var children: [Character: TrieNode] = [:]
        var entry: CompiledEntry?
    }

    private struct CompiledEntry {
        let wordChars: [Character]
        let replaceChars: [Character]
        let beforeExclude: Set<Character>
        let afterExclude: Set<Character>
    }

    public static let shared: ChinesePolyphoneEngine = {
        if let url = Bundle.module.url(forResource: "zh-polyphones", withExtension: "json", subdirectory: "Dict")
            ?? Bundle.main.url(forResource: "zh-polyphones", withExtension: "json", subdirectory: "Dict"),
           let data = try? Data(contentsOf: url),
           let dict = try? JSONDecoder().decode(DictionaryFile.self, from: data) {
            return ChinesePolyphoneEngine(entries: dict.entries)
        }
        return ChinesePolyphoneEngine(entries: [])
    }()

    public let entries: [Entry]
    private let root = TrieNode()

    public init(entries: [Entry]) {
        var validEntries: [Entry] = []
        for entry in entries {
            let wordChars = Array(entry.word)
            let replaceChars = Array(entry.replace)
            // Enforce phrase-level (>= 2 chars) and strict 1:1 character length.
            guard wordChars.count >= 2, wordChars.count == replaceChars.count else { continue }
            validEntries.append(entry)

            var node = root
            for ch in wordChars {
                if let next = node.children[ch] {
                    node = next
                } else {
                    let created = TrieNode()
                    node.children[ch] = created
                    node = created
                }
            }
            node.entry = CompiledEntry(
                wordChars: wordChars,
                replaceChars: replaceChars,
                beforeExclude: Set(entry.beforeExclude ?? ""),
                afterExclude: Set(entry.afterExclude ?? "")
            )
        }
        self.entries = validEntries
    }

    /// Applies longest-match-first phrase-level polyphone correction.
    /// The returned string has the exact same Character count as `text`.
    public func apply(to text: String) -> String {
        guard !entries.isEmpty, text.count >= 2 else { return text }
        let chars = Array(text)
        let n = chars.count
        var output: [Character] = []
        output.reserveCapacity(n)

        var i = 0
        while i < n {
            var node = root
            var bestMatch: CompiledEntry?
            var j = i
            while j < n, let next = node.children[chars[j]] {
                node = next
                j += 1
                if let candidate = node.entry {
                    let prevOK = (i == 0) || !candidate.beforeExclude.contains(chars[i - 1])
                    let nextOK = (j >= n) || !candidate.afterExclude.contains(chars[j])
                    if prevOK && nextOK {
                        // Because j strictly increases, later matches are strictly longer (longest-match-first).
                        bestMatch = candidate
                    }
                }
            }

            if let match = bestMatch {
                output.append(contentsOf: match.replaceChars)
                i += match.wordChars.count
            } else {
                output.append(chars[i])
                i += 1
            }
        }
        return String(output)
    }

    /// Applies polyphone correction and returns a 1:1 spoken-character -> original-character offset map.
    public func applyWithOffsetMap(to text: String) -> (spoken: String, charOffsetMap: [Int]) {
        let spoken = apply(to: text)
        let map = Array(0..<spoken.count)
        return (spoken, map)
    }
}
