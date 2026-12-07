import { CloudSpeechError, CLOUD_VOICES, clearCredentials, cloudReady, cloudVoice, loadCredentials, saveCredentials, synthesizeCloud } from "./cloud-tts.js";
import { bindLibrary, touchLibrary } from "./sync.js";
import { EpubError, LIMIT_BYTES, openEpub, renderChapter } from "./epub.js";
import { bindSelection, bookStorageKey } from "./selection.js";

const FONT_KEY = "echoread-preview-font";
const THEME_KEY = "echoread-preview-theme";
const LEADING_KEY = "echoread-preview-leading";
const FACE_KEY = "echoread-preview-face";
const COLOR_KEY = "echoread-preview-mark-color";
const MARK_COLORS = ["amber", "rose", "moss", "sea"];
const RATE_KEY = "echoread-preview-rate";
const VOICE_KEY = "echoread-preview-voice";
const VOICE_BROWSER = "browser";
const RECENT_KEY = "echoread-preview-recent";
const NOVELTY_NAMES = new Set([
  "albert", "bahh", "bells", "boing", "bubbles", "cellos", "deranged", "eddy", "flo",
  "fred", "grandma", "grandpa", "hysterical", "jester", "junior", "kathy", "organ",
  "princess", "ralph", "reed", "rocko", "sandy", "shelley", "superstar", "trinoids",
  "whisper", "wobble", "zarvox",
]);
const PROGRESS_PREFIX = "echoread-preview-progress:";
const BOOKMARK_PREFIX = "echoread-preview-bookmarks:";
const FONT_MIN = 16;
const FONT_MAX = 28;

const SOURCE_LABEL = {
  nav: "目录来自 EPUB 3 导航",
  ncx: "目录来自 EPUB 2 NCX",
  spine: "没有导航目录，按章节顺序",
};

const fileInput = document.querySelector("#file");
const message = document.querySelector("#message");
const loading = document.querySelector("#loading");
const empty = document.querySelector("#empty");
const placeholder = document.querySelector("#toc-placeholder");
const bookTitle = document.querySelector("#book-title");
const bookAuthor = document.querySelector("#book-author");
const bookSource = document.querySelector("#book-source");
const fileName = document.querySelector("#file-name");
const toc = document.querySelector("#toc");
const tocToggle = document.querySelector("#toc-toggle");
const stage = document.querySelector("#stage");
const chapter = document.querySelector("#chapter");
const kicker = document.querySelector("#chapter-kicker");
const chapterTitle = document.querySelector("#chapter-title");
const prose = document.querySelector("#prose");
const toolbar = document.querySelector("#toolbar");
const prevButton = document.querySelector("#prev");
const nextButton = document.querySelector("#next");
const fontDown = document.querySelector("#font-down");
const fontUp = document.querySelector("#font-up");
const fontSize = document.querySelector("#font-size");
const themeButton = document.querySelector("#theme");
const speakButton = document.querySelector("#speak");
const pauseButton = document.querySelector("#pause");
const stopButton = document.querySelector("#stop");
const voiceSelect = document.querySelector("#voice");
const rateSelect = document.querySelector("#rate");
const speechStatus = document.querySelector("#speech-status");
const voiceHint = document.querySelector("#voice-hint");

const state = {
  book: null,
  fileLabel: "",
  index: 0,
  fragment: "",
  ready: false,
  blobs: [],
  speech: { token: 0, sentences: [], cursor: 0, status: "idle", auto: false },
  pendingProgress: null,
  holdProgress: false,
  searchHits: [],
  searchAt: -1,
  searchTruncated: false,
};

let speechTimer = 0;
let passageToken = 0;
let passageAbort = null;
let progressTimer = 0;
let audioCtx = null;
let chapterSource = null;
let passageSource = null;
let settleChapter = null;
let settlePassage = null;
let chapterBuffer = null;
let chapterOffset = 0;
let textCache = new Map();
let font = 19;
let markColor = "amber";
let selectionApi = {
  restore() {},
  reset() {},
  reposition() {},
};

init();

function init() {
  applyTheme(stored(THEME_KEY) === "night" ? "night" : "warm");
  const savedFont = Number(stored(FONT_KEY));
  applyFont(Number.isFinite(savedFont) && savedFont ? savedFont : 19);
  applyLeading(stored(LEADING_KEY) || "1.8");
  applyFace(stored(FACE_KEY) || "song");
  applyMarkColor(stored(COLOR_KEY) || "amber");
  const savedRate = stored(RATE_KEY);
  if (savedRate && [...rateSelect.options].some((option) => option.value === savedRate)) {
    rateSelect.value = savedRate;
  }
  fileInput.addEventListener("change", () => {
    const file = fileInput.files && fileInput.files[0];
    fileInput.value = "";
    if (file) void openFile(file);
  });
  prevButton.addEventListener("click", () => step(-1));
  nextButton.addEventListener("click", () => step(1));
  fontDown.addEventListener("click", () => applyFont(font - 1));
  fontUp.addEventListener("click", () => applyFont(font + 1));
  themeButton.addEventListener("click", () => {
    applyTheme(document.documentElement.dataset.theme === "night" ? "warm" : "night");
  });
  tocToggle.addEventListener("click", () => {
    document.body.classList.toggle("toc-open");
    syncTocToggle();
  });
  toc.addEventListener("click", onTocClick);
  prose.addEventListener("click", onProseClick);
  speakButton.addEventListener("click", () => {
    if (state.speech.status === "paused") resumeSpeech();
    else startSpeech();
  });
  pauseButton.addEventListener("click", pauseSpeech);
  stopButton.addEventListener("click", stopSpeech);
  rateSelect.addEventListener("change", () => store(RATE_KEY, rateSelect.value));
  voiceSelect.addEventListener("change", () => {
    store(VOICE_KEY, voiceSelect.value || VOICE_BROWSER);
    updateVoiceHint();
    updateSpeechButtons();
  });
  document.querySelector("#show-keys").addEventListener("click", toggleKeys);
  document.querySelector("#keys-save").addEventListener("click", saveKeys);
  document.querySelector("#keys-clear").addEventListener("click", clearKeys);
  document.querySelector("#add-bookmark").addEventListener("click", addBookmark);
  document.querySelector("#show-bookmarks").addEventListener("click", () => {
    togglePanel(document.querySelector("#bookmark-panel"), document.querySelector("#show-bookmarks"), () => renderBookmarks());
  });
  document.querySelector("#show-marks").addEventListener("click", () => {
    togglePanel(document.querySelector("#mark-panel"), document.querySelector("#show-marks"), renderMarkList);
  });
  document.querySelector("#show-search").addEventListener("click", () => {
    togglePanel(document.querySelector("#search-panel"), document.querySelector("#show-search"), () => {
      document.querySelector("#search-input").focus();
    });
  });
  document.querySelector("#leading").addEventListener("change", () => applyLeading(document.querySelector("#leading").value));
  document.querySelector("#face").addEventListener("change", () => applyFace(document.querySelector("#face").value));
  for (const button of document.querySelectorAll("[data-default-color]")) {
    button.addEventListener("click", () => applyMarkColor(button.dataset.defaultColor));
  }
  document.querySelector("#mark-list").addEventListener("click", onMarkClick);
  document.querySelector("#search-go").addEventListener("click", () => runSearch(0));
  document.querySelector("#search-next").addEventListener("click", () => stepSearch(1));
  document.querySelector("#search-prev").addEventListener("click", () => stepSearch(-1));
  document.querySelector("#search-input").addEventListener("keydown", (event) => {
    if (event.key === "Enter") runSearch(0);
  });
  document.querySelector("#bookmark-list").addEventListener("click", onBookmarkClick);
  stage.addEventListener("scroll", () => {
    updateReadingProgress();
    if (state.holdProgress) return;
    window.clearTimeout(progressTimer);
    progressTimer = window.setTimeout(saveProgress, 700);
  }, { passive: true });
  window.addEventListener("pagehide", saveProgress);
  document.addEventListener("keydown", onKeydown);
  window.addEventListener("pagehide", stopSpeech);
  bindDrop();
  if (canSpeak()) {
    const refreshVoices = () => fillVoices();
    window.speechSynthesis.addEventListener?.("voiceschanged", refreshVoices);
    window.speechSynthesis.onvoiceschanged = refreshVoices;
  }
  fillVoices();
  renderRecent();
  refreshControls();
  syncTocToggle();
  selectionApi = bindSelection({
    prose,
    stage,
    bookKey: () => state.bookKey || "",
    resource: () => state.book?.chapters[state.index]?.resource || "",
    speakPassage,
    speakFromHere,
    markColor: () => markColor,
    rememberColor: applyMarkColor,
    onMarksChange() {
      const panel = document.querySelector("#mark-panel");
      if (panel && !panel.hidden) renderMarkList();
    },
  });
  bindLibrary({
    onApplied() {
      renderRecent();
      if (!state.book) return;
      selectionApi.reload?.();
      renderBookmarks();
      if (!document.querySelector("#mark-panel").hidden) renderMarkList();
    },
  });
}

