const crypto = require('crypto');

function toISO(val) {
  if (!val) return new Date().toISOString();
  if (typeof val === 'string') return val;
  return new Date(val).toISOString();
}

function fromISO(val) {
  if (!val) return Date.now();
  if (typeof val === 'number') return val;
  const t = Date.parse(val);
  return Number.isFinite(t) ? t : Date.now();
}

function mapFontToUnified(winFont) {
  if (winFont === 'inter' || winFont === 'yahei' || winFont === 'heiti') return 'pingfang';
  if (winFont === 'wenkai' || winFont === 'songti' || winFont === 'kaiti') return winFont;
  if (winFont === 'fangsong') return 'songti';
  return 'wenkai';
}

function mapFontFromUnified(unifiedFont) {
  if (unifiedFont === 'pingfang' || unifiedFont === 'yuanti') return 'inter';
  if (unifiedFont === 'wenkai' || unifiedFont === 'songti' || unifiedFont === 'kaiti') return unifiedFont;
  if (unifiedFont === 'fangsong') return 'songti';
  return 'wenkai';
}

function mapThemeFromUnified(t) {
  if (['fog', 'malt', 'olive', 'slate', 'dark'].includes(t)) return t;
  if (t === 'warm') return 'malt';
  return 'malt';
}

/**
 * Converts Windows internal DB into the cross-platform EchoRead v2 `library-data.json` / `backup.json` schema
 * (100% compatible with macOS / iOS / iPadOS BookStore BackupPayload v2).
 */
function toUnifiedManifest(db) {
  const s = db.settings || {};
  return {
    version: 2,
    exportedAt: new Date().toISOString(),
    books: (db.books || []).map((b) => ({
      id: b.id,
      title: b.title || '未命名书籍',
      author: b.author || '',
      format: b.format || 'epub',
      contentHash: b.hash || b.contentHash || '',
      relativeFilePath: b.relativeFilePath || `Books/${b.hash || b.id}.${b.format === 'pdf' ? 'pdf' : 'epub'}`,
      coverRelativePath: b.coverRelativePath || null,
      collectionName: b.collectionName || '',
      addedAt: toISO(b.addedAt),
      lastOpenedAt: b.lastOpenedAt ? toISO(b.lastOpenedAt) : null,
      progressFraction: Number(b.progressFraction || 0),
      currentChapterIndex: Number(b.currentChapterIndex || 0),
      currentScrollOffset: Number(b.currentScrollOffset || 0),
      currentPDFPage: Number(b.currentPDFPage || 0),
      totalChapters: Number(b.totalChapters || 1),
      readingSeconds: Number(b.readingSeconds || 0),
      lastSpokenChapterIndex: Number(b.lastSpokenChapterIndex || 0),
      lastSpokenSentenceIndex: Number(b.lastSpokenSentenceIndex || 0),
      isPinned: Boolean(b.isPinned)
    })),
    highlights: (db.highlights || []).map((h) => ({
      id: h.id || crypto.randomUUID(),
      bookID: h.bookId || h.bookID,
      chapterIndex: Number(h.chapterIndex || 0),
      chapterTitle: h.chapterTitle || '',
      quote: h.quote || '',
      note: h.note || '',
      color: h.color || 'yellow',
      createdAt: toISO(h.createdAt)
    })),
    bookmarks: (db.bookmarks || []).map((bm) => ({
      id: bm.id || crypto.randomUUID(),
      bookID: bm.bookId || bm.bookID,
      chapterIndex: Number(bm.chapterIndex || 0),
      chapterTitle: bm.chapterTitle || '',
      excerpt: bm.excerpt || '',
      scrollOffset: Number(bm.scrollOffset || 0),
      pdfPage: Number(bm.pdfPage || 0),
      createdAt: toISO(bm.createdAt)
    })),
    collections: (db.collections || [])
      .filter((c) => c && c !== '默认分组')
      .map((name) => ({
        id: crypto.randomUUID(),
        name: typeof name === 'string' ? name : (name.name || ''),
        createdAt: new Date().toISOString()
      }))
      .filter((c) => c.name),
    settings: {
      theme: mapThemeFromUnified(s.theme),
      fontSize: Number(s.fontSize || 19),
      lineHeight: Number(s.lineHeight || 1.75),
      fontFamily: mapFontToUnified(s.fontFamily),
      fontWeight: s.fontWeight === 'light' ? 'light' : 'regular',
      horizontalPadding: Number(s.horizontalPadding || 48),
      paragraphSpacing: Number(s.paragraphSpacing || 0.75),
      firstLineIndent: Boolean(s.firstLineIndent),
      pageLayout: s.pageLayout === 'double' ? 'double' : 'single',
      turnMode: s.turnMode === 'scroll' ? 'scroll' : 'paginated',
      speechSpeed: Number(s.speechSpeed || 1.0)
    }
  };
}

/**
 * Merges a cross-platform `library-data.json` / `backup.json` (from iPhone / iPad / Mac / Windows)
 * into the local Windows DB without duplicating books, highlights, or bookmarks.
 */
