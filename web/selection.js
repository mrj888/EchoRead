// Highlight, underline, and a note on that passage. Stored only in this browser.

import { hideDefinition, lookupSelection } from "./define.js";
import { touchLibrary } from "./sync.js";

const MARK_PREFIX = "echoread-preview-marks:";
const CONTEXT = 24;
const MARK_COLORS = new Set(["amber", "rose", "moss", "sea"]);

export async function bookStorageKey(buffer, book) {
  try {
    if (crypto.subtle && buffer) {
      const digest = await crypto.subtle.digest("SHA-256", buffer);
      return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
    }
  } catch {
    // Use the publication identity when the digest is unavailable.
  }
  const chapters = book?.chapters?.map((chapter) => chapter.resource).join("\0") || "";
  return `fallback:${book?.title || ""}\0${book?.creator || ""}\0${chapters}`;
}

export function bindSelection(api) {
  const bar = document.querySelector("#selbar");
  const notePanel = document.querySelector("#note-panel");
  const noteInput = document.querySelector("#note-input");
  const highlightButton = document.querySelector("#mark-highlight");
  const underlineButton = document.querySelector("#mark-underline");
  const removeButton = document.querySelector("#sel-remove");
  const deleteNoteButton = document.querySelector("#note-delete");
  let pointing = false;
  let timer = 0;
  let editingId = "";
  let noteOpen = false;
  let lastId = "";

  for (const button of bar.querySelectorAll("button")) {
    button.addEventListener("mousedown", (event) => event.preventDefault());
  }
  for (const button of notePanel.querySelectorAll("button")) {
    button.addEventListener("mousedown", (event) => event.preventDefault());
  }
  highlightButton.addEventListener("click", () => applyKind("highlight"));
  underlineButton.addEventListener("click", () => applyKind("underline"));
  for (const button of document.querySelectorAll("#sel-colors button")) {
    button.addEventListener("click", () => recolor(button.dataset.selColor));
  }
  document.querySelector("#sel-note").addEventListener("click", () => openNote());
  document.querySelector("#sel-speak").addEventListener("click", () => {
    const text = currentText();
    if (text) api.speakPassage(text);
  });
  document.querySelector("#sel-from").addEventListener("click", () => {
    api.speakFromHere();
  });
  document.querySelector("#sel-dict").addEventListener("click", () => {
    const text = currentText();
    if (text) lookupSelection(text);
  });
  document.querySelector("#dict-close").addEventListener("click", hideDefinition);
  removeButton.addEventListener("click", removeTouching);
  document.querySelector("#note-save").addEventListener("click", saveNote);
  deleteNoteButton.addEventListener("click", deleteNote);

  document.addEventListener("selectionchange", () => {
    if (!pointing) schedule();
  });
  document.addEventListener("pointerdown", (event) => {
    pointing = true;
    const dictPanel = document.querySelector("#dict-panel");
    if (bar.contains(event.target) || notePanel.contains(event.target) || dictPanel.contains(event.target)) return;
    if (event.target.closest?.("mark.user-mark")) return;
    hide(false);
  });
  document.addEventListener("pointerup", () => {
    pointing = false;
    schedule();
  });
  document.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;
    const dictPanel = document.querySelector("#dict-panel");
    if (bar.hidden && notePanel.hidden && dictPanel.hidden) return;
    hide(true);
  });
  api.prose.addEventListener("pointerup", (event) => {
    const mark = event.target.closest?.("mark.user-mark");
    if (!mark || !api.prose.contains(mark)) return;
    const id = mark.dataset.markId;
    window.setTimeout(() => {
      const selection = document.getSelection();
      if (selection && !selection.isCollapsed && !selection.toString().includes(mark.textContent || "")) return;
      revealMark(id, true);
    }, 0);
  });
  api.prose.addEventListener("click", (event) => {
    const mark = event.target.closest?.("mark.user-mark");
    if (!mark || !api.prose.contains(mark)) return;
    revealMark(mark.dataset.markId, true);
  });
  api.stage.addEventListener("scroll", () => {
    if (!bar.hidden) reposition();
  }, { passive: true });

  return {
    restore() {
      hide(false);
      restoreResource(api.resource());
    },
    reset() {
      hide(false);
    },
    reposition() {
      if (!bar.hidden) reposition();
    },
    list() {
      return load().marks.map((mark) => ({ ...mark }));
    },
    forget(id) {
      if (!id) return;
      unwrapId(id);
      api.prose.normalize();
      const stored = load();
      bury(stored, id);
      stored.marks = stored.marks.filter((mark) => mark.id !== id);
      save(stored);
      if (editingId === id) hide(false);
      notify();
    },
    reload() {
      for (const mark of [...api.prose.querySelectorAll("mark.user-mark")]) {
        const parent = mark.parentNode;
        if (!parent) continue;
        while (mark.firstChild) parent.insertBefore(mark.firstChild, mark);
        mark.remove();
      }
      api.prose.normalize();
      restoreResource(api.resource());
    },
  };

  function schedule() {
    window.clearTimeout(timer);
    timer = window.setTimeout(syncFromSelection, 40);
  }

  function syncFromSelection() {
    if (noteOpen) return;
    const range = proseRange();
    if (!range) {
      if (notePanel.contains(document.activeElement)) return;
      if (!pointing) hide(false);
      return;
    }
    show(range);
  }

  function show(range) {
    if (!range.toString().replace(/\s+/g, "")) {
      hide(false);
      return;
    }
    bar.hidden = false;
    const touching = touchingMarks(range);
    const kinds = new Set(touching.map((mark) => mark.dataset.kind));
    highlightButton.setAttribute("aria-pressed", kinds.has("highlight") ? "true" : "false");
    underlineButton.setAttribute("aria-pressed", kinds.has("underline") ? "true" : "false");
    removeButton.disabled = touching.length === 0 && !lastId && !editingId;
    const highlight = touching.find((mark) => mark.dataset.kind !== "underline");
    paintColorButtons(highlight?.dataset.color || api.markColor());
    const noted = touching.some((mark) => mark.dataset.hasNote === "true");
    document.querySelector("#sel-note").setAttribute("aria-pressed", noted ? "true" : "false");
    reposition();
  }

  function hide(clearSelection) {
    bar.hidden = true;
    notePanel.hidden = true;
    hideDefinition();
    noteOpen = false;
    editingId = "";
    lastId = "";
    if (clearSelection) document.getSelection()?.removeAllRanges();
  }

  function reposition() {
    const range = proseRange() || rangeForEditing();
    const rect = range?.getClientRects?.().length ? range.getBoundingClientRect() : null;
    if (!rect || (rect.width === 0 && rect.height === 0)) return;
    place(bar, rect, "above");
    if (!notePanel.hidden) place(notePanel, bar.getBoundingClientRect(), "below");
  }

  function rangeForEditing() {
    const parts = marksById(editingId);
    if (!parts.length) return null;
    const range = document.createRange();
    range.setStartBefore(parts[0]);
    range.setEndAfter(parts[parts.length - 1]);
    return range;
  }

  function place(panel, rect, preference) {
    if (panel.hidden) return;
    const width = panel.offsetWidth || 220;
    const height = panel.offsetHeight || 40;
    let top = preference === "above" ? rect.top - height - 8 : rect.bottom + 8;
    if (top < 8) top = rect.bottom + 8;
    if (top + height > window.innerHeight - 8) top = Math.max(8, rect.top - height - 8);
    let left = rect.left + Math.min(rect.width, 240) / 2 - width / 2;
    left = Math.max(8, Math.min(left, window.innerWidth - width - 8));
    panel.style.top = `${Math.round(top)}px`;
    panel.style.left = `${Math.round(left)}px`;
  }

  function currentText() {
    return proseRange()?.toString().replace(/\s+/g, " ").trim() || "";
  }

  function proseRange() {
    const selection = document.getSelection();
    if (!selection || selection.rangeCount === 0 || selection.isCollapsed) return null;
    const range = selection.getRangeAt(0);
    if (!api.prose.contains(range.startContainer) || !api.prose.contains(range.endContainer)) return null;
    if (!range.toString().replace(/\s+/g, "")) return null;
    return range;
  }

  function applyKind(kind) {
    const range = proseRange();
    if (!range || !api.bookKey() || !api.resource()) return "";
    const locator = locate(range);
    if (!locator?.quote.trim()) return "";
    const storedOverlaps = marksOverlapping(locator);
    const previous = storedOverlaps.map((mark) => mark.note).find(Boolean)
      || touchingMarks(range).map((mark) => storedNote(mark.dataset.markId)).find(Boolean)
      || "";
    const removed = new Set([
      ...storedOverlaps.map((mark) => mark.id),
      ...touchingMarks(range).map((mark) => mark.dataset.markId),
    ]);
    for (const id of removed) unwrapId(id);
    api.prose.normalize();
    const stored = load();
    for (const id of removed) bury(stored, id);
    stored.marks = stored.marks.filter((mark) => !removed.has(mark.id));
    const found = findSpan(chapterString(), locator);
    if (!found) {
      save(stored);
      return "";
    }
    const id = `m-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
    const previousColor = storedOverlaps.map((mark) => mark.color).find((color) => MARK_COLORS.has(color)) || "";
    const color = kind === "highlight" ? (previousColor || normalizeColor(api.markColor())) : "";
    wrapOffsets(found.start, found.end, id, kind, previous, color);
    stored.marks.push({
      id,
      kind,
      note: previous,
      color,
      resource: api.resource(),
      utf16Offset: found.start,
      utf16Length: locator.quote.length,
      quote: locator.quote,
      prefix: locator.prefix,
      suffix: locator.suffix,
      updatedAt: Date.now(),
    });
    if (stored.marks.length > 500) stored.marks = stored.marks.slice(-500);
    save(stored);
    lastId = id;
    selectId(id);
    notify();
    return id;
  }

  function recolor(color) {
    const next = normalizeColor(color);
    api.rememberColor?.(next);
    const range = proseRange() || rangeForEditing();
    const highlights = range ? touchingMarks(range).filter((mark) => mark.dataset.kind !== "underline") : [];
    const ids = [...new Set(highlights.map((mark) => mark.dataset.markId))];
    if (!ids.length && lastId) {
      const last = load().marks.find((mark) => mark.id === lastId);
      if (last && last.kind !== "underline") ids.push(lastId);
    }
    if (ids.length) {
      const stored = load();
      for (const mark of stored.marks) {
        if (ids.includes(mark.id) && mark.kind !== "underline") {
          mark.color = next;
          mark.updatedAt = Date.now();
        }
      }
      save(stored);
      for (const id of ids) {
        for (const node of marksById(id)) node.dataset.color = next;
      }
      paintColorButtons(next);
      notify();
      return;
    }
    if (range && touchingMarks(range).some((mark) => mark.dataset.kind === "underline")) return;
    applyKind("highlight");
  }

  function openNote(explicitId = "") {
    let id = typeof explicitId === "string" ? explicitId : "";
    if (!id) {
      const range = proseRange();
      if (range) {
        const locator = locate(range);
        id = locator ? (marksOverlapping(locator)[0]?.id || "") : "";
      }
    }
    if (!id) id = touchingIds()[0] || "";
    if (!id && lastId && marksById(lastId).length) id = lastId;
    if (!id) id = applyKind("highlight");
    if (!id) return;
    editingId = id;
    noteOpen = true;
    noteInput.value = storedNote(id);
    deleteNoteButton.disabled = !noteInput.value;
    notePanel.hidden = false;
    removeButton.disabled = false;
    reposition();
    noteInput.focus();
  }

  function saveNote() {
    if (!editingId) return;
    const note = noteInput.value.trim();
    updateNote(editingId, note);
    deleteNoteButton.disabled = !note;
    paintNoteFlag(editingId, note);
  }

  function deleteNote() {
    if (!editingId) return;
    updateNote(editingId, "");
    noteInput.value = "";
    deleteNoteButton.disabled = true;
    paintNoteFlag(editingId, "");
  }

  function updateNote(id, note) {
    const stored = load();
    const mark = stored.marks.find((item) => item.id === id);
    if (!mark) return;
    mark.note = note;
    mark.updatedAt = Date.now();
    save(stored);
    notify();
  }

  function storedNote(id) {
    return load().marks.find((mark) => mark.id === id)?.note || "";
  }

  function paintNoteFlag(id, note) {
    for (const mark of marksById(id)) {
      if (note) mark.dataset.hasNote = "true";
      else delete mark.dataset.hasNote;
    }
  }

  function removeTouching() {
    const ids = touchingIds();
    if (editingId && !ids.includes(editingId)) ids.push(editingId);
    if (lastId && marksById(lastId).length && !ids.includes(lastId)) ids.push(lastId);
    if (!ids.length) return;
    const idSet = new Set(ids);
    for (const id of ids) unwrapId(id);
    api.prose.normalize();
    const stored = load();
    for (const id of idSet) bury(stored, id);
    stored.marks = stored.marks.filter((mark) => !idSet.has(mark.id));
    save(stored);
    hide(true);
    notify();
  }

  function marksOverlapping(locator) {
    const start = locator.utf16Offset;
    const end = start + locator.quote.length;
    return load().marks.filter((mark) => {
      if (mark.resource !== api.resource()) return false;
      return start < mark.utf16Offset + mark.quote.length && end > mark.utf16Offset;
    });
  }

  function touchingIds() {
    const range = proseRange() || rangeForEditing();
    if (!range) return [];
    return [...new Set(touchingMarks(range).map((mark) => mark.dataset.markId))];
  }

  function restoreResource(resource) {
    if (!resource || !api.bookKey()) return;
    api.prose.normalize();
    for (const mark of load().marks.filter((item) => item.resource === resource)) {
      const found = findSpan(chapterString(), mark);
      if (!found) continue;
      const kind = mark.kind === "underline" ? "underline" : "highlight";
      const color = kind === "highlight" ? normalizeColor(mark.color) : "";
      wrapOffsets(found.start, found.end, mark.id, kind, mark.note || "", color);
    }
  }

  function locate(range) {
    const before = document.createRange();
    before.selectNodeContents(api.prose);
    before.setEnd(range.startContainer, range.startOffset);
    const offset = before.toString().length;
    const quote = range.toString();
    const all = chapterString();
    return {
      utf16Offset: offset,
      quote,
      prefix: all.slice(Math.max(0, offset - CONTEXT), offset),
      suffix: all.slice(offset + quote.length, offset + quote.length + CONTEXT),
    };
  }

  function findSpan(text, mark) {
    if (!mark?.quote) return null;
    const expected = text.slice(mark.utf16Offset, mark.utf16Offset + mark.quote.length);
    if (expected === mark.quote) return { start: mark.utf16Offset, end: mark.utf16Offset + mark.quote.length };
    let from = 0;
    while (from <= text.length) {
      const at = text.indexOf(mark.quote, from);
      if (at < 0) return null;
      const prefix = text.slice(Math.max(0, at - CONTEXT), at);
      const suffix = text.slice(at + mark.quote.length, at + mark.quote.length + CONTEXT);
      const prefixOk = !mark.prefix || prefix.endsWith(mark.prefix) || mark.prefix.endsWith(prefix);
      const suffixOk = !mark.suffix || suffix.startsWith(mark.suffix) || mark.suffix.startsWith(suffix);
      if (prefixOk && suffixOk) return { start: at, end: at + mark.quote.length };
      from = at + 1;
    }
    return null;
  }

  function notify() {
    api.onMarksChange?.();
  }

  function normalizeColor(color) {
    return MARK_COLORS.has(color) ? color : "amber";
  }

  function paintColorButtons(color) {
    const chosen = normalizeColor(color);
    for (const button of document.querySelectorAll("#sel-colors button")) {
      button.setAttribute("aria-pressed", button.dataset.selColor === chosen ? "true" : "false");
    }
  }

  function wrapOffsets(start, end, id, kind, note, color = "") {
    const slices = [];
    let seen = 0;
    const walker = document.createTreeWalker(api.prose, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const node = walker.currentNode;
      const next = seen + node.nodeValue.length;
      const from = Math.max(start, seen);
      const to = Math.min(end, next);
      if (from < to) slices.push({ node, start: from - seen, end: to - seen });
      seen = next;
    }
    for (const slice of slices.reverse()) {
      let target = slice.node;
      if (!target.nodeValue) continue;
      if (slice.end < target.nodeValue.length) target.splitText(slice.end);
      if (slice.start > 0) target = target.splitText(slice.start);
      if (!target.nodeValue) continue;
      const mark = document.createElement("mark");
      mark.className = "user-mark";
      mark.dataset.markId = id;
      mark.dataset.kind = kind;
      if (kind !== "underline") mark.dataset.color = normalizeColor(color);
      if (note) mark.dataset.hasNote = "true";
      target.parentNode.insertBefore(mark, target);
      mark.appendChild(target);
    }
  }

  function chapterString() {
    let text = "";
    const walker = document.createTreeWalker(api.prose, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) text += walker.currentNode.nodeValue;
    return text;
  }

  function touchingMarks(range) {
    return [...api.prose.querySelectorAll("mark.user-mark")].filter((mark) => {
      const markRange = document.createRange();
      markRange.selectNodeContents(mark);
      return range.compareBoundaryPoints(Range.END_TO_START, markRange) > 0
        && range.compareBoundaryPoints(Range.START_TO_END, markRange) < 0;
    });
  }

  function marksById(id) {
    if (!id) return [];
    return [...api.prose.querySelectorAll("mark.user-mark")].filter((mark) => mark.dataset.markId === id);
  }

  function unwrapId(id) {
    for (const mark of marksById(id)) {
      const parent = mark.parentNode;
      while (mark.firstChild) parent.insertBefore(mark.firstChild, mark);
      mark.remove();
    }
  }

  function revealMark(id, withNote) {
    const parts = marksById(id);
    if (!parts.length) return;
    const range = document.createRange();
    range.setStartBefore(parts[0]);
    range.setEndAfter(parts[parts.length - 1]);
    const selection = document.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    show(range);
    if (withNote && storedNote(id)) openNote(id);
  }

  function selectId(id) {
    const parts = marksById(id);
    if (!parts.length) return;
    const range = document.createRange();
    range.setStartBefore(parts[0]);
    range.setEndAfter(parts[parts.length - 1]);
    const selection = document.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    show(range);
  }

  function load() {
    const key = api.bookKey();
    if (!key) return { marks: [] };
    try {
      const parsed = JSON.parse(localStorage.getItem(MARK_PREFIX + key) || "");
      if (!parsed || !Array.isArray(parsed.marks)) return { marks: [] };
      return parsed;
    } catch {
      return { marks: [] };
    }
  }

  function bury(stored, id) {
    if (!id) return;
    const tombstones = Array.isArray(stored.tombstones) ? stored.tombstones : [];
    stored.tombstones = tombstones.filter((item) => item.id !== id);
    stored.tombstones.push({ id, deletedAt: Date.now() });
    if (stored.tombstones.length > 500) stored.tombstones = stored.tombstones.slice(-500);
  }

  function save(value) {
    const key = api.bookKey();
    if (!key) return;
    try {
      localStorage.setItem(MARK_PREFIX + key, JSON.stringify(value));
      touchLibrary();
    } catch {
      // The mark stays on the page until the next reload.
    }
  }
}
