/* 阅声 EchoRead Windows Renderer */

const THEMES = {
  fog:   { name: '雾灰', nameEn: 'Fog',   bg: '#EAE6E2', fg: '#313735', accent: '#7A8E93', side: '#D1C6BF', selected: '#BAC0BD', popup: '#CFD3D0', dark: false },
  malt:  { name: '麦芽', nameEn: 'Malt',  bg: '#F2E9D2', fg: '#5D4433', accent: '#AA8963', side: '#E0D4BD', selected: '#E3CB99', popup: '#E9D6AD', dark: false },
  olive: { name: '橄榄', nameEn: 'Olive', bg: '#E6ECE2', fg: '#2E382C', accent: '#6B7E5C', side: '#D3DDD0', selected: '#C3D0BD', popup: '#DCE5D7', dark: false },
  slate: { name: '灰蓝', nameEn: 'Slate', bg: '#F5F6F7', fg: '#2F2F2F', accent: '#4A6C8C', side: '#E5E5E5', selected: '#C4D3E0', popup: '#DCE5ED', dark: false },
  dark:  { name: '松烟', nameEn: 'Night', bg: '#232220', fg: '#D5CFC5', accent: '#B39A82', side: '#1B1A18', selected: '#35312C', popup: '#2E2B27', dark: true }
};

const FONTS = {
  wenkai: { name: '霞鹜文楷', nameEn: 'Georgia',  sub: '温润书卷', subEn: 'Literary Serif', sample: '阅声', sampleEn: 'Aa',     css: "'LXGW WenKai Lite', 'FandolKai', 'KaiTi', 'STKaiti', serif",              cssEn: "Georgia, 'Cambria', 'Times New Roman', serif" },
  songti: { name: '书卷宋体', nameEn: 'Palatino', sub: '精装印刷', subEn: 'Classic Print',  sample: '阅声', sampleEn: 'Aa',     css: "'FandolSong', 'SimSun', 'NSimSun', 'Songti SC', Georgia, serif",          cssEn: "'Palatino Linotype', 'Book Antiqua', Georgia, serif" },
  inter:  { name: 'Inter 现代', nameEn: 'Inter',  sub: '清爽混排', subEn: 'Clean Sans',     sample: 'Aa 阅声', sampleEn: 'Aa 123', css: "'Inter', 'Microsoft YaHei UI', 'PingFang SC', sans-serif",              cssEn: "'Inter', 'Segoe UI', -apple-system, BlinkMacSystemFont, sans-serif" },
  kaiti:  { name: '清秀楷体', nameEn: 'Cambria',  sub: '传统手书', subEn: 'Editorial',      sample: '阅声', sampleEn: 'Aa',     css: "'FandolKai', 'KaiTi', 'STKaiti', 'LXGW WenKai Lite', serif",              cssEn: "'Cambria', 'Garamond', Georgia, serif" }
};

const FONT_SIZE_PRESETS = [
  { key: 'small',    label: '小',   labelEn: 'S',  size: 16 },
  { key: 'standard', label: '标准', labelEn: 'M',  size: 19 },
  { key: 'large',    label: '偏大', labelEn: 'L',  size: 22 },
  { key: 'xlarge',   label: '超大', labelEn: 'XL', size: 26 }
];

function getAppLanguagePref() {
  return (db && db.settings && db.settings.appLanguage) || 'system';
}

function isEnglishUI() {
  const pref = getAppLanguagePref();
  if (pref === 'en') return true;
  if (pref === 'zhHans') return false;
  const navLang = (typeof navigator !== 'undefined' && navigator.language) ? navigator.language.toLowerCase() : 'zh';
  return !navLang.startsWith('zh');
}

function t(zh, en) {
  return isEnglishUI() ? en : zh;
}

function setAppLanguage(pref) {
  if (!db || !db.settings) return;
  db.settings.appLanguage = pref;
  persistDB();
  applyLanguageToDOM();
  renderLibrary();
  populateVoiceSelect();
}

function applyLanguageToDOM() {
  const en = isEnglishUI();
  document.documentElement.lang = en ? 'en' : 'zh-CN';
  document.title = t('阅声', 'EchoRead');

  const setText = (sel, zh, enText) => {
    const el = typeof sel === 'string' && sel.startsWith('#') ? document.querySelector(sel) : document.querySelector(sel);
    if (el) el.textContent = t(zh, enText);
  };
  const setTitle = (id, zh, enText) => {
    const el = document.getElementById(id);
    if (el) el.title = t(zh, enText);
  };

  document.title = t('阅声', 'EchoRead');
  setText('.brand-title', '阅声', 'EchoRead');
  setText('.brand-sub', '纯本地阅读与听书', 'Local Offline Reader & TTS');
  setText('.nav-item[data-nav="all"]', '📚 全部书籍', '📚 All Books');
  setText('.nav-item[data-nav="recent"]', '🕘 最近阅读', '🕘 Recent');
  setText('.nav-item[data-nav="ungrouped"]', '📂 未分组', '📂 Ungrouped');
  setText('.nav-item[data-nav="notes"]', '📝 全部笔记', '📝 All Notes');
  setText('.sidebar-section-header span', '自定义分组', 'Collections');
  setTitle('btn-new-collection', '新建分组', 'New Collection');

  setText('#btn-choose-folder', '🗂 指定书库文件夹', '🗂 Choose Library Folder');
  setText('#btn-open-folder', '📁 打开书库文件夹', '📁 Open Library Folder');
  setText('#btn-scan-folder', '🔄 扫描书库新书', '🔄 Scan for New Books');
  setText('#btn-backup', '💾 导出本地备份 (.zip)', '💾 Export Backup (.zip)');
  setText('#btn-restore', '📂 从备份恢复书库', '📂 Restore Backup');

  const searchEl = document.getElementById('library-search');
  if (searchEl) searchEl.placeholder = t('搜索书名、作者或笔记…', 'Search title, author, or notes…');
  const filterEl = document.getElementById('library-filter');
  if (filterEl) {
    filterEl.title = t('筛选', 'Filter');
    const fo = filterEl.options;
    if (fo[0]) fo[0].textContent = t('全部状态', 'All Status');
    if (fo[1]) fo[1].textContent = t('在读', 'Reading');
    if (fo[2]) fo[2].textContent = t('未读', 'Unread');
    if (fo[3]) fo[3].textContent = t('已读', 'Finished');
    if (fo[4]) fo[4].textContent = t('仅 EPUB', 'EPUB Only');
    if (fo[5]) fo[5].textContent = t('仅 PDF', 'PDF Only');
    if (fo[6]) fo[6].textContent = t('其他格式', 'Other Formats');
  }
  const sortEl = document.getElementById('library-sort');
  if (sortEl) {
    sortEl.title = t('排序', 'Sort');
    const opts = sortEl.options;
    if (opts[0]) opts[0].textContent = t('按最近阅读', 'Recently Read');
    if (opts[1]) opts[1].textContent = t('按导入时间', 'Recently Added');
    if (opts[2]) opts[2].textContent = t('按书名', 'Title');
    if (opts[3]) opts[3].textContent = t('按阅读进度', 'Progress');
    if (opts[4]) opts[4].textContent = t('按阅读时长', 'Reading Time');
  }
  setTitle('btn-view-toggle', '切换网格/列表视图', 'Toggle Grid / List View');
  setTitle('btn-select-mode', '多选批量管理', 'Batch Select');
  setText('#btn-select-mode', '☑ 选择', '☑ Select');
  setText('#batch-select-all', '全选', 'Select All');
  setText('#batch-move', '📁 移入分组', '📁 Move to Collection');
  setText('#batch-delete', '🗑 批量移除', '🗑 Remove Selected');
  setText('#batch-done', '完成', 'Done');
  setText('#btn-lang-toggle', '🌐 EN', '🌐 中文');
  setText('#btn-import', '＋ 导入本地书籍', '＋ Import Books');
  setText('#empty-state h2', '书架空空，阅读待续', 'Your Library is Empty');
  setText('#empty-state p:first-of-type', '点击右上角「导入本地书籍」，或直接把本地文件拖到此处开始阅读。', 'Click "Import Books" or drag local ebook files here to start reading.');
  setText('#empty-state .empty-formats', '支持 EPUB、PDF、MOBI / PRC / AZW / AZW3、FB2、CBZ、TXT、Markdown、HTML、RTF、DOCX、ODT', 'Supports EPUB, PDF, MOBI/AZW3, FB2, CBZ, TXT, Markdown, HTML, RTF, DOCX, ODT');
  setText('#btn-import-empty', '导入本地书籍', 'Import Books');

  setText('#btn-back-library', '‹ 书架', '‹ Library');
  setTitle('btn-toc', '目录', 'Contents');
  setTitle('btn-search', '全书搜索 (Ctrl+F)', 'Search Book (Ctrl+F)');
  setTitle('btn-annotations', '划线与笔记', 'Highlights & Notes');
  setTitle('btn-bookmark', '书签 (Ctrl+B)', 'Bookmark (Ctrl+B)');
  setTitle('btn-speech', '听书朗读 (Space)', 'Listen (Space)');
  setTitle('btn-layout-toggle', '单页/双页切换', 'Single / Double Page');
  setTitle('btn-settings', '字体与主题', 'Font & Theme');

  setText('#sel-annotate', '✎ 批注', '✎ Note');
  setText('#sel-read', '▶ 从这里朗读', '▶ Read Here');
  setText('#sel-copy', '📋 复制', '📋 Copy');

  setTitle('speech-sentence-btn', '点击回到正在朗读的位置', 'Jump to currently spoken sentence');
  setTitle('speech-close', '关闭听书', 'Stop Speech');
  setTitle('speech-prev', '上一句', 'Previous Sentence');
  setTitle('speech-play-pause', '播放/暂停 (空格键)', 'Play / Pause (Space)');
  setTitle('speech-next', '下一句', 'Next Sentence');
  setText('#speech-locate', '📍 回到朗读处', '📍 Back to Speech');
  setText('#speech-settings', 'Aa 排版', 'Aa Layout');
  setTitle('speech-settings', '排版与主题', 'Layout & Theme');
  setTitle('speech-speed', '语速', 'Speed');
  setTitle('speech-voice', '朗读音色', 'Voice');
  setTitle('speech-sleep', '定时停止', 'Sleep Timer');
  const sleepEl = document.getElementById('speech-sleep');
  if (sleepEl) {
    const o = sleepEl.options;
    if (o[0]) o[0].textContent = t('定时: 关', 'Timer: Off');
    if (o[1]) o[1].textContent = t('15 分钟', '15 min');
    if (o[2]) o[2].textContent = t('30 分钟', '30 min');
    if (o[3]) o[3].textContent = t('60 分钟', '60 min');
    if (o[4]) o[4].textContent = t('播完本章', 'End of Chapter');
  }
  setText('#btn-prev-chapter', '上一章', 'Prev Ch');
  setTitle('btn-prev-page', '上一页', 'Prev Page');
  setTitle('btn-next-page', '下一页', 'Next Page');
  setText('#btn-next-chapter', '下一章', 'Next Ch');
  setText('#modal-close', '关闭', 'Close');
  const bookTitleWrap = document.getElementById('reader-book-title')?.parentElement;
  if (bookTitleWrap) bookTitleWrap.title = t('点击查看全书章节目录', 'Click to view Table of Contents');
  if (typeof populateVoiceSelect === 'function' && document.getElementById('speech-voice')) {
    populateVoiceSelect();
  }
}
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
let currentPdfBaseUrl = '';
let currentChapters = [];
let offlineVoicePackState = { state: 'ready', available: true };
let wasOfflinePackBusy = false;
let isSettingsModalOpen = false;
let currentChapterIndex = 0;
let currentPageIndex = 0;
let totalPageCount = 1;
let showChrome = true;
let selectedQuote = '';
let selectedContext = { offset: -1, total: 0, sentence: '' };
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

let libraryViewMode = localStorage.getItem('echoread_view_mode') === 'list' ? 'list' : 'grid';
let isSelectingBooks = false;
const selectedBookIds = new Set();
let activeCtxMenu = null;
let lastRenderedBooks = [];

function closeBookContextMenu() {
  if (activeCtxMenu) {
    activeCtxMenu.remove();
    activeCtxMenu = null;
  }
}

document.addEventListener('click', closeBookContextMenu);
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') closeBookContextMenu();
});

function isBookUngrouped(book) {
  return !book.collectionName || book.collectionName === '默认分组';
}

function getActiveCollectionName() {
  return currentNav.startsWith('col:') ? currentNav.slice(4) : '';
}

function updateBatchBar() {
  const bar = $('batch-bar');
  const selectBtn = $('btn-select-mode');
  if (!bar) return;
  if (!isSelectingBooks || currentNav === 'notes') {
    bar.classList.add('hidden');
    if (selectBtn) selectBtn.classList.remove('active');
    return;
  }
  bar.classList.remove('hidden');
  if (selectBtn) selectBtn.classList.add('active');
  const countEl = $('batch-count');
  if (countEl) countEl.textContent = t(`已选 ${selectedBookIds.size} 本`, `${selectedBookIds.size} selected`);
  const allBtn = $('batch-select-all');
  if (allBtn) {
    const allSelected = lastRenderedBooks.length > 0 && lastRenderedBooks.every(b => selectedBookIds.has(b.id));
    allBtn.textContent = allSelected ? t('取消全选', 'Deselect All') : t('全选', 'Select All');
  }
  const moveBtn = $('batch-move');
  const delBtn = $('batch-delete');
  if (moveBtn) moveBtn.disabled = selectedBookIds.size === 0;
  if (delBtn) delBtn.disabled = selectedBookIds.size === 0;
}

