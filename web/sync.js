// Highlights, bookmarks, and progress for this browser.
// Manual JSON export/import, and optional sync through serve.py.
// API keys are never included.

const FORMAT = "echoread-preview-sync";
const VERSION = 1;
const MARK_PREFIX = "echoread-preview-marks:";
const BOOKMARK_PREFIX = "echoread-preview-bookmarks:";
const PROGRESS_PREFIX = "echoread-preview-progress:";
const RECENT_KEY = "echoread-preview-recent";

let quiet = 0;
let transport = null;
let lastStatus = null;
let timer = 0;
let running = false;
let again = false;
let onApplied = () => {};

export function touchLibrary() {
  if (quiet) return;
  window.dispatchEvent(new CustomEvent("echoread-library"));
}

export function bindLibrary(options = {}) {
  onApplied = options.onApplied || (() => {});
  document.querySelector("#show-sync")?.addEventListener("click", () => {
    const panel = document.querySelector("#sync-panel");
    const button = document.querySelector("#show-sync");
    if (!panel.hidden) {
      panel.hidden = true;
      button.setAttribute("aria-expanded", "false");
      return;
    }
    panel.hidden = false;
    button.setAttribute("aria-expanded", "true");
    if (window.matchMedia("(max-width: 860px)").matches) document.body.classList.add("toc-open");
    panel.scrollIntoView({ block: "nearest" });
    void refreshSyncPanel();
  });
  document.querySelector("#sync-export")?.addEventListener("click", exportLibrary);
  document.querySelector("#sync-import-btn")?.addEventListener("click", () => {
    document.querySelector("#sync-import").click();
  });
  document.querySelector("#sync-import")?.addEventListener("change", (event) => {
    const file = event.target.files && event.target.files[0];
    event.target.value = "";
    if (file) void importLibrary(file);
  });
  document.querySelector("#sync-save")?.addEventListener("click", () => {
    void saveSyncPath(document.querySelector("#sync-path").value);
  });
  window.addEventListener("echoread-library", () => scheduleSync());
  void refreshSyncPanel();
  scheduleSync();
}

export function collectLibrary() {
  const books = {};
  const ensure = (bookKey) => {
    if (!books[bookKey]) {
      books[bookKey] = {
        title: "",
        author: "",
        file: "",
        seenAt: 0,
        marks: [],
        tombstones: [],
        bookmarks: [],
        bookmarkTombstones: [],
        progress: null,
      };
    }
    return books[bookKey];
  };
  for (let index = 0; index < localStorage.length; index += 1) {
    const key = localStorage.key(index);
    if (!key) continue;
    const parsed = read(key);
    if (key.startsWith(MARK_PREFIX)) {
      const book = ensure(key.slice(MARK_PREFIX.length));
      book.marks = cleanMarks(parsed?.marks);
      book.tombstones = cleanTombstones(parsed?.tombstones);
    } else if (key.startsWith(BOOKMARK_PREFIX)) {
      const book = ensure(key.slice(BOOKMARK_PREFIX.length));
      book.bookmarks = cleanBookmarks(parsed?.items);
      book.bookmarkTombstones = cleanTombstones(parsed?.tombstones);
    } else if (key.startsWith(PROGRESS_PREFIX)) {
      const book = ensure(key.slice(PROGRESS_PREFIX.length));
      book.progress = cleanProgress(parsed);
    }
  }
  const recent = Array.isArray(read(RECENT_KEY)) ? read(RECENT_KEY) : [];
  for (const item of recent) {
    if (!item || typeof item.key !== "string" || !item.key) continue;
    const book = ensure(item.key);
    book.title = text(item.title);
    book.author = text(item.author);
    book.file = text(item.file);
    book.seenAt = time(item.at);
  }
  return { format: FORMAT, version: VERSION, books };
}

export function mergeLibrary(incoming) {
  const doc = normalizeDocument(incoming);
  const counts = { marks: 0, notes: 0, bookmarks: 0, progress: 0 };
  quietly(() => {
    for (const [bookKey, remote] of Object.entries(doc.books)) {
      const markKey = MARK_PREFIX + bookKey;
      const localMarks = read(markKey) || { marks: [], tombstones: [] };
      const mergedMarks = mergeRecords(
        cleanMarks(localMarks.marks),
        cleanTombstones(localMarks.tombstones),
        remote.marks,
        remote.tombstones,
      );
      counts.marks += mergedMarks.added;
      counts.notes += mergedMarks.notes;
      writeRaw(markKey, { marks: mergedMarks.records, tombstones: mergedMarks.tombstones });

      const bookmarkKey = BOOKMARK_PREFIX + bookKey;
      const localBookmarks = read(bookmarkKey) || { items: [], tombstones: [] };
      const mergedBookmarks = mergeRecords(
        cleanBookmarks(localBookmarks.items),
        cleanTombstones(localBookmarks.tombstones),
        remote.bookmarks,
        remote.bookmarkTombstones,
      );
      counts.bookmarks += mergedBookmarks.added;
      writeRaw(bookmarkKey, { items: mergedBookmarks.records, tombstones: mergedBookmarks.tombstones });

      const progressKey = PROGRESS_PREFIX + bookKey;
      const localProgress = cleanProgress(read(progressKey));
      const chosen = newerProgress(localProgress, remote.progress);
      if (chosen && chosen !== localProgress) {
        writeRaw(progressKey, chosen);
        counts.progress += 1;
      } else if (!localProgress && chosen) {
        writeRaw(progressKey, chosen);
        counts.progress += 1;
      }
      if (remote.title || remote.file) rememberSeen(bookKey, remote);
    }
  });
  return counts;
}