async function openFile(file) {
  stopSpeech();
  setMessage("");
  if (!/\.epub$/i.test(file.name)) {
    setMessage("请选择以 .epub 结尾的文件。这个试读不打开 PDF、Mobi、Kindle 或漫画包。");
    return;
  }
  if (file.size > LIMIT_BYTES) {
    setMessage("这本书超过网页试读的限制（文件或解压后 128 MB，或超过 10000 个文件）。");
    return;
  }
  empty.hidden = true;
  chapter.hidden = true;
  toolbar.hidden = true;
  loading.hidden = false;
  loading.textContent = `正在打开「${file.name}」…`;
  document.body.setAttribute("aria-busy", "true");
  try {
    await yieldToPaint();
    const buffer = await file.arrayBuffer();
    const book = await openEpub(buffer);
    const key = await bookStorageKey(buffer, book);
    adoptBook(book, file.name, key);
  } catch (error) {
    clearBook();
    setMessage(error instanceof EpubError ? error.message : "打开这本书时出错了。可以换一本未加密的 EPUB 再试。");
  } finally {
    loading.hidden = true;
    document.body.removeAttribute("aria-busy");
  }
}

function adoptBook(book, label, key) {
  clearBlobs();
  state.book = book;
  state.bookKey = key || "";
  state.fileLabel = label;
  state.index = 0;
  state.fragment = "";
  state.ready = false;
  state.holdProgress = true;
  state.pendingProgress = readJSON(PROGRESS_PREFIX + (key || ""));
  state.searchHits = [];
  state.searchAt = -1;
  textCache = new Map();
  document.title = `${displayTitle(book, label)} · 阅声试读`;
  bookTitle.textContent = displayTitle(book, label);
  bookAuthor.hidden = !book.creator;
  bookAuthor.textContent = book.creator;
  bookSource.textContent = SOURCE_LABEL[book.navigationSource] || SOURCE_LABEL.spine;
  fileName.textContent = label;
  placeholder.hidden = true;
  paintToc(book);
  document.body.classList.remove("toc-open");
  syncTocToggle();
  const progress = state.pendingProgress;
  let index = 0;
  if (progress) {
    const found = book.chapters.findIndex((chapter) => chapter.resource === progress.resource);
    index = found >= 0 ? found : 0;
    if (found < 0) state.pendingProgress = null;
  }
  showChapter(index, "", { force: true });
  toolbar.hidden = false;
  rememberBook(book, label, key);
  renderBookmarks();
}

function clearBook() {
  stopSpeech();
  clearBlobs();
  state.book = null;
  state.bookKey = "";
  state.pendingProgress = null;
  state.holdProgress = false;
  state.searchHits = [];
  state.searchAt = -1;
  textCache = new Map();
  state.ready = false;
  selectionApi.reset();
  state.index = 0;
  state.fragment = "";
  toc.replaceChildren();
  prose.replaceChildren();
  bookTitle.textContent = "";
  bookAuthor.textContent = "";
  bookAuthor.hidden = true;
  bookSource.textContent = "";
  fileName.textContent = "";
  placeholder.hidden = false;
  chapter.hidden = true;
  toolbar.hidden = true;
  empty.hidden = false;
  document.title = "阅声 · 网页试读";
  refreshControls();
}

function paintToc(book) {
  toc.replaceChildren();
  const authored = book.toc.length
    ? book.toc
    : book.chapters.map((item) => ({ title: item.title, resource: item.resource, fragment: "", depth: 0 }));
  for (const item of authored) toc.append(tocButton(item));
  if (!book.toc.length) return;
  const covered = new Set(book.toc.map((item) => item.resource));
  const extras = [];
  for (const item of book.chapters) {
    if (covered.has(item.resource)) continue;
    covered.add(item.resource);
    extras.push(item);
  }
  if (!extras.length) return;
  const note = document.createElement("p");
  note.className = "toc-note";
  note.textContent = "目录未列出的章节";
  toc.append(note);
  for (const item of extras) {
    toc.append(tocButton({ title: item.title, resource: item.resource, fragment: "", depth: 0 }));
  }
}

function tocButton(item) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "toc-item";
  button.textContent = item.title;
  button.title = item.title;
  button.dataset.resource = item.resource;
  button.dataset.fragment = item.fragment || "";
  button.style.paddingLeft = `${0.75 + Math.min(item.depth || 0, 8) * 1.05}rem`;
  return button;
}

function showChapter(index, fragment, options = {}) {
  if (!state.book) return;
  if (index < 0 || index >= state.book.chapters.length) return;
  const same = state.ready && state.index === index && !options.force;
  state.index = index;
  state.fragment = fragment || "";
  if (!same) {
    if (!options.keepSpeech) stopSpeech();
    paintChapter();
    if (!state.holdProgress) saveProgress();
  }
  window.requestAnimationFrame(() => revealFragment(state.fragment));
  markToc();
  refreshControls();
}

function paintChapter() {
  const current = state.book.chapters[state.index];
  clearBlobs();
  kicker.textContent = `第 ${state.index + 1} / ${state.book.chapters.length} 节`;
  chapterTitle.textContent = current.title;
  prose.replaceChildren();
  try {
    const rendered = renderChapter(state.book, current.resource);
    state.blobs = rendered.blobs;
    prose.append(rendered.fragment);
    const first = prose.firstElementChild;
    if (first && /^H[1-3]$/.test(first.tagName) && !first.id && !first.querySelector("[id], a") && sameText(first.textContent, current.title)) {
      first.remove();
    }
  } catch (error) {
    const paragraph = document.createElement("p");
    paragraph.textContent = error instanceof EpubError ? error.message : "这一节无法显示。";
    prose.append(paragraph);
  }
  chapter.hidden = false;
  empty.hidden = true;
  state.ready = true;
  stage.scrollTop = 0;
  selectionApi.restore();
  const pending = state.pendingProgress;
  state.pendingProgress = null;
  const searchJob = state.afterSearch;
  state.afterSearch = null;
  if (pending || searchJob) {
    window.requestAnimationFrame(() => {
      if (pending && pending.resource === current.resource) applySavedPosition(pending);
      if (searchJob) searchJob();
      state.holdProgress = false;
    });
  } else {
    state.holdProgress = false;
  }
}

function revealFragment(fragment) {
  if (!fragment) return;
  const target = findFragment(prose, fragment);
  if (!target) {
    stage.scrollTop = 0;
    return;
  }
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  target.scrollIntoView({ block: "start", behavior: reduce ? "auto" : "smooth" });
}

function findFragment(root, fragment) {
  const nodes = root.querySelectorAll("[id],[name]");
  for (const node of nodes) {
    if (node.id === fragment || node.getAttribute("name") === fragment) return node;
  }
  return null;
}

