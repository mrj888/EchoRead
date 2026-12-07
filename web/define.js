// Public dictionary lookup. No account and no invented definitions.

let traditionalMap = null;

export async function lookupSelection(text) {
  const panel = document.querySelector("#dict-panel");
  const title = document.querySelector("#dict-title");
  const body = document.querySelector("#dict-body");
  const word = String(text || "").trim().replace(/\s+/g, "");
  panel.hidden = false;
  title.textContent = word ? `查词 · ${word}` : "查词";
  if (!word) {
    body.textContent = "请先选中一个词。";
    return;
  }
  if ([...word].length > 16) {
    body.textContent = "请选更短的词，一次不超过 16 个字。";
    return;
  }
  body.textContent = "正在查询…";
  try {
    const chinese = /[\u3400-\u9fff]/.test(word);
    const result = chinese ? await lookupChinese(word) : await lookupEnglish(word);
    body.textContent = result || `没有查到「${word}」。`;
  } catch {
    body.textContent = "网络不可用，没有查到释义。这里不会编造解释。";
  }
}

export function hideDefinition() {
  const panel = document.querySelector("#dict-panel");
  if (panel) panel.hidden = true;
}

async function lookupChinese(word) {
  const forms = [word];
  try {
    const traditional = await toTraditional(word);
    if (traditional && traditional !== word) forms.push(traditional);
  } catch {
    // The local character map is optional. The original form is still queried.
  }
  for (const form of forms) {
    const response = await fetch(`https://www.moedict.tw/raw/${encodeURIComponent(form)}`);
    if (response.status === 404) continue;
    if (!response.ok) throw new Error(String(response.status));
    const data = await response.json();
    const text = formatMoe(data);
    if (text) return text;
  }
  return "";
}

async function lookupEnglish(word) {
  const clean = word.toLowerCase().replace(/[^a-z'-]/g, "");
  if (!clean) return "";
  const response = await fetch(`https://en.wiktionary.org/api/rest_v1/page/definition/${encodeURIComponent(clean)}`);
  if (response.status === 404) return "";
  if (!response.ok) throw new Error(String(response.status));
  const data = await response.json();
  const lines = [];
  const entries = Array.isArray(data.en) ? data.en : [];
  for (const entry of entries.slice(0, 2)) {
    if (entry.partOfSpeech) lines.push(entry.partOfSpeech);
    for (const item of (entry.definitions || []).slice(0, 3)) {
      const text = stripHtml(item.definition || "");
      if (text) lines.push(text);
    }
  }
  return lines.join("\n");
}

function formatMoe(data) {
  const lines = [];
  if (data?.title) lines.push(data.title);
  for (const item of data?.heteronyms || []) {
    const sound = [item.bopomofo, item.pinyin].filter(Boolean).join(" ");
    if (sound) lines.push(sound);
    for (const def of (item.definitions || []).slice(0, 4)) {
      const kind = def.type ? `〔${def.type}〕` : "";
      if (def.def) lines.push(`${kind}${def.def}`);
    }
  }
  return lines.join("\n");
}

function stripHtml(html) {
  const doc = new DOMParser().parseFromString(html, "text/html");
  return (doc.body.textContent || "").replace(/\s+/g, " ").trim();
}

async function toTraditional(text) {
  const map = await loadTraditionalMap();
  return [...text].map((char) => map.get(char) || char).join("");
}

function loadTraditionalMap() {
  if (!traditionalMap) traditionalMap = fetchTraditionalMap();
  return traditionalMap;
}

async function fetchTraditionalMap() {
  const map = new Map();
  const response = await fetch("data/STCharacters.txt");
  if (!response.ok) return map;
  const text = await response.text();
  for (const line of text.split("\n")) {
    if (!line || line.startsWith("#")) continue;
    const [key, values] = line.split("\t");
    if (!key || !values) continue;
    map.set(key, values.split(" ")[0]);
  }
  return map;
}