function moveBooksToCollection(bookIds, targetCollectionName) {
  const idSet = new Set(bookIds);
  if (targetCollectionName && targetCollectionName !== '默认分组' && !(db.collections || []).includes(targetCollectionName)) {
    db.collections = [...(db.collections || ['默认分组']), targetCollectionName];
  }
  let changed = 0;
  for (const b of (db.books || [])) {
    if (idSet.has(b.id)) {
      b.collectionName = targetCollectionName || '';
      changed += 1;
    }
  }
  if (changed > 0) {
    persistDB();
    renderCollections();
    renderLibrary();
  }
  return changed;
}

function openMoveToCollectionModal(bookIds) {
  if (!bookIds.length) return;
  openModal(t(`移入分组（${bookIds.length} 本）`, `Move to Collection (${bookIds.length})`), (body) => {
    const cols = (db.collections || []).filter(c => c && c !== '默认分组');
    body.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:8px;margin-bottom:14px;">
        <button type="button" class="secondary-btn full" data-col="">📂 ${t('移出分组（未分组）', 'Remove from Collection (Ungrouped)')}</button>
        ${cols.map(c => `<button type="button" class="secondary-btn full" data-col="${escapeHtml(c)}">📁 ${escapeHtml(c)}</button>`).join('')}
      </div>
      <div style="display:flex;gap:8px;margin-top:8px;">
        <input id="new-col-inline" type="text" placeholder="${t('或输入新分组名称…', 'Or new collection name…')}" style="flex:1;padding:7px 10px;border:1px solid var(--border);border-radius:8px;font-size:13px;background:var(--bg);color:var(--fg);" />
        <button type="button" id="btn-create-and-move" class="primary-btn">${t('新建并移入', 'Create & Move')}</button>
      </div>
    `;
    body.querySelectorAll('button[data-col]').forEach(btn => {
      btn.onclick = () => {
        const target = btn.dataset.col || '';
        const n = moveBooksToCollection(bookIds, target);
        closeModal();
        showToast(target ? t(`已将 ${n} 本书移入「${target}」`, `Moved ${n} book(s) to "${target}"`) : t(`已将 ${n} 本书移出分组`, `Removed ${n} book(s) from collection`));
      };
    });
    body.querySelector('#btn-create-and-move').onclick = () => {
      const name = (body.querySelector('#new-col-inline').value || '').trim();
      if (!name || name === '默认分组') return;
      const n = moveBooksToCollection(bookIds, name);
      closeModal();
      showToast(t(`已新建分组「${name}」并移入 ${n} 本书`, `Created "${name}" & moved ${n} book(s)`));
    };
  });
}

function openEditBookModal(book) {
  openModal(t('编辑书籍信息', 'Edit Book Info'), (body) => {
    body.innerHTML = `
      <div style="display:flex;flex-direction:column;gap:12px;">
        <label style="display:flex;flex-direction:column;gap:4px;font-size:13px;">
          <span>${t('书名', 'Title')}</span>
          <input id="edit-book-title" type="text" value="${escapeHtml(book.title || '')}" style="padding:8px 10px;border:1px solid var(--border);border-radius:8px;font-size:14px;background:var(--bg);color:var(--fg);" />
        </label>
        <label style="display:flex;flex-direction:column;gap:4px;font-size:13px;">
          <span>${t('作者', 'Author')}</span>
          <input id="edit-book-author" type="text" value="${escapeHtml(book.author || '')}" style="padding:8px 10px;border:1px solid var(--border);border-radius:8px;font-size:14px;background:var(--bg);color:var(--fg);" />
        </label>
        <div style="display:flex;align-items:center;justify-content:space-between;padding-top:4px;">
          <button type="button" id="btn-change-cover" class="secondary-btn">🖼 ${t('更换封面图片…', 'Change Cover Image…')}</button>
          <div style="display:flex;gap:8px;">
            <button type="button" id="btn-edit-cancel" class="secondary-btn">${t('取消', 'Cancel')}</button>
            <button type="button" id="btn-edit-save" class="primary-btn">${t('保存', 'Save')}</button>
          </div>
        </div>
      </div>
    `;
    body.querySelector('#btn-edit-cancel').onclick = () => closeModal();
    body.querySelector('#btn-change-cover').onclick = async () => {
      const res = await window.echoAPI.replaceBookCover(book.id);
      if (res && res.changed) {
        await refreshLibrary();
        showToast(t('已更新书籍封面', 'Book cover updated'));
      }
    };
    body.querySelector('#btn-edit-save').onclick = () => {
      const nextTitle = (body.querySelector('#edit-book-title').value || '').trim();
      const nextAuthor = (body.querySelector('#edit-book-author').value || '').trim();
      if (nextTitle) book.title = nextTitle;
      book.author = nextAuthor || '未知作者';
      persistDB();
      closeModal();
      renderLibrary();
      showToast(t('已保存书籍信息', 'Book info saved'));
    };
  });
}

function openDeleteBooksModal(booksToDelete) {
  if (!booksToDelete.length) return;
  const isSingle = booksToDelete.length === 1;
  const heading = isSingle
    ? t('移除书籍', 'Remove Book')
    : t(`批量移除 ${booksToDelete.length} 本书籍`, `Remove ${booksToDelete.length} Books`);
  const promptHtml = isSingle
    ? t(`确定从书架移除《<b>${escapeHtml(booksToDelete[0].title)}</b>》吗？`, `Remove <b>${escapeHtml(booksToDelete[0].title)}</b> from bookshelf?`)
    : t(`确定从书架移除选中的 <b>${booksToDelete.length}</b> 本书籍吗？`, `Remove <b>${booksToDelete.length}</b> selected books from bookshelf?`);
  openModal(heading, (body) => {
    body.innerHTML = `
      <div style="margin-bottom:14px;line-height:1.6;">${promptHtml}</div>
      <label style="display:flex;align-items:center;gap:8px;font-size:13px;cursor:pointer;margin-bottom:18px;user-select:none;">
        <input type="checkbox" id="chk-del-local-file" />
        <span>${t('同时删除本地原书文件（不勾选仅从阅声书架移除）', 'Also delete local source files')}</span>
      </label>
      <div style="display:flex;justify-content:flex-end;gap:10px;">
        <button type="button" id="btn-del-cancel" class="secondary-btn">${t('取消', 'Cancel')}</button>
        <button type="button" id="btn-del-confirm" class="primary-btn" style="background:#b84c4c;">${t('确定移除', 'Remove')}</button>
      </div>
    `;
    body.querySelector('#btn-del-cancel').onclick = () => closeModal();
    body.querySelector('#btn-del-confirm').onclick = async () => {
      const deleteLocalFile = Boolean(body.querySelector('#chk-del-local-file').checked);
      closeModal();
      for (const b of booksToDelete) {
        await window.echoAPI.deleteBook({ bookId: b.id, deleteLocalFile });
        selectedBookIds.delete(b.id);
      }
      await refreshLibrary();
      showToast(deleteLocalFile
        ? t(`已移除 ${booksToDelete.length} 本书并删除本地文件`, `Removed ${booksToDelete.length} book(s) & local files`)
        : t(`已从书架移除 ${booksToDelete.length} 本书（保留本地原文件）`, `Removed ${booksToDelete.length} book(s) from shelf`));
    };
  });
}

function showBookContextMenu(e, book) {
  e.preventDefault();
  e.stopPropagation();
  closeBookContextMenu();

  const menu = document.createElement('div');
  menu.className = 'ctx-menu';
  const addItem = (label, onClick, isDanger = false) => {
    const btn = document.createElement('button');
    btn.className = `ctx-item${isDanger ? ' danger' : ''}`;
    btn.textContent = label;
    btn.onclick = (ev) => {
      ev.stopPropagation();
      closeBookContextMenu();
      onClick();
    };
    menu.appendChild(btn);
  };
  const addSep = () => {
    const sep = document.createElement('div');
    sep.className = 'ctx-sep';
    menu.appendChild(sep);
  };

  addItem(t('📖 打开阅读', '📖 Open'), () => openBook(book));
  addItem(book.isPinned ? t('📌 取消置顶', '📌 Unpin') : t('📌 置顶书籍', '📌 Pin to Top'), () => {
    book.isPinned = !book.isPinned;
    persistDB();
    renderLibrary();
    showToast(book.isPinned ? t('已置顶书籍', 'Book pinned') : t('已取消置顶', 'Book unpinned'));
  });
  addItem(t('✏️ 编辑书名 / 作者 / 换封面', '✏️ Edit Info / Cover'), () => openEditBookModal(book));
  addSep();
  addItem(t('📁 移入分组…', '📁 Move to Collection…'), () => openMoveToCollectionModal([book.id]));
  if (book.collectionName && book.collectionName !== '默认分组') {
    addItem(t('📤 移出当前分组', '📤 Remove from Collection'), () => {
      moveBooksToCollection([book.id], '');
      showToast(t('已移出当前分组', 'Removed from collection'));
    });
  }
  addItem(t('🗂 在资源管理器中显示原文件', '🗂 Reveal in Explorer'), async () => {
    const ok = await window.echoAPI.revealBookFile(book.id);
    if (!ok) showToast(t('找不到本地原书文件', 'Source file not found'));
  });
  addSep();
  addItem(t('🗑 移除书籍…', '🗑 Remove Book…'), () => openDeleteBooksModal([book]), true);

  document.body.appendChild(menu);
  const rect = menu.getBoundingClientRect();
  const left = Math.min(e.clientX, window.innerWidth - rect.width - 10);
  const top = Math.min(e.clientY, window.innerHeight - rect.height - 10);
  menu.style.left = `${Math.max(8, left)}px`;
  menu.style.top = `${Math.max(8, top)}px`;
  activeCtxMenu = menu;
}

function renameCollection(oldName) {
  if (!oldName || oldName === '默认分组') return;
  const next = prompt(t(`重命名分组「${oldName}」为：`, `Rename collection "${oldName}" to:`), oldName);
  const trimmed = (next || '').trim();
  if (!trimmed || trimmed === oldName || trimmed === '默认分组') return;
  if ((db.collections || []).includes(trimmed)) {
    showToast(t('已存在同名分组', 'Collection already exists'));
    return;
  }
  db.collections = (db.collections || []).map(c => (c === oldName ? trimmed : c));
  for (const b of (db.books || [])) {
    if (b.collectionName === oldName) b.collectionName = trimmed;
  }
  if (currentNav === `col:${oldName}`) currentNav = `col:${trimmed}`;
  persistDB();
  renderCollections();
  renderLibrary();
  showToast(t(`分组已重命名为「${trimmed}」`, `Renamed to "${trimmed}"`));
}

function deleteCollection(colName) {
  if (!colName || colName === '默认分组') return;
  if (!confirm(t(`确定删除分组「${colName}」吗？（不会删除分组内的书籍）`, `Delete collection "${colName}"? Books will be kept.`))) return;
  db.collections = (db.collections || []).filter(c => c !== colName);
  for (const b of (db.books || [])) {
    if (b.collectionName === colName) b.collectionName = '';
  }
  if (currentNav === `col:${colName}`) currentNav = 'all';
  persistDB();
  updateNavActive();
  renderLibrary();
  showToast(t(`已删除分组「${colName}」（书籍已保留）`, `Deleted "${colName}" (books kept)`));
}

function bindCollectionDropTarget(el, targetCollectionName) {
  el.ondragover = (e) => {
    if (!e.dataTransfer || !e.dataTransfer.types.includes('text/echoread-books')) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'move';
    el.classList.add('drop-target');
  };
  el.ondragleave = () => el.classList.remove('drop-target');
  el.ondrop = (e) => {
    el.classList.remove('drop-target');
    const raw = e.dataTransfer && e.dataTransfer.getData('text/echoread-books');
    if (!raw) return;
    e.preventDefault();
    e.stopPropagation();
    const ids = raw.split(',').filter(Boolean);
    if (!ids.length) return;
    const n = moveBooksToCollection(ids, targetCollectionName);
    showToast(targetCollectionName
      ? t(`已将 ${n} 本书移入「${targetCollectionName}」`, `Moved ${n} book(s) to "${targetCollectionName}"`)
      : t(`已将 ${n} 本书移至未分组`, `Moved ${n} book(s) to Ungrouped`));
  };
}

async function refreshLibrary() {
  db = await window.echoAPI.loadLibrary();
  renderCollections();
  renderLibrary();
}

function renderCollections() {
  const container = $('collection-list');
  container.innerHTML = '';
  const allBooks = db.books || [];
  for (const name of (db.collections || []).filter(c => c && c !== '默认分组')) {
    const count = allBooks.filter(b => b.collectionName === name).length;
    const row = document.createElement('div');
    row.className = 'col-row';
    const btn = document.createElement('button');
    btn.className = `nav-item${currentNav === `col:${name}` ? ' active' : ''}`;
    btn.innerHTML = `<span class="col-name">📁 ${escapeHtml(name)}</span><span class="col-count">${count}</span>`;
    btn.onclick = () => {
      currentNav = `col:${name}`;
      updateNavActive();
      renderLibrary();
    };
    bindCollectionDropTarget(btn, name);

    const renameBtn = document.createElement('button');
    renameBtn.className = 'col-act';
    renameBtn.title = t('重命名分组', 'Rename');
    renameBtn.textContent = '✎';
    renameBtn.onclick = (ev) => { ev.stopPropagation(); renameCollection(name); };

    const delBtn = document.createElement('button');
    delBtn.className = 'col-act';
    delBtn.title = t('删除分组（不删除书籍）', 'Delete Collection');
    delBtn.textContent = '✕';
    delBtn.onclick = (ev) => { ev.stopPropagation(); deleteCollection(name); };

    row.appendChild(btn);
    row.appendChild(renameBtn);
    row.appendChild(delBtn);
    container.appendChild(row);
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
  const filter = ($('library-filter') && $('library-filter').value) || 'all';
  const grid = $('book-grid');
  const notesEl = $('global-notes-list');
  const empty = $('empty-state');

  if (currentNav === 'notes') {
    $('library-heading').textContent = t('全部笔记', 'All Notes');
    grid.classList.add('hidden');
    empty.classList.add('hidden');
    notesEl.classList.remove('hidden');
    updateBatchBar();
    renderGlobalNotes(query);
    return;
  }

  notesEl.classList.add('hidden');
  let books = [...(db.books || [])];
  if (currentNav === 'recent') {
    $('library-heading').textContent = t('最近阅读', 'Recent');
    books = books.filter(b => b.progressFraction > 0 || b.readingSeconds > 0);
  } else if (currentNav === 'ungrouped') {
    $('library-heading').textContent = t('未分组', 'Ungrouped');
    books = books.filter(isBookUngrouped);
  } else if (currentNav.startsWith('col:')) {
    const col = currentNav.slice(4);
    $('library-heading').textContent = col;
    books = books.filter(b => b.collectionName === col);
  } else {
    $('library-heading').textContent = t('全部书籍', 'All Books');
  }

  if (filter === 'reading') {
    books = books.filter(b => (b.progressFraction || 0) > 0 && (b.progressFraction || 0) < 0.995);
  } else if (filter === 'unread') {
    books = books.filter(b => (b.progressFraction || 0) <= 0 && (b.readingSeconds || 0) <= 0);
  } else if (filter === 'finished') {
    books = books.filter(b => (b.progressFraction || 0) >= 0.995);
  } else if (filter === 'epub') {
    books = books.filter(b => (b.format || '').toLowerCase() === 'epub');
  } else if (filter === 'pdf') {
    books = books.filter(b => (b.format || '').toLowerCase() === 'pdf');
  } else if (filter === 'other') {
    books = books.filter(b => !['epub', 'pdf'].includes((b.format || '').toLowerCase()));
  }

  if (query) {
    books = books.filter(b =>
      (b.title || '').toLowerCase().includes(query) ||
      (b.author || '').toLowerCase().includes(query)
    );
  }

  books.sort((a, b) => {
    const pinDiff = (b.isPinned ? 1 : 0) - (a.isPinned ? 1 : 0);
    if (pinDiff !== 0) return pinDiff;
    if (sort === 'title') return (a.title || '').localeCompare(b.title || '', 'zh-CN');
    if (sort === 'added') return (b.addedAt || 0) - (a.addedAt || 0);
    if (sort === 'progress') return (b.progressFraction || 0) - (a.progressFraction || 0);
    if (sort === 'duration') return (b.readingSeconds || 0) - (a.readingSeconds || 0);
    return (b.lastOpenedAt || 0) - (a.lastOpenedAt || 0);
  });

  lastRenderedBooks = books;
  updateBatchBar();

  const viewToggleBtn = $('btn-view-toggle');
  if (viewToggleBtn) {
    viewToggleBtn.textContent = libraryViewMode === 'list' ? '⊞' : '☰';
    viewToggleBtn.title = libraryViewMode === 'list' ? t('切换为网格视图', 'Switch to Grid') : t('切换为列表视图', 'Switch to List');
  }

  grid.className = libraryViewMode === 'list' ? 'book-list' : 'book-grid';
  grid.innerHTML = '';
  if (books.length === 0) {
    grid.classList.add('hidden');
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');
  grid.classList.remove('hidden');

  for (const book of books) {
    const pct = Math.round((book.progressFraction || 0) * 100);
    const mins = Math.floor((book.readingSeconds || 0) / 60);
    const isSel = selectedBookIds.has(book.id);
    const fmt = (book.format || 'epub').toUpperCase();
    const item = document.createElement('div');
    item.draggable = true;
    item.ondragstart = (e) => {
      const dragIds = (isSelectingBooks && selectedBookIds.has(book.id))
        ? Array.from(selectedBookIds)
        : [book.id];
      e.dataTransfer.setData('text/echoread-books', dragIds.join(','));
      e.dataTransfer.effectAllowed = 'move';
    };
    item.oncontextmenu = (e) => showBookContextMenu(e, book);

    if (libraryViewMode === 'list') {
      item.className = `book-row${isSel ? ' selected' : ''}`;
      item.innerHTML = `
        ${isSelectingBooks ? `<input type="checkbox" ${isSel ? 'checked' : ''} style="pointer-events:none;width:16px;height:16px;" />` : ''}
        <div class="book-row-cover">${book.coverDataUrl ? `<img src="${book.coverDataUrl}" alt="" />` : escapeHtml((book.title || '').slice(0, 6))}</div>
        <div class="book-row-info">
          <div class="book-row-title">
            ${book.isPinned ? '<span>📌</span>' : ''}
            <span class="title-text" title="${escapeHtml(book.title)}">${escapeHtml(book.title)}</span>
            <span class="book-row-pill">${escapeHtml(fmt)}</span>
            ${book.collectionName && book.collectionName !== '默认分组' ? `<span class="book-row-pill">📁 ${escapeHtml(book.collectionName)}</span>` : ''}
          </div>
          <div class="book-row-sub">
            <span>${escapeHtml(book.author || t('未知', 'Unknown'))}</span>
            ${mins > 0 ? `<span>${t(`读 ${mins} 分`, `${mins}m read`)}</span>` : ''}
          </div>
        </div>
        <div class="book-row-right">
          <div class="book-row-prog"><div class="book-progress-track"><div class="book-progress-fill" style="width:${pct}%"></div></div></div>
          <span class="book-row-pct">${pct}%</span>
          ${!isSelectingBooks ? `<button class="secondary-btn row-more-btn" title="${t('更多操作', 'More')}">⋯</button>` : ''}
        </div>
      `;
      const moreBtn = item.querySelector('.row-more-btn');
      if (moreBtn) {
        moreBtn.onclick = (e) => showBookContextMenu(e, book);
      }
    } else {
      item.className = `book-card${isSel ? ' selected' : ''}`;
      item.innerHTML = `
        ${book.isPinned ? '<span class="book-card-pin">📌</span>' : ''}
        ${isSelectingBooks
          ? `<span class="book-card-check">${isSel ? '✓' : ''}</span>`
          : `<button class="book-card-more" title="${t('更多操作', 'More')}">⋯</button>`}
        <div class="book-cover">${book.coverDataUrl ? `<img src="${book.coverDataUrl}" alt="" />` : escapeHtml(book.title)}</div>
        <div class="book-title" title="${escapeHtml(book.title)}">${escapeHtml(book.title)}</div>
        <div class="book-meta"><span>${escapeHtml(book.author || t('未知', 'Unknown'))}</span><span>${pct}%${mins > 0 ? ` · ${mins}m` : ''}</span></div>
        <div class="book-progress-track"><div class="book-progress-fill" style="width:${pct}%"></div></div>
      `;
      const moreBtn = item.querySelector('.book-card-more');
      if (moreBtn) {
        moreBtn.onclick = (e) => showBookContextMenu(e, book);
      }
    }

    item.onclick = () => {
      if (isSelectingBooks) {
        if (selectedBookIds.has(book.id)) selectedBookIds.delete(book.id);
        else selectedBookIds.add(book.id);
        renderLibrary();
      } else {
        openBook(book);
      }
    };
    grid.appendChild(item);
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
    el.innerHTML = `<div class="empty-state"><h2>${t('暂无划线与笔记', 'No Highlights or Notes Yet')}</h2><p>${t('在阅读正文时选中文字即可划线或写批注。', 'Select text while reading to highlight or add a note.')}</p></div>`;
    return;
  }
  for (const item of list) {
    const book = db.books.find(b => b.id === item.bookId);
    const card = document.createElement('div');
    card.className = 'note-card';
    card.innerHTML = `
      <div class="note-card-head">
        <span>${t(`《${escapeHtml(book ? book.title : '未知书籍')}》`, escapeHtml(book ? book.title : 'Unknown Book'))} · ${escapeHtml(item.chapterTitle || '')}</span>
        <span>${new Date(item.createdAt || Date.now()).toLocaleDateString()}</span>
      </div>
      <div class="note-quote">${escapeHtml(item.quote)}</div>
      ${item.note ? `<div class="note-comment">${t('想法：', 'Note: ')}${escapeHtml(item.note)}</div>` : ''}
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
      currentPdfBaseUrl = content.fileUrl || '';
      currentChapters = Array.isArray(content.chapters) ? content.chapters : [];
      currentBook.totalChapters = Math.max(currentChapters.length, 1);
      const targetPage = jumpChapter !== null ? jumpChapter : (currentBook.currentPDFPage || currentBook.currentChapterIndex || 0);
      currentChapterIndex = Math.min(Math.max(targetPage, 0), Math.max(currentChapters.length - 1, 0));
      $('reader-viewport').classList.add('hidden');
      $('pdf-frame').classList.remove('hidden');
      applyReaderSettings();
      renderChapter(0);
      clearInterval(readingTimer);
      readingTimer = setInterval(() => {
        if (currentBook) {
          currentBook.readingSeconds = (currentBook.readingSeconds || 0) + 15;
          persistDB();
        }
      }, 15000);
      persistDB();
      return;
    }

    currentPdfBaseUrl = '';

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
    showToast(t(`打开失败：${err.message}`, `Failed to open: ${err.message}`));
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

  const enMode = isEnglishUI();
  art.style.fontFamily = enMode ? (font.cssEn || font.css) : font.css;
  art.style.fontWeight = s.fontWeight === 'light' ? '300' : '400';
  art.style.fontFeatureSettings = enMode ? '"kern" 1, "liga" 1' : '"palt" 1';
  art.style.textAlign = enMode ? 'left' : 'justify';
  art.style.hyphens = enMode ? 'auto' : 'none';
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

  const pdfFrame = $('pdf-frame');
  if (pdfFrame) {
    pdfFrame.style.filter = theme.dark ? 'invert(0.88) hue-rotate(180deg) contrast(0.95)' : 'none';
  }

  const pSpace = (enMode && !s.firstLineIndent) ? Math.max(Number(s.paragraphSpacing) || 0.7, 0.88) : s.paragraphSpacing;
  art.querySelectorAll('p').forEach(p => {
    p.style.margin = `${pSpace}em 0`;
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
  if (fsBtn) fsBtn.textContent = comicState.fullscreen ? t('退出全屏 (F)', 'Exit Fullscreen (F)') : t('全屏 (F)', 'Fullscreen (F)');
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
        <button id="comic-hud-twoup" style="background:${comicState.twoUp ? 'rgba(255,255,255,0.22)' : 'rgba(255,255,255,0.08)'};border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.twoUp ? t('双页', 'Two-Page') : t('单页', 'Single')}</button>
        <button id="comic-hud-rtl" style="background:${comicState.mangaRTL ? 'rgba(255,255,255,0.22)' : 'rgba(255,255,255,0.08)'};border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.mangaRTL ? t('右→左', 'R→L') : t('左→右', 'L→R')}</button>
        <span style="opacity:.25">|</span>
        <button id="comic-hud-zout" style="background:none;border:none;color:#fff;cursor:pointer;padding:2px 5px;">－</button>
        <button id="comic-hud-zoom" style="background:none;border:none;color:#fff;cursor:pointer;min-width:40px;">${Math.round(comicState.zoom * 100)}%</button>
        <button id="comic-hud-zin" style="background:none;border:none;color:#fff;cursor:pointer;padding:2px 5px;">＋</button>
        <span style="opacity:.25">|</span>
        <button id="comic-hud-wheel" style="background:rgba(255,255,255,0.10);border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.wheelZoom ? t('滚轮:缩放', 'Wheel: Zoom') : t('滚轮:翻页', 'Wheel: Page')}</button>
        <button id="comic-hud-fs" style="background:rgba(255,255,255,0.14);border:none;color:#fff;cursor:pointer;padding:3px 8px;border-radius:999px;">${comicState.fullscreen ? t('退出全屏 (F)', 'Exit Fullscreen (F)') : t('全屏 (F)', 'Fullscreen (F)')}</button>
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

function isPdfBook() {
  return Boolean(currentBook && currentBook.format === 'pdf');
}

function renderChapter(scrollRatio = 0) {
  if (isPdfBook()) {
    const totalPages = Math.max(currentChapters.length, 1);
    currentChapterIndex = Math.min(Math.max(currentChapterIndex, 0), totalPages - 1);
    const label = currentChapters[currentChapterIndex]?.title || t(`第 ${currentChapterIndex + 1} 页`, `Page ${currentChapterIndex + 1}`);
    $('reader-chapter-title').textContent = t(`PDF 文档 · ${label}`, `PDF · ${label}`);
    $('footer-chapter-name').textContent = label;
    const targetSrc = currentPdfBaseUrl ? `${currentPdfBaseUrl}#page=${currentChapterIndex + 1}` : '';
    if (targetSrc && $('pdf-frame').src !== targetSrc) {
      $('pdf-frame').src = targetSrc;
    }
    const maxChap = Math.max(totalPages - 1, 0);
    $('chapter-slider').max = String(maxChap);
    $('chapter-slider').value = String(currentChapterIndex);
    $('footer-slider').max = String(maxChap);
    $('footer-slider').value = String(currentChapterIndex);
    if (currentBook) {
      currentBook.currentPDFPage = currentChapterIndex;
      currentBook.currentChapterIndex = currentChapterIndex;
      currentBook.progressFraction = totalPages > 1 ? currentChapterIndex / (totalPages - 1) : 1;
      persistDB();
    }
    updateBookmarkButton();
    const pct = Math.round((currentBook?.progressFraction || 0) * 100);
    $('reader-status-text').textContent = t(`第 ${currentChapterIndex + 1}/${totalPages} 页 · ${pct}%`, `Page ${currentChapterIndex + 1}/${totalPages} · ${pct}%`);
    $('footer-status').textContent = t(`第 ${currentChapterIndex + 1}/${totalPages} 页 · ${pct}%`, `Page ${currentChapterIndex + 1}/${totalPages} · ${pct}%`);
    return;
  }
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
  // 拦截书内目录页 / 跨章节 <a href="..."> 跳转，防止 Electron 跳转到不存在的本地路径报错
  $('reader-article').onclick = (ev) => {
    const a = ev.target && ev.target.closest ? ev.target.closest('a[href]') : null;
    if (!a) return;
    const rawHref = (a.getAttribute('href') || '').trim();
    if (!rawHref) return;
    ev.preventDefault();
    if (/^(https?:|mailto:|javascript:)/i.test(rawHref)) return;
    if (rawHref.startsWith('#')) {
      const id = decodeURIComponent(rawHref.slice(1));
      const el = document.getElementById(id) || document.getElementsByName(id)[0];
      if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
      return;
    }
    const [hrefFileRaw, hash] = rawHref.split('#');
    let clean = hrefFileRaw.split('?')[0];
    try { clean = decodeURIComponent(clean); } catch (_) {}
    const curHref = (currentChapters[currentChapterIndex]?.href || '');
    const curDir = curHref.includes('/') ? curHref.slice(0, curHref.lastIndexOf('/')) : '';
    const joined = (curDir && !clean.startsWith('/') && !clean.startsWith(curDir + '/')) ? `${curDir}/${clean}` : clean.replace(/^\/+/, '');
    const segs = [];
    for (const s of joined.split('/')) {
      if (!s || s === '.') continue;
      if (s === '..') segs.pop();
      else segs.push(s);
    }
    const resolved = segs.join('/').toLowerCase();
    const base = clean.split('/').pop().toLowerCase();
    const targetIdx = currentChapters.findIndex(c => {
      const h = (c.href || '').toLowerCase();
      return h && (h === resolved || h === clean.toLowerCase() || h.endsWith('/' + resolved) || h.split('/').pop() === base);
    });
    if (targetIdx >= 0) {
      currentChapterIndex = targetIdx;
      renderChapter(0);
      saveProgressNow();
      if (hash) {
        setTimeout(() => {
          const el = document.getElementById(decodeURIComponent(hash));
          if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }, 80);
      }
    }
  };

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
    showToast(t('已经是全书最后一章', 'Last chapter of the book'));
    return;
  }
  if (!forward && currentChapterIndex <= 0) {
    showToast(t('已经是第一章', 'First chapter of the book'));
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
  showToast(forward
    ? t('已到本章末尾 · 再翻一次或用力滑动进入下一章', 'End of chapter · Turn again for next chapter')
    : t('已到本章开头 · 再翻一次或用力滑动返回上一章', 'Start of chapter · Turn again for previous chapter'));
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
    ? t(`第 ${currentPageIndex + 1}/${totalPageCount} 页 · 全书 ${pct}%`, `Page ${currentPageIndex + 1}/${totalPageCount} · ${pct}%`)
    : t(`全书 ${pct}%`, `${pct}%`);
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
  showToast(note ? t('已保存划线与批注', 'Saved highlight & note') : t('已添加划线', 'Highlight added'));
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
    showToast(t('已取消书签', 'Bookmark removed'));
  } else {
    db.bookmarks.unshift({
      id: crypto.randomUUID(),
      bookId: currentBook.id,
      chapterIndex: currentChapterIndex,
      chapterTitle: currentChapters[currentChapterIndex]?.title || '',
      excerpt: (currentChapters[currentChapterIndex]?.text || '').slice(0, 60),
      createdAt: Date.now()
    });
    showToast(t('已添加书签', 'Bookmark added'));
  }
  persistDB();
  updateBookmarkButton();
}

// ==================== SPEECH (WINDOWS OFFLINE TTS) ====================

const DECORATIVE_DIVIDER_RE = /^\s*[=\-*_~—–·•#]{3,}\s*$/;
const STANDALONE_PAGE_RE = /^\s*(?:[-—–·•\[\(（【]\s*\d{1,5}\s*[-—–·•\]\)）】]|\d{1,5}|\d{1,5}\s*\/\s*\d{1,5}|第\s*\d{1,5}\s*页(?:\s*\/\s*共?\s*\d{1,5}\s*页)?|page\s+\d{1,5}(?:\s+of\s+\d{1,5})?|[ivxlcdm]{1,6})\s*$/i;
const FOOTNOTE_LINE_RE = /^\s*(?:\[\d{1,3}\]|〔\d{1,3}〕|（\d{1,3}）|\(\d{1,3}\)|[\u2460-\u2473]|[†‡※*＊]|(?:\d{1,3}\s*[.、)）]\s*)?(?:原?[注註]|[注註][释釋]|译[注註]|譯[注註]|编者?[注註]|編者?[注註]|校[注註]|按[语語]?|出处|出處|引自|参见|參見|参考(?:文献|资料)|參考(?:文獻|資料)|footnote|note|source|ibid\.?)\s*[:：.]?)\s*.*$/i;
const URL_REFERENCE_LINE_RE = /^\s*(?:(?:https?:\/\/|www\.)\S+\s*$|(?:(?:\d{1,3}\s*[.、)）]|\[\d{1,3}\])\s*.*(?:https?:\/\/|www\.[A-Za-z0-9-]+\.[A-Za-z]{2,})).*)$/i;
const INLINE_CITATION_RE = /(?:\[\d{1,3}\]|〔\d{1,3}〕|[\u2460-\u2473†‡])/g;

const SENTENCE_END_CHARS = new Set(['。', '！', '？', '!', '?', '；', ';', '：', ':', '.', '”', '’', '」', '』', '）', ')']);
const ENGLISH_ABBREV_SET = new Set([
  'mr', 'mrs', 'ms', 'dr', 'prof', 'sr', 'jr', 'st', 'vs', 'etc',
  'e.g', 'i.e', 'no', 'fig', 'ch', 'vol', 'eq', 'p', 'pp', 'v',
  'u.s', 'u.k', 'a.m', 'p.m'
]);

function splitEnglishPeriods(segment) {
  if (!segment || !segment.includes('.')) return [segment];
  const result = [];
  let start = 0;
  const n = segment.length;
  let i = 0;
  while (i < n) {
    if (segment[i] === '.') {
      let end = i + 1;
      while (end < n && `"'”’)]`.includes(segment[end])) end++;
      let k = end;
      while (k < n && /\s/.test(segment[k])) k++;
      const nextNonSpace = k < n ? segment[k] : null;
      const followedBySpace = end < n && /\s/.test(segment[end]);
      const isDecimal = i > 0 && /\d/.test(segment[i - 1]) && i + 1 < n && /\d/.test(segment[i + 1]);
      const isEllipsis = (i > 0 && segment[i - 1] === '.') || (i + 1 < n && segment[i + 1] === '.');
      let w = i - 1;
      while (w >= start && /[A-Za-z.]/.test(segment[w])) w--;
      const prevWord = segment.slice(w + 1, i).toLowerCase();
      const isSingleInitial = prevWord.length === 1 && /[a-z]/.test(prevWord);
      const isAbbrev = ENGLISH_ABBREV_SET.has(prevWord) || isSingleInitial;
      const nextStartsSentence = nextNonSpace !== null && (
        /[A-Z]/.test(nextNonSpace) ||
        `"'“‘(「『`.includes(nextNonSpace) ||
        nextNonSpace.charCodeAt(0) >= 0x4E00
      );
      if (followedBySpace && !isDecimal && !isEllipsis && !isAbbrev && nextStartsSentence) {
        const piece = segment.slice(start, end).trim();
        if (piece) result.push(piece);
        start = k;
        i = start;
        continue;
      }
    }
    i++;
  }
  const tail = segment.slice(start).trim();
  if (tail) result.push(tail);
  return result.length ? result : [segment];
}

function isNonBodySpeechLine(line) {
  const t = String(line || '').trim();
  return !t || DECORATIVE_DIVIDER_RE.test(t) || STANDALONE_PAGE_RE.test(t) || FOOTNOTE_LINE_RE.test(t) || URL_REFERENCE_LINE_RE.test(t);
}

function stripInlineCitations(text) {
  return String(text || '').replace(INLINE_CITATION_RE, '').replace(/\s{2,}/g, ' ').trim();
}

function mergeSoftLineBreaks(text) {
  const rawLines = String(text || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
  let out = '';
  let prevEndedSentence = true;
  let prevLastChar = null;
  for (const raw of rawLines) {
    const t = raw.trim();
    if (!t) {
      if (out.length > 0 && !prevEndedSentence) out += '\n';
      prevEndedSentence = true;
      prevLastChar = null;
      continue;
    }
    if (isNonBodySpeechLine(t)) continue;
    if (!out) {
      out = t;
    } else if (prevEndedSentence) {
      out += '\n' + t;
    } else {
      const first = t[0];
      const needsSpace = prevLastChar && prevLastChar.charCodeAt(0) < 128 && first.charCodeAt(0) < 128 && prevLastChar !== '-';
      out += (needsSpace ? ' ' : '') + t;
    }
    prevLastChar = t[t.length - 1];
    prevEndedSentence = SENTENCE_END_CHARS.has(prevLastChar);
  }
  return out;
}

function segmentText(text) {
  const merged = mergeSoftLineBreaks(text);
  return merged
    .split(/(?<=[。！？!?；;])|\n+/)
    .flatMap(splitEnglishPeriods)
    .map(s => stripInlineCitations(s))
    .filter(s => s.length > 0 && !isNonBodySpeechLine(s));
}

function normalizeForMatch(s) {
  return stripInlineCitations(s).replace(/[\s\p{P}\p{S}]+/gu, '').toLowerCase();
}

function findStartingSegmentIndex(segments, snippet, charOffset = null, totalChars = null, contextSnippet = null) {
  if (!segments || !segments.length) return 0;
  const normSegs = segments.map(s => normalizeForMatch(s));
  const segStarts = [];
  const segEnds = [];
  let cursor = 0;
  for (let i = 0; i < normSegs.length; i++) {
    segStarts.push(cursor);
    cursor += normSegs[i].length;
    segEnds.push(cursor);
  }
  const totalNormLen = cursor;
  let expectedPos = null;
  if (typeof charOffset === 'number' && charOffset >= 0 && totalNormLen > 0) {
    expectedPos = (typeof totalChars === 'number' && totalChars > 0)
      ? Math.max(0, Math.min(totalNormLen, Math.floor((charOffset / totalChars) * totalNormLen)))
      : Math.max(0, Math.min(totalNormLen, charOffset));
  }

  const pickClosest = (candidates) => {
    if (candidates.length === 1 || expectedPos === null) return candidates[0];
    let best = candidates[0];
    let bestDist = Infinity;
    for (const idx of candidates) {
      const s = segStarts[idx];
      const e = segEnds[idx];
      const dist = (expectedPos >= s && expectedPos <= e) ? 0 : (expectedPos < s ? s - expectedPos : expectedPos - e);
      if (dist < bestDist) {
        bestDist = dist;
        best = idx;
      }
    }
    return best;
  };

  const normCtx = contextSnippet ? normalizeForMatch(contextSnippet) : '';
  if (normCtx.length >= 4) {
    const exactHits = [];
    for (let i = 0; i < normSegs.length; i++) {
      const seg = normSegs[i];
      if (seg && (seg === normCtx || seg.includes(normCtx) || (seg.length >= 4 && normCtx.includes(seg)))) {
        exactHits.push(i);
      }
    }
    if (exactHits.length) return pickClosest(exactHits);

    for (const len of [18, 12, 8]) {
      const probe = normCtx.slice(0, len);
      if (probe.length < 4) continue;
      const hits = [];
      for (let i = 0; i < normSegs.length; i++) {
        if (normSegs[i].includes(probe)) hits.push(i);
      }
      if (hits.length) return pickClosest(hits);
    }
  }

  const needle = normalizeForMatch(snippet || '');
  if (needle) {
    // 2a. Cross-sentence selection: split by sentence boundaries first so "前句尾。后句头" lands on the FIRST sentence
    const rawClauses = String(snippet || '')
      .split(/[。！？!?；;\n]+/)
      .map(c => normalizeForMatch(c))
      .filter(Boolean);
    if (rawClauses.length >= 2) {
      const firstClause = rawClauses[0];
      const secondClause = rawClauses[1];
      const adjacentHits = [];
      for (let i = 0; i < normSegs.length; i++) {
        if (normSegs[i].endsWith(firstClause) && i + 1 < normSegs.length && normSegs[i + 1].startsWith(secondClause)) {
          adjacentHits.push(i);
        }
      }
      if (adjacentHits.length) return pickClosest(adjacentHits);
      if (firstClause.length >= 2) {
        const firstHits = [];
        for (let i = 0; i < normSegs.length; i++) {
          if (normSegs[i].includes(firstClause)) firstHits.push(i);
        }
        if (firstHits.length) return pickClosest(firstHits);
      }
    }

    const fullHits = [];
    for (let i = 0; i < normSegs.length; i++) {
      if (normSegs[i].includes(needle)) fullHits.push(i);
    }
    if (fullHits.length && (needle.length >= 2 || expectedPos !== null)) {
      return pickClosest(fullHits);
    }
    for (const len of [18, 12, 8, 5, 3]) {
      const probe = needle.slice(0, len);
      if (probe.length < 2) continue;
      const hits = [];
      for (let i = 0; i < normSegs.length; i++) {
        if (normSegs[i].includes(probe)) hits.push(i);
      }
      if (hits.length) return pickClosest(hits);
    }
    const contained = [];
    for (let i = 0; i < normSegs.length; i++) {
      const seg = normSegs[i];
      if (seg.length >= 4 && needle.includes(seg.slice(0, 8))) contained.push(i);
    }
    if (contained.length) return pickClosest(contained);
  }

  if (expectedPos !== null) {
    const byPos = segEnds.findIndex(end => expectedPos < end);
    if (byPos !== -1) return byPos;
  }

  const probeForBigrams = normCtx.length >= 2 ? normCtx : needle;
  if (probeForBigrams.length >= 2) {
    const bgs = new Set();
    for (let i = 0; i < probeForBigrams.length - 1; i++) bgs.add(probeForBigrams.slice(i, i + 2));
    let bestIdx = 0;
    let bestScore = 0;
    for (let i = 0; i < normSegs.length; i++) {
      const seg = normSegs[i];
      if (seg.length < 2) continue;
      let score = 0;
      for (const bg of bgs) if (seg.includes(bg)) score++;
      if (score > bestScore) { bestScore = score; bestIdx = i; }
    }
    if (bestScore > 0) return bestIdx;
  }
  return 0;
}

function extractSelectionContext(range) {
  const root = $('reader-article');
  if (!root || !range) return { offset: -1, total: 0, sentence: '' };
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  let full = '';
  let startPos = -1;
  let startContainer = range.startContainer;
  let startOffset = range.startOffset;
  if (startContainer && startContainer.nodeType !== 3 && startContainer.childNodes && startContainer.childNodes.length > 0) {
    const child = startContainer.childNodes[Math.min(startOffset, startContainer.childNodes.length - 1)];
    if (child) {
      const sub = document.createTreeWalker(child, NodeFilter.SHOW_TEXT);
      const firstTxt = sub.nextNode();
      if (firstTxt) { startContainer = firstTxt; startOffset = 0; }
    }
  }
  let prevBlock = null;
  let node;
  while ((node = walker.nextNode())) {
    const blk = node.parentElement && node.parentElement.closest ? node.parentElement.closest('p,h1,h2,h3,h4,h5,h6,li,blockquote,div') : null;
    if (prevBlock && blk && blk !== prevBlock && full.length > 0 && full[full.length - 1] !== '\n') {
      full += '\n';
    }
    prevBlock = blk;
    const v = node.nodeValue || '';
    if (node === startContainer) {
      const before = v.slice(0, startOffset).replace(/\s+/g, '');
      startPos = full.length + before.length;
    }
    full += v.replace(/\s+/g, '');
  }
  if (startPos < 0) return { offset: -1, total: full.length, sentence: '' };
  const breaks = /[。！？!?；;\n]/;
  let lo = startPos;
  while (lo > 0 && !breaks.test(full[lo - 1]) && (startPos - lo) < 80) lo--;
  let hi = startPos;
  while (hi < full.length && !breaks.test(full[hi]) && (hi - startPos) < 120) hi++;
  if (hi < full.length && breaks.test(full[hi]) && full[hi] !== '\n') hi++;
  const sentence = full.slice(lo, hi).replace(/\n+/g, '').trim();
  const nonNlOffset = full.slice(0, startPos).replace(/\n+/g, '').length;
  const nonNlTotal = full.replace(/\n+/g, '').length;
  return { offset: nonNlOffset, total: nonNlTotal, sentence };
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
      label = t(`中文 · ${label}${isNeural ? '（自然）' : ''}`, `Chinese · ${label}${isNeural ? ' (Natural)' : ''}`);
    } else {
      label = t(`英文 · ${label}（仅读英文书）`, `English · ${label} (English books only)`);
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

function isPrivateOrLocalHostUrl(urlStr) {
  try {
    const h = new URL(urlStr).hostname.toLowerCase().replace(/^\[|\]$/g, '');
    if (h === 'localhost' || h === '::1' || h.endsWith('.local') || h.endsWith('.lan')) return true;
    const parts = h.split('.').map(Number);
    if (parts.length !== 4 || parts.some((n) => !Number.isInteger(n))) return false;
    if (parts[0] === 127 || parts[0] === 10) return true;
    if (parts[0] === 192 && parts[1] === 168) return true;
    if (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) return true;
    if (parts[0] === 169 && parts[1] === 254) return true;
  } catch (_) {}
  return false;
}

async function fetchCustomTTSBlob(text, cfg, options = {}) {
  if (!cfg.url) throw new Error(t('请先填写自定义 TTS 接口地址', 'Please enter a Custom TTS endpoint URL'));
  const isLan = isPrivateOrLocalHostUrl(cfg.url);
  const timeoutMs = isLan ? 3500 : 15000;
  const controller = new AbortController();
  if (options.trackAsActive) {
    if (speech.customAbortController) {
      try { speech.customAbortController.abort(); } catch (_) {}
    }
    speech.customAbortController = controller;
  }
  const timer = setTimeout(() => controller.abort(new Error('timeout')), timeoutMs);
  const headers = { 'Content-Type': 'application/json' };
  if (cfg.apiKey) headers['Authorization'] = `Bearer ${cfg.apiKey}`;
  try {
    const resp = await fetch(cfg.url, {
      method: 'POST',
      headers,
      signal: controller.signal,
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
    if (!blob || blob.size < 64) throw new Error(t('接口未返回有效音频数据', 'Endpoint did not return valid audio data'));
    return blob;
  } catch (err) {
    if (controller.signal.aborted) {
      const reason = controller.signal.reason;
      if (reason && reason.message === 'timeout') {
        throw new Error(
          isLan
            ? t('无法连接局域网 TTS 服务（当前可能未在同一局域网），已停止加载；可切回内置离线人声。', 'Cannot reach LAN TTS server (you may be off the local network). Switch to Built-in Offline Voices.')
            : t('自定义 TTS 连接超时，请检查接口地址或网络', 'Custom TTS connection timed out')
        );
      }
      throw new Error('aborted');
    }
    throw err;
  } finally {
    clearTimeout(timer);
    if (options.trackAsActive && speech.customAbortController === controller) {
      speech.customAbortController = null;
    }
  }
}

function stopCustomAudio() {
  if (speech.customAbortController) {
    try { speech.customAbortController.abort(); } catch (_) {}
    speech.customAbortController = null;
  }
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

const MILI_SUQING_ID = 'mili:suqing';
const MILI_LINXI_ID = 'mili:linxi';
const MILI_LUCHUAN_ID = 'mili:luchuan';
const SYSTEM_AUTO_VOICE_ID = 'system:auto';

const MILI_BUILT_IN_VOICES = [
  { id: MILI_SUQING_ID, shortZh: '苏晴', shortEn: 'Suqing', labelZh: '阅声内置 · 苏晴（女声）', labelEn: 'EchoRead Built-in · Suqing (Female)', subZh: '温润自然女声 · 中英双语', subEn: 'Warm natural female · ZH/EN' },
  { id: MILI_LINXI_ID, shortZh: '林溪', shortEn: 'Linxi', labelZh: '阅声内置 · 林溪（女声）', labelEn: 'EchoRead Built-in · Linxi (Female)', subZh: '清朗柔和女声 · 中英双语', subEn: 'Clear gentle female · ZH/EN' },
  { id: MILI_LUCHUAN_ID, shortZh: '陆川', shortEn: 'Luchuan', labelZh: '阅声内置 · 陆川（男声）', labelEn: 'EchoRead Built-in · Luchuan (Male)', subZh: '沉稳磁性男声 · 中英双语', subEn: 'Calm rich male · ZH/EN' }
];

function migrateLegacyVoiceURI(uri) {
  if (uri === 'sherpa:zf_001') return MILI_SUQING_ID;
  if (uri === 'sherpa:zm_009') return MILI_LUCHUAN_ID;
  return uri || '';
}

function isMiliOfflineVoice(uri) {
  return typeof uri === 'string' && uri.startsWith('mili:');
}

function isMiliAvailable() {
  return Boolean(offlineVoicePackState && offlineVoicePackState.available);
}

async function fetchOfflineMiliBlob(text, voiceId) {
  if (!window.echoAPI || typeof window.echoAPI.voicePackSynthesize !== 'function') {
    throw new Error(t('内置离线语音引擎不可用', 'Built-in offline voice engine unavailable'));
  }
  const bytes = await window.echoAPI.voicePackSynthesize({ text, voiceId, speed: 1.0 });
  if (!bytes || bytes.byteLength < 64) {
    throw new Error(t('内置离线语音未返回有效音频', 'Built-in offline TTS returned empty audio'));
  }
  return new Blob([bytes], { type: 'audio/wav' });
}

function populateVoiceSelect() {
  speech.voices = curatedWindowsVoices();
  const sel = $('speech-voice');
  if (db && db.settings) {
    const raw = db.settings.speechVoiceURI;
    const migrated = migrateLegacyVoiceURI(raw);
    if (migrated !== raw) {
      db.settings.speechVoiceURI = migrated;
    }
    if (!db.settings.speechVoiceURI && isMiliAvailable()) {
      db.settings.speechVoiceURI = MILI_SUQING_ID;
    }
  }
  const current = db?.settings?.speechVoiceURI || '';
  sel.innerHTML = '';

  if (isMiliAvailable()) {
    for (const mv of MILI_BUILT_IN_VOICES) {
      const opt = document.createElement('option');
      opt.value = mv.id;
      opt.textContent = t(mv.labelZh, mv.labelEn);
      if (current === mv.id) opt.selected = true;
      sel.appendChild(opt);
    }
  }

  const optAuto = document.createElement('option');
  optAuto.value = SYSTEM_AUTO_VOICE_ID;
  optAuto.textContent = t('系统自动优选（中文书不切英文，英文书自动切英文）', 'System Auto (Matches Book Language)');
  if (!current || current === SYSTEM_AUTO_VOICE_ID) optAuto.selected = true;
  sel.appendChild(optAuto);

  const customCfg = getCustomTTSConfig();
  if (customCfg.url && db?.settings?.customTTSEnabled && speech.customTTSConnected) {
    const opt = document.createElement('option');
    opt.value = 'custom:openai';
    opt.textContent = t(`自定义 TTS 接口（${customCfg.voice}）`, `Custom TTS API (${customCfg.voice})`);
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

function startSpeech(chapterIdx, startSnippet = null, preferredIndex = null, selContext = null) {
  if (!currentChapters.length) {
    if (isPdfBook()) showToast(t('当前 PDF 为扫描版或加密文档，未检测到可选文字层', 'This PDF appears scanned or encrypted (no text layer detected)'));
    return;
  }
  let targetChapIdx = chapterIdx;
  let text = currentChapters[targetChapIdx]?.text || '';
  let segs = segmentText(text);
  if (!segs.length && isPdfBook()) {
    for (let i = targetChapIdx + 1; i < currentChapters.length; i++) {
      const cand = segmentText(currentChapters[i]?.text || '');
      if (cand.length) {
        targetChapIdx = i;
        text = currentChapters[i].text || '';
        segs = cand;
        currentChapterIndex = i;
        renderChapter(0);
        break;
      }
    }
  }
  if (!segs.length) {
    showToast(isPdfBook()
      ? t('当前 PDF 为扫描版或未检测到可朗读文字', 'No readable text layer found in this PDF')
      : t('当前章节没有可朗读文字', 'No readable text in this chapter'));
    return;
  }
  stopSpeech(false);
  speech.spokenChapterIndex = targetChapIdx;
  speech.segments = segs;
  speech.isEnglishBook = detectEnglishBook(text);
  speech.autoFollow = true;

  let idx = 0;
  if (preferredIndex !== null && preferredIndex >= 0 && preferredIndex < segs.length) {
    idx = preferredIndex;
  } else if (startSnippet || (selContext && (selContext.sentence || selContext.offset >= 0))) {
    idx = findStartingSegmentIndex(
      segs,
      startSnippet || '',
      selContext ? selContext.offset : null,
      selContext ? selContext.total : null,
      selContext ? selContext.sentence : null
    );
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
  const chosenVoice = migrateLegacyVoiceURI(db.settings.speechVoiceURI || '');

  if (isMiliOfflineVoice(chosenVoice) && isMiliAvailable()) {
    speakCurrentWithOfflineMili(spokenText, chosenVoice, speech.index, token);
    return;
  }

  if (chosenVoice === 'custom:openai') {
    if (!db.settings.customTTSEnabled || !speech.customTTSConnected) {
      speech.customTTSConnected = false;
      const fallback = isMiliAvailable() ? MILI_SUQING_ID : SYSTEM_AUTO_VOICE_ID;
      db.settings.speechVoiceURI = fallback;
      persistDB();
      populateVoiceSelect();
      if (isMiliAvailable()) {
        speakCurrentWithOfflineMili(spokenText, MILI_SUQING_ID, speech.index, token);
        return;
      }
    } else {
      speakCurrentWithCustomTTS(spokenText, speech.index, token);
      return;
    }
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

function speakCurrentWithOfflineMili(spokenText, voiceId, idx, token) {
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
      showToast(t('内置离线语音播放失败', 'Built-in offline voice playback failed'));
      pauseSpeech();
    };
    audio.play().catch((err) => {
      if (speech.generation !== token) return;
      showToast(t('内置离线语音播放失败：', 'Built-in offline playback error: ') + (err?.message || err));
      pauseSpeech();
    });

    // 后台预取下一句，切句零缝隙
    const nextIdx = idx + 1;
    if (nextIdx < speech.segments.length && (!speech.customPrefetch || speech.customPrefetch.idx !== nextIdx || speech.customPrefetch.voiceId !== voiceId)) {
      const nextRaw = speech.segments[nextIdx];
      const nextSpoken = speech.isEnglishBook ? nextRaw : correctChinesePronunciation(nextRaw);
      fetchOfflineMiliBlob(nextSpoken, voiceId)
        .then((nextBlob) => {
          if (speech.generation === token) {
            speech.customPrefetch = { idx: nextIdx, voiceId, blob: nextBlob };
          }
        })
        .catch(() => {});
    }
  };

  if (speech.customPrefetch && speech.customPrefetch.idx === idx && speech.customPrefetch.voiceId === voiceId && speech.customPrefetch.blob) {
    const cached = speech.customPrefetch.blob;
    speech.customPrefetch = null;
    playBlob(cached);
    return;
  }

  fetchOfflineMiliBlob(spokenText, voiceId)
    .then(playBlob)
    .catch((err) => {
      if (speech.generation !== token) return;
      showToast(t('内置离线语音合成失败：', 'Built-in offline synthesis failed: ') + (err?.message || err));
      pauseSpeech();
    });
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
      showToast(t('自定义 TTS 音频播放失败', 'Custom TTS playback failed'));
      pauseSpeech();
    };
    audio.play().catch((err) => {
      if (speech.generation !== token) return;
      showToast(t('自定义 TTS 播放失败：', 'Custom TTS playback error: ') + (err?.message || err));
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

  fetchCustomTTSBlob(spokenText, cfg, { trackAsActive: true })
    .then(playBlob)
    .catch((err) => {
      if (speech.generation !== token || err?.message === 'aborted') return;
      showToast(t('自定义 TTS 请求失败：', 'Custom TTS request failed: ') + (err?.message || err));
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
    showToast(t(`已从上次朗读的第 ${savedIdx + 1} 句继续`, `Resumed from sentence ${savedIdx + 1}`));
  } else {
    startSpeech(currentChapterIndex, null, 0);
  }
}

function handleSpeechChapterEnd() {
  if (speech.sleepOption === -1) {
    stopSpeech(true);
    showToast(t('本章朗读结束，已自动停止', 'Finished chapter — speech stopped'));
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
    showToast(t('全书朗读完成', 'Finished reading book aloud'));
  }
}

function configureSleepTimer() {
  clearTimeout(speech.sleepTimerId);
  speech.sleepTimerId = null;
  if (speech.sleepOption > 0) {
    speech.sleepTimerId = setTimeout(() => {
      stopSpeech(true);
      showToast(t('定时停止已到，已暂停朗读', 'Sleep timer ended — speech paused'));
    }, speech.sleepOption * 60 * 1000);
  }
}

function updateSpeechUI(sentence) {
  $('speech-sentence-btn').textContent = sentence || t('准备朗读…', 'Preparing speech…');
  $('speech-play-pause').textContent = speech.state === 'playing' ? '⏸' : '▶';
  $('speech-counter').textContent = `${speech.index + 1}/${Math.max(speech.segments.length, 1)}`;
  $('btn-speech').classList.toggle('active', speech.state !== 'idle');
  updateReaderChromeVisibility();
}

function jumpToSpokenLocation() {
  if (speech.state === 'idle') return;
  speech.autoFollow = true;
  if (isPdfBook()) {
    currentChapterIndex = speech.spokenChapterIndex;
    renderChapter(0);
    showToast(t(`已回到第 ${speech.spokenChapterIndex + 1} 页朗读处`, `Returned to spoken page ${speech.spokenChapterIndex + 1}`));
    return;
  }
  if (currentChapterIndex !== speech.spokenChapterIndex) {
    currentChapterIndex = speech.spokenChapterIndex;
    renderChapter(0);
    setTimeout(scrollToSpokenMark, 120);
  } else {
    scrollToSpokenMark();
  }
  showToast(t('已回到朗读处', 'Returned to spoken position'));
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
  isSettingsModalOpen = false;
  $('modal-backdrop').classList.add('hidden');
}

function showTOCPanel() {
  openModal(t('目录', 'Table of Contents'), (body) => {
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
  openModal(t('全书搜索', 'Search in Book'), (body) => {
    const row = document.createElement('div');
    row.className = 'slider-row';
    row.innerHTML = `<input id="modal-search-input" type="search" placeholder="${t('输入中英文关键词回车搜索…', 'Enter keywords and press Enter…')}" style="flex:1;padding:8px 10px;border:1px solid var(--border);border-radius:8px;background:var(--bg);color:var(--fg);" /><button id="modal-search-go" class="primary-btn">${t('搜索', 'Search')}</button>`;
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
          item.innerHTML = `<div style="font-size:12px;color:var(--echo-blue);font-weight:600">${escapeHtml(chap.title)}</div><div style="font-size:13px;color:var(--fg);opacity:0.85">…${escapeHtml(snippet)}…</div>`;
          item.onclick = () => {
            currentChapterIndex = idx;
            renderChapter(0);
            closeModal();
          };
          results.appendChild(item);
        }
      });
      if (count === 0) results.innerHTML = `<div style="color:var(--muted);text-align:center;padding:24px;">${t('未找到匹配内容', 'No matching results')}</div>`;
    };
    row.querySelector('#modal-search-go').onclick = run;
    row.querySelector('#modal-search-input').onkeydown = (e) => { if (e.key === 'Enter') run(); };
    setTimeout(() => row.querySelector('#modal-search-input').focus(), 30);
  });
}

function showAnnotationsPanel(initialSelecting = false, initialSelectedIds = null) {
  let isSelecting = initialSelecting;
  const selectedIds = new Set(initialSelectedIds || []);

  const renderPanel = (body) => {
    body.innerHTML = '';
    const hList = (db.highlights || []).filter(h => h.bookId === currentBook.id);
    const bList = (db.bookmarks || []).filter(b => b.bookId === currentBook.id);

    // Prune deleted IDs
    const validIds = new Set(hList.map(h => h.id));
    for (const id of Array.from(selectedIds)) {
      if (!validIds.has(id)) selectedIds.delete(id);
    }

    const actionRow = document.createElement('div');
    actionRow.style.cssText = 'display:flex;gap:8px;align-items:center;flex-wrap:wrap;';

    const exportBtn = document.createElement('button');
    exportBtn.className = 'primary-btn';
    exportBtn.style.flex = '1';
    exportBtn.textContent = isSelecting
      ? t(`📄 导出已选(${selectedIds.size}) 条笔记 (.md)`, `📄 Export Selected (${selectedIds.size}) (.md)`)
      : t('📄 导出全书笔记为 Markdown (.md)', '📄 Export Book Notes as Markdown (.md)');
    exportBtn.disabled = isSelecting ? selectedIds.size === 0 : (hList.length === 0 && bList.length === 0);
    exportBtn.onclick = async () => {
      const targetHighlights = isSelecting ? hList.filter(h => selectedIds.has(h.id)) : hList;
      const targetBookmarks = isSelecting ? [] : bList;
      const lines = [t(`# ${currentBook.title} — 阅声笔记`, `# ${currentBook.title} — EchoRead Notes`), ''];
      if (targetHighlights.length) {
        lines.push(t('## 划线与批注', '## Highlights & Notes'), '');
        for (const h of targetHighlights) {
          lines.push(`### ${h.chapterTitle}`, `> ${h.quote}`);
          if (h.note) lines.push('', `${t('**批注**：', '**Note**: ')}${h.note}`);
          lines.push('');
        }
      }
      if (targetBookmarks.length) {
        lines.push(t('## 书签', '## Bookmarks'), '');
        for (const b of targetBookmarks) lines.push(`- **${b.chapterTitle}**: ${b.excerpt}`);
      }
      const res = await window.echoAPI.exportMarkdown({ title: currentBook.title, markdown: lines.join('\n') });
      if (res.saved) {
        showToast(isSelecting
          ? t(`已导出选中的 ${targetHighlights.length} 条笔记`, `Exported ${targetHighlights.length} selected note(s)`)
          : t('已导出 Markdown 笔记文件', 'Exported Markdown notes'));
      }
    };
    actionRow.appendChild(exportBtn);

    if (hList.length > 0) {
      const selBtn = document.createElement('button');
      selBtn.className = 'ghost-btn';
      selBtn.textContent = isSelecting ? t('完成', 'Done') : t('多选', 'Select');
      selBtn.onclick = () => {
        isSelecting = !isSelecting;
        if (!isSelecting) selectedIds.clear();
        renderPanel(body);
      };
      actionRow.appendChild(selBtn);
    }
    body.appendChild(actionRow);

    if (isSelecting && hList.length > 0) {
      const batchRow = document.createElement('div');
      batchRow.style.cssText = 'display:flex;gap:8px;align-items:center;padding:6px 10px;border-radius:8px;background:rgba(57,132,237,0.08);';

      const allBtn = document.createElement('button');
      allBtn.className = 'ghost-btn small';
      allBtn.textContent = t('全选', 'Select All');
      allBtn.onclick = () => {
        hList.forEach(h => selectedIds.add(h.id));
        renderPanel(body);
      };

      const invBtn = document.createElement('button');
      invBtn.className = 'ghost-btn small';
      invBtn.textContent = t('反选', 'Invert');
      invBtn.onclick = () => {
        hList.forEach(h => {
          if (selectedIds.has(h.id)) selectedIds.delete(h.id);
          else selectedIds.add(h.id);
        });
        renderPanel(body);
      };

      const spacer = document.createElement('div');
      spacer.style.flex = '1';

      const delBatchBtn = document.createElement('button');
      delBatchBtn.className = 'ghost-btn small';
      delBatchBtn.style.color = '#dc2626';
      delBatchBtn.textContent = t(`删除已选(${selectedIds.size})`, `Delete (${selectedIds.size})`);
      delBatchBtn.disabled = selectedIds.size === 0;
      delBatchBtn.onclick = () => {
        if (!selectedIds.size) return;
        const count = selectedIds.size;
        db.highlights = (db.highlights || []).filter(x => !selectedIds.has(x.id));
        selectedIds.clear();
        isSelecting = false;
        persistDB();
        applyHighlightsToDOM();
        showToast(t(`已删除 ${count} 条笔记`, `Deleted ${count} note(s)`));
        renderPanel(body);
      };

      batchRow.append(allBtn, invBtn, spacer, delBatchBtn);
      body.appendChild(batchRow);
    }

    const hTitle = document.createElement('div');
    hTitle.className = 'settings-label';
    hTitle.textContent = t(`划线与批注（${hList.length}）`, `Highlights & Notes (${hList.length})`);
    body.appendChild(hTitle);

    if (!hList.length) {
      const p = document.createElement('div');
      p.style.cssText = 'font-size:13px;color:var(--muted);';
      p.textContent = t('在正文中选中文字即可划线或写批注。', 'Select text in the book to highlight or add a note.');
      body.appendChild(p);
    } else {
      for (const h of hList) {
        const isChecked = selectedIds.has(h.id);
        const card = document.createElement('div');
        card.className = 'note-card';
        if (isSelecting && isChecked) {
          card.style.outline = '2px solid var(--echo-blue)';
        }
        card.innerHTML = `
          <div class="note-card-head">
            <span style="display:inline-flex;align-items:center;gap:6px;">
              ${isSelecting ? `<input type="checkbox" class="note-sel-chk" ${isChecked ? 'checked' : ''} style="cursor:pointer;" />` : ''}
              <span>${escapeHtml(h.chapterTitle)}</span>
            </span>
            ${isSelecting ? '' : `<span style="display:inline-flex;gap:6px;">
              <button class="ghost-btn small btn-edit-note">${t('编辑', 'Edit')}</button>
              <button class="ghost-btn small btn-del-note" style="color:#dc2626">${t('删除', 'Delete')}</button>
            </span>`}
          </div>
          <div class="note-quote">${escapeHtml(h.quote)}</div>
          ${h.note ? `<div class="note-comment">${escapeHtml(h.note)}</div>` : ''}
        `;
        if (isSelecting) {
          const chk = card.querySelector('.note-sel-chk');
          const toggle = () => {
            if (selectedIds.has(h.id)) selectedIds.delete(h.id);
            else selectedIds.add(h.id);
            renderPanel(body);
          };
          if (chk) chk.onclick = (e) => { e.stopPropagation(); toggle(); };
          card.onclick = toggle;
        } else {
          card.querySelector('.btn-edit-note').onclick = (e) => {
            e.stopPropagation();
            showNoteEditor(h.quote, h);
          };
          card.querySelector('.btn-del-note').onclick = (e) => {
            e.stopPropagation();
            db.highlights = db.highlights.filter(x => x.id !== h.id);
            persistDB();
            applyHighlightsToDOM();
            renderPanel(body);
          };
          card.onclick = () => {
            currentChapterIndex = h.chapterIndex;
            renderChapter(0);
            closeModal();
          };
        }
        body.appendChild(card);
      }
    }

    const bTitle = document.createElement('div');
    bTitle.className = 'settings-label';
    bTitle.textContent = t(`书签（${bList.length}）`, `Bookmarks (${bList.length})`);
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
  };

  openModal(t('划线、批注与书签', 'Highlights, Notes & Bookmarks'), (body) => renderPanel(body));
}

function showNoteEditor(quote, existing = null) {
  openModal(existing ? t('编辑批注与划线', 'Edit Highlight & Note') : t('添加划线与批注', 'Add Highlight & Note'), (body) => {
    let color = existing ? existing.color : 'yellow';
    const qBox = document.createElement('div');
    qBox.className = 'note-quote';
    qBox.textContent = quote;

    const colorRow = document.createElement('div');
    colorRow.style.cssText = 'display:flex;gap:10px;align-items:center;';
    Object.keys(HL_COLORS).forEach(k => {
      const dot = document.createElement('button');
      dot.className = `hl-dot ${k}`;
      dot.style.outline = k === color ? '2px solid var(--fg)' : 'none';
      dot.onclick = () => {
        color = k;
        colorRow.querySelectorAll('.hl-dot').forEach(d => d.style.outline = 'none');
        dot.style.outline = '2px solid var(--fg)';
      };
      colorRow.appendChild(dot);
    });

    const ta = document.createElement('textarea');
    ta.rows = 4;
    ta.placeholder = t('写下你的想法或批注…', 'Write your thoughts or note…');
    ta.value = existing ? existing.note : '';
    ta.style.cssText = 'width:100%;padding:10px;border:1px solid var(--border);border-radius:8px;background:var(--bg);color:var(--fg);font-family:inherit;font-size:14px;';

    const btnRow = document.createElement('div');
    btnRow.style.cssText = 'display:flex;justify-content:flex-end;gap:10px;';
    if (existing) {
      const del = document.createElement('button');
      del.className = 'secondary-btn';
      del.style.color = '#dc2626';
      del.textContent = t('删除划线', 'Delete Highlight');
      del.onclick = () => {
        db.highlights = db.highlights.filter(x => x.id !== existing.id);
        persistDB();
        applyHighlightsToDOM();
        closeModal();
        showToast(t('已删除划线', 'Highlight deleted'));
      };
      btnRow.appendChild(del);
    }
    const save = document.createElement('button');
    save.className = 'primary-btn';
    save.textContent = t('保存', 'Save');
    save.onclick = () => {
      if (existing) {
        existing.note = ta.value.trim();
        existing.color = color;
        persistDB();
        applyHighlightsToDOM();
        showToast(t('已更新批注', 'Note updated'));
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
  isSettingsModalOpen = true;
  openModal(t('字体、排版与主题', 'Font, Layout & Theme'), (body) => {
    const s = db.settings;

    // 0. Language selector (matches Apple & Android)
    const gLang = document.createElement('div');
    gLang.className = 'settings-group';
    gLang.innerHTML = `<div class="settings-label">${t('界面语言', 'Language')}</div>`;
    const langRow = document.createElement('div');
    langRow.className = 'chip-grid';
    langRow.style.gridTemplateColumns = 'repeat(3, 1fr)';
    [
      { key: 'system', label: t('跟随系统', 'Follow System') },
      { key: 'zhHans', label: '简体中文' },
      { key: 'en', label: 'English' }
    ].forEach((opt) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${getAppLanguagePref() === opt.key ? ' active' : ''}`;
      btn.textContent = opt.label;
      btn.onclick = () => {
        setAppLanguage(opt.key);
        showSettingsPanel();
      };
      langRow.appendChild(btn);
    });
    gLang.appendChild(langRow);
    body.appendChild(gLang);

    // 1. Font & Size at the VERY TOP
    const gFont = document.createElement('div');
    gFont.className = 'settings-group';
    gFont.innerHTML = `<div class="settings-label" style="display:flex;justify-content:space-between;align-items:center;"><span>${t('字体与字号', 'Font & Size')}</span><span id="lbl-size-top" style="font-variant-numeric:tabular-nums;opacity:0.75;">${s.fontSize} pt</span></div>`;

    const presetRow = document.createElement('div');
    presetRow.className = 'chip-grid';
    presetRow.style.gridTemplateColumns = 'repeat(4, 1fr)';
    presetRow.style.marginBottom = '10px';
    FONT_SIZE_PRESETS.forEach((p) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${Math.abs(s.fontSize - p.size) < 0.5 ? ' active' : ''}`;
      btn.textContent = t(p.label, p.labelEn);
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
    [['light', t('轻盈字重', 'Light')], ['regular', t('标准字重', 'Regular')]].forEach(([wKey, wLabel]) => {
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
      const fCss = isEnglishUI() ? (f.cssEn || f.css) : f.css;
      const fSample = isEnglishUI() ? (f.sampleEn || 'Aa') : f.sample;
      const sampleEl = document.createElement('div');
      sampleEl.style.fontFamily = fCss;
      sampleEl.style.fontWeight = s.fontWeight === 'light' ? '300' : '400';
      sampleEl.style.fontSize = '18px';
      sampleEl.style.marginBottom = '2px';
      sampleEl.textContent = fSample;
      const nameEl = document.createElement('div');
      nameEl.textContent = t(f.name, f.nameEn);
      const subEl = document.createElement('div');
      subEl.style.fontSize = '11px';
      subEl.style.opacity = '0.65';
      subEl.textContent = t(f.sub, f.subEn);
      btn.append(sampleEl, nameEl, subEl);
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
    gTheme.innerHTML = `<div class="settings-label">${t('阅读主题', 'Reading Theme')}</div>`;
    const themeGrid = document.createElement('div');
    themeGrid.className = 'chip-grid';
    Object.entries(THEMES).forEach(([key, th]) => {
      const btn = document.createElement('button');
      btn.className = `chip-btn${s.theme === key ? ' active' : ''}`;
      btn.style.background = th.bg;
      btn.style.color = th.fg;
      btn.textContent = t(th.name, th.nameEn);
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
    gLayout.innerHTML = `<div class="settings-label">${t('页面布局与翻页', 'Page Layout & Paging')}</div>`;
    const layRow = document.createElement('div');
    layRow.className = 'chip-grid';
    [
      [t('单页', 'Single'), () => { s.pageLayout = 'single'; }, s.pageLayout === 'single'],
      [t('双页', 'Double'), () => { s.pageLayout = 'double'; }, s.pageLayout === 'double'],
      [t('左右翻页', 'Paged'), () => { s.turnMode = 'paginated'; }, s.turnMode === 'paginated'],
      [t('上下滚动', 'Vertical'), () => { s.pageLayout = 'single'; s.turnMode = 'scroll'; }, s.pageLayout === 'single' && s.turnMode === 'scroll']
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
    gSpace.innerHTML = `<div class="settings-label">${t('间距与缩进', 'Spacing & Indent')}</div>`;
    const lhRow = document.createElement('div');
    lhRow.className = 'slider-row';
    lhRow.innerHTML = `<span>${t('行距', 'Line')} <b id="lbl-lh">${s.lineHeight}</b></span><input type="range" min="1.35" max="2.3" step="0.05" value="${s.lineHeight}" />`;
    lhRow.querySelector('input').oninput = (e) => {
      s.lineHeight = Number(e.target.value);
      lhRow.querySelector('#lbl-lh').textContent = s.lineHeight;
      applyReaderSettings();
      persistDB();
    };
    const padRow = document.createElement('div');
    padRow.className = 'slider-row';
    padRow.innerHTML = `<span>${t('页边距', 'Margin')} <b id="lbl-pad">${s.horizontalPadding}</b></span><input type="range" min="16" max="110" step="4" value="${s.horizontalPadding}" />`;
    padRow.querySelector('input').oninput = (e) => {
      s.horizontalPadding = Number(e.target.value);
      padRow.querySelector('#lbl-pad').textContent = s.horizontalPadding;
      applyReaderSettings();
      persistDB();
    };
    const indentRow = document.createElement('label');
    indentRow.style.cssText = 'display:flex;align-items:center;gap:8px;font-size:13px;cursor:pointer;';
    indentRow.innerHTML = `<input type="checkbox" ${s.firstLineIndent ? 'checked' : ''} /> ${t('段首缩进（首行空两格）', 'First-line paragraph indent')}`;
    indentRow.querySelector('input').onchange = (e) => {
      s.firstLineIndent = e.target.checked;
      applyReaderSettings();
      persistDB();
    };
    gSpace.append(lhRow, padRow, indentRow);
    body.appendChild(gSpace);

    // 4.4 阅声内置离线自然人声（mili-tts，已内置 8 MB 中英双语模型，零下载开箱即用）
    if (isMiliAvailable()) {
      const gOfflinePack = document.createElement('div');
      gOfflinePack.className = 'settings-group';
      gOfflinePack.innerHTML = `<div class="settings-label" style="display:flex;justify-content:space-between;align-items:center;"><span>${t('阅声内置离线人声（2女1男）', 'EchoRead Built-in Offline Voices')}</span><span style="font-size:11px;opacity:0.85;">${t('已内置 · 零下载', 'Built-in · Offline')}</span></div>`;

      const packSub = document.createElement('div');
      packSub.style.cssText = 'font-size:12px;opacity:0.75;margin-bottom:8px;line-height:1.5;';
      packSub.textContent = t('内置 8 MB 超轻中英双语神经语音（含智能多音字识别），无需联网或下载语音包，断网开箱即用。', 'Built-in 8 MB bilingual ZH/EN neural voices with polyphone support. Zero downloads, works offline anytime.');
      gOfflinePack.appendChild(packSub);

      const voiceList = document.createElement('div');
      voiceList.style.cssText = 'display:flex;flex-direction:column;gap:6px;';
      for (const mv of MILI_BUILT_IN_VOICES) {
        const active = migrateLegacyVoiceURI(s.speechVoiceURI) === mv.id;
        const row = document.createElement('div');
        row.style.cssText = 'display:flex;align-items:center;gap:6px;';

        const btn = document.createElement('button');
        btn.className = `chip-btn${active ? ' active' : ''}`;
        btn.style.cssText = `flex:1;text-align:left;font-weight:${active ? '600' : '400'};`;
        btn.textContent = `${active ? '✓ ' : ''}${t(mv.shortZh, mv.shortEn)} · ${t(mv.subZh, mv.subEn)}`;
        btn.onclick = () => {
          s.speechVoiceURI = mv.id;
          speech.customPrefetch = null;
          persistDB();
          populateVoiceSelect();
          if (speech.state === 'playing') speakCurrentSentence();
          showToast(t(`已切换为：${mv.labelZh}`, `Switched to: ${mv.labelEn}`));
          showSettingsPanel();
        };

        const testBtn = document.createElement('button');
        testBtn.className = 'chip-btn';
        testBtn.textContent = t('试听', 'Test');
        testBtn.onclick = async () => {
          testBtn.disabled = true;
          testBtn.textContent = t('合成中…', '...');
          try {
            const sample = t('你好，欢迎使用阅声内置离线语音，断网也能自然朗读。', 'Hello, welcome to EchoRead built-in offline voice.');
            const blob = await fetchOfflineMiliBlob(sample, mv.id);
            const url = URL.createObjectURL(blob);
            const audio = new Audio(url);
            audio.onended = () => URL.revokeObjectURL(url);
            await audio.play();
          } catch (err) {
            showToast(t('试听失败：', 'Preview failed: ') + (err?.message || err));
          } finally {
            testBtn.disabled = false;
            testBtn.textContent = t('试听', 'Test');
          }
        };

        row.append(btn, testBtn);
        voiceList.appendChild(row);
      }
      gOfflinePack.appendChild(voiceList);
      body.appendChild(gOfflinePack);
    }

    // 4.5 自定义 TTS 接口（OpenAI /v1/audio/speech 兼容）
    const gCustomTTS = document.createElement('div');
    gCustomTTS.className = 'settings-group';
    gCustomTTS.innerHTML = `<div class="settings-label">${t('自定义 TTS 接口（OpenAI /v1/audio/speech）', 'Custom TTS API (OpenAI /v1/audio/speech)')}</div>`;
    const mkInput = (placeholder, val, type = 'text') => {
      const inp = document.createElement('input');
      inp.type = type;
      inp.placeholder = placeholder;
      inp.value = val || '';
      inp.style.cssText = 'width:100%;box-sizing:border-box;padding:7px 10px;border-radius:8px;border:1px solid rgba(128,128,128,0.28);background:transparent;color:inherit;font-size:12.5px;margin-bottom:7px;';
      return inp;
    };
    const inpUrl = mkInput(t('接口地址（如 http://127.0.0.1:8880/v1/audio/speech）', 'Endpoint URL (e.g. http://127.0.0.1:8880/v1/audio/speech)'), s.customTTSUrl);
    const inpModel = mkInput(t('Model（如 kokoro / tts-1 / cosyvoice）', 'Model (e.g. kokoro / tts-1 / cosyvoice)'), s.customTTSModel || 'kokoro');
    const inpVoice = mkInput(t('Voice 音色名（如 zf_001 / zm_009 / alloy）', 'Voice name (e.g. zf_001 / zm_009 / alloy)'), s.customTTSVoice || 'zf_001');
    const inpKey = mkInput(t('API Key（本机/局域网服务可留空）', 'API Key (optional for local server)'), s.customTTSApiKey, 'password');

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
    testBtn.textContent = t('试听测试', 'Test Preview');
    const enableBtn = document.createElement('button');
    const isCustomActive = Boolean(s.customTTSEnabled && speech.customTTSConnected);
    enableBtn.className = `chip-btn${isCustomActive ? ' active' : ''}`;
    enableBtn.textContent = isCustomActive
      ? t('● 已连接 · 点击断开', '● Connected · Disconnect')
      : t('○ 未连接 · 启用此接口', '○ Disconnected · Connect');
    const statusSpan = document.createElement('span');
    statusSpan.style.cssText = 'font-size:12px;opacity:0.8;';

    testBtn.onclick = async () => {
      saveCustomCfg();
      testBtn.disabled = true;
      statusSpan.textContent = t('请求中…', 'Testing…');
      try {
        const blob = await fetchCustomTTSBlob(t('你好，这里是阅声自定义语音试听测试，祝你阅读愉快。', 'Hello, this is an EchoRead custom voice preview test.'), getCustomTTSConfig());
        const url = URL.createObjectURL(blob);
        const a = new Audio(url);
        a.onended = () => URL.revokeObjectURL(url);
        await a.play();
        statusSpan.textContent = t('✓ 试听成功', '✓ Preview OK');
      } catch (err) {
        statusSpan.textContent = '✕ ' + (err?.message || err);
      } finally {
        testBtn.disabled = false;
      }
    };
    enableBtn.onclick = async () => {
      saveCustomCfg();
      if (s.customTTSEnabled && speech.customTTSConnected) {
        s.customTTSEnabled = false;
        speech.customTTSConnected = false;
        if (s.speechVoiceURI === 'custom:openai') {
          s.speechVoiceURI = isMiliAvailable() ? MILI_SUQING_ID : SYSTEM_AUTO_VOICE_ID;
        }
        persistDB();
        populateVoiceSelect();
        showToast(t('已断开自定义 TTS，切回内置离线人声', 'Disconnected Custom TTS'));
        showSettingsPanel();
        return;
      }
      const cfg = getCustomTTSConfig();
      if (!cfg.url) {
        statusSpan.textContent = t('请先填写接口地址', 'Please enter Endpoint URL');
        return;
      }
      enableBtn.disabled = true;
      enableBtn.textContent = t('连接中…', 'Connecting…');
      statusSpan.textContent = '';
      try {
        await fetchCustomTTSBlob('ok', cfg);
        s.customTTSEnabled = true;
        speech.customTTSConnected = true;
        s.speechVoiceURI = 'custom:openai';
        persistDB();
        populateVoiceSelect();
        showToast(t('● 已连接并启用自定义 TTS', '● Connected to Custom TTS API'));
        showSettingsPanel();
      } catch (err) {
        s.customTTSEnabled = false;
        speech.customTTSConnected = false;
        if (s.speechVoiceURI === 'custom:openai') {
          s.speechVoiceURI = isMiliAvailable() ? MILI_SUQING_ID : SYSTEM_AUTO_VOICE_ID;
        }
        persistDB();
        populateVoiceSelect();
        enableBtn.disabled = false;
        enableBtn.textContent = t('○ 未连接 · 启用此接口', '○ Disconnected · Connect');
        statusSpan.textContent = '✕ ' + (err?.message || err);
      }
    };
    ttsBtnRow.append(testBtn, enableBtn, statusSpan);
    gCustomTTS.append(inpUrl, inpModel, inpVoice, inpKey, ttsBtnRow);
    body.appendChild(gCustomTTS);

    // 5. 关于与更新
    const gAbout = document.createElement('div');
    gAbout.className = 'settings-group';
    gAbout.innerHTML = `<div class="settings-label">${t('关于与更新', 'About & Updates')}</div>`;
    const aboutRow = document.createElement('div');
    aboutRow.className = 'slider-row';
    aboutRow.innerHTML = `<span>${t('当前版本', 'Version')} <b id="lbl-version">…</b></span>`;
    const checkBtn = document.createElement('button');
    checkBtn.className = 'chip-btn';
    checkBtn.id = 'btn-check-update';
    checkBtn.textContent = t('检查更新', 'Check for Updates');
    aboutRow.appendChild(checkBtn);
    gAbout.appendChild(aboutRow);
    body.appendChild(gAbout);

    window.echoAPI.getAppVersion().then((v) => {
      const el = $('lbl-version');
      if (el) el.textContent = v || t('未知', 'Unknown');
    });
    checkBtn.onclick = async () => {
      checkBtn.textContent = t('检查中…', 'Checking…');
      const res = await window.echoAPI.checkForUpdates();
      checkBtn.textContent = t('检查更新', 'Check for Updates');
      if (res && res.state === 'available') showToast(t(`发现新版本 ${res.version}，正在下载…`, `Update ${res.version} found, downloading…`));
      else if (res && res.state === 'not-available') showToast(t('当前已是最新版本', 'You are up to date'));
      else if (res && res.state === 'dev') showToast(res.message || t('开发模式不检查更新', 'Updates disabled in dev mode'));
      else if (res && res.state === 'error') showToast(t(`检查失败：${res.message || '网络错误'}`, `Update check failed: ${res.message || 'Network error'}`));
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
    if (btn.dataset.nav === 'ungrouped') {
      bindCollectionDropTarget(btn, '');
    }
  });

  $('library-search').oninput = () => renderLibrary();
  $('library-sort').onchange = () => renderLibrary();
  if ($('library-filter')) $('library-filter').onchange = () => renderLibrary();

  if ($('btn-view-toggle')) {
    $('btn-view-toggle').onclick = () => {
      libraryViewMode = libraryViewMode === 'list' ? 'grid' : 'list';
      localStorage.setItem('echoread_view_mode', libraryViewMode);
      renderLibrary();
    };
  }
  if ($('btn-select-mode')) {
    $('btn-select-mode').onclick = () => {
      isSelectingBooks = !isSelectingBooks;
      if (!isSelectingBooks) selectedBookIds.clear();
      renderLibrary();
    };
  }
  if ($('batch-select-all')) {
    $('batch-select-all').onclick = () => {
      const allSelected = lastRenderedBooks.length > 0 && lastRenderedBooks.every(b => selectedBookIds.has(b.id));
      if (allSelected) {
        for (const b of lastRenderedBooks) selectedBookIds.delete(b.id);
      } else {
        for (const b of lastRenderedBooks) selectedBookIds.add(b.id);
      }
      renderLibrary();
    };
  }
  if ($('batch-move')) {
    $('batch-move').onclick = () => openMoveToCollectionModal(Array.from(selectedBookIds));
  }
  if ($('batch-delete')) {
    $('batch-delete').onclick = () => {
      const targets = (db.books || []).filter(b => selectedBookIds.has(b.id));
      openDeleteBooksModal(targets);
    };
  }
  if ($('batch-done')) {
    $('batch-done').onclick = () => {
      isSelectingBooks = false;
      selectedBookIds.clear();
      renderLibrary();
    };
  }

  $('btn-new-collection').onclick = () => {
    const name = prompt(t('输入新分组名称：', 'Enter new collection name:'));
    if (name && name.trim() && name.trim() !== '默认分组' && !db.collections.includes(name.trim())) {
      db.collections.push(name.trim());
      persistDB();
      renderCollections();
    }
  };

  const doImport = async () => {
    const activeCol = getActiveCollectionName();
    const res = await window.echoAPI.importDialog(activeCol);
    if (res.imported > 0 || res.skipped > 0) {
      await refreshLibrary();
      showToast(t(
        `已导入 ${res.imported} 本${res.skipped ? `（跳过重复 ${res.skipped} 本）` : ''}`,
        `Imported ${res.imported} book(s)${res.skipped ? ` (${res.skipped} duplicate skipped)` : ''}`
      ));
    }
    if (res.errors.length) showToast(t(`部分导入失败：${res.errors[0]}`, `Import error: ${res.errors[0]}`));
  };
  $('btn-import').onclick = doImport;
  $('btn-import-empty').onclick = doImport;

  const chooseFolderBtn = $('btn-choose-folder');
  if (chooseFolderBtn) {
    chooseFolderBtn.onclick = async () => {
      const res = await window.echoAPI.chooseLibraryFolder();
      if (res && res.changed) {
        await refreshLibrary();
        const prefix = res.migrated
          ? t(`已迁移原书库到「${res.folderName}」`, `Migrated library to "${res.folderName}"`)
          : t(`已关联「${res.folderName}」`, `Linked "${res.folderName}"`);
        showToast(`${prefix}${res.added ? t(`，并扫描上架 ${res.added} 本书`, ` and indexed ${res.added} book(s)`) : ''}`);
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
      showToast(res && res.added > 0 ? t(`扫描完成，新增 ${res.added} 本书`, `Scan complete — added ${res.added} book(s)`) : t('扫描完成，书库已是最新', 'Scan complete — library is up to date'));
    };
  }
  $('btn-backup').onclick = async () => {
    const res = await window.echoAPI.exportBackup();
    if (res.saved) showToast(t('已导出完整本地备份 (.zip)', 'Exported full local backup (.zip)'));
  };
  $('btn-restore').onclick = async () => {
    try {
      const res = await window.echoAPI.restoreBackup();
      if (res.restored) {
        await refreshLibrary();
        showToast(t('已从本地备份恢复书库', 'Restored library from local backup'));
      }
    } catch (err) {
      showToast(t(`恢复失败：${err.message}`, `Restore failed: ${err.message}`));
    }
  };

  // Drag & Drop import
  const dz = $('drop-zone');
  dz.ondragover = (e) => {
    if (e.dataTransfer && e.dataTransfer.types.includes('text/echoread-books')) return;
    e.preventDefault();
    dz.classList.add('drag-over');
  };
  dz.ondragleave = () => dz.classList.remove('drag-over');
  dz.ondrop = async (e) => {
    if (e.dataTransfer && e.dataTransfer.types.includes('text/echoread-books')) return;
    e.preventDefault();
    dz.classList.remove('drag-over');
    const paths = [...e.dataTransfer.files].map(f => f.path).filter(Boolean);
    if (!paths.length) return;
    const res = await window.echoAPI.importPaths(paths, getActiveCollectionName());
    await refreshLibrary();
    showToast(t(
      `已导入 ${res.imported} 本${res.skipped ? `（跳过重复 ${res.skipped} 本）` : ''}`,
      `Imported ${res.imported} book(s)${res.skipped ? ` (${res.skipped} duplicate skipped)` : ''}`
    ));
  };

  // Reader toolbar
  $('btn-back-library').onclick = closeReader;
  $('btn-toc').onclick = showTOCPanel;
  $('reader-book-title').parentElement.style.cursor = 'pointer';
  $('reader-book-title').parentElement.title = t('点击查看全书章节目录', 'Click to view Table of Contents');
  $('reader-book-title').parentElement.onclick = showTOCPanel;
  $('btn-search').onclick = showSearchPanel;
  $('btn-annotations').onclick = showAnnotationsPanel;
  $('btn-bookmark').onclick = toggleBookmark;
  $('btn-speech').onclick = toggleSpeechWithResume;
  $('btn-layout-toggle').onclick = () => {
    db.settings.pageLayout = db.settings.pageLayout === 'double' ? 'single' : 'double';
    applyReaderSettings();
    persistDB();
    showToast(db.settings.pageLayout === 'double' ? t('已切换为双页排版', 'Switched to Two-Page layout') : t('已切换为单页排版', 'Switched to Single-Page layout'));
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
  $('speech-settings').onclick = showSettingsPanel;
  $('speech-sentence-btn').onclick = jumpToSpokenLocation;
  $('speech-speed').onchange = (e) => {
    db.settings.speechSpeed = Number(e.target.value);
    persistDB();
    if (speech.state === 'playing') speakCurrentSentence();
  };
  $('speech-voice').onchange = (e) => {
    db.settings.speechVoiceURI = e.target.value;
    speech.customPrefetch = null;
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
    if (sel && selection && selection.rangeCount > 0) {
      try {
        selectedContext = extractSelectionContext(selection.getRangeAt(0));
      } catch (_) {
        selectedContext = { offset: -1, total: 0, sentence: '' };
      }
    } else {
      selectedContext = { offset: -1, total: 0, sentence: '' };
    }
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
        const speechBarEl = $('speech-bar');
        const speechBarReserve = (speechBarEl && !speechBarEl.classList.contains('hidden')) ? (speechBarEl.offsetHeight + 16) : 0;
        const maxBottom = window.innerHeight - pad - speechBarReserve;
        const left = Math.max(pad, Math.min(rect.left + rect.width / 2 - barW / 2, window.innerWidth - barW - pad));
        let top = rect.bottom + 14;
        if (top + barH > maxBottom) {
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
  document.addEventListener('touchend', () => setTimeout(updateSelectionBar, 60), { passive: true });
  document.addEventListener('keyup', (e) => { if (e.shiftKey) setTimeout(updateSelectionBar, 20); });
  window.addEventListener('scroll', () => { if (selectedQuote) updateSelectionBar(); }, true);
  $('reader-article').addEventListener('contextmenu', (e) => {
    const selection = window.getSelection();
    const sel = (selection ? selection.toString() : '').trim();
    const imgEl = e.target && e.target.closest ? e.target.closest('img') : null;
    const imageSrc = imgEl ? imgEl.src : '';
    if (sel || imageSrc) {
      e.preventDefault();
      selectedQuote = sel;
      if (sel && selection && selection.rangeCount > 0) {
        try { selectedContext = extractSelectionContext(selection.getRangeAt(0)); } catch (_) {}
      }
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
      const ctx = { ...selectedContext };
      window.getSelection()?.removeAllRanges();
      $('selection-bar').classList.add('hidden');
      startSpeech(currentChapterIndex, action.quote, null, ctx);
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
      showToast(t('已复制选中文字', 'Copied selected text'));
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
    const ctx = { ...selectedContext };
    window.getSelection()?.removeAllRanges();
    $('selection-bar').classList.add('hidden');
    startSpeech(currentChapterIndex, q, null, ctx);
  };
  $('sel-copy').onclick = () => {
    navigator.clipboard?.writeText(selectedQuote);
    window.getSelection()?.removeAllRanges();
    $('selection-bar').classList.add('hidden');
    showToast(t('已复制选中文字', 'Copied selected text'));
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

  // Touch swipe paging (for Windows 2-in-1 touchscreens / tablets: vertical overscroll in 上下 mode, horizontal swipe in 左右 mode)
  let touchStartX = 0;
  let touchStartY = 0;
  let touchStartAtTop = false;
  let touchStartAtBottom = false;
  vp.addEventListener('touchstart', (e) => {
    if (!e.touches || e.touches.length !== 1) return;
    touchStartX = e.touches[0].clientX;
    touchStartY = e.touches[0].clientY;
    const maxY = Math.max(vp.scrollHeight - vp.clientHeight, 0);
    touchStartAtTop = vp.scrollTop <= 14;
    touchStartAtBottom = vp.scrollTop >= maxY - 14;
  }, { passive: true });
  vp.addEventListener('touchend', (e) => {
    if (!e.changedTouches || e.changedTouches.length !== 1) return;
    const sel = (window.getSelection() || '').toString().trim();
    if (sel) return;
    const dx = e.changedTouches[0].clientX - touchStartX;
    const dy = e.changedTouches[0].clientY - touchStartY;
    if (isPaginated()) {
      if (Math.abs(dx) > 42 && Math.abs(dx) > Math.abs(dy) * 1.2) {
        speech.autoFollow = false;
        goToPage(currentPageIndex + (dx < 0 ? 1 : -1), true, Math.abs(dx) > 110);
      }
    } else {
      if (touchStartAtBottom && dy < -45 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        triggerChapterBoundary(true, Math.abs(dy) > 105);
      } else if (touchStartAtTop && dy > 45 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        triggerChapterBoundary(false, Math.abs(dy) > 105);
      }
    }
  }, { passive: true });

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
      if (s.state === 'available') showToast(t(`发现新版本 ${s.version}，正在下载…`, `Update ${s.version} found, downloading…`));
      else if (s.state === 'downloading') showToast(t(`下载更新中 ${s.percent}%`, `Downloading update ${s.percent}%`));
      else if (s.state === 'downloaded') showToast(t('更新已下载，重启后安装', 'Update downloaded — restart to install'));
      else if (s.state === 'not-available') showToast(t('当前已是最新版本', 'You are up to date'));
    });
  }
  if ($('btn-lang-toggle')) {
    $('btn-lang-toggle').onclick = () => {
      setAppLanguage(isEnglishUI() ? 'zhHans' : 'en');
    };
  }
  if (window.echoAPI && window.echoAPI.voicePackStatus) {
    window.echoAPI.voicePackStatus().then((st) => {
      if (st) {
        offlineVoicePackState = st;
        populateVoiceSelect();
      }
    }).catch(() => {});
  }
  await refreshLibrary();
  applyLanguageToDOM();
  $('speech-speed').value = String(db.settings.speechSpeed || 1);
  populateVoiceSelect();
});