function markToc() {
  const current = state.book?.chapters[state.index];
  const buttons = [...toc.querySelectorAll(".toc-item")];
  for (const button of buttons) button.removeAttribute("aria-current");
  if (!current) return;
  const fragment = state.fragment || "";
  const match = buttons.find((button) => button.dataset.resource === current.resource && (button.dataset.fragment || "") === fragment)
    || buttons.find((button) => button.dataset.resource === current.resource && !(button.dataset.fragment))
    || buttons.find((button) => button.dataset.resource === current.resource);
  if (!match) return;
  match.setAttribute("aria-current", "true");
  match.scrollIntoView({ block: "nearest" });
}

function step(delta) {
  if (!state.book) return;
  showChapter(state.index + delta, "");
}

function onTocClick(event) {
  const button = event.target.closest(".toc-item");
  if (!button || !state.book) return;
  const index = state.book.chapters.findIndex((item) => item.resource === button.dataset.resource);
  if (index < 0) return;
  showChapter(index, button.dataset.fragment || "");
  if (window.matchMedia("(max-width: 860px)").matches) {
    document.body.classList.remove("toc-open");
    syncTocToggle();
  }
}

function onProseClick(event) {
  const anchor = event.target.closest("a");
  if (!anchor || !prose.contains(anchor) || !state.book) return;
  const resource = anchor.dataset.resource;
  if (!resource) return;
  event.preventDefault();
  const index = state.book.chapters.findIndex((item) => item.resource === resource);
  if (index >= 0) showChapter(index, anchor.dataset.fragment || "");
}

function refreshControls() {
  const total = state.book ? state.book.chapters.length : 0;
  prevButton.disabled = !state.book || state.index <= 0;
  nextButton.disabled = !state.book || state.index >= total - 1;
  fontDown.disabled = font <= FONT_MIN;
  fontUp.disabled = font >= FONT_MAX;
  updateSpeechButtons();
  updateReadingProgress();
  if (state.book && state.speech.status === "idle" && !chapterText()) {
    speechStatus.textContent = "这一节没有可以朗读的文字。";
  }
}

function chapterText() {
  return (prose.innerText || "").replace(/\u00a0/g, " ").trim();
}

function startSpeech(options = {}) {
  const cloud = cloudVoice(voiceSelect.value);
  if (cloud && !cloudReady(cloud.id)) {
    voiceHint.hidden = false;
    voiceHint.textContent = `${cloud.label}还不能用。请在「语音密钥」里填写对应的密钥。系统人声不需要密钥。`;
    return;
  }
  if (!cloud && !canSpeak()) {
    voiceHint.hidden = false;
    voiceHint.textContent = "这个浏览器没有朗读接口。";
    return;
  }
  prepareAudio();
  let sentences = speechChunks(chapterString());
  if (Number.isFinite(options.fromOffset)) {
    const located = speechFromOffset(sentences, options.fromOffset);
    if (!located) {
      speechStatus.textContent = "选区对不上这一节的正文，没有从这里接着读。";
      return;
    }
    sentences = located;
  }
  window.clearTimeout(speechTimer);
  haltPassage();
  state.speech.token += 1;
  state.speech.auto = true;
  state.speech.sentences = sentences;
  state.speech.cursor = 0;
  state.speech.status = "playing";
  state.speech.session = crypto.randomUUID();
  const token = state.speech.token;
  stopChapterAudio();
  if (canSpeak()) window.speechSynthesis.cancel();
  clearSpeakHighlight();
  updateSpeechButtons();
  if (!sentences.length) {
    if (options.continue) finishChapter(token, options.hops || 0);
    else {
      state.speech.status = "idle";
      state.speech.auto = false;
      updateSpeechButtons();
    }
    return;
  }
  speechTimer = window.setTimeout(() => pump(token), 40);
}

function pauseSpeech() {
  if (state.speech.status !== "playing") return;
  window.clearTimeout(speechTimer);
  state.speech.status = "paused";
  if (canSpeak()) window.speechSynthesis.cancel();
  if (chapterSource && settleChapter) settleChapter("pause");
  else state.speech.abort?.abort();
  speechStatus.textContent = "已暂停。";
  updateSpeechButtons();
}

function resumeSpeech() {
  if (state.speech.status !== "paused") return;
  haltPassage();
  const cloud = cloudVoice(voiceSelect.value);
  if (cloud) {
    if (!cloudReady(cloud.id)) return;
  } else if (!canSpeak()) return;
  prepareAudio();
  state.speech.status = "playing";
  updateSpeechButtons();
  speechStatus.textContent = "继续朗读。";
  if (cloud && chapterBuffer) {
    void runChapterBuffer(state.speech.token);
    return;
  }
  const token = state.speech.token;
  speechTimer = window.setTimeout(() => pump(token), 40);
}

function stopSpeech() {
  window.clearTimeout(speechTimer);
  haltPassage();
  state.speech.token += 1;
  state.speech.auto = false;
  state.speech.status = "idle";
  state.speech.cursor = 0;
  state.speech.sentences = [];
  clearSpeakHighlight();
  stopChapterAudio();
  if (canSpeak()) window.speechSynthesis.cancel();
  speechStatus.textContent = "";
  updateSpeechButtons();
}

function pump(token) {
  const speech = state.speech;
  if (token !== speech.token || speech.status !== "playing") return;
  if (cloudVoice(voiceSelect.value)) {
    void pumpCloud(token);
    return;
  }
  if (speech.cursor >= speech.sentences.length) {
    finishChapter(token);
    return;
  }
  const piece = speech.sentences[speech.cursor];
  const text = piece.text;
  highlightSpoken(piece.start, piece.end);
  const utterance = new SpeechSynthesisUtterance(text);
  const voice = selectedVoice();
  utterance.lang = voice?.lang || "zh-CN";
  utterance.rate = currentRate();
  if (voice) {
    try { utterance.voice = voice; } catch { /* lang still names the voice */ }
  }
  utterance.onend = () => {
    if (token !== speech.token || speech.status !== "playing") return;
    speech.cursor += 1;
    pump(token);
  };
  utterance.onerror = (event) => {
    if (token !== speech.token || speech.status !== "playing") return;
    const reason = event.error || "";
    if (reason === "interrupted" || reason === "canceled" || reason === "cancelled") return;
    speech.status = "idle";
    speechStatus.textContent = "浏览器没有读出这一节。可以换 Safari，或检查系统里的中文语音。";
    updateSpeechButtons();
  };
  speechStatus.textContent = `正在朗读：${text}`;
  window.speechSynthesis.speak(utterance);
}

async function pumpCloud(token) {
  const speech = state.speech;
  if (token !== speech.token || speech.status !== "playing") return;
  if (speech.cursor >= speech.sentences.length) {
    finishChapter(token);
    return;
  }
  const piece = speech.sentences[speech.cursor];
  highlightSpoken(piece.start, piece.end);
  speechStatus.textContent = `正在朗读：${piece.text}`;
  const ctrl = new AbortController();
  speech.abort = ctrl;
  try {
    const result = await synthesizeCloud({
      voiceId: voiceSelect.value,
      text: piece.text,
      rate: currentRate(),
      signal: ctrl.signal,
      sessionId: speech.session,
    });
    if (token !== speech.token || speech.status !== "playing") return;
    showCloudNote(result.note);
    chapterBuffer = await decodeAudio(result.blob);
    chapterOffset = 0;
  } catch (error) {
    if (error.name === "AbortError" || token !== speech.token || speech.status !== "playing") return;
    failCloud(error);
    return;
  }
  await runChapterBuffer(token);
}

async function runChapterBuffer(token) {
  const speech = state.speech;
  if (token !== speech.token || speech.status !== "playing" || !chapterBuffer) return;
  const outcome = await playDecoded(chapterBuffer, chapterOffset, "chapter");
  if (token !== speech.token) return;
  if (outcome.reason === "pause") {
    chapterOffset = outcome.offset;
    return;
  }
  if (outcome.reason === "error" && speech.status === "playing") {
    failCloud(new CloudSpeechError("这一句的音频没有播出来。"));
    return;
  }
  chapterBuffer = null;
  chapterOffset = 0;
  if (outcome.reason !== "end" || speech.status !== "playing") return;
  speech.cursor += 1;
  void pumpCloud(token);
}

