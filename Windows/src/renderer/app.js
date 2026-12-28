/* 阅声 EchoRead Windows Renderer */

const THEMES = {
  fog:   { name: '雾灰', bg: '#EAE6E2', fg: '#313735', accent: '#7A8E93', side: '#D1C6BF', selected: '#BAC0BD', popup: '#CFD3D0', dark: false },
  malt:  { name: '麦芽', bg: '#F2E9D2', fg: '#5D4433', accent: '#AA8963', side: '#E0D4BD', selected: '#E3CB99', popup: '#E9D6AD', dark: false },
  olive: { name: '橄榄', bg: '#E6ECE2', fg: '#2E382C', accent: '#6B7E5C', side: '#D3DDD0', selected: '#C3D0BD', popup: '#DCE5D7', dark: false },
  slate: { name: '灰蓝', bg: '#F5F6F7', fg: '#2F2F2F', accent: '#4A6C8C', side: '#E5E5E5', selected: '#C4D3E0', popup: '#DCE5ED', dark: false },
  dark:  { name: '松烟', bg: '#232220', fg: '#D5CFC5', accent: '#B39A82', side: '#1B1A18', selected: '#35312C', popup: '#2E2B27', dark: true }
};

const FONTS = {
  wenkai: { name: '霞鹜文楷', sub: '温润书卷', sample: '阅声', css: '"LXGW WenKai Lite", "KaiTi", "STKaiti", serif' },
  songti: { name: '书卷宋体', sub: '精装印刷', sample: '阅声', css: '"SimSun", "NSimSun", "Songti SC", Georgia, serif' },
  inter:  { name: 'Inter 现代', sub: '清爽混排', sample: 'Aa 阅声', css: '"Inter", "Microsoft YaHei UI", "PingFang SC", sans-serif' },
  kaiti:  { name: '清秀楷体', sub: '传统手书', sample: '阅声', css: '"KaiTi", "STKaiti", "LXGW WenKai Lite", serif' }
};

const FONT_SIZE_PRESETS = [
  { key: 'small',    label: '小',   size: 16 },
  { key: 'standard', label: '标准', size: 19 },
  { key: 'large',    label: '偏大', size: 22 },
  { key: 'xlarge',   label: '超大', size: 26 }
];
const FONT_SIZE_STEPS = [15, 16, 17, 19, 21, 22, 24, 26, 30];

function resolveFont(key) {
  if (FONTS[key]) return FONTS[key];
  if (key === 'yahei' || key === 'heiti') return FONTS.inter;
  if (key === 'fangsong') return FONTS.songti;
  return FONTS.wenkai;
}

function normalizeEmbeddedLatinForSpeech(text) {
  let out = String(text || '');
  // 1. Fullwidth Latin letters (Ａ-Ｚ, ａ-ｚ) -> ASCII
  out = out.replace(/[\uFF21-\uFF3A\uFF41-\uFF5A]/g, ch =>
    String.fromCharCode(ch.charCodeAt(0) - 0xFEE0)
  );
  // 2. Strip diacritics on accented Latin letters (e.g. Sirén -> Siren) without touching CJK
  out = out.replace(/[A-Za-z\u00C0-\u024F\u1E00-\u1EFF]+/g, word =>
    word.normalize('NFD').replace(/[\u0300-\u036F]/g, '')
  );
  // 3. Collapse PDF-spaced single letters (e.g. "E n c h a n t e d" -> "Enchanted")
  out = out.replace(/(?<![A-Za-z])(?:[A-Za-z][ \t]){2,}[A-Za-z](?![A-Za-z])/g, m =>
    m.replace(/[ \t]+/g, '')
  );
  return out;
}

function correctChinesePronunciation(text) {
  const normalized = normalizeEmbeddedLatinForSpeech(text);
  if (window.echoAPI && typeof window.echoAPI.correctChinesePolyphones === 'function') {
    return window.echoAPI.correctChinesePolyphones(normalized);
  }
  return normalized;
}

const HL_COLORS = {
  yellow: { name: '暖麦黄', rgba: 'rgba(216, 181, 101, 0.36)' },
  blue:   { name: '雾灰蓝', rgba: 'rgba(107, 142, 173, 0.28)' },
  green:  { name: '鼠尾草绿', rgba: 'rgba(110, 156, 123, 0.30)' },
  pink:   { name: '玫瑰粉', rgba: 'rgba(200, 130, 142, 0.30)' }
};

let db = null;
let currentNav = 'all';
let currentBook = null;
let currentChapters = [];
let currentChapterIndex = 0;
let currentPageIndex = 0;
let totalPageCount = 1;
let showChrome = true;
let selectedQuote = '';
let readingTimer = null;

// Chapter boundary resistance state (WeChat Read style)
let boundaryArmedDir = 0;
let boundaryArmTimer = null;
let wheelLock = false;
let wheelOverscroll = 0;
let wheelOverscrollTimer = null;

// Speech state
const speech = {
  state: 'idle', // idle | playing | paused
  segments: [],
  index: 0,
  spokenChapterIndex: 0,
  isEnglishBook: false,
  autoFollow: true,
  generation: 0,
  sleepOption: 0,
  sleepTimerId: null,
  voices: []
};

const $ = (id) => document.getElementById(id);

function showToast(msg) {
  const el = $('toast');
  el.textContent = msg;
  el.classList.remove('hidden');
  clearTimeout(showToast._t);
  showToast._t = setTimeout(() => el.classList.add('hidden'), 2000);
}

async function persistDB() {
  if (!db) return;
  await window.echoAPI.saveDB(db);
}

// ==================== LIBRARY ====================

async function refreshLibrary() {
  db = await window.echoAPI.loadLibrary();
  renderCollections();
  renderLibrary();
}

function renderCollections() {
  const container = $('collection-list');
  container.innerHTML = '';
  for (const name of db.collections || []) {
    const btn = document.createElement('button');
    btn.className = `nav-item${currentNav === `col:${name}` ? ' active' : ''}`;
    btn.textContent = `📁 ${name}`;
    btn.onclick = () => {
      currentNav = `col:${name}`;
      updateNavActive();
      renderLibrary();
    };
    container.appendChild(btn);
  }
}

function updateNavActive() {
  document.querySelectorAll('.sidebar .nav-item').forEach(b => {
    const nav = b.dataset.nav;
    if (nav) b.classList.toggle('active', nav === currentNav);
  });
  renderCollections();
}