function scheduleSync() {
  window.clearTimeout(timer);
  timer = window.setTimeout(() => { void runSync(); }, 800);
}

async function runSync() {
  if (running) {
    again = true;
    return;
  }
  running = true;
  try {
    await pullMergePush();
  } finally {
    running = false;
    if (again) {
      again = false;
      scheduleSync();
    }
  }
}

async function pullMergePush() {
  const ready = await detectServer();
  if (!ready || !lastStatus?.configured) return;
  for (let attempt = 0; attempt < 3; attempt += 1) {
    const remote = await fetch("/sync/file", { cache: "no-store" });
    if (!remote.ok) {
      setSyncStatus("没有读到同步文件。");
      return;
    }
    const revision = remote.headers.get("X-Sync-Revision") || "0";
    const doc = await remote.json();
    const counts = mergeLibrary(doc);
    if (counts.marks || counts.notes || counts.bookmarks || counts.progress) onApplied();
    const body = JSON.stringify(collectLibrary());
    const saved = await fetch("/sync/file", {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        "X-Sync-Revision": revision,
      },
      body,
    });
    if (saved.status === 409) continue;
    if (!saved.ok) {
      setSyncStatus("同步文件没有写上。");
      return;
    }
    const info = await saved.json().catch(() => ({}));
    if (info.revision) lastStatus = { ...lastStatus, revision: info.revision };
    if (!document.querySelector("#sync-status")?.textContent) setSyncStatus("已和同步文件对齐。");
    return;
  }
  setSyncStatus("同步文件刚被另一台设备写过，这次没有覆盖它。");
}

async function refreshSyncPanel() {
  const status = document.querySelector("#sync-status");
  const input = document.querySelector("#sync-path");
  transport = null;
  const ready = await detectServer();
  if (!ready) {
    if (status) status.textContent = "自动同步需要用 python3 serve.py 打开本页。导出和导入仍然可用。";
    return;
  }
  if (input && lastStatus?.path && !input.value) input.value = lastStatus.path;
  if (!lastStatus?.configured) {
    if (status) status.textContent = "还没有设置同步文件。导出和导入仍然可用。";
    return;
  }
  if (status && !status.textContent) status.textContent = "已设置同步文件。打开页面和修改划线时会自动对齐。";
}

async function saveSyncPath(value) {
  const ready = await detectServer();
  if (!ready) {
    setSyncStatus("自动同步需要用 python3 serve.py 打开本页。");
    return;
  }
  const response = await fetch("/sync/config", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ path: value }),
  });
  const message = await response.text();
  if (!response.ok) {
    setSyncStatus(message || "没有保存同步路径。");
    return;
  }
  transport = null;
  await detectServer();
  setSyncStatus("已记住同步文件。请把这个文件放在网盘已经同步的文件夹里。");
  scheduleSync();
}

function exportLibrary() {
  const doc = collectLibrary();
  const blob = new Blob([JSON.stringify(doc, null, 2)], { type: "application/json" });
  const link = document.createElement("a");
  const stamp = new Date().toISOString().slice(0, 10);
  link.href = URL.createObjectURL(blob);
  link.download = `echoread-preview-${stamp}.json`;
  link.click();
  URL.revokeObjectURL(link.href);
  setSyncStatus("已下载同步文件。里面有划线、备注、书签和进度，没有语音密钥。");
}

async function importLibrary(file) {
  if (file.size > 8 * 1024 * 1024) {
    setSyncStatus("文件太大。");
    return;
  }
  let doc;
  try {
    doc = JSON.parse(await file.text());
  } catch {
    setSyncStatus("这个文件不是 JSON。");
    return;
  }
  if (!doc || doc.format !== FORMAT) {
    setSyncStatus("这个文件不是阅声的同步记录。");
    return;
  }
  if (doc.version !== VERSION) {
    setSyncStatus("这份同步记录的版本较新，这一页还读不了。");
    return;
  }
  const counts = mergeLibrary(doc);
  onApplied();
  setSyncStatus(summary(counts));
  scheduleSync();
}

async function detectServer() {
  if (transport !== null) return transport;
  try {
    const response = await fetch("/sync/status", { cache: "no-store" });
    if (!response.ok) {
      transport = false;
      return false;
    }
    const data = await response.json();
    transport = Boolean(data && data.ok === true);
    lastStatus = data;
    return transport;
  } catch {
    transport = false;
    return false;
  }
}