function updateSpeechButtons() {
  const status = state.speech.status;
  const hasText = Boolean(state.book && chapterText());
  const cloud = cloudVoice(voiceSelect.value);
  const engineOk = cloud ? cloudReady(cloud.id) : canSpeak();
  speakButton.disabled = !hasText || status === "playing" || !engineOk;
  speakButton.textContent = status === "paused" ? "继续" : "朗读";
  pauseButton.disabled = status !== "playing";
  stopButton.disabled = status === "idle";
}

function speechChunks(text) {
  const source = String(text || "").replace(/\u00a0/g, " ").replace(/\r/g, "");
  const chunks = [];
  let start = 0;
  const flush = (end) => {
    const piece = source.slice(start, end).replace(/\s+/g, " ").trim();
    if (piece) chunks.push({ text: piece, start, end });
    start = end;
  };
  for (let index = 0; index < source.length; index += 1) {
    const character = source[index];
    const sentenceEnd = "。！？!?；;\n".includes(character);
    const length = index + 1 - start;
    const softBreak = length >= 80 && "，、,：:".includes(character);
    if (sentenceEnd || softBreak || length >= 120) flush(index + 1);
  }
  if (start < source.length) flush(source.length);
  return chunks;
}

function finishChapter(token, hops = 0) {
  clearSpeakHighlight();
  if (token !== state.speech.token || !state.speech.auto || !state.book) {
    state.speech.status = "idle";
    state.speech.auto = false;
    speechStatus.textContent = "这一节读完了。";
    updateSpeechButtons();
    return;
  }
  if (hops > state.book.chapters.length || state.index + 1 >= state.book.chapters.length) {
    state.speech.status = "idle";
    state.speech.auto = false;
    speechStatus.textContent = "全书读完了。";
    updateSpeechButtons();
    return;
  }
  speechStatus.textContent = "继续下一节。";
  showChapter(state.index + 1, "", { keepSpeech: true });
  startSpeech({ continue: true, hops: hops + 1 });
}

function speakFromHere() {
  const offset = selectionTextOffset();
  if (offset == null) {
    speechStatus.textContent = "选区对不上这一节的正文，没有从这里接着读。";
    return;
  }
  startSpeech({ fromOffset: offset });
}

function selectionTextOffset() {
  const selection = document.getSelection();
  if (!selection || selection.rangeCount === 0 || selection.isCollapsed) return null;
  const range = selection.getRangeAt(0);
  if (!prose.contains(range.startContainer)) return null;
  let probe;
  try {
    probe = document.createRange();
    probe.selectNodeContents(prose);
    probe.setEnd(range.startContainer, range.startOffset);
  } catch {
    return null;
  }
  let count = 0;
  const walker = document.createTreeWalker(prose, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const node = walker.currentNode;
    if (!probe.intersectsNode(node)) continue;
    if (probe.endContainer === node) return count + probe.endOffset;
    count += node.nodeValue.length;
  }
  return count;
}

function speechFromOffset(sentences, offset) {
  const index = sentences.findIndex((piece) => offset < piece.end);
  if (index < 0) return null;
  const tail = sentences.slice(index);
  const piece = tail[0];
  if (offset <= piece.start) return tail;
  const spoken = chapterString().slice(offset, piece.end).replace(/\s+/g, " ").trim();
  if (!spoken) return tail.length > 1 ? tail.slice(1) : null;
  tail[0] = { text: spoken, start: offset, end: piece.end };
  return tail;
}

function speakPassage(text) {
  const cloud = cloudVoice(voiceSelect.value);
  if (cloud && !cloudReady(cloud.id)) {
    voiceHint.hidden = false;
    voiceHint.textContent = `${cloud.label}还不能用。请在「语音密钥」里填写对应的密钥。系统人声不需要密钥。`;
    return;
  }
  if (!cloud && !canSpeak()) {
    voiceHint.hidden = false;
    voiceHint.textContent = "这个浏览器没有朗读接口。";
    return;
  }
  const sentences = speechChunks(text);
  if (!sentences.length) return;
  prepareAudio();
  if (state.speech.status === "playing") pauseSpeech();
  else if (canSpeak()) window.speechSynthesis.cancel();
  clearSpeakHighlight();
  if (cloud) {
    void speakCloudPassage(sentences);
    return;
  }
  haltPassage();
  const token = passageToken;
  let cursor = 0;
  const step = () => {
    if (token !== passageToken) return;
    if (cursor >= sentences.length) {
      speechStatus.textContent = "选区读完了。";
      return;
    }
    const utterance = new SpeechSynthesisUtterance(sentences[cursor].text);
    const voice = selectedVoice();
    utterance.lang = voice?.lang || "zh-CN";
    utterance.rate = currentRate();
    if (voice) {
      try { utterance.voice = voice; } catch { /* keep the language */ }
    }
    utterance.onend = () => {
      if (token !== passageToken) return;
      cursor += 1;
      step();
    };
    utterance.onerror = (event) => {
      const reason = event.error || "";
      if (reason === "interrupted" || reason === "canceled" || reason === "cancelled") return;
      if (token !== passageToken) return;
      speechStatus.textContent = "浏览器没有读出选区。";
    };
    speechStatus.textContent = `正在朗读选区：${sentences[cursor].text}`;
    window.speechSynthesis.speak(utterance);
  };
  window.setTimeout(step, 40);
}

async function speakCloudPassage(sentences) {
  haltPassage();
  const token = passageToken;
  const session = crypto.randomUUID();
  for (let cursor = 0; cursor < sentences.length; cursor += 1) {
    if (token !== passageToken) return;
    const text = sentences[cursor].text;
    speechStatus.textContent = `正在朗读选区：${text}`;
    const ctrl = new AbortController();
    passageAbort = ctrl;
    try {
      const result = await synthesizeCloud({
        voiceId: voiceSelect.value,
        text,
        rate: currentRate(),
        signal: ctrl.signal,
        sessionId: session,
      });
      if (token !== passageToken) return;
      showCloudNote(result.note);
      const buffer = await decodeAudio(result.blob);
      const outcome = await playDecoded(buffer, 0, "passage");
      if (token !== passageToken || outcome.reason !== "end") return;
    } catch (error) {
      if (error.name === "AbortError" || token !== passageToken) return;
      speechStatus.textContent = error instanceof CloudSpeechError ? error.message : "官方语音服务没有读出选区。";
      return;
    }
  }
  if (token === passageToken) speechStatus.textContent = "选区读完了。";
}

function fillVoices() {
  const voices = canSpeak() ? window.speechSynthesis.getVoices() : [];
  const saved = stored(VOICE_KEY);
  const novelty = voices.filter(isNoveltyVoice).sort(compareOtherVoices);
  const readable = voices.filter((voice) => !isNoveltyVoice(voice));
  const chinese = readable.filter(isChineseVoice).sort(compareChineseVoices);
  const others = readable.filter((voice) => !isChineseVoice(voice)).sort(compareOtherVoices);
  const chosen = resolveVoiceChoice(voices, chinese, saved);
  voiceSelect.replaceChildren();
  voiceSelect.append(cloudGroup());
  if (voices.length) {
    if (chinese.length) voiceSelect.append(voiceGroup("中文", chinese));
    if (others.length) voiceSelect.append(voiceGroup("其他语言", others));
    const browserDefault = document.createElement("option");
    browserDefault.value = "";
    browserDefault.textContent = "浏览器默认";
    voiceSelect.append(browserDefault);
    if (novelty.length) voiceSelect.append(voiceGroup("趣味人声", novelty));
  } else {
    const waiting = document.createElement("option");
    waiting.value = "";
    waiting.textContent = canSpeak() ? "正在读取这台设备上的语音…" : "这台设备没有系统朗读";
    voiceSelect.append(waiting);
  }
  voiceSelect.disabled = false;
  if ([...voiceSelect.options].some((option) => option.value === chosen)) voiceSelect.value = chosen;
  updateVoiceHint();
  updateSpeechButtons();
}