function mergeFromUnifiedManifest(currentDb, manifest) {
  const next = {
    books: [...(currentDb.books || [])],
    highlights: [...(currentDb.highlights || [])],
    bookmarks: [...(currentDb.bookmarks || [])],
    collections: [...(currentDb.collections || ['默认分组'])],
    settings: { ...(currentDb.settings || {}) }
  };

  const existingByHash = new Map();
  for (const b of next.books) {
    if (b.hash) existingByHash.set(b.hash, b);
  }
  const idMap = new Map();
  let addedBooks = 0;

  for (const dto of (manifest.books || [])) {
    const hash = dto.contentHash || dto.hash || '';
    if (hash && existingByHash.has(hash)) {
      const existing = existingByHash.get(hash);
      idMap.set(dto.id, existing.id);
      if (dto.relativeFilePath && !existing.relativeFilePath) {
        existing.relativeFilePath = dto.relativeFilePath;
      }
      if (dto.coverRelativePath && !existing.coverRelativePath) {
        existing.coverRelativePath = dto.coverRelativePath;
        existing.hasCover = true;
      }
      if (dto.isPinned) existing.isPinned = true;
    } else {
      const rec = {
        id: dto.id || crypto.randomUUID(),
        hash: hash || crypto.randomUUID(),
        format: dto.format || 'epub',
        title: dto.title || '未命名书籍',
        author: dto.author || '',
        relativeFilePath: dto.relativeFilePath || null,
        coverRelativePath: dto.coverRelativePath || null,
        hasCover: Boolean(dto.coverRelativePath),
        totalChapters: Number(dto.totalChapters || 1),
        currentChapterIndex: Number(dto.currentChapterIndex || 0),
        currentScrollOffset: Number(dto.currentScrollOffset || 0),
        currentPDFPage: Number(dto.currentPDFPage || 0),
        progressFraction: Number(dto.progressFraction || 0),
        readingSeconds: Number(dto.readingSeconds || 0),
        lastSpokenChapterIndex: Number(dto.lastSpokenChapterIndex || 0),
        lastSpokenSentenceIndex: Number(dto.lastSpokenSentenceIndex || 0),
        isPinned: Boolean(dto.isPinned),
        collectionName: dto.collectionName || '',
        addedAt: fromISO(dto.addedAt),
        lastOpenedAt: dto.lastOpenedAt ? fromISO(dto.lastOpenedAt) : null
      };
      next.books.push(rec);
      existingByHash.set(rec.hash, rec);
      idMap.set(dto.id, rec.id);
      addedBooks += 1;
    }
  }

  const colSet = new Set(next.collections);
  for (const c of (manifest.collections || [])) {
    const name = typeof c === 'string' ? c : c.name;
    if (name && !colSet.has(name)) {
      next.collections.push(name);
      colSet.add(name);
    }
  }

  const hlIds = new Set(next.highlights.map((h) => h.id));
  let addedHighlights = 0;
  for (const h of (manifest.highlights || [])) {
    if (h.id && hlIds.has(h.id)) continue;
    next.highlights.push({
      id: h.id || crypto.randomUUID(),
      bookId: idMap.get(h.bookID) || h.bookID || h.bookId,
      chapterIndex: Number(h.chapterIndex || 0),
      chapterTitle: h.chapterTitle || '',
      quote: h.quote || '',
      note: h.note || '',
      color: h.color || 'yellow',
      createdAt: fromISO(h.createdAt)
    });
    addedHighlights += 1;
  }

  const bmIds = new Set(next.bookmarks.map((b) => b.id));
  for (const bm of (manifest.bookmarks || [])) {
    if (bm.id && bmIds.has(bm.id)) continue;
    next.bookmarks.push({
      id: bm.id || crypto.randomUUID(),
      bookId: idMap.get(bm.bookID) || bm.bookID || bm.bookId,
      chapterIndex: Number(bm.chapterIndex || 0),
      chapterTitle: bm.chapterTitle || '',
      excerpt: bm.excerpt || '',
      scrollOffset: Number(bm.scrollOffset || 0),
      pdfPage: Number(bm.pdfPage || 0),
      createdAt: fromISO(bm.createdAt)
    });
  }

  if (manifest.settings) {
    const ms = manifest.settings;
    if (ms.theme) next.settings.theme = mapThemeFromUnified(ms.theme);
    if (typeof ms.fontSize === 'number') next.settings.fontSize = ms.fontSize;
    if (typeof ms.lineHeight === 'number') next.settings.lineHeight = ms.lineHeight;
    if (ms.fontFamily) next.settings.fontFamily = mapFontFromUnified(ms.fontFamily);
    if (ms.fontWeight) next.settings.fontWeight = ms.fontWeight;
    if (typeof ms.horizontalPadding === 'number') next.settings.horizontalPadding = ms.horizontalPadding;
    if (typeof ms.paragraphSpacing === 'number') next.settings.paragraphSpacing = ms.paragraphSpacing;
    if (typeof ms.firstLineIndent === 'boolean') next.settings.firstLineIndent = ms.firstLineIndent;
    if (ms.pageLayout) next.settings.pageLayout = ms.pageLayout;
    if (ms.turnMode) next.settings.turnMode = ms.turnMode;
    if (typeof ms.speechSpeed === 'number') next.settings.speechSpeed = ms.speechSpeed;
  }

  return { db: next, addedBooks, addedHighlights };
}

module.exports = {
  toUnifiedManifest,
  mergeFromUnifiedManifest
};
