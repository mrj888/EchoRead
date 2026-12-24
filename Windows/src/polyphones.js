const fs = require('fs');
const path = require('path');

/**
 * 100% offline, zero-latency Chinese polyphone correction engine backed by the shared
 * `Sources/Resources/Dict/zh-polyphones.json` dictionary (macOS / iOS / iPadOS / Windows).
 *
 * Guarantees:
 * 1. Phrase-level matching only (2-4+ char phrases; single-char rules are rejected).
 * 2. Longest-match-first via an in-memory Trie (single O(n) pass, no secondary re-replacement).
 * 3. Exact equal-length homophone replacement (`word.length === replace.length`) so Spotlight
 *    character alignment stays 1:1 with the original displayed sentence.
 */

function resolveDictionaryPath() {
  const candidates = [];
  if (process.resourcesPath) {
    candidates.push(path.join(process.resourcesPath, 'Dict', 'zh-polyphones.json'));
  }
  candidates.push(path.join(__dirname, '..', '..', 'Sources', 'Resources', 'Dict', 'zh-polyphones.json'));
  candidates.push(path.join(__dirname, '..', 'Dict', 'zh-polyphones.json'));
  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  return null;
}

class ChinesePolyphoneEngine {
  constructor(entries = []) {
    this.root = { children: new Map(), entry: null };
    this.entries = [];

    for (const raw of entries) {
      const wordChars = Array.from(String(raw.word || ''));
      const replaceChars = Array.from(String(raw.replace || ''));
      // Enforce phrase-level (>= 2 chars) and strict 1:1 character length.
      if (wordChars.length < 2 || wordChars.length !== replaceChars.length) continue;

      const compiled = {
        word: raw.word,
        replace: raw.replace,
        pinyin: raw.pinyin || '',
        wordChars,
        replaceChars,
        beforeExclude: new Set(Array.from(String(raw.beforeExclude || ''))),
        afterExclude: new Set(Array.from(String(raw.afterExclude || '')))
      };
      this.entries.push(compiled);

      let node = this.root;
      for (const ch of wordChars) {
        let next = node.children.get(ch);
        if (!next) {
          next = { children: new Map(), entry: null };
          node.children.set(ch, next);
        }
        node = next;
      }
      node.entry = compiled;
    }
  }

  apply(text) {
    const str = String(text || '');
    if (this.entries.length === 0 || str.length < 2) return str;

    const chars = Array.from(str);
    const n = chars.length;
    const out = [];

    let i = 0;
    while (i < n) {
      let node = this.root;
      let bestMatch = null;
      let j = i;
      while (j < n && node.children.has(chars[j])) {
        node = node.children.get(chars[j]);
        j += 1;
        if (node.entry) {
          const prevOK = i === 0 || !node.entry.beforeExclude.has(chars[i - 1]);
          const nextOK = j >= n || !node.entry.afterExclude.has(chars[j]);
          if (prevOK && nextOK) {
            // Later matches are strictly longer -> longest-match-first.
            bestMatch = node.entry;
          }
        }
      }

      if (bestMatch) {
        out.push(...bestMatch.replaceChars);
        i += bestMatch.wordChars.length;
      } else {
        out.push(chars[i]);
        i += 1;
      }
    }
    return out.join('');
  }

  applyWithOffsetMap(text) {
    const spoken = this.apply(text);
    const chars = Array.from(spoken);
    const charOffsetMap = chars.map((_, idx) => idx);
    return { spoken, charOffsetMap };
  }
}

function loadSharedEngine() {
  const dictPath = resolveDictionaryPath();
  if (!dictPath) return new ChinesePolyphoneEngine([]);
  try {
    const parsed = JSON.parse(fs.readFileSync(dictPath, 'utf8'));
    return new ChinesePolyphoneEngine(Array.isArray(parsed.entries) ? parsed.entries : []);
  } catch {
    return new ChinesePolyphoneEngine([]);
  }
}

const shared = loadSharedEngine();

module.exports = {
  ChinesePolyphoneEngine,
  shared,
  resolveDictionaryPath,
  apply: (text) => shared.apply(text),
  applyWithOffsetMap: (text) => shared.applyWithOffsetMap(text)
};