function cloudGroup() {
  const group = document.createElement("optgroup");
  group.label = "专业人声";
  for (const voice of CLOUD_VOICES) {
    const option = document.createElement("option");
    const ready = cloudReady(voice.id);
    option.value = voice.id;
    option.disabled = !ready;
    option.textContent = ready ? voice.label : `${voice.label}（需要密钥）`;
    option.title = voice.note;
    group.append(option);
  }
  return group;
}

function resolveVoiceChoice(voices, chinese, saved) {
  if (saved && cloudVoice(saved)) return saved;
  if (saved && saved !== VOICE_BROWSER && voices.some((voice) => voiceId(voice) === saved)) return saved;
  if (saved === VOICE_BROWSER) return "";
  return chinese.length ? voiceId(chinese[0]) : "";
}

function isNoveltyVoice(voice) {
  const blob = `${voice.name || ""} ${voice.voiceURI || ""}`.toLowerCase();
  if (blob.includes("eloquence") || blob.includes("bad news") || blob.includes("good news")) return true;
  const tokens = blob.split(/[^a-z0-9]+/).filter(Boolean);
  return tokens.some((token) => NOVELTY_NAMES.has(token));
}

function selectedVoice() {
  if (!canSpeak() || !voiceSelect.value) return null;
  return window.speechSynthesis.getVoices().find((voice) => voiceId(voice) === voiceSelect.value) || null;
}

function voiceId(voice) {
  return voice.voiceURI || `${voice.lang}::${voice.name}`;
}

function isChineseVoice(voice) {
  const lang = normalizeLang(voice.lang);
  return lang === "zh" || lang.startsWith("zh-") || /chinese|中文|普通话|粤语|国语/.test(voice.name || "");
}

function compareChineseVoices(left, right) {
  const quality = qualityRank(right) - qualityRank(left);
  if (quality) return quality;
  const locale = localeGroup(left) - localeGroup(right);
  if (locale) return locale;
  if (left.localService !== right.localService) return left.localService ? -1 : 1;
  return left.name.localeCompare(right.name, "zh");
}

function compareOtherVoices(left, right) {
  const language = languageLabel(left.lang).localeCompare(languageLabel(right.lang), "zh");
  if (language) return language;
  return left.name.localeCompare(right.name, "zh");
}

function qualityRank(voice) {
  const blob = `${voice.name || ""} ${voice.voiceURI || ""}`.toLowerCase();
  return /premium|enhanced|neural|natural|wavenet|studio|高质量|增强|精品/.test(blob) ? 1 : 0;
}

function localeGroup(voice) {
  const lang = normalizeLang(voice.lang);
  if (lang.startsWith("zh-cn") || lang === "zh-hans") return 0;
  if (lang.startsWith("zh-tw") || lang === "zh-hant") return 1;
  if (lang.startsWith("zh-hk")) return 2;
  return 3;
}

function languageLabel(lang) {
  const key = normalizeLang(lang);
  const known = {
    "zh-cn": "普通话（中国）",
    "zh-hans": "简体中文",
    "zh-tw": "国语（台湾）",
    "zh-hk": "粤语（香港）",
    "zh-hant": "繁体中文",
    zh: "中文",
  };
  if (known[key]) return known[key];
  try {
    const name = new Intl.DisplayNames(["zh-CN"], { type: "language" }).of(key);
    if (name && name.toLowerCase() !== key) return name;
  } catch {
    // The language code is still readable.
  }
  return key || "未知语言";
}

function normalizeLang(lang) {
  return String(lang || "").toLowerCase().replaceAll("_", "-");
}

function voiceGroup(label, voices) {
  const group = document.createElement("optgroup");
  group.label = label;
  for (const voice of voices) {
    const option = document.createElement("option");
    option.value = voiceId(voice);
    const where = voice.localService ? "" : " · 在线";
    option.textContent = `${voice.name} · ${languageLabel(voice.lang)}${where}`;
    group.append(option);
  }
  return group;
}

function updateVoiceHint() {
  const cloud = cloudVoice(voiceSelect.value);
  if (cloud && !cloudReady(cloud.id)) {
    voiceHint.hidden = false;
    voiceHint.textContent = `${cloud.label}还不能用。请在「语音密钥」里填写对应的密钥。系统人声不需要密钥。`;
    return;
  }
  if (cloud) {
    voiceHint.hidden = false;
    voiceHint.textContent = cloud.note;
    return;
  }
  if (!canSpeak()) {
    voiceHint.hidden = false;
    voiceHint.textContent = "这个浏览器没有朗读接口。";
    return;
  }
  const voices = window.speechSynthesis.getVoices();
  if (!voices.length) {
    voiceHint.hidden = true;
    return;
  }
  const readableChinese = voices.some((voice) => isChineseVoice(voice) && !isNoveltyVoice(voice));
  if (readableChinese) {
    voiceHint.hidden = true;
    return;
  }
  voiceHint.hidden = false;
  voiceHint.textContent = voices.some((voice) => isChineseVoice(voice) && isNoveltyVoice(voice))
    ? "「中文」里还没有美嘉、婷婷这类语音。Eddy、Flo 等在列表底部的「趣味人声」。"
    : "这台设备上没有中文语音。列表里是浏览器目前能用的其他人声。";
}

function canSpeak() {
  return "speechSynthesis" in window && typeof SpeechSynthesisUtterance === "function";
}

function onKeydown(event) {
  if (event.key === "Escape") {
    closeToolPanels();
    return;
  }
  if (event.altKey || event.metaKey || event.ctrlKey) return;
  const tag = document.activeElement?.tagName;
  if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA") return;
  if (event.shiftKey) return;
  const selected = document.getSelection();
  if (selected && !selected.isCollapsed && selected.anchorNode && prose.contains(selected.anchorNode)) return;
  if (event.key === "ArrowLeft") {
    event.preventDefault();
    step(-1);
  } else if (event.key === "ArrowRight") {
    event.preventDefault();
    step(1);
  }
}

function bindDrop() {
  let depth = 0;
  window.addEventListener("dragenter", (event) => {
    if (!event.dataTransfer) return;
    event.preventDefault();
    depth += 1;
    document.body.classList.add("dragover");
  });
  window.addEventListener("dragover", (event) => event.preventDefault());
  window.addEventListener("dragleave", () => {
    depth = Math.max(0, depth - 1);
    if (!depth) document.body.classList.remove("dragover");
  });
  window.addEventListener("drop", (event) => {
    event.preventDefault();
    depth = 0;
    document.body.classList.remove("dragover");
    const files = [...(event.dataTransfer?.files || [])];
    const file = files.find((item) => /\.epub$/i.test(item.name)) || files[0];
    if (file) void openFile(file);
  });
}

function applyLeading(value) {
  const leading = ["1.6", "1.8", "2"].includes(value) ? value : "1.8";
  document.documentElement.style.setProperty("--read-leading", leading);
  const select = document.querySelector("#leading");
  if (select) select.value = leading;
  store(LEADING_KEY, leading);
}

function applyFace(value) {
  const face = value === "hei" ? "hei" : "song";
  if (face === "hei") document.documentElement.dataset.face = "hei";
  else delete document.documentElement.dataset.face;
  const select = document.querySelector("#face");
  if (select) select.value = face;
  store(FACE_KEY, face);
}

function applyMarkColor(color) {
  markColor = MARK_COLORS.includes(color) ? color : "amber";
  store(COLOR_KEY, markColor);
  for (const button of document.querySelectorAll("[data-default-color]")) {
    button.setAttribute("aria-pressed", button.dataset.defaultColor === markColor ? "true" : "false");
  }
}

function chapterRatio() {
  const max = stage.scrollHeight - stage.clientHeight;
  if (max <= 1) {
    const last = state.book && state.index >= state.book.chapters.length - 1;
    return last ? 1 : 0;
  }
  return Math.min(1, Math.max(0, stage.scrollTop / max));
}