function mergeRecords(localRecords, localTombstones, remoteRecords, remoteTombstones) {
  const records = new Map(localRecords.map((item) => [item.id, item]));
  const tombstones = new Map(localTombstones.map((item) => [item.id, item.deletedAt]));
  for (const item of remoteTombstones) {
    const previous = tombstones.get(item.id) || 0;
    if (item.deletedAt >= previous) tombstones.set(item.id, item.deletedAt);
  }
  let added = 0;
  let notes = 0;
  for (const item of remoteRecords) {
    const deletedAt = tombstones.get(item.id) || 0;
    const itemTime = time(item.updatedAt);
    if (deletedAt > itemTime) continue;
    const current = records.get(item.id);
    if (!current) {
      records.set(item.id, item);
      added += 1;
      if (text(item.note)) notes += 1;
      continue;
    }
    if (itemTime > time(current.updatedAt)) {
      records.set(item.id, item);
      added += 1;
      if (text(item.note) && item.note !== current.note) notes += 1;
    }
  }
  for (const [id, item] of records) {
    const deletedAt = tombstones.get(id) || 0;
    if (deletedAt > time(item.updatedAt)) records.delete(id);
    else if (time(item.updatedAt) >= deletedAt) tombstones.delete(id);
  }
  return {
    records: [...records.values()],
    tombstones: [...tombstones].map(([id, deletedAt]) => ({ id, deletedAt })),
    added,
    notes,
  };
}

function newerProgress(local, remote) {
  if (!remote) return local;
  if (!local) return remote;
  return time(remote.updatedAt) > time(local.updatedAt) ? remote : local;
}

function rememberSeen(bookKey, remote) {
  const recent = Array.isArray(read(RECENT_KEY)) ? read(RECENT_KEY) : [];
  const current = recent.find((item) => item && item.key === bookKey);
  const seenAt = time(remote.seenAt);
  if (current && time(current.at) >= seenAt) return;
  const next = recent.filter((item) => item && item.key !== bookKey);
  next.unshift({
    key: bookKey,
    title: text(remote.title) || current?.title || "",
    author: text(remote.author) || current?.author || "",
    file: text(remote.file) || current?.file || "",
    at: seenAt || Date.now(),
  });
  writeRaw(RECENT_KEY, next.slice(0, 6));
}

function normalizeDocument(value) {
  const books = {};
  const source = value && typeof value.books === "object" ? value.books : {};
  for (const [bookKey, book] of Object.entries(source)) {
    if (!bookKey || bookKey.length > 200 || !book || typeof book !== "object") continue;
    books[bookKey] = {
      title: text(book.title),
      author: text(book.author),
      file: text(book.file),
      seenAt: time(book.seenAt),
      marks: cleanMarks(book.marks),
      tombstones: cleanTombstones(book.tombstones),
      bookmarks: cleanBookmarks(book.bookmarks),
      bookmarkTombstones: cleanTombstones(book.bookmarkTombstones),
      progress: cleanProgress(book.progress),
    };
  }
  return { format: FORMAT, version: VERSION, books };
}

function cleanMarks(value) {
  if (!Array.isArray(value)) return [];
  return value.filter((item) => item && typeof item.id === "string" && item.id).map((item) => ({
    ...item,
    id: item.id,
    note: text(item.note),
    quote: text(item.quote),
    updatedAt: time(item.updatedAt),
  }));
}

function cleanBookmarks(value) {
  if (!Array.isArray(value)) return [];
  return value.filter((item) => item && typeof item.id === "string" && item.id).map((item) => ({
    ...item,
    id: item.id,
    title: text(item.title),
    quote: text(item.quote),
    updatedAt: time(item.updatedAt),
  }));
}

function cleanTombstones(value) {
  if (!Array.isArray(value)) return [];
  return value.filter((item) => item && typeof item.id === "string" && item.id).map((item) => ({
    id: item.id,
    deletedAt: time(item.deletedAt),
  }));
}

function cleanProgress(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  if (!value.resource && !Number.isFinite(value.index)) return null;
  return { ...value, quote: text(value.quote), updatedAt: time(value.updatedAt) };
}

function summary(counts) {
  const parts = [];
  if (counts.marks) parts.push(`${counts.marks} 处划线`);
  if (counts.notes) parts.push(`${counts.notes} 条备注`);
  if (counts.bookmarks) parts.push(`${counts.bookmarks} 个书签`);
  if (counts.progress) parts.push(`${counts.progress} 本书的进度`);
  if (!parts.length) return "没有新的内容需要并入。较新的本地记录还在。";
  return `已并入${parts.join("、")}。较新的本地记录没有被盖掉。`;
}

function quietly(work) {
  quiet += 1;
  try { return work(); } finally { quiet -= 1; }
}

function read(key) {
  try {
    return JSON.parse(localStorage.getItem(key) || "");
  } catch {
    return null;
  }
}

function writeRaw(key, value) {
  localStorage.setItem(key, JSON.stringify(value));
}

function text(value) {
  return typeof value === "string" ? value : "";
}

function time(value) {
  const number = Number(value);
  return Number.isFinite(number) && number > 0 ? number : 0;
}

function setSyncStatus(message) {
  const status = document.querySelector("#sync-status");
  if (status) status.textContent = message;
}