function renderLibrary() {
  const query = ($('library-search').value || '').trim().toLowerCase();
  const sort = $('library-sort').value;
  const grid = $('book-grid');
  const notesEl = $('global-notes-list');
  const empty = $('empty-state');

  if (currentNav === 'notes') {
    $('library-heading').textContent = '全部笔记';
    grid.classList.add('hidden');
    empty.classList.add('hidden');
    notesEl.classList.remove('hidden');
    renderGlobalNotes(query);
    return;
  }

  notesEl.classList.add('hidden');
  let books = [...(db.books || [])];
  if (currentNav === 'recent') {
    $('library-heading').textContent = '最近阅读';
    books = books.filter(b => b.progressFraction > 0 || b.readingSeconds > 0);
  } else if (currentNav.startsWith('col:')) {
    const col = currentNav.slice(4);
    $('library-heading').textContent = col;
    books = books.filter(b => b.collectionName === col);
  } else {
    $('library-heading').textContent = '全部书籍';
  }

  if (query) {
    books = books.filter(b =>
      (b.title || '').toLowerCase().includes(query) ||
      (b.author || '').toLowerCase().includes(query)
    );
  }

  books.sort((a, b) => {
    if (sort === 'title') return (a.title || '').localeCompare(b.title || '', 'zh-CN');
    if (sort === 'added') return (b.addedAt || 0) - (a.addedAt || 0);
    if (sort === 'progress') return (b.progressFraction || 0) - (a.progressFraction || 0);
    return (b.lastOpenedAt || 0) - (a.lastOpenedAt || 0);
  });

  grid.innerHTML = '';
  if (books.length === 0) {
    grid.classList.add('hidden');
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');
  grid.classList.remove('hidden');

  for (const book of books) {
    const card = document.createElement('div');
    card.className = 'book-card';
    const pct = Math.round((book.progressFraction || 0) * 100);
    const mins = Math.floor((book.readingSeconds || 0) / 60);
    card.innerHTML = `
      <button class="book-card-del" title="删除书籍">✕</button>
      <div class="book-cover">${book.coverDataUrl ? `<img src="${book.coverDataUrl}" alt="" />` : escapeHtml(book.title)}</div>
      <div class="book-title" title="${escapeHtml(book.title)}">${escapeHtml(book.title)}</div>
      <div class="book-meta"><span>${escapeHtml(book.author || '未知')}</span><span>${pct}%${mins > 0 ? ` · ${mins}m` : ''}</span></div>
      <div class="book-progress-track"><div class="book-progress-fill" style="width:${pct}%"></div></div>
    `;
    card.querySelector('.book-card-del').onclick = (e) => {
      e.stopPropagation();
      openModal('移除书籍', (body) => {
        body.innerHTML = `
          <div style="margin-bottom:14px;line-height:1.6;">确定从书架移除《<b>${escapeHtml(book.title)}</b>》吗？</div>
          <label style="display:flex;align-items:center;gap:8px;font-size:13px;cursor:pointer;margin-bottom:18px;user-select:none;">
            <input type="checkbox" id="chk-del-local-file" />
            <span>同时删除本地原书文件（不勾选仅从阅声书架移除）</span>
          </label>
          <div style="display:flex;justify-content:flex-end;gap:10px;">
            <button type="button" id="btn-del-cancel" class="secondary-btn">取消</button>
            <button type="button" id="btn-del-confirm" class="primary-btn" style="background:#b84c4c;">确定移除</button>
          </div>
        `;
        body.querySelector('#btn-del-cancel').onclick = () => closeModal();
        body.querySelector('#btn-del-confirm').onclick = async () => {
          const deleteLocalFile = Boolean(body.querySelector('#chk-del-local-file').checked);
          closeModal();
          await window.echoAPI.deleteBook({ bookId: book.id, deleteLocalFile });
          await refreshLibrary();
          showToast(deleteLocalFile ? '已移除书籍并删除本地文件' : '已从书架移除（保留本地原文件）');
        };
      });
    };
    card.onclick = () => openBook(book);
    grid.appendChild(card);
  }
}

function renderGlobalNotes(query) {
  const el = $('global-notes-list');
  el.innerHTML = '';
  let list = [...(db.highlights || [])].sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
  if (query) {
    list = list.filter(h =>
      (h.quote || '').toLowerCase().includes(query) ||
      (h.note || '').toLowerCase().includes(query)
    );
  }
  if (list.length === 0) {
    el.innerHTML = `<div class="empty-state"><h2>暂无划线与笔记</h2><p>在阅读正文时选中文字即可划线或写批注。</p></div>`;
    return;
  }
  for (const item of list) {
    const book = db.books.find(b => b.id === item.bookId);
    const card = document.createElement('div');
    card.className = 'note-card';
    card.innerHTML = `
      <div class="note-card-head">
        <span>《${escapeHtml(book ? book.title : '未知书籍')}》 · ${escapeHtml(item.chapterTitle || '')}</span>
        <span>${new Date(item.createdAt || Date.now()).toLocaleDateString()}</span>
      </div>
      <div class="note-quote">${escapeHtml(item.quote)}</div>
      ${item.note ? `<div class="note-comment">想法：${escapeHtml(item.note)}</div>` : ''}
    `;
    card.onclick = () => {
      if (book) openBook(book, item.chapterIndex);
    };
    el.appendChild(card);
  }
}

function escapeHtml(s) {
  return String(s || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

// ==================== READER ====================

async function openBook(book, jumpChapter = null) {
  try {
    const content = await window.echoAPI.getBookContent(book.id);
    currentBook = db.books.find(b => b.id === book.id) || book;
    currentBook.lastOpenedAt = Date.now();
    $('library-view').classList.add('hidden');
    $('reader-view').classList.remove('hidden');
    $('reader-book-title').textContent = currentBook.title;

    if (content.format === 'pdf') {
      currentChapters = [];
      $('reader-viewport').classList.add('hidden');
      $('pdf-frame').classList.remove('hidden');
      $('pdf-frame').src = content.fileUrl;
      $('reader-chapter-title').textContent = 'PDF 文档';
      applyReaderSettings();
      return;
    }

    $('pdf-frame').classList.add('hidden');
    $('reader-viewport').classList.remove('hidden');
    currentChapters = content.chapters || [];
    currentBook.totalChapters = currentChapters.length;
    const targetChap = jumpChapter !== null ? jumpChapter : (currentBook.currentChapterIndex || 0);
    currentChapterIndex = Math.min(Math.max(targetChap, 0), Math.max(currentChapters.length - 1, 0));

    applyReaderSettings();
    renderChapter(jumpChapter !== null ? 0 : (currentBook.currentScrollOffset || 0));

    clearInterval(readingTimer);
    readingTimer = setInterval(() => {
      if (currentBook) {
        currentBook.readingSeconds = (currentBook.readingSeconds || 0) + 15;
        persistDB();
      }
    }, 15000);
    persistDB();
  } catch (err) {
    showToast(`打开失败：${err.message}`);
  }
}

function closeReader() {
  stopSpeech(true);
  clearInterval(readingTimer);
  readingTimer = null;
  currentBook = null;
  $('reader-view').classList.add('hidden');
  $('library-view').classList.remove('hidden');
  refreshLibrary();
}

function isPaginated() {
  const s = db.settings;
  return s.pageLayout === 'double' || s.turnMode === 'paginated';
}

function applyReaderSettings() {
  const s = db.settings;
  const theme = THEMES[s.theme] || THEMES.malt;
  const font = resolveFont(s.fontFamily);
  const root = document.documentElement;
  root.style.setProperty('--echo-blue', theme.accent);
  root.style.setProperty('--bg', theme.bg);
  root.style.setProperty('--fg', theme.fg);
  root.style.setProperty('--surface', theme.popup);
  root.style.setProperty('--border', theme.dark ? 'rgba(213,207,197,0.12)' : 'rgba(49,55,53,0.11)');
  root.style.setProperty('--muted', theme.dark ? 'rgba(213,207,197,0.65)' : 'rgba(49,55,53,0.62)');

  const vp = $('reader-viewport');
  const art = $('reader-article');
  const paginated = isPaginated();
  vp.classList.toggle('paginated', paginated);
  $('btn-layout-toggle').classList.toggle('active', s.pageLayout === 'double');

  art.style.fontFamily = font.css;
  art.style.fontWeight = s.fontWeight === 'light' ? '300' : '400';
  art.style.fontFeatureSettings = '"palt" 1';
  art.style.fontSize = `${s.fontSize}px`;
  art.style.lineHeight = String(s.lineHeight);

  if (paginated) {
    const vw = Math.max(vp.clientWidth, 320);
    const twoPage = s.pageLayout === 'double' && vw >= 720;
    const pad = twoPage ? Math.min(Math.max(Math.round(s.horizontalPadding * 0.75), 24), 48) : Math.min(Math.max(s.horizontalPadding, 24), 110);
    const gap = pad * 2;
    const colW = twoPage ? Math.max(220, (vw - pad * 4) / 2) : Math.max(260, vw - pad * 2);
    art.style.padding = `26px ${pad}px 32px ${pad}px`;
    art.style.columnWidth = `${colW}px`;
    art.style.columnGap = `${gap}px`;
    art.style.columnRule = twoPage ? '1px solid rgba(128,128,128,0.2)' : 'none';
  } else {
    art.style.padding = `28px ${s.horizontalPadding}px 96px ${s.horizontalPadding}px`;
    art.style.columnWidth = 'auto';
    art.style.columnGap = 'normal';
    art.style.columnRule = 'none';
  }

  art.querySelectorAll('p').forEach(p => {
    p.style.margin = `${s.paragraphSpacing}em 0`;
    p.style.textIndent = s.firstLineIndent ? '2em' : '0';
  });

  if (paginated) {
    setTimeout(() => {
      recalcPages();
      goToPage(Math.min(currentPageIndex, totalPageCount - 1), false);
    }, 30);
  }
  updateReaderChromeVisibility();
}

const comicState = {
  twoUp: false,
  mangaRTL: false,
  zoom: 1.0,
  panX: 0,
  panY: 0,
  wheelZoom: true,
  fullscreen: false,
  dragging: false,
  dragStartX: 0,
  dragStartY: 0,
  wheelCooldown: 0
};

function isComicBook() {
  if (!currentBook || !currentChapters.length) return false;
  if (currentBook.author === '图集/漫画') return true;
  if (currentChapters.length < 2) return false;
  return currentChapters.slice(0, 6).every(c => !(c.text || '').trim() && /<img\b/i.test(c.html || ''));
}

function getComicVisibleIndices() {
  const idx = Math.min(Math.max(currentChapterIndex, 0), currentChapters.length - 1);
  if (!comicState.twoUp || currentChapters.length < 2 || idx === 0) return [idx];
  const first = (idx % 2 === 1) ? idx : Math.max(1, idx - 1);
  const second = first + 1;
  if (second < currentChapters.length) {
    return comicState.mangaRTL ? [second, first] : [first, second];
  }
  return [first];
}

function stepComicPage(forward) {
  if (!currentChapters.length) return;
  const idx = currentChapterIndex;
  let next = idx;
  if (!comicState.twoUp) {
    next = forward ? Math.min(idx + 1, currentChapters.length - 1) : Math.max(idx - 1, 0);
  } else if (forward) {
    if (idx === 0) next = Math.min(1, currentChapters.length - 1);
    else {
      const first = (idx % 2 === 1) ? idx : Math.max(1, idx - 1);
      next = Math.min(first + 2, currentChapters.length - 1);
    }
  } else {
    if (idx <= 1) next = 0;
    else {
      const first = (idx % 2 === 1) ? idx : Math.max(1, idx - 1);
      next = Math.max(first - 2, 0);
    }
  }
  if (next !== idx) {
    currentChapterIndex = next;
    comicState.zoom = 1.0;
    comicState.panX = 0;
    comicState.panY = 0;
    renderChapter(0);
    saveProgressNow();
  }
}

function applyComicTransform() {
  const stage = document.getElementById('comic-stage-inner');
  if (stage) {
    stage.style.transform = `translate(${comicState.panX}px, ${comicState.panY}px) scale(${comicState.zoom})`;
  }
  const zoomBtn = document.getElementById('comic-hud-zoom');
  if (zoomBtn) zoomBtn.textContent = `${Math.round(comicState.zoom * 100)}%`;
}

function setComicFullscreen(enable) {
  comicState.fullscreen = !!enable;
  const rv = $('reader-view');
  if (!rv) return;
  ['reader-sidebar', 'reader-topbar', 'reader-footer', 'speech-bar'].forEach(id => {
    const el = $(id);
    if (el) el.style.display = comicState.fullscreen ? 'none' : '';
  });
  const fsBtn = document.getElementById('comic-hud-fs');
  if (fsBtn) fsBtn.textContent = comicState.fullscreen ? '退出全屏 (F)' : '全屏 (F)';
}

function renderComicCanvas() {
  const vp = $('reader-viewport');
  const article = $('reader-article');
  const speechBar = $('speech-bar');
  if (speechBar) speechBar.classList.add('hidden');
  vp.style.background = '#0d0d0f';
  vp.style.overflow = 'hidden';
  vp.style.padding = '0';

  const indices = getComicVisibleIndices();
  const imgTags = indices.map(i => {
    const m = (currentChapters[i]?.html || '').match(/<img[^>]+src=["']([^"']+)["']/i);
    const src = m ? m[1] : '';
    const maxW = indices.length === 2 ? '49.5vw' : '100%';
    return `<img src="${src}" draggable="false" style="max-width:${maxW};max-height:100%;object-fit:contain;user-select:none;display:block;" />`;
  }).join('');

  const label = indices.length === 2
    ? `${Math.min(indices[0], indices[1]) + 1}-${Math.max(indices[0], indices[1]) + 1} / ${currentChapters.length}`
    : `${indices[0] + 1} / ${currentChapters.length}`;

  article.style.maxWidth = '100%';
  article.style.width = '100%';
  article.style.height = '100%';
  article.style.padding = '0';
  article.style.margin = '0';
  article.innerHTML = `
    <div id="comic-stage" style="position:relative;width:100%;height:100%;display:flex;align-items:center;justify-content:center;background:#0d0d0f;overflow:hidden;cursor:${comicState.zoom > 1.02 ? 'grab' : 'default'};">
      <div id="comic-stage-inner" style="display:flex;align-items:center;justify-content:center;gap:${comicState.twoUp ? '4px' : '0'};width:100%;height:100%;transition:transform 0.08s ease-out;transform:translate(${comicState.panX}px,${comicState.panY}px) scale(${comicState.zoom});">
        ${imgTags}
      </div>
      <div id="comic-hud" style="position:fixed;bottom:20px;left:50%;transform:translateX(-50%);display:flex;align-items:center;gap:8px;padding:7px 14px;border-radius:999px;background:rgba(20,20,24,0.82);backdrop-filter:blur(12px);color:#fff;font-size:12px;z-index:90;border:1px solid rgba(255,255,255,0.14);user-select:none;">
        <button id="comic-hud-prev" style="background:none;border:none;color:#fff;cursor:pointer;padding:2px 6px;">◀</button>
        <span style="min-width:64px;text-align:center;font-variant-numeric:tabular-nums;">${label}</span>
        <button id="comic-hud-next" style="background:none;border:none;color:#fff;cursor:pointer;padding:2px 6px;">▶</button>
        <span style="opacity:.25">|</span>
        <button id="comic-hud-twoup" style="background:${comicState.twoUp ? 'rgba(255,255,255,0.22)' : 'rgba(255,255,255,0.08)'};border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.twoUp ? '双页' : '单页'}</button>
        <button id="comic-hud-rtl" style="background:${comicState.mangaRTL ? 'rgba(255,255,255,0.22)' : 'rgba(255,255,255,0.08)'};border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.mangaRTL ? '右→左' : '左→右'}</button>
        <span style="opacity:.25">|</span>
        <button id="comic-hud-zout" style="background:none;border:none;color:#fff;cursor:pointer;padding:2px 5px;">－</button>
        <button id="comic-hud-zoom" style="background:none;border:none;color:#fff;cursor:pointer;min-width:40px;">${Math.round(comicState.zoom * 100)}%</button>
        <button id="comic-hud-zin" style="background:none;border:none;color:#fff;cursor:pointer;padding:2px 5px;">＋</button>
        <span style="opacity:.25">|</span>
        <button id="comic-hud-wheel" style="background:rgba(255,255,255,0.10);border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.wheelZoom ? '滚轮:缩放' : '滚轮:翻页'}</button>
        <button id="comic-hud-fs" style="background:rgba(255,255,255,0.14);border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.fullscreen ? '退出全屏 (F)' : '全屏 (F)'}</button>
      </div>
    </div>`;

  const stage = document.getElementById('comic-stage');
  document.getElementById('comic-hud-prev').onclick = () => stepComicPage(comicState.mangaRTL);
  document.getElementById('comic-hud-next').onclick = () => stepComicPage(!comicState.mangaRTL);
  document.getElementById('comic-hud-twoup').onclick = () => { comicState.twoUp = !comicState.twoUp; comicState.zoom = 1; comicState.panX = 0; comicState.panY = 0; renderComicCanvas(); };
  document.getElementById('comic-hud-rtl').onclick = () => { comicState.mangaRTL = !comicState.mangaRTL; renderComicCanvas(); };
  document.getElementById('comic-hud-zout').onclick = () => { comicState.zoom = Math.max(1, comicState.zoom - 0.25); if (comicState.zoom <= 1.02) { comicState.panX = 0; comicState.panY = 0; } applyComicTransform(); };
  document.getElementById('comic-hud-zin').onclick = () => { comicState.zoom = Math.min(4, comicState.zoom + 0.25); applyComicTransform(); };
  document.getElementById('comic-hud-zoom').onclick = () => { comicState.zoom = 1; comicState.panX = 0; comicState.panY = 0; applyComicTransform(); };
  document.getElementById('comic-hud-wheel').onclick = () => { comicState.wheelZoom = !comicState.wheelZoom; renderComicCanvas(); };
  document.getElementById('comic-hud-fs').onclick = () => setComicFullscreen(!comicState.fullscreen);

  stage.ondblclick = (e) => {
    if (e.target.closest('#comic-hud')) return;
    if (comicState.zoom > 1.05) { comicState.zoom = 1; comicState.panX = 0; comicState.panY = 0; }
    else { comicState.zoom = 1.85; comicState.panX = 0; comicState.panY = 0; }
    applyComicTransform();
  };
  stage.onwheel = (e) => {
    e.preventDefault();
    if (comicState.wheelZoom || e.ctrlKey || e.metaKey) {
      const delta = e.deltaY < 0 ? 0.14 : -0.14;
      comicState.zoom = Math.min(4, Math.max(1, comicState.zoom + delta));
      if (comicState.zoom <= 1.02) { comicState.panX = 0; comicState.panY = 0; }
      applyComicTransform();
    } else {
      const now = Date.now();
      if (now - comicState.wheelCooldown > 220) {
        comicState.wheelCooldown = now;
        stepComicPage(e.deltaY > 0);
      }
    }
  };
  stage.onmousedown = (e) => {
    if (e.target.closest('#comic-hud') || comicState.zoom <= 1.02) return;
    comicState.dragging = true;
    comicState.dragStartX = e.clientX - comicState.panX;
    comicState.dragStartY = e.clientY - comicState.panY;
  };
  stage.onmousemove = (e) => {
    if (!comicState.dragging) return;
    comicState.panX = e.clientX - comicState.dragStartX;
    comicState.panY = e.clientY - comicState.dragStartY;
    applyComicTransform();
  };
  stage.onmouseup = () => { comicState.dragging = false; };
  stage.onmouseleave = () => { comicState.dragging = false; };

  updateProgressUI(currentChapterIndex / Math.max(currentChapters.length - 1, 1));
}

function renderChapter(scrollRatio = 0) {
  if (!currentChapters.length) return;
  const chap = currentChapters[currentChapterIndex];
  $('reader-chapter-title').textContent = chap.title;
  $('footer-chapter-name').textContent = chap.title;
  if (isComicBook()) {
    const maxChap = Math.max(currentChapters.length - 1, 0);
    $('chapter-slider').max = String(maxChap);
    $('chapter-slider').value = String(currentChapterIndex);
    $('footer-slider').max = String(maxChap);
    $('footer-slider').value = String(currentChapterIndex);
    updateBookmarkButton();
    renderComicCanvas();
    return;
  }
  $('reader-viewport').style.background = '';
  $('reader-viewport').style.overflow = '';
  $('reader-viewport').style.padding = '';
  $('reader-article').style.maxWidth = '';
  $('reader-article').style.width = '';
  $('reader-article').style.height = '';
  $('reader-article').style.padding = '';
  $('reader-article').style.margin = '';
  $('reader-article').innerHTML = chap.html;

  // Apply paragraph spacing/indent & enforce font inheritance
  const s = db.settings;
  $('reader-article').querySelectorAll('p').forEach(p => {
    p.style.margin = `${s.paragraphSpacing}em 0`;
    p.style.textIndent = s.firstLineIndent ? '2em' : '0';
  });

  applyHighlightsToDOM();
  if (speech.state !== 'idle' && speech.spokenChapterIndex === currentChapterIndex) {
    highlightSpokenInDOM(speech.segments[speech.index] || '');
  }

  const maxChap = Math.max(currentChapters.length - 1, 0);
  $('chapter-slider').max = String(maxChap);
  $('chapter-slider').value = String(currentChapterIndex);
  $('footer-slider').max = String(maxChap);
  $('footer-slider').value = String(currentChapterIndex);
  updateBookmarkButton();

  const vp = $('reader-viewport');
  setTimeout(() => {
    if (isPaginated()) {
      recalcPages();
      const targetPage = Math.min(Math.max(Math.round(scrollRatio * Math.max(totalPageCount - 1, 0)), 0), Math.max(totalPageCount - 1, 0));
      goToPage(targetPage, false);
    } else {
      const maxY = Math.max(vp.scrollHeight - vp.clientHeight, 1);
      vp.scrollTop = scrollRatio * maxY;
      updateProgressUI(scrollRatio);
    }
  }, 30);
}

function recalcPages() {
  const vp = $('reader-viewport');
  if (!isPaginated()) {
    currentPageIndex = 0;
    totalPageCount = 1;
    return;
  }
  const pw = Math.max(vp.clientWidth, 320);
  const sw = vp.scrollWidth || pw;
  totalPageCount = Math.max(1, Math.round(sw / pw));
  currentPageIndex = Math.min(Math.max(Math.round(vp.scrollLeft / pw), 0), totalPageCount - 1);
}

function triggerChapterBoundary(forward, force = false) {
  const dir = forward ? 1 : -1;
  if (forward && currentChapterIndex >= currentChapters.length - 1) {
    showToast('已经是全书最后一章');
    return;
  }
  if (!forward && currentChapterIndex <= 0) {
    showToast('已经是第一章');
    return;
  }
  if (force || boundaryArmedDir === dir) {
    boundaryArmedDir = 0;
    clearTimeout(boundaryArmTimer);
    currentChapterIndex += dir;
    renderChapter(forward ? 0 : 1);
    return;
  }
  boundaryArmedDir = dir;
  clearTimeout(boundaryArmTimer);
  boundaryArmTimer = setTimeout(() => { boundaryArmedDir = 0; }, 2500);
  showToast(forward ? '已到本章末尾 · 再翻一次或用力滑动进入下一章' : '已到本章开头 · 再翻一次或用力滑动返回上一章');
}

function goToPage(index, smooth = true, forceBoundary = false) {
  recalcPages();
  if (index < 0) {
    triggerChapterBoundary(false, forceBoundary);
    return;
  }
  if (index >= totalPageCount) {
    triggerChapterBoundary(true, forceBoundary);
    return;
  }
  boundaryArmedDir = 0;
  currentPageIndex = index;
  const vp = $('reader-viewport');
  vp.scrollTo({ left: currentPageIndex * Math.max(vp.clientWidth, 320), top: 0, behavior: smooth ? 'smooth' : 'auto' });
  const ratio = totalPageCount <= 1 ? 0 : currentPageIndex / (totalPageCount - 1);
  updateProgressUI(ratio);
}

function updateProgressUI(ratio) {
  if (!currentBook || !currentChapters.length) return;
  const total = Math.max(currentChapters.length, 1);
  const frac = Math.min(Math.max((currentChapterIndex + ratio) / total, 0), 1);
  const pct = Math.round(frac * 100);
  currentBook.currentChapterIndex = currentChapterIndex;
  currentBook.currentScrollOffset = ratio;
  currentBook.progressFraction = frac;

  const txt = isPaginated()
    ? `第 ${currentPageIndex + 1}/${totalPageCount} 页 · 全书 ${pct}%`
    : `全书 ${pct}%`;
  $('reader-status-text').textContent = txt;
  $('footer-status').textContent = txt;
  persistDB();
}

function updateReaderChromeVisibility() {
  const speechOpen = speech.state !== 'idle';
  $('reader-top-bar').classList.toggle('hidden', !showChrome);
  $('speech-bar').classList.toggle('hidden', !speechOpen);
  $('reader-bottom-bar').classList.toggle('hidden', speechOpen || !showChrome);
  $('reader-footer').classList.toggle('hidden', showChrome && !speechOpen);
}

// ==================== HIGHLIGHTS & BOOKMARKS ====================

function highlightQuoteInDOM(quote, cls, bgColor) {
  if (!quote || quote.length < 2) return null;
  const art = $('reader-article');
  const walker = document.createTreeWalker(art, NodeFilter.SHOW_TEXT);
  const nodes = [];
  let n;
  while ((n = walker.nextNode())) {
    if (n.nodeValue && n.nodeValue.trim()) nodes.push(n);
  }
  for (const node of nodes) {
    const idx = node.nodeValue.indexOf(quote);
    if (idx !== -1) {
      const range = document.createRange();
      range.setStart(node, idx);
      range.setEnd(node, idx + quote.length);
      const mark = document.createElement('mark');
      mark.className = cls;
      if (bgColor) mark.style.backgroundColor = bgColor;
      mark.dataset.quote = quote;
      try {
        range.surroundContents(mark);
        return mark;
      } catch {
        return null;
      }
    }
  }
  return null;
}

function unwrapMarks(cls) {
  $('reader-article').querySelectorAll(`mark.${cls}`).forEach(m => {
    const parent = m.parentNode;
    while (m.firstChild) parent.insertBefore(m.firstChild, m);
    parent.removeChild(m);
    parent.normalize();
  });
}

function applyHighlightsToDOM() {
  unwrapMarks('echo-hl');
  if (!currentBook) return;
  const list = (db.highlights || []).filter(h => h.bookId === currentBook.id && h.chapterIndex === currentChapterIndex);
  for (const item of list) {
    const c = HL_COLORS[item.color] || HL_COLORS.yellow;
    highlightQuoteInDOM(item.quote, 'echo-hl', c.rgba);
  }
}

function highlightSpokenInDOM(sentence) {
  unwrapMarks('echo-tts');
  if (!sentence) return;
  let mark = highlightQuoteInDOM(sentence, 'echo-tts', null);
  if (!mark && sentence.length > 14) {
    mark = highlightQuoteInDOM(sentence.slice(0, 14), 'echo-tts', null);
  }
  if (mark && speech.autoFollow) {
    scrollToSpokenMark();
  }
}

function addHighlight(quote, note = '', color = 'yellow') {
  if (!currentBook || !quote.trim()) return;
  db.highlights.unshift({
    id: crypto.randomUUID(),
    bookId: currentBook.id,
    chapterIndex: currentChapterIndex,
    chapterTitle: currentChapters[currentChapterIndex]?.title || '',
    quote: quote.trim(),
    note: note.trim(),
    color,
    createdAt: Date.now()
  });
  persistDB();
  applyHighlightsToDOM();
  showToast(note ? '已保存划线与批注' : '已添加划线');
}

function updateBookmarkButton() {
  if (!currentBook) return;
  const exists = (db.bookmarks || []).some(b => b.bookId === currentBook.id && b.chapterIndex === currentChapterIndex);
  $('btn-bookmark').classList.toggle('active', exists);
}

function toggleBookmark() {
  if (!currentBook) return;
  const idx = db.bookmarks.findIndex(b => b.bookId === currentBook.id && b.chapterIndex === currentChapterIndex);
  if (idx !== -1) {
    db.bookmarks.splice(idx, 1);
    showToast('已取消书签');
  } else {
    db.bookmarks.unshift({
      id: crypto.randomUUID(),
      bookId: currentBook.id,
      chapterIndex: currentChapterIndex,
      chapterTitle: currentChapters[currentChapterIndex]?.title || '',
      excerpt: (currentChapters[currentChapterIndex]?.text || '').slice(0, 60),
      createdAt: Date.now()
    });
    showToast('已添加书签');
  }
  persistDB();
  updateBookmarkButton();
}

// ==================== SPEECH (WINDOWS OFFLINE TTS) ====================

function segmentText(text) {
  return String(text || '')
    .replace(/\r\n/g, '\n')
    .split(/(?<=[。！？!?；;\n])/)
    .map(s => s.trim())
    .filter(s => s.length > 0);
}

function detectEnglishBook(text) {
  let han = 0;
  let latin = 0;
  const sample = String(text || '').slice(0, 3000);
  for (const ch of sample) {
    const code = ch.charCodeAt(0);
    if (code >= 0x4e00 && code <= 0x9fff) han++;
    else if ((code >= 65 && code <= 90) || (code >= 97 && code <= 122)) latin++;
  }
  return latin >= 40 && han * 10 < latin;
}

function curatedWindowsVoices() {
  const all = window.speechSynthesis ? window.speechSynthesis.getVoices() : [];
  const filtered = all.filter(v => {
    const lang = (v.lang || '').toLowerCase();
    return lang.startsWith('zh') || lang.startsWith('en-us') || lang.startsWith('en-gb');
  });

  // Sort natural/neural/Chinese voices first
  return filtered.map(v => {
    const lang = (v.lang || '').toLowerCase();
    const isZh = lang.startsWith('zh');
    const isNeural = /natural|neural|xiaoxiao|yunxi|xiaoyi|yunjian/i.test(v.name);
    let label = v.name.replace(/^Microsoft\s+/i, '');
    if (isZh) {
      label = `中文 · ${label}${isNeural ? '（自然）' : ''}`;
    } else {
      label = `英文 · ${label}（仅读英文书）`;
    }
    const rank = isZh ? (isNeural ? 0 : 1) : (isNeural ? 2 : 3);
    return { voice: v, uri: v.voiceURI, label, isZh, rank };
  }).sort((a, b) => a.rank - b.rank || a.label.localeCompare(b.label, 'zh-CN'));
}

function normalizeCustomTTSUrl(raw) {
  let u = String(raw || '').trim();
  if (!u) return '';
  if (!/^https?:\/\//i.test(u)) u = 'http://' + u;
  u = u.replace(/\/+$/, '');
  if (!/\/audio\/speech$/i.test(u)) {
    if (/\/v1$/i.test(u)) u += '/audio/speech';
    else {
      try {
        const parsed = new URL(u);
        if (!parsed.pathname || parsed.pathname === '/') u += '/v1/audio/speech';
      } catch (_) {}
    }
  }
  return u;
}

function getCustomTTSConfig() {
  const s = db?.settings || {};
  return {
    url: normalizeCustomTTSUrl(s.customTTSUrl || ''),
    rawUrl: s.customTTSUrl || '',
    model: (s.customTTSModel || 'kokoro').trim() || 'kokoro',
    voice: (s.customTTSVoice || 'zf_001').trim() || 'zf_001',
    apiKey: (s.customTTSApiKey || '').trim(),
  };
}

async function fetchCustomTTSBlob(text, cfg) {
  if (!cfg.url) throw new Error('请先填写自定义 TTS 接口地址');
  const headers = { 'Content-Type': 'application/json' };
  if (cfg.apiKey) headers['Authorization'] = `Bearer ${cfg.apiKey}`;
  const resp = await fetch(cfg.url, {
    method: 'POST',
    headers,
    body: JSON.stringify({
      model: cfg.model,
      input: text,
      voice: cfg.voice,
      response_format: 'mp3',
      speed: 1.0,
    }),
  });
  if (!resp.ok) {
    const errText = await resp.text().catch(() => '');
    throw new Error(`HTTP ${resp.status}${errText ? '：' + errText.slice(0, 80) : ''}`);
  }
  const blob = await resp.blob();
  if (!blob || blob.size < 64) throw new Error('接口未返回有效音频数据');
  return blob;
}

function stopCustomAudio() {
  if (speech.customAudio) {
    try {
      speech.customAudio.pause();
      speech.customAudio.src = '';
    } catch (_) {}
    speech.customAudio = null;
  }
  if (speech.customAudioUrl) {
    try { URL.revokeObjectURL(speech.customAudioUrl); } catch (_) {}
    speech.customAudioUrl = null;
  }
}

function populateVoiceSelect() {
  speech.voices = curatedWindowsVoices();
  const sel = $('speech-voice');
  const current = db?.settings?.speechVoiceURI || '';
  sel.innerHTML = `<option value="">自动优选（中文书不切英文，英文书自动切英文）</option>`;
  const customCfg = getCustomTTSConfig();
  if (customCfg.url) {
    const opt = document.createElement('option');
    opt.value = 'custom:openai';
    opt.textContent = `自定义 TTS 接口（${customCfg.voice}）`;
    if (current === 'custom:openai') opt.selected = true;
    sel.appendChild(opt);
  }
  for (const v of speech.voices) {
    const opt = document.createElement('option');
    opt.value = v.uri;
    opt.textContent = v.label;
    if (v.uri === current) opt.selected = true;
    sel.appendChild(opt);
  }
}

function resolveSpeechVoice() {
  const chosenURI = db.settings.speechVoiceURI || '';
  if (chosenURI) {
    const match = speech.voices.find(v => v.uri === chosenURI);
    if (match && (speech.isEnglishBook || match.isZh)) {
      return match.voice;
    }
  }
  if (!speech.isEnglishBook) {
    const bestZh = speech.voices.find(v => v.isZh);
    return bestZh ? bestZh.voice : null;
  }
  const bestEn = speech.voices.find(v => !v.isZh);
  return bestEn ? bestEn.voice : null;
}

function startSpeech(chapterIdx, startSnippet = null, preferredIndex = null) {
  if (!currentChapters.length) return;
  const text = currentChapters[chapterIdx]?.text || '';
  const segs = segmentText(text);
  if (!segs.length) {
    showToast('当前章节没有可朗读文字');
    return;
  }
  stopSpeech(false);
  speech.spokenChapterIndex = chapterIdx;
  speech.segments = segs;
  speech.isEnglishBook = detectEnglishBook(text);
  speech.autoFollow = true;

  let idx = 0;
  if (preferredIndex !== null && preferredIndex >= 0 && preferredIndex < segs.length) {
    idx = preferredIndex;
  } else if (startSnippet) {
    const needle = startSnippet.trim().slice(0, 24);
    const found = segs.findIndex(s => s.includes(needle) || needle.includes(s));
    if (found !== -1) idx = found;
  }
  speech.index = idx;
  configureSleepTimer();
  speakCurrentSentence();
}

function speakCurrentSentence() {
  if (speech.index < 0 || speech.index >= speech.segments.length) {
    handleSpeechChapterEnd();
    return;
  }
  speech.generation += 1;
  const token = speech.generation;
  if (window.speechSynthesis) window.speechSynthesis.cancel();
  stopCustomAudio();

  const sentence = speech.segments[speech.index];
  speech.state = 'playing';
  window.echoAPI.setPowerBlocker(true);
  updateSpeechUI(sentence);

  if (currentBook) {
    currentBook.lastSpokenChapterIndex = speech.spokenChapterIndex;
    currentBook.lastSpokenSentenceIndex = speech.index;
    const now = Date.now();
    if (!speech.lastPersistAt || now - speech.lastPersistAt >= 15000) {
      speech.lastPersistAt = now;
      persistDB();
    }
  }
  if (speech.spokenChapterIndex === currentChapterIndex) {
    highlightSpokenInDOM(sentence);
  }

  const spokenText = speech.isEnglishBook ? sentence : correctChinesePronunciation(sentence);

  if ((db.settings.speechVoiceURI || '') === 'custom:openai') {
    speakCurrentWithCustomTTS(spokenText, speech.index, token);
    return;
  }

  const u = new SpeechSynthesisUtterance(spokenText);
  const voice = resolveSpeechVoice();
  if (voice) u.voice = voice;
  u.lang = speech.isEnglishBook ? 'en-US' : 'zh-CN';
  u.rate = db.settings.speechSpeed || 1.0;
  u.volume = 1.0;
  u.onend = () => {
    if (speech.generation !== token || speech.state !== 'playing') return;
    speech.index += 1;
    speakCurrentSentence();
  };
  setTimeout(() => {
    if (speech.generation !== token || speech.state !== 'playing') return;
    window.speechSynthesis.speak(u);
  }, 50);
}

function speakCurrentWithCustomTTS(spokenText, idx, token) {
  const cfg = getCustomTTSConfig();
  const playBlob = (blob) => {
    if (speech.generation !== token || speech.state !== 'playing') return;
    stopCustomAudio();
    const url = URL.createObjectURL(blob);
    speech.customAudioUrl = url;
    const audio = new Audio(url);
    audio.playbackRate = db.settings.speechSpeed || 1.0;
    speech.customAudio = audio;
    audio.onended = () => {
      if (speech.generation !== token || speech.state !== 'playing') return;
      speech.index += 1;
      speakCurrentSentence();
    };
    audio.onerror = () => {
      if (speech.generation !== token) return;
      showToast('自定义 TTS 音频播放失败');
      pauseSpeech();
    };
    audio.play().catch((err) => {
      if (speech.generation !== token) return;
      showToast('自定义 TTS 播放失败：' + (err?.message || err));
      pauseSpeech();
    });

    // 后台预取下一句，切句零缝隙
    const nextIdx = idx + 1;
    if (nextIdx < speech.segments.length && (!speech.customPrefetch || speech.customPrefetch.idx !== nextIdx)) {
      const nextRaw = speech.segments[nextIdx];
      const nextSpoken = speech.isEnglishBook ? nextRaw : correctChinesePronunciation(nextRaw);
      fetchCustomTTSBlob(nextSpoken, cfg)
        .then((nextBlob) => {
          if (speech.generation === token) {
            speech.customPrefetch = { idx: nextIdx, blob: nextBlob };
          }
        })
        .catch(() => {});
    }
  };

  if (speech.customPrefetch && speech.customPrefetch.idx === idx && speech.customPrefetch.blob) {
    const cached = speech.customPrefetch.blob;
    speech.customPrefetch = null;
    playBlob(cached);
    return;
  }

  fetchCustomTTSBlob(spokenText, cfg)
    .then(playBlob)
    .catch((err) => {
      if (speech.generation !== token) return;
      showToast('自定义 TTS 请求失败：' + (err?.message || err));
      pauseSpeech();
    });
}

function pauseSpeech() {
  if (speech.state !== 'playing') return;
  speech.generation += 1;
  if (window.speechSynthesis) window.speechSynthesis.cancel();
  stopCustomAudio();
  speech.state = 'paused';
  window.echoAPI.setPowerBlocker(false);
  if (currentBook) {
    speech.lastPersistAt = Date.now();
    persistDB();
  }
  updateSpeechUI(speech.segments[speech.index] || '');
}

function resumeSpeech() {
  if (speech.state !== 'paused') return;
  speakCurrentSentence();
}

function stopSpeech(resetSleep = true) {
  speech.generation += 1;
  if (window.speechSynthesis) window.speechSynthesis.cancel();
  stopCustomAudio();
  speech.customPrefetch = null;
  speech.state = 'idle';
  if (currentBook) {
    speech.lastPersistAt = Date.now();
    persistDB();
  }
  window.echoAPI.setPowerBlocker(false);
  unwrapMarks('echo-tts');
  if (resetSleep) {
    clearTimeout(speech.sleepTimerId);
    speech.sleepTimerId = null;
    speech.sleepOption = 0;
    $('speech-sleep').value = '0';
  }
  updateReaderChromeVisibility();
  $('btn-speech').classList.remove('active');
}

function toggleSpeechWithResume() {
  if (speech.state === 'playing') { pauseSpeech(); return; }
  if (speech.state === 'paused') { resumeSpeech(); return; }
  if (!currentBook) return;
  const savedChap = currentBook.lastSpokenChapterIndex || 0;
  const savedIdx = currentBook.lastSpokenSentenceIndex || 0;
  if (savedChap === currentChapterIndex && savedIdx > 0) {
    startSpeech(currentChapterIndex, null, savedIdx);
    showToast(`已从上次朗读的第 ${savedIdx + 1} 句继续`);
  } else {
    startSpeech(currentChapterIndex, null, 0);
  }
}

function handleSpeechChapterEnd() {
  if (speech.sleepOption === -1) {
    stopSpeech(true);
    showToast('本章朗读结束，已自动停止');
    return;
  }
  if (speech.spokenChapterIndex + 1 < currentChapters.length) {
    const wasFollowing = speech.autoFollow && currentChapterIndex === speech.spokenChapterIndex;
    const nextChap = speech.spokenChapterIndex + 1;
    if (wasFollowing) {
      currentChapterIndex = nextChap;
      renderChapter(0);
    }
    startSpeech(nextChap, null, 0);
    speech.autoFollow = wasFollowing;
  } else {
    stopSpeech(true);
    showToast('全书朗读完成');
  }
}

function configureSleepTimer() {
  clearTimeout(speech.sleepTimerId);
  speech.sleepTimerId = null;
  if (speech.sleepOption > 0) {
    speech.sleepTimerId = setTimeout(() => {
      stopSpeech(true);
      showToast('定时停止已到，已暂停朗读');
    }, speech.sleepOption * 60 * 1000);
  }
}

function updateSpeechUI(sentence) {
  $('speech-sentence-btn').textContent = sentence || '准备朗读…';
  $('speech-play-pause').textContent = speech.state === 'playing' ? '⏸' : '▶';
  $('speech-counter').textContent = `${speech.index + 1}/${Math.max(speech.segments.length, 1)}`;
  $('btn-speech').classList.toggle('active', speech.state !== 'idle');
  updateReaderChromeVisibility();
}

function jumpToSpokenLocation() {
  if (speech.state === 'idle') return;
  speech.autoFollow = true;
  if (currentChapterIndex !== speech.spokenChapterIndex) {
    currentChapterIndex = speech.spokenChapterIndex;
    renderChapter(0);
    setTimeout(scrollToSpokenMark, 120);
  } else {
    scrollToSpokenMark();
  }
  showToast('已回到朗读处');
}

function scrollToSpokenMark() {
  const mark = $('reader-article').querySelector('mark.echo-tts');
  if (!mark) return;
  const vp = $('reader-viewport');
  if (isPaginated()) {
    recalcPages();
    const rect = mark.getBoundingClientRect();
    const vpRect = vp.getBoundingClientRect();
    const absLeft = (rect.left - vpRect.left) + vp.scrollLeft;
    const target = Math.min(Math.max(Math.floor(absLeft / Math.max(vp.clientWidth, 320)), 0), Math.max(totalPageCount - 1, 0));
    goToPage(target, true);
  } else {
    mark.scrollIntoView({ behavior: 'smooth', block: 'center' });
  }
}

// ==================== MODALS ====================

function openModal(title, renderFn) {
  $('modal-title').textContent = title;
  const body = $('modal-body');
  body.innerHTML = '';
  renderFn(body);
  $('modal-backdrop').classList.remove('hidden');
}

function closeModal() {
  $('modal-backdrop').classList.add('hidden');
}

function showTOCPanel() {
  openModal('目录', (body) => {
    currentChapters.forEach((c, idx) => {
      const btn = document.createElement('button');
      btn.className = `toc-item${idx === currentChapterIndex ? ' active' : ''}`;
      btn.textContent = c.title;
      btn.onclick = () => {
        currentChapterIndex = idx;
        renderChapter(0);
        closeModal();
      };
      body.appendChild(btn);
    });
  });
}

function showSearchPanel() {
  openModal('全书搜索', (body) => {
    const row = document.createElement('div');
    row.className = 'slider-row';
    row.innerHTML = `<input id="modal-search-input" type="search" placeholder="输入中英文关键词回车搜索…" style="flex:1;padding:8px 10px;border:1px solid #d1d5db;border-radius:8px;" /><button id="modal-search-go" class="primary-btn">搜索</button>`;
    const results = document.createElement('div');
    results.style.display = 'flex';
    results.style.flexDirection = 'column';
    results.style.gap = '8px';
    body.append(row, results);

    const run = () => {
      const q = ($('modal-search-input').value || '').trim().toLowerCase();
      results.innerHTML = '';
      if (!q) return;
      let count = 0;
      currentChapters.forEach((chap, idx) => {
        const lower = (chap.text || '').toLowerCase();
        const pos = lower.indexOf(q);
        if (pos !== -1 && count < 60) {
          count++;
          const start = Math.max(0, pos - 24);
          const snippet = chap.text.slice(start, start + 90).replace(/\s+/g, ' ');
          const item = document.createElement('button');
          item.className = 'toc-item';
          item.innerHTML = `<div style="font-size:12px;color:#3984ed;font-weight:600">${escapeHtml(chap.title)}</div><div style="font-size:13px;color:#374151">…${escapeHtml(snippet)}…</div>`;
          item.onclick = () => {
            currentChapterIndex = idx;
            renderChapter(0);
            closeModal();
          };
          results.appendChild(item);
        }
      });
      if (count === 0) results.innerHTML = `<div style="color:#6b7280;text-align:center;padding:24px;">未找到匹配内容</div>`;
    };
    row.querySelector('#modal-search-go').onclick = run;
    row.querySelector('#modal-search-input').onkeydown = (e) => { if (e.key === 'Enter') run(); };
    setTimeout(() => row.querySelector('#modal-search-input').focus(), 30);
  });
}

function showAnnotationsPanel() {
  openModal('划线、批注与书签', (body) => {
    const hList = (db.highlights || []).filter(h => h.bookId === currentBook.id);
    const bList = (db.bookmarks || []).filter(b => b.bookId === currentBook.id);

    const exportBtn = document.createElement('button');
    exportBtn.className = 'primary-btn';
    exportBtn.textContent = '📄 导出全书笔记为 Markdown (.md)';
    exportBtn.disabled = hList.length === 0 && bList.length === 0;
    exportBtn.onclick = async () => {
      const lines = [`# ${currentBook.title} — 阅声笔记`, ''];
      if (hList.length) {
        lines.push('## 划线与批注', '');
        for (const h of hList) {
          lines.push(`### ${h.chapterTitle}`, `> ${h.quote}`);
          if (h.note) lines.push('', `**批注**：${h.note}`);
          lines.push('');
        }
      }
      if (bList.length) {
        lines.push('## 书签', '');
        for (const b of bList) lines.push(`- **${b.chapterTitle}**：${b.excerpt}`);
      }
      const res = await window.echoAPI.exportMarkdown({ title: currentBook.title, markdown: lines.join('\n') });
      if (res.saved) showToast('已导出 Markdown 笔记文件');
    };
    body.appendChild(exportBtn);

    const hTitle = document.createElement('div');
    hTitle.className = 'settings-label';
    hTitle.textContent = `划线与批注（${hList.length}）`;
    body.appendChild(hTitle);

    if (!hList.length) {
      const p = document.createElement('div');
      p.style.cssText = 'font-size:13px;color:#6b7280;';
      p.textContent = '在正文中选中文字即可划线或写批注。';
      body.appendChild(p);
    } else {
      for (const h of hList) {
        const card = document.createElement('div');
        card.className = 'note-card';
        card.innerHTML = `
          <div class="note-card-head">
            <span>${escapeHtml(h.chapterTitle)}</span>
            <button class="ghost-btn small" style="color:#dc2626">删除</button>
          </div>
          <div class="note-quote">${escapeHtml(h.quote)}</div>
          ${h.note ? `<div class="note-comment">${escapeHtml(h.note)}</div>` : ''}
        `;
        card.querySelector('button').onclick = (e) => {
          e.stopPropagation();
          db.highlights = db.highlights.filter(x => x.id !== h.id);
          persistDB();
          applyHighlightsToDOM();
          showAnnotationsPanel();
        };
        card.onclick = () => {
          currentChapterIndex = h.chapterIndex;
          renderChapter(0);
          closeModal();
        };
        body.appendChild(card);
      }
    }

    const bTitle = document.createElement('div');
    bTitle.className = 'settings-label';
    bTitle.textContent = `书签（${bList.length}）`;
    body.appendChild(bTitle);
    for (const b of bList) {
      const btn = document.createElement('button');
      btn.className = 'toc-item';
      btn.textContent = `🔖 ${b.chapterTitle}`;
      btn.onclick = () => {
        currentChapterIndex = b.chapterIndex;
        renderChapter(0);
        closeModal();
      };
      body.appendChild(btn);
    }
  });
}

function showNoteEditor(quote, existing = null) {
  openModal(existing ? '编辑批注与划线' : '添加划线与批注', (body) => {
    let color = existing ? existing.color : 'yellow';
    const qBox = document.createElement('div');
    qBox.className = 'note-quote';
    qBox.textContent = quote;

    const colorRow = document.createElement('div');
    colorRow.style.cssText = 'display:flex;gap:10px;align-items:center;';
    Object.keys(HL_COLORS).forEach(k => {
      const dot = document.createElement('button');
      dot.className = `hl-dot ${k}`;
      dot.style.outline = k === color ? '2px solid #1f2329' : 'none';
      dot.onclick = () => {
        color = k;
        colorRow.querySelectorAll('.hl-dot').forEach(d => d.style.outline = 'none');
        dot.style.outline = '2px solid #1f2329';
      };
      colorRow.appendChild(dot);
    });

    const ta = document.createElement('textarea');
    ta.rows = 4;
    ta.placeholder = '写下你的想法或批注…';
    ta.value = existing ? existing.note : '';
    ta.style.cssText = 'width:100%;padding:10px;border:1px solid #d1d5db;border-radius:8px;font-family:inherit;font-size:14px;';

    const btnRow = document.createElement('div');
    btnRow.style.cssText = 'display:flex;justify-content:flex-end;gap:10px;';
    if (existing) {
      const del = document.createElement('button');
      del.className = 'secondary-btn';
      del.style.color = '#dc2626';
      del.textContent = '删除划线';
      del.onclick = () => {
        db.highlights = db.highlights.filter(x => x.id !== existing.id);
        persistDB();
        applyHighlightsToDOM();
        closeModal();
        showToast('已删除划线');
      };
      btnRow.appendChild(del);
    }
    const save = document.createElement('button');
    save.className = 'primary-btn';
    save.textContent = '保存';
    save.onclick = () => {
      if (existing) {
        existing.note = ta.value.trim();
        existing.color = color;
        persistDB();
        applyHighlightsToDOM();
        showToast('已更新批注');
      } else {
        addHighlight(quote, ta.value, color);
      }
      closeModal();
    };
    btnRow.appendChild(save);
    body.append(qBox, colorRow, ta, btnRow);
    setTimeout(() => ta.focus(), 30);
  });
}

function showSettingsPanel() {
  openModal('字体、排版与主题', (body) => {
    const s = db.settings;

    // 1. Font & Size at the VERY TOP
    const gFont = document.createElement('div');
    gFont.className = 'settings-group';
    gFont.innerHTML = `<div class="settings-label" style="display:flex;justify-content:space-between;align-items:center;"><span>字体与字号</span><span id="lbl-size-top" style="font-variant-numeric:tabular-nums;opacity:0.75;">${s.fontSize} pt</span></div>`;

    const presetRow = document.createElement('div');
    presetRow.className = 'chip-grid';
    presetRow.style.gridTemplateColumns = 'repeat(4, 1fr)';
    presetRow.style.marginBottom = '10px';
    FONT_SIZE_PRESETS.forEach((p) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${Math.abs(s.fontSize - p.size) < 0.5 ? ' active' : ''}`;
      btn.textContent = p.label;
      btn.onclick = () => {
        s.fontSize = p.size;
        applyReaderSettings();
        persistDB();
        showSettingsPanel();
      };
      presetRow.appendChild(btn);
    });
    gFont.appendChild(presetRow);

    const nearestStepIdx = () => {
      let best = 0;
      let bestDiff = Infinity;
      FONT_SIZE_STEPS.forEach((val, i) => {
        const d = Math.abs(val - s.fontSize);
        if (d < bestDiff) { bestDiff = d; best = i; }
      });
      return best;
    };
    const sizeRow = document.createElement('div');
    sizeRow.className = 'slider-row';
    sizeRow.style.gap = '8px';
    sizeRow.innerHTML = `<button type="button" id="btn-font-dec" class="chip-btn" style="padding:4px 10px;">A-</button><input id="rng-font-step" type="range" min="0" max="${FONT_SIZE_STEPS.length - 1}" step="1" value="${nearestStepIdx()}" style="flex:1;" /><button type="button" id="btn-font-inc" class="chip-btn" style="padding:4px 10px;">A+</button>`;
    const syncSize = (idx) => {
      const clamped = Math.max(0, Math.min(FONT_SIZE_STEPS.length - 1, idx));
      s.fontSize = FONT_SIZE_STEPS[clamped];
      applyReaderSettings();
      persistDB();
      showSettingsPanel();
    };
    sizeRow.querySelector('#btn-font-dec').onclick = () => syncSize(nearestStepIdx() - 1);
    sizeRow.querySelector('#btn-font-inc').onclick = () => syncSize(nearestStepIdx() + 1);
    sizeRow.querySelector('#rng-font-step').oninput = (e) => {
      const idx = Number(e.target.value);
      s.fontSize = FONT_SIZE_STEPS[idx];
      const lbl = gFont.querySelector('#lbl-size-top');
      if (lbl) lbl.textContent = `${s.fontSize} pt`;
      applyReaderSettings();
      persistDB();
    };
    gFont.appendChild(sizeRow);

    const weightRow = document.createElement('div');
    weightRow.className = 'chip-grid';
    weightRow.style.gridTemplateColumns = 'repeat(2, 1fr)';
    weightRow.style.margin = '10px 0';
    [['light', '轻盈字重'], ['regular', '标准字重']].forEach(([wKey, wLabel]) => {
      const active = (s.fontWeight || 'regular') === wKey;
      const btn = document.createElement('button');
      btn.className = `chip-btn${active ? ' active' : ''}`;
      btn.textContent = wLabel;
      btn.onclick = () => {
        s.fontWeight = wKey;
        applyReaderSettings();
        persistDB();
        showSettingsPanel();
      };
      weightRow.appendChild(btn);
    });
    gFont.appendChild(weightRow);

    const fontGrid = document.createElement('div');
    fontGrid.className = 'chip-grid';
    fontGrid.style.gridTemplateColumns = 'repeat(2, 1fr)';
    const activeFontKey = FONTS[s.fontFamily] ? s.fontFamily : (s.fontFamily === 'yahei' || s.fontFamily === 'heiti' ? 'inter' : s.fontFamily === 'fangsong' ? 'songti' : 'wenkai');
    Object.entries(FONTS).forEach(([key, f]) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${activeFontKey === key ? ' active' : ''}`;
      btn.innerHTML = `<div style="font-family:${f.css};font-weight:${s.fontWeight === 'light' ? 300 : 400};font-size:17px;margin-bottom:2px;">${f.sample}</div><div>${f.name}</div><div style="font-size:11px;opacity:0.65;">${f.sub}</div>`;
      btn.onclick = () => {
        s.fontFamily = key;
        applyReaderSettings();
        persistDB();
        showSettingsPanel();
      };
      fontGrid.appendChild(btn);
    });
    gFont.appendChild(fontGrid);
    body.appendChild(gFont);

    // 2. Theme
    const gTheme = document.createElement('div');
    gTheme.className = 'settings-group';
    gTheme.innerHTML = `<div class="settings-label">阅读主题</div>`;
    const themeGrid = document.createElement('div');
    themeGrid.className = 'chip-grid';
    Object.entries(THEMES).forEach(([key, t]) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${s.theme === key ? ' active' : ''}`;
      btn.style.background = t.bg;
      btn.style.color = t.fg;
      btn.textContent = t.name;
      btn.onclick = () => {
        s.theme = key;
        applyReaderSettings();
        persistDB();
        showSettingsPanel();
      };
      themeGrid.appendChild(btn);
    });
    gTheme.appendChild(themeGrid);
    body.appendChild(gTheme);

    // 3. Layout & Turn Mode
    const gLayout = document.createElement('div');
    gLayout.className = 'settings-group';
    gLayout.innerHTML = `<div class="settings-label">页面布局与翻页</div>`;
    const layRow = document.createElement('div');
    layRow.className = 'chip-grid';
    [
      ['单页', () => { s.pageLayout = 'single'; }, s.pageLayout === 'single'],
      ['双页', () => { s.pageLayout = 'double'; }, s.pageLayout === 'double'],
      ['左右翻页', () => { s.turnMode = 'paginated'; }, s.turnMode === 'paginated'],
      ['上下滚动', () => { s.pageLayout = 'single'; s.turnMode = 'scroll'; }, s.pageLayout === 'single' && s.turnMode === 'scroll']
    ].forEach(([label, fn, active]) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${active ? ' active' : ''}`;
      btn.textContent = label;
      btn.onclick = () => { fn(); applyReaderSettings(); persistDB(); showSettingsPanel(); };
      layRow.appendChild(btn);
    });
    gLayout.appendChild(layRow);
    body.appendChild(gLayout);

    // 4. Spacing
    const gSpace = document.createElement('div');
    gSpace.className = 'settings-group';
    gSpace.innerHTML = `<div class="settings-label">间距与缩进</div>`;
    const lhRow = document.createElement('div');
    lhRow.className = 'slider-row';
    lhRow.innerHTML = `<span>行距 <b id="lbl-lh">${s.lineHeight}</b></span><input type="range" min="1.35" max="2.3" step="0.05" value="${s.lineHeight}" />`;
    lhRow.querySelector('input').oninput = (e) => {
      s.lineHeight = Number(e.target.value);
      lhRow.querySelector('#lbl-lh').textContent = s.lineHeight;
      applyReaderSettings();
      persistDB();
    };
    const padRow = document.createElement('div');
    padRow.className = 'slider-row';
    padRow.innerHTML = `<span>页边距 <b id="lbl-pad">${s.horizontalPadding}</b></span><input type="range" min="16" max="110" step="4" value="${s.horizontalPadding}" />`;
    padRow.querySelector('input').oninput = (e) => {
      s.horizontalPadding = Number(e.target.value);
      padRow.querySelector('#lbl-pad').textContent = s.horizontalPadding;
      applyReaderSettings();
      persistDB();
    };
    const indentRow = document.createElement('label');
    indentRow.style.cssText = 'display:flex;align-items:center;gap:8px;font-size:13px;cursor:pointer;';
    indentRow.innerHTML = `<input type="checkbox" ${s.firstLineIndent ? 'checked' : ''} /> 段首缩进（首行空两格）`;
    indentRow.querySelector('input').onchange = (e) => {
      s.firstLineIndent = e.target.checked;
      applyReaderSettings();
      persistDB();
    };
    gSpace.append(lhRow, padRow, indentRow);
    body.appendChild(gSpace);

    // 4.5 自定义 TTS 接口（OpenAI /v1/audio/speech 兼容）
    const gCustomTTS = document.createElement('div');
    gCustomTTS.className = 'settings-group';
    gCustomTTS.innerHTML = `<div class="settings-label">自定义 TTS 接口（OpenAI /v1/audio/speech）</div>`;
    const mkInput = (placeholder, val, type = 'text') => {
      const inp = document.createElement('input');
      inp.type = type;
      inp.placeholder = placeholder;
      inp.value = val || '';
      inp.style.cssText = 'width:100%;box-sizing:border-box;padding:7px 10px;border-radius:8px;border:1px solid rgba(128,128,128,0.28);background:transparent;color:inherit;font-size:12.5px;margin-bottom:7px;';
      return inp;
    };
    const inpUrl = mkInput('接口地址（如 http://127.0.0.1:8880/v1/audio/speech）', s.customTTSUrl);
    const inpModel = mkInput('Model（如 kokoro / tts-1 / cosyvoice）', s.customTTSModel || 'kokoro');
    const inpVoice = mkInput('Voice 音色名（如 zf_001 / zm_009 / alloy）', s.customTTSVoice || 'zf_001');
    const inpKey = mkInput('API Key（本机/局域网服务可留空）', s.customTTSApiKey, 'password');

    const saveCustomCfg = () => {
      s.customTTSUrl = inpUrl.value.trim();
      s.customTTSModel = inpModel.value.trim() || 'kokoro';
      s.customTTSVoice = inpVoice.value.trim() || 'zf_001';
      s.customTTSApiKey = inpKey.value.trim();
      speech.customPrefetch = null;
      persistDB();
      populateVoiceSelect();
    };
    [inpUrl, inpModel, inpVoice, inpKey].forEach((el) => { el.onchange = saveCustomCfg; });

    const ttsBtnRow = document.createElement('div');
    ttsBtnRow.style.cssText = 'display:flex;gap:8px;align-items:center;margin-top:2px;';
    const testBtn = document.createElement('button');
    testBtn.className = 'chip-btn';
    testBtn.textContent = '试听测试';
    const enableBtn = document.createElement('button');
    enableBtn.className = `chip-btn${s.speechVoiceURI === 'custom:openai' ? ' active' : ''}`;
    enableBtn.textContent = s.speechVoiceURI === 'custom:openai' ? '当前已启用' : '启用此接口';
    const statusSpan = document.createElement('span');
    statusSpan.style.cssText = 'font-size:12px;opacity:0.8;';

    testBtn.onclick = async () => {
      saveCustomCfg();
      testBtn.disabled = true;
      statusSpan.textContent = '请求中…';
      try {
        const blob = await fetchCustomTTSBlob('你好，这里是阅声自定义语音试听测试，祝你阅读愉快。', getCustomTTSConfig());
        const url = URL.createObjectURL(blob);
        const a = new Audio(url);
        a.onended = () => URL.revokeObjectURL(url);
        await a.play();
        statusSpan.textContent = '✓ 试听成功';
      } catch (err) {
        statusSpan.textContent = '✕ ' + (err?.message || err);
      } finally {
        testBtn.disabled = false;
      }
    };
    enableBtn.onclick = () => {
      saveCustomCfg();
      if (!getCustomTTSConfig().url) {
        statusSpan.textContent = '请先填写接口地址';
        return;
      }
      s.speechVoiceURI = 'custom:openai';
      persistDB();
      populateVoiceSelect();
      showToast('已切换为自定义 TTS 接口朗读');
      showSettingsPanel();
    };
    ttsBtnRow.append(testBtn, enableBtn, statusSpan);
    gCustomTTS.append(inpUrl, inpModel, inpVoice, inpKey, ttsBtnRow);
    body.appendChild(gCustomTTS);

    // 5. 关于与更新
    const gAbout = document.createElement('div');
    gAbout.className = 'settings-group';
    gAbout.innerHTML = `<div class="settings-label">关于与更新</div>`;
    const aboutRow = document.createElement('div');
    aboutRow.className = 'slider-row';
    aboutRow.innerHTML = `<span>当前版本 <b id="lbl-version">…</b></span>`;
    const checkBtn = document.createElement('button');
    checkBtn.className = 'chip-btn';
    checkBtn.id = 'btn-check-update';
    checkBtn.textContent = '检查更新';
    aboutRow.appendChild(checkBtn);
    gAbout.appendChild(aboutRow);
    body.appendChild(gAbout);

    window.echoAPI.getAppVersion().then((v) => {
      const el = $('lbl-version');
      if (el) el.textContent = v || '未知';
    });
    checkBtn.onclick = async () => {
      checkBtn.textContent = '检查中…';
      const res = await window.echoAPI.checkForUpdates();
      checkBtn.textContent = '检查更新';
      if (res && res.state === 'available') showToast(`发现新版本 ${res.version}，正在下载…`);
      else if (res && res.state === 'not-available') showToast('当前已是最新版本');
      else if (res && res.state === 'dev') showToast(res.message || '开发模式不检查更新');
      else if (res && res.state === 'error') showToast(`检查失败：${res.message || '网络错误'}`);
    };
  });
}

// ==================== EVENT WIRING ====================

function wireEvents() {
  // Sidebar navigation
  document.querySelectorAll('.sidebar .nav-item[data-nav]').forEach(btn => {
    btn.onclick = () => {
      currentNav = btn.dataset.nav;
      updateNavActive();
      renderLibrary();
    };
  });

  $('library-search').oninput = () => renderLibrary();
  $('library-sort').onchange = () => renderLibrary();

  $('btn-new-collection').onclick = () => {
    const name = prompt('输入新分组名称：');
    if (name && name.trim() && !db.collections.includes(name.trim())) {
      db.collections.push(name.trim());
      persistDB();
      renderCollections();
    }
  };

  const doImport = async () => {
    const res = await window.echoAPI.importDialog();
    if (res.imported > 0 || res.skipped > 0) {
      await refreshLibrary();
      showToast(`已导入 ${res.imported} 本${res.skipped ? `（跳过重复 ${res.skipped} 本）` : ''}`);
    }
    if (res.errors.length) showToast(`部分导入失败：${res.errors[0]}`);
  };
  $('btn-import').onclick = doImport;
  $('btn-import-empty').onclick = doImport;

  const chooseFolderBtn = $('btn-choose-folder');
  if (chooseFolderBtn) {
    chooseFolderBtn.onclick = async () => {
      const res = await window.echoAPI.chooseLibraryFolder();
      if (res && res.changed) {
        await refreshLibrary();
        const prefix = res.migrated ? `已迁移原书库到「${res.folderName}」` : `已关联「${res.folderName}」`;
        showToast(`${prefix}${res.added ? `，并扫描上架 ${res.added} 本书` : ''}`);
      }
    };
  }
  const openFolderBtn = $('btn-open-folder');
  if (openFolderBtn) {
    openFolderBtn.onclick = () => window.echoAPI.openLibraryFolder();
  }
  const scanFolderBtn = $('btn-scan-folder');
  if (scanFolderBtn) {
    scanFolderBtn.onclick = async () => {
      const res = await window.echoAPI.scanLibraryFolder();
      await refreshLibrary();
      showToast(res && res.added > 0 ? `扫描完成，新增 ${res.added} 本书` : '扫描完成，书库已是最新');
    };
  }
  $('btn-backup').onclick = async () => {
    const res = await window.echoAPI.exportBackup();
    if (res.saved) showToast('已导出完整本地备份 (.zip)');
  };
  $('btn-restore').onclick = async () => {
    try {
      const res = await window.echoAPI.restoreBackup();
      if (res.restored) {
        await refreshLibrary();
        showToast('已从本地备份恢复书库');
      }
    } catch (err) {
      showToast(`恢复失败：${err.message}`);
    }
  };

  // Drag & Drop import
  const dz = $('drop-zone');
  dz.ondragover = (e) => { e.preventDefault(); dz.classList.add('drag-over'); };
  dz.ondragleave = () => dz.classList.remove('drag-over');
  dz.ondrop = async (e) => {
    e.preventDefault();
    dz.classList.remove('drag-over');
    const paths = [...e.dataTransfer.files].map(f => f.path).filter(Boolean);
    if (!paths.length) return;
    const res = await window.echoAPI.importPaths(paths);
    await refreshLibrary();
    showToast(`已导入 ${res.imported} 本${res.skipped ? `（跳过重复 ${res.skipped} 本）` : ''}`);
  };

  // Reader toolbar
  $('btn-back-library').onclick = closeReader;
  $('btn-toc').onclick = showTOCPanel;
  $('reader-book-title').parentElement.style.cursor = 'pointer';
  $('reader-book-title').parentElement.title = '点击查看全书章节目录';
  $('reader-book-title').parentElement.onclick = showTOCPanel;
  $('btn-search').onclick = showSearchPanel;
  $('btn-annotations').onclick = showAnnotationsPanel;
  $('btn-bookmark').onclick = toggleBookmark;
  $('btn-speech').onclick = toggleSpeechWithResume;
  $('btn-layout-toggle').onclick = () => {
    db.settings.pageLayout = db.settings.pageLayout === 'double' ? 'single' : 'double';
    applyReaderSettings();
    persistDB();
    showToast(db.settings.pageLayout === 'double' ? '已切换为双页排版' : '已切换为单页排版');
  };
  $('btn-settings').onclick = showSettingsPanel;

  // Sliders & Chapter nav
  $('btn-prev-chapter').onclick = () => { if (currentChapterIndex > 0) { currentChapterIndex--; renderChapter(0); } };
  $('btn-next-chapter').onclick = () => { if (currentChapterIndex + 1 < currentChapters.length) { currentChapterIndex++; renderChapter(0); } };
  $('btn-prev-page').onclick = () => {
    if (isPaginated()) goToPage(currentPageIndex - 1, true);
    else $('reader-viewport').scrollBy({ top: -Math.max($('reader-viewport').clientHeight * 0.85, 200), behavior: 'smooth' });
  };
  $('btn-next-page').onclick = () => {
    if (isPaginated()) goToPage(currentPageIndex + 1, true);
    else $('reader-viewport').scrollBy({ top: Math.max($('reader-viewport').clientHeight * 0.85, 200), behavior: 'smooth' });
  };
  const onSliderChange = (e) => {
    currentChapterIndex = Number(e.target.value);
    renderChapter(0);
  };
  $('chapter-slider').oninput = onSliderChange;
  $('footer-slider').oninput = onSliderChange;

  // Speech bar controls
  $('speech-play-pause').onclick = toggleSpeechWithResume;
  $('speech-prev').onclick = () => { if (speech.index > 0) { speech.index--; speakCurrentSentence(); } };
  $('speech-next').onclick = () => { speech.index++; speakCurrentSentence(); };
  $('speech-close').onclick = () => stopSpeech(true);
  $('speech-locate').onclick = jumpToSpokenLocation;
  $('speech-sentence-btn').onclick = jumpToSpokenLocation;
  $('speech-speed').onchange = (e) => {
    db.settings.speechSpeed = Number(e.target.value);
    persistDB();
    if (speech.state === 'playing') speakCurrentSentence();
  };
  $('speech-voice').onchange = (e) => {
    db.settings.speechVoiceURI = e.target.value;
    persistDB();
    if (speech.state === 'playing') speakCurrentSentence();
  };
  $('speech-sleep').onchange = (e) => {
    speech.sleepOption = Number(e.target.value);
    configureSleepTimer();
  };

  // Selection bar (智能悬浮在选区下方，与豆包/PopClip 等选区上方第三方工具条互不遮挡) & Native right-click menu
  const updateSelectionBar = () => {
    const selection = window.getSelection();
    const sel = (selection ? selection.toString() : '').trim();
    selectedQuote = sel;
    const bar = $('selection-bar');
    const shouldShow = Boolean(sel) && !$('reader-view').classList.contains('hidden');
    bar.classList.toggle('hidden', !shouldShow);
    if (!shouldShow || !selection || selection.rangeCount === 0) return;

    try {
      const rect = selection.getRangeAt(0).getBoundingClientRect();
      if (rect && (rect.width > 0 || rect.height > 0)) {
        const barW = bar.offsetWidth || 560;
        const barH = bar.offsetHeight || 44;
        const pad = 16;
        const left = Math.max(pad, Math.min(rect.left + rect.width / 2 - barW / 2, window.innerWidth - barW - pad));
        let top = rect.bottom + 14;
        if (top + barH > window.innerHeight - pad) {
          top = Math.max(pad, rect.top - 58 - barH);
        }
        bar.style.position = 'fixed';
        bar.style.left = `${Math.round(left)}px`;
        bar.style.top = `${Math.round(top)}px`;
        bar.style.bottom = 'auto';
        bar.style.transform = 'none';
      }
    } catch (_) {}
  };
  document.addEventListener('mouseup', () => setTimeout(updateSelectionBar, 20));
  window.addEventListener('scroll', () => { if (selectedQuote) updateSelectionBar(); }, true);
  $('reader-article').addEventListener('contextmenu', (e) => {
    const sel = (window.getSelection() || '').toString().trim();
    const imgEl = e.target && e.target.closest ? e.target.closest('img') : null;
    const imageSrc = imgEl ? imgEl.src : '';
    if (sel || imageSrc) {
      e.preventDefault();
      selectedQuote = sel;
      window.echoAPI.showContextMenu({ text: sel, imageSrc });
    }
  });
  window.echoAPI.onContextAction(async (action) => {
    if (action.type === 'saveImage' && action.imageSrc) {
      const res = await window.echoAPI.saveImage(action.imageSrc);
      if (res && res.saved) showToast('已保存图片 / Image saved');
      return;
    }
    if (action.type === 'readFromHere') {
      window.getSelection()?.removeAllRanges();
      $('selection-bar').classList.add('hidden');
      startSpeech(currentChapterIndex, action.quote);
    } else if (action.type === 'highlight') {
      addHighlight(action.quote, '', action.color);
      window.getSelection()?.removeAllRanges();
      $('selection-bar').classList.add('hidden');
    } else if (action.type === 'annotate') {
      showNoteEditor(action.quote);
      window.getSelection()?.removeAllRanges();
      $('selection-bar').classList.add('hidden');
    } else if (action.type === 'copy') {
      navigator.clipboard?.writeText(action.quote);
      showToast('已复制选中文字');
    }
  });

  document.querySelectorAll('#selection-bar .hl-dot').forEach(dot => {
    dot.onclick = () => {
      addHighlight(selectedQuote, '', dot.dataset.color);
      window.getSelection()?.removeAllRanges();
      $('selection-bar').classList.add('hidden');
    };
  });
  $('sel-annotate').onclick = () => {
    showNoteEditor(selectedQuote);
    window.getSelection()?.removeAllRanges();
    $('selection-bar').classList.add('hidden');
  };
  $('sel-read').onclick = () => {
    const q = selectedQuote;
    window.getSelection()?.removeAllRanges();
    $('selection-bar').classList.add('hidden');
    startSpeech(currentChapterIndex, q);
  };
  $('sel-copy').onclick = () => {
    navigator.clipboard?.writeText(selectedQuote);
    window.getSelection()?.removeAllRanges();
    $('selection-bar').classList.add('hidden');
    showToast('已复制选中文字');
  };

  // Reader click (lightbox, edit highlight, edge flip, chrome toggle)
  const vp = $('reader-viewport');
  vp.addEventListener('click', (e) => {
    const sel = (window.getSelection() || '').toString().trim();
    if (sel) return;
    if (e.target.tagName === 'IMG' && e.target.src) {
      $('lightbox-img').src = e.target.src;
      $('lightbox').classList.remove('hidden');
      return;
    }
    const hl = e.target.closest && e.target.closest('mark.echo-hl');
    if (hl && hl.dataset.quote) {
      const match = db.highlights.find(h => h.bookId === currentBook.id && h.chapterIndex === currentChapterIndex && h.quote === hl.dataset.quote);
      if (match) {
        showNoteEditor(match.quote, match);
        return;
      }
    }
    if (isPaginated()) {
      const rect = vp.getBoundingClientRect();
      const x = e.clientX - rect.left;
      if (x < rect.width * 0.16) { goToPage(currentPageIndex - 1, true); return; }
      if (x > rect.width * 0.84) { goToPage(currentPageIndex + 1, true); return; }
    }
    showChrome = !showChrome;
    updateReaderChromeVisibility();
  });

  // Wheel page turning + WeChat-Read chapter resistance
  vp.addEventListener('wheel', (e) => {
    if (!$('modal-backdrop').classList.contains('hidden')) return;
    if (Math.abs(e.deltaX) > 6 || Math.abs(e.deltaY) > 6) speech.autoFollow = false;
    if (isPaginated()) {
      e.preventDefault();
      if (wheelLock) return;
      const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
      if (Math.abs(delta) < 12) return;
      wheelLock = true;
      goToPage(currentPageIndex + (delta > 0 ? 1 : -1), true, Math.abs(delta) > 90);
      setTimeout(() => { wheelLock = false; }, 300);
      return;
    }
    const maxY = Math.max(vp.scrollHeight - vp.clientHeight, 0);
    const atBottom = vp.scrollTop >= maxY - 6;
    const atTop = vp.scrollTop <= 6;
    if ((atBottom && e.deltaY > 14) || (atTop && e.deltaY < -14)) {
      const forward = e.deltaY > 0;
      wheelOverscroll += Math.abs(e.deltaY);
      clearTimeout(wheelOverscrollTimer);
      wheelOverscrollTimer = setTimeout(() => { wheelOverscroll = 0; }, 500);
      if (!wheelLock) {
        wheelLock = true;
        triggerChapterBoundary(forward, wheelOverscroll > 180);
        if (wheelOverscroll > 180) wheelOverscroll = 0;
        setTimeout(() => { wheelLock = false; }, 360);
      }
    }
  }, { passive: false });

  vp.addEventListener('scroll', () => {
    if (isPaginated()) return;
    clearTimeout(vp._st);
    vp._st = setTimeout(() => {
      const maxY = Math.max(vp.scrollHeight - vp.clientHeight, 1);
      updateProgressUI(Math.min(Math.max(vp.scrollTop / maxY, 0), 1));
    }, 180);
  });

  window.addEventListener('resize', () => {
    if (currentBook && isPaginated()) applyReaderSettings();
  });

  // Keyboard shortcuts
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      if (isComicBook() && comicState.zoom > 1.05) {
        comicState.zoom = 1; comicState.panX = 0; comicState.panY = 0; applyComicTransform(); return;
      }
      if (isComicBook() && comicState.fullscreen) {
        setComicFullscreen(false); return;
      }
      $('lightbox').classList.add('hidden');
      closeModal();
      return;
    }
    if ($('reader-view').classList.contains('hidden')) return;
    const tag = (e.target && e.target.tagName) || '';
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;

    if (isComicBook()) {
      const k = e.key.toLowerCase();
      if (e.key === 'ArrowRight' || e.key === 'PageDown' || k === 'd') { e.preventDefault(); stepComicPage(!comicState.mangaRTL); return; }
      if (e.key === 'ArrowLeft' || e.key === 'PageUp' || k === 'a') { e.preventDefault(); stepComicPage(comicState.mangaRTL); return; }
      if (e.key === ' ') { e.preventDefault(); stepComicPage(!e.shiftKey); return; }
      if (k === 'f' && !e.ctrlKey && !e.metaKey) { e.preventDefault(); setComicFullscreen(!comicState.fullscreen); return; }
      if (k === '2') { e.preventDefault(); comicState.twoUp = !comicState.twoUp; comicState.zoom = 1; comicState.panX = 0; comicState.panY = 0; renderComicCanvas(); return; }
      if (e.key === '+' || e.key === '=') { e.preventDefault(); comicState.zoom = Math.min(4, comicState.zoom + 0.25); applyComicTransform(); return; }
      if (e.key === '-' || e.key === '_') { e.preventDefault(); comicState.zoom = Math.max(1, comicState.zoom - 0.25); if (comicState.zoom <= 1.02) { comicState.panX = 0; comicState.panY = 0; } applyComicTransform(); return; }
      if (e.key === '0') { e.preventDefault(); comicState.zoom = 1; comicState.panX = 0; comicState.panY = 0; applyComicTransform(); return; }
    }

    if (e.key === ' ' && !e.ctrlKey && !e.metaKey && !e.altKey) {
      e.preventDefault();
      toggleSpeechWithResume();
    } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f') {
      e.preventDefault();
      showSearchPanel();
    } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'b') {
      e.preventDefault();
      toggleBookmark();
    } else if (e.key === 'ArrowRight' || e.key === 'PageDown') {
      if (isPaginated()) { e.preventDefault(); goToPage(currentPageIndex + 1, true); }
    } else if (e.key === 'ArrowLeft' || e.key === 'PageUp') {
      if (isPaginated()) { e.preventDefault(); goToPage(currentPageIndex - 1, true); }
    }
  });

  $('modal-close').onclick = closeModal;
  $('modal-backdrop').onclick = (e) => { if (e.target === $('modal-backdrop')) closeModal(); };
  $('lightbox').onclick = () => $('lightbox').classList.add('hidden');

  if (window.speechSynthesis) {
    window.speechSynthesis.onvoiceschanged = populateVoiceSelect;
    populateVoiceSelect();
  }
}

// Init
window.addEventListener('DOMContentLoaded', async () => {
  wireEvents();
  if (window.echoAPI && window.echoAPI.onUpdateStatus) {
    window.echoAPI.onUpdateStatus((s) => {
      if (!s) return;
      if (s.state === 'available') showToast(`发现新版本 ${s.version}，正在下载…`);
      else if (s.state === 'downloading') showToast(`下载更新中 ${s.percent}%`);
      else if (s.state === 'downloaded') showToast('更新已下载，重启后安装');
      else if (s.state === 'not-available') showToast('当前已是最新版本');
    });
  }
  await refreshLibrary();
  $('speech-speed').value = String(db.settings.speechSpeed || 1);
  populateVoiceSelect();
});