function updateReadingProgress() {
  const label = document.querySelector("#progress-label");
  const bar = document.querySelector("#progress-bar");
  if (!label || !bar) return;
  if (!state.book) {
    label.textContent = "";
    bar.style.width = "0%";
    return;
  }
  const total = state.book.chapters.length || 1;
  const whole = Math.min(1, Math.max(0, (state.index + chapterRatio()) / total));
  const percent = Math.round(whole * 100);
  label.textContent = `第 ${state.index + 1} / ${total} 节 · 全书 ${percent}%`;
  bar.style.width = `${percent}%`;
}

function renderMarkList(note = "") {
  const list = document.querySelector("#mark-list");
  const status = document.querySelector("#mark-status");
  if (!list || !status) return;
  status.textContent = typeof note === "string" ? note : "";
  list.replaceChildren();
  const marks = selectionApi.list ? selectionApi.list() : [];
  if (!marks.length) {
    const emptyNote = document.createElement("p");
    emptyNote.className = "bookmark-empty";
    emptyNote.textContent = "还没有划线。选中正文后可以划线或写备注。";
    list.append(emptyNote);
    return;
  }
  const order = new Map((state.book?.chapters || []).map((chapter, index) => [chapter.resource, index]));
  const sorted = [...marks].sort((left, right) => {
    const chapter = (order.get(left.resource) ?? 999) - (order.get(right.resource) ?? 999);
    if (chapter) return chapter;
    return (left.utf16Offset || 0) - (right.utf16Offset || 0);
  });
  for (const mark of sorted) {
    const row = document.createElement("div");
    row.className = "bookmark-item";
    const jump = document.createElement("button");
    jump.type = "button";
    jump.className = "jump";
    jump.dataset.mark = mark.id;
    jump.dataset.action = "open";
    const dot = document.createElement("span");
    dot.className = "dot";
    dot.dataset.kind = mark.kind === "underline" ? "underline" : "highlight";
    if (mark.kind !== "underline") dot.dataset.color = mark.color || "amber";
    const text = document.createElement("span");
    const excerpt = String(mark.quote || "").replace(/\s+/g, " ").trim().slice(0, 36);
    text.textContent = `${chapterTitleFor(mark.resource)} · ${excerpt || "这一处"}`;
    if (mark.note) {
      const noted = document.createElement("span");
      noted.className = "mark-note";
      noted.textContent = String(mark.note).replace(/\s+/g, " ").trim().slice(0, 80);
      text.append(noted);
    }
    jump.append(dot, text);
    const remove = document.createElement("button");
    remove.type = "button";
    remove.dataset.mark = mark.id;
    remove.dataset.action = "remove";
    remove.textContent = "删除";
    row.append(jump, remove);
    list.append(row);
  }
}

function chapterTitleFor(resource) {
  return state.book?.chapters.find((chapter) => chapter.resource === resource)?.title || "这一节";
}

function onMarkClick(event) {
  const button = event.target.closest("[data-mark]");
  if (!button || !state.book) return;
  const id = button.dataset.mark;
  const mark = selectionApi.list().find((item) => item.id === id);
  if (button.dataset.action === "remove") {
    selectionApi.forget(id);
    renderMarkList("已去掉这处划线。");
    return;
  }
  if (!mark) {
    renderMarkList("这处划线已经不在了。");
    return;
  }
  const index = state.book.chapters.findIndex((chapter) => chapter.resource === mark.resource);
  if (index < 0) {
    document.querySelector("#mark-status").textContent = "这一处所在的章节已经不在书里。";
    return;
  }
  const reveal = () => {
    const target = prose.querySelector(`mark.user-mark[data-mark-id="${cssEscape(id)}"]`);
    if (target) {
      target.scrollIntoView({ block: "center" });
      document.querySelector("#mark-status").textContent = "已回到这一处。";
      return;
    }
    if (!scrollToQuote(mark.quote)) document.querySelector("#mark-status").textContent = "没有在这一节里找到这处划线。";
  };
  if (index === state.index && state.ready) reveal();
  else {
    state.afterSearch = reveal;
    showChapter(index, "");
  }
}

function cssEscape(value) {
  if (window.CSS?.escape) return window.CSS.escape(value);
  return String(value).replace(/[^a-zA-Z0-9_-]/g, "\\$&");
}

function applyFont(size) {
  font = Math.min(FONT_MAX, Math.max(FONT_MIN, size));
  document.documentElement.style.setProperty("--read-size", `${font}px`);
  fontSize.textContent = String(font);
  store(FONT_KEY, String(font));
  refreshControls();
}

function applyTheme(theme) {
  if (theme === "night") document.documentElement.dataset.theme = "night";
  else delete document.documentElement.dataset.theme;
  const night = theme === "night";
  themeButton.textContent = night ? "夜间" : "暖白";
  themeButton.setAttribute("aria-pressed", night ? "true" : "false");
  store(THEME_KEY, night ? "night" : "warm");
}

function syncTocToggle() {
  tocToggle.setAttribute("aria-expanded", document.body.classList.contains("toc-open") ? "true" : "false");
}

function sameText(left, right) {
  const flatten = (value) => String(value || "").split(/\s+/).filter(Boolean).join(" ");
  return flatten(left) === flatten(right);
}

function rememberBook(book, label, key) {
  if (!key) return;
  const title = displayTitle(book, label);
  const items = readRecent().filter((item) => item.key !== key);
  items.unshift({
    key,
    title,
    author: book.creator || "",
    file: label || "",
    at: Date.now(),
  });
  writeJSON(RECENT_KEY, items.slice(0, 6));
  renderRecent();
}

function readRecent() {
  const stored = readJSON(RECENT_KEY);
  return Array.isArray(stored) ? stored.filter((item) => item && item.title) : [];
}

function renderRecent() {
  const host = document.querySelector("#recent");
  const list = document.querySelector("#recent-list");
  const status = document.querySelector("#recent-status");
  if (!host || !list) return;
  const items = readRecent();
  host.hidden = items.length === 0;
  list.replaceChildren();
  if (status) status.textContent = "";
  for (const item of items) {
    const row = document.createElement("li");
    const button = document.createElement("button");
    button.type = "button";
    button.className = "recent-book";
    button.textContent = item.author ? `${item.title} · ${item.author}` : item.title;
    button.addEventListener("click", () => {
      const file = item.file && item.file !== item.title ? `文件「${item.file}」` : `「${item.title}」`;
      status.textContent = `请再选择${file}。进度还在这台浏览器里，这个页面不能替你打开它。`;
    });
    row.append(button);
    list.append(row);
  }
}

function displayTitle(book, label) {
  return book.title || label.replace(/\.epub$/i, "") || "未命名";
}

function setMessage(text) {
  message.hidden = !text;
  message.textContent = text || "";
}

function clearBlobs() {
  for (const url of state.blobs) URL.revokeObjectURL(url);
  state.blobs = [];
}

function stored(key) {
  try { return localStorage.getItem(key); } catch { return null; }
}

function store(key, value) {
  try { localStorage.setItem(key, value); } catch { /* private mode */ }
}

function yieldToPaint() {
  return new Promise((resolve) => { window.setTimeout(resolve, 0); });
}

function chapterString() {
  let text = "";
  const walker = document.createTreeWalker(prose, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) text += walker.currentNode.nodeValue;
  return text;
}

function clearSpeakHighlight() {
  for (const mark of [...prose.querySelectorAll("mark.speak-current")]) unwrapMark(mark);
}

function highlightSpoken(start, end) {
  clearSpeakHighlight();
  const mark = wrapTextOffsets(start, end, "speak-current");
  mark?.scrollIntoView({ block: "nearest" });
}

function clearSearchHighlight() {
  for (const mark of [...prose.querySelectorAll("mark.search-hit")]) unwrapMark(mark);
}

function highlightSearch(start, end) {
  clearSearchHighlight();
  const mark = wrapTextOffsets(start, end, "search-hit");
  mark?.scrollIntoView({ block: "center" });
}

function wrapTextOffsets(start, end, className) {
  const slices = [];
  let seen = 0;
  const walker = document.createTreeWalker(prose, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const node = walker.currentNode;
    const next = seen + node.nodeValue.length;
    const from = Math.max(start, seen);
    const to = Math.min(end, next);
    if (from < to) slices.push({ node, start: from - seen, end: to - seen });
    seen = next;
  }
  let first = null;
  for (const slice of slices.reverse()) {
    let target = slice.node;
    if (!target.nodeValue) continue;
    if (slice.end < target.nodeValue.length) target.splitText(slice.end);
    if (slice.start > 0) target = target.splitText(slice.start);
    if (!target.nodeValue) continue;
    const mark = document.createElement("mark");
    mark.className = className;
    target.parentNode.insertBefore(mark, target);
    mark.appendChild(target);
    first = mark;
  }
  return first;
}

function unwrapMark(mark) {
  const parent = mark.parentNode;
  if (!parent) return;
  while (mark.firstChild) parent.insertBefore(mark.firstChild, mark);
  mark.remove();
}

function saveProgress() {
  if (state.holdProgress || !state.bookKey || !state.ready || !state.book) return;
  const chapter = state.book.chapters[state.index];
  if (!chapter) return;
  const max = Math.max(1, stage.scrollHeight - stage.clientHeight);
  writeJSON(PROGRESS_PREFIX + state.bookKey, {
    resource: chapter.resource,
    index: state.index,
    ratio: stage.scrollTop / max,
    quote: viewportQuote(),
    updatedAt: Date.now(),
  });
}

function applySavedPosition(progress) {
  if (progress.quote && scrollToQuote(progress.quote)) return;
  const max = stage.scrollHeight - stage.clientHeight;
  if (max > 0 && Number.isFinite(progress.ratio)) stage.scrollTop = progress.ratio * max;
}

function viewportQuote() {
  const limit = stage.getBoundingClientRect().top + 12;
  const walker = document.createTreeWalker(prose, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const node = walker.currentNode;
    const rect = node.parentElement?.getBoundingClientRect();
    if (!rect || rect.bottom < limit) continue;
    const text = node.nodeValue.replace(/\s+/g, " ").trim();
    if (text) return text.slice(0, 24);
  }
  return "";
}

function scrollToQuote(quote) {
  if (!quote) return false;
  const walker = document.createTreeWalker(prose, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    if (!walker.currentNode.nodeValue.includes(quote)) continue;
    (walker.currentNode.parentElement || prose).scrollIntoView({ block: "start" });
    return true;
  }
  return false;
}

function addBookmark() {
  if (!state.bookKey || !state.book) return;
  const chapter = state.book.chapters[state.index];
  if (!chapter) return;
  const selected = document.getSelection();
  const selectedText = selected && !selected.isCollapsed && prose.contains(selected.anchorNode)
    ? selected.toString().replace(/\s+/g, " ").trim()
    : "";
  const quote = (selectedText || viewportQuote() || chapter.title).slice(0, 42);
  const stored = readJSON(BOOKMARK_PREFIX + state.bookKey) || { items: [] };
  stored.items = Array.isArray(stored.items) ? stored.items : [];
  const existing = stored.items.findIndex((item) => item.resource === chapter.resource && item.quote === quote);
  let note = "已加上书签。";
  if (existing >= 0) {
    const [item] = stored.items.splice(existing, 1);
    item.updatedAt = Date.now();
    stored.items.unshift(item);
    note = "这本书签已经在了。";
  } else {
    stored.items.unshift({
      id: `b-${Date.now().toString(36)}`,
      resource: chapter.resource,
      title: chapter.title,
      quote,
      updatedAt: Date.now(),
    });
    stored.items = stored.items.slice(0, 80);
  }
  writeJSON(BOOKMARK_PREFIX + state.bookKey, stored);
  showSidePanel(document.querySelector("#bookmark-panel"), document.querySelector("#show-bookmarks"));
  renderBookmarks(note);
}

function renderBookmarks(note = "") {
  const list = document.querySelector("#bookmark-list");
  const status = document.querySelector("#bookmark-status");
  if (status) status.textContent = note;
  list.replaceChildren();
  const stored = state.bookKey ? readJSON(BOOKMARK_PREFIX + state.bookKey) : null;
  const items = stored?.items || [];
  if (!items.length) {
    const emptyNote = document.createElement("p");
    emptyNote.className = "bookmark-empty";
    emptyNote.textContent = "还没有书签。";
    list.append(emptyNote);
    return;
  }
  for (const item of items) {
    const row = document.createElement("div");
    row.className = "bookmark-item";
    const jump = document.createElement("button");
    jump.type = "button";
    jump.className = "jump";
    jump.dataset.bookmark = item.id;
    jump.dataset.action = "open";
    jump.textContent = `${item.title} · ${item.quote}`;
    const remove = document.createElement("button");
    remove.type = "button";
    remove.dataset.bookmark = item.id;
    remove.dataset.action = "remove";
    remove.textContent = "删除";
    row.append(jump, remove);
    list.append(row);
  }
}

function onBookmarkClick(event) {
  const button = event.target.closest("[data-bookmark]");
  if (!button || !state.bookKey) return;
  const stored = readJSON(BOOKMARK_PREFIX + state.bookKey) || { items: [] };
  const items = Array.isArray(stored.items) ? stored.items : [];
  if (button.dataset.action === "remove") {
    stored.items = items.filter((item) => item.id !== button.dataset.bookmark);
    const tombstones = Array.isArray(stored.tombstones) ? stored.tombstones : [];
    stored.tombstones = tombstones.filter((item) => item.id !== button.dataset.bookmark);
    stored.tombstones.push({ id: button.dataset.bookmark, deletedAt: Date.now() });
    writeJSON(BOOKMARK_PREFIX + state.bookKey, stored);
    renderBookmarks();
    return;
  }
  const item = items.find((entry) => entry.id === button.dataset.bookmark);
  if (!item || !state.book) return;
  const index = state.book.chapters.findIndex((chapter) => chapter.resource === item.resource);
  if (index < 0) {
    document.querySelector("#bookmark-status").textContent = "这一章已经不在书里。";
    return;
  }
  if (index === state.index && state.ready) {
    if (!scrollToQuote(item.quote)) document.querySelector("#bookmark-status").textContent = "没有在这一节里找到书签上的句子。";
    return;
  }
  state.afterSearch = () => {
    if (!scrollToQuote(item.quote)) document.querySelector("#bookmark-status").textContent = "没有在这一节里找到书签上的句子。";
  };
  showChapter(index, "");
}

function runSearch(at) {
  const query = document.querySelector("#search-input").value.trim();
  const status = document.querySelector("#search-status");
  clearSearchHighlight();
  state.searchTruncated = false;
  if (!state.book) {
    state.searchHits = [];
    state.searchAt = -1;
    status.textContent = "请先打开一本书。";
    return;
  }
  if (!query) {
    state.searchHits = [];
    state.searchAt = -1;
    status.textContent = "请输入要查找的词。";
    return;
  }
  const needle = query.toLowerCase();
  const hits = [];
  let truncated = false;
  for (const chapter of state.book.chapters) {
    const text = chapterPlainText(chapter.resource);
    const hay = text.toLowerCase();
    let from = 0;
    while (!truncated) {
      const found = hay.indexOf(needle, from);
      if (found < 0) break;
      if (hits.length >= 80) {
        truncated = true;
        break;
      }
      hits.push({
        resource: chapter.resource,
        title: chapter.title,
        offset: found,
        length: query.length,
      });
      from = found + Math.max(query.length, 1);
    }
    if (truncated) break;
  }
  state.searchHits = hits;
  state.searchTruncated = truncated;
  if (!hits.length) {
    state.searchAt = -1;
    status.textContent = `没有找到「${query}」。`;
    return;
  }
  showHit(Math.min(Math.max(at, 0), hits.length - 1));
}

function stepSearch(delta) {
  if (!state.searchHits.length) {
    runSearch(0);
    return;
  }
  const next = (state.searchAt + delta + state.searchHits.length) % state.searchHits.length;
  showHit(next);
}

function showHit(index) {
  const hit = state.searchHits[index];
  if (!hit) return;
  state.searchAt = index;
  const status = document.querySelector("#search-status");
  const limit = state.searchTruncated ? "。只列出前 80 处" : "";
  status.textContent = `第 ${index + 1} / ${state.searchHits.length} 处 · ${hit.title}${limit}`;
  const reveal = () => highlightSearch(hit.offset, hit.offset + hit.length);
  const chapterIndex = state.book.chapters.findIndex((chapter) => chapter.resource === hit.resource);
  if (chapterIndex < 0) return;
  if (chapterIndex !== state.index) {
    state.afterSearch = reveal;
    showChapter(chapterIndex, "");
  } else {
    reveal();
  }
}

function chapterPlainText(resource) {
  if (textCache.has(resource)) return textCache.get(resource);
  const host = document.createElement("div");
  let text = "";
  try {
    const rendered = renderChapter(state.book, resource);
    host.append(rendered.fragment);
    rendered.blobs.forEach((url) => URL.revokeObjectURL(url));
    const chapter = state.book.chapters.find((item) => item.resource === resource);
    const first = host.firstElementChild;
    if (first && chapter && /^H[1-3]$/i.test(first.tagName) && sameText(first.textContent, chapter.title)) first.remove();
    text = host.textContent || "";
  } catch {
    text = "";
  }
  textCache.set(resource, text);
  return text;
}

function closeToolPanels() {
  document.querySelector("#search-panel").hidden = true;
  document.querySelector("#bookmark-panel").hidden = true;
  document.querySelector("#mark-panel").hidden = true;
  document.querySelector("#key-panel").hidden = true;
  document.querySelector("#show-search").setAttribute("aria-expanded", "false");
  document.querySelector("#show-bookmarks").setAttribute("aria-expanded", "false");
  document.querySelector("#show-marks").setAttribute("aria-expanded", "false");
  document.querySelector("#show-keys").setAttribute("aria-expanded", "false");
  document.querySelector("#sync-panel").hidden = true;
  document.querySelector("#show-sync").setAttribute("aria-expanded", "false");
}

function toggleKeys() {
  togglePanel(document.querySelector("#key-panel"), document.querySelector("#show-keys"), fillKeyForm);
}

function togglePanel(panel, button, onOpen) {
  if (!panel.hidden) {
    panel.hidden = true;
    button.setAttribute("aria-expanded", "false");
    return;
  }
  showSidePanel(panel, button);
  onOpen?.();
}

function showSidePanel(panel, button) {
  panel.hidden = false;
  button?.setAttribute("aria-expanded", "true");
  if (window.matchMedia("(max-width: 860px)").matches) {
    document.body.classList.add("toc-open");
    syncTocToggle();
  }
  panel.scrollIntoView({ block: "nearest" });
}

function fillKeyForm() {
  const creds = loadCredentials();
  document.querySelector("#azure-key").value = creds.azureKey;
  document.querySelector("#azure-region").value = creds.azureRegion;
  document.querySelector("#volc-key").value = creds.volcApiKey;
  document.querySelector("#volc-app").value = creds.volcAppId;
  document.querySelector("#volc-token").value = creds.volcAccessKey;
}

function saveKeys() {
  const creds = saveCredentials({
    azureKey: document.querySelector("#azure-key").value,
    azureRegion: document.querySelector("#azure-region").value,
    volcApiKey: document.querySelector("#volc-key").value,
    volcAppId: document.querySelector("#volc-app").value,
    volcAccessKey: document.querySelector("#volc-token").value,
  });
  fillVoices();
  const status = document.querySelector("#keys-status");
  const ready = [];
  if (creds.azureKey && /^[a-z0-9]+$/.test(creds.azureRegion)) ready.push("云希和晓晓");
  if (creds.volcApiKey || (creds.volcAppId && creds.volcAccessKey)) ready.push("温柔女声和磁性男声");
  if (creds.azureKey && !/^[a-z0-9]+$/.test(creds.azureRegion)) {
    status.textContent = "已保存在这台浏览器。Azure 还需要填写区域，例如 eastasia。";
  } else if (!ready.length) {
    status.textContent = "没有可用的密钥。专业人声仍不可选，系统人声不受影响。";
  } else {
    status.textContent = `已保存在这台浏览器。${ready.join("、")}可以选了。`;
  }
}

function clearKeys() {
  clearCredentials();
  for (const id of ["#azure-key", "#azure-region", "#volc-key", "#volc-app", "#volc-token"]) {
    document.querySelector(id).value = "";
  }
  fillVoices();
  document.querySelector("#keys-status").textContent = "已从这台浏览器清除。";
}

function currentRate() {
  const rate = Number(rateSelect.value);
  return Number.isFinite(rate) && rate > 0 ? rate : 1;
}

function prepareAudio() {
  const Ctx = window.AudioContext || window.webkitAudioContext;
  if (!Ctx) return null;
  if (!audioCtx) audioCtx = new Ctx();
  if (audioCtx.state === "suspended") void audioCtx.resume();
  return audioCtx;
}

async function decodeAudio(blob) {
  const ctx = prepareAudio();
  if (!ctx) throw new CloudSpeechError("这个浏览器不能播放音频。");
  const bytes = await blob.arrayBuffer();
  try {
    return await ctx.decodeAudioData(bytes.slice(0));
  } catch {
    throw new CloudSpeechError("这一句的音频没有播出来。");
  }
}

function playDecoded(buffer, offset, kind) {
  const ctx = audioCtx;
  return new Promise((resolve) => {
    if (!ctx || !buffer) {
      resolve({ reason: "error", offset: 0 });
      return;
    }
    const source = ctx.createBufferSource();
    source.buffer = buffer;
    source.connect(ctx.destination);
    const startOffset = Math.min(Math.max(offset, 0), Math.max(0, buffer.duration - 0.01));
    const startedAt = ctx.currentTime;
    let settled = false;
    const finish = (reason) => {
      if (settled) return;
      settled = true;
      const played = Math.min(buffer.duration, startOffset + Math.max(0, ctx.currentTime - startedAt));
      try { source.stop(); } catch { /* already stopped */ }
      try { source.disconnect(); } catch { /* already disconnected */ }
      if (kind === "chapter" && settleChapter === finish) settleChapter = null;
      if (kind === "passage" && settlePassage === finish) settlePassage = null;
      if (kind === "chapter" && chapterSource === source) chapterSource = null;
      if (kind === "passage" && passageSource === source) passageSource = null;
      resolve({ reason, offset: played });
    };
    source.onended = () => finish("end");
    if (kind === "chapter") {
      chapterSource = source;
      settleChapter = finish;
    } else {
      passageSource = source;
      settlePassage = finish;
    }
    try {
      source.start(0, startOffset);
    } catch {
      finish("error");
    }
  });
}

function stopChapterAudio() {
  state.speech.abort?.abort();
  state.speech.abort = null;
  chapterBuffer = null;
  chapterOffset = 0;
  if (settleChapter) settleChapter("stop");
}

function haltPassage() {
  passageToken += 1;
  passageAbort?.abort();
  passageAbort = null;
  if (settlePassage) settlePassage("stop");
}

function showCloudNote(note) {
  if (!note) return;
  voiceHint.hidden = false;
  voiceHint.textContent = note;
}

function failCloud(error) {
  state.speech.status = "idle";
  state.speech.auto = false;
  chapterBuffer = null;
  chapterOffset = 0;
  clearSpeakHighlight();
  speechStatus.textContent = error instanceof CloudSpeechError ? error.message : "官方语音服务没有读出这一句。";
  updateSpeechButtons();
}

function readJSON(key) {
  try {
    const parsed = JSON.parse(localStorage.getItem(key) || "");
    return parsed && typeof parsed === "object" ? parsed : null;
  } catch {
    return null;
  }
}

function writeJSON(key, value) {
  try { localStorage.setItem(key, JSON.stringify(value)); } catch { /* full or private storage */ }
  if (key.startsWith(PROGRESS_PREFIX) || key.startsWith(BOOKMARK_PREFIX) || key === RECENT_KEY) touchLibrary();
}
