const { app, BrowserWindow, ipcMain, dialog, Menu, powerSaveBlocker, shell } = require('electron');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const JSZip = require('jszip');
const { parseBookFile, extractPdfChapters } = require('./parsers');
const { WindowsOfflineVoiceManager } = require('./offline-tts');
const { toUnifiedManifest, mergeFromUnifiedManifest } = require('./manifest');
const { autoUpdater } = require('electron-updater');

let mainWindow = null;
let powerBlockerId = null;
let offlineVoiceManager = null;

function getOfflineVoiceManager() {
  if (!offlineVoiceManager) {
    offlineVoiceManager = new WindowsOfflineVoiceManager(app.getPath('userData'), (status) => {
      if (mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.webContents.send('voicepack:status', status);
      }
    });
  }
  return offlineVoiceManager;
}

// ---------- 自动更新（electron-updater，仅打包后的 NSIS 安装版） ----------
let updateStatus = { state: 'idle' };

function broadcastUpdateStatus(payload) {
  updateStatus = payload;
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('update:status', payload);
  }
}

function initAutoUpdater() {
  if (!app.isPackaged) return;
  autoUpdater.autoDownload = true;
  autoUpdater.autoInstallOnAppQuit = true;

  autoUpdater.on('checking-for-update', () => broadcastUpdateStatus({ state: 'checking' }));
  autoUpdater.on('update-available', (info) => broadcastUpdateStatus({ state: 'available', version: info && info.version }));
  autoUpdater.on('update-not-available', () => broadcastUpdateStatus({ state: 'not-available' }));
  autoUpdater.on('download-progress', (p) => broadcastUpdateStatus({ state: 'downloading', percent: p ? Math.round(p.percent) : 0 }));
  autoUpdater.on('update-downloaded', (info) => {
    broadcastUpdateStatus({ state: 'downloaded', version: info && info.version });
    const choice = dialog.showMessageBoxSync(mainWindow, {
      type: 'info',
      buttons: ['立即重启安装', '稍后'],
      defaultId: 0,
      title: '更新已就绪',
      message: `已下载阅声 ${info && info.version}，是否立即重启并安装？`,
      detail: '安装完成后应用将自动重新打开。'
    });
    if (choice === 0) autoUpdater.quitAndInstall();
  });
  autoUpdater.on('error', (err) => broadcastUpdateStatus({ state: 'error', message: err && err.message }));

  // 启动后后台检查一次
  setTimeout(() => {
    autoUpdater.checkForUpdates().catch(() => {});
  }, 3000);
}

let didMigrateLegacyRoot = false;
const SUPPORTED_SCAN_EXTS = new Set([
  '.epub', '.pdf', '.mobi', '.prc', '.azw', '.azw3', '.fb2', '.cbz',
  '.txt', '.md', '.markdown', '.html', '.htm', '.rtf', '.docx', '.odt'
]);

function configPath() {
  return path.join(app.getPath('userData'), 'config.json');
}

function readAppConfig() {
  try {
    return JSON.parse(fs.readFileSync(configPath(), 'utf8'));
  } catch {
    return {};
  }
}

function writeAppConfig(cfg) {
  const p = configPath();
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, JSON.stringify(cfg, null, 2), 'utf8');
}

function isCustomLibraryRoot() {
  const cfg = readAppConfig();
  return Boolean(cfg.customLibraryRoot && fs.existsSync(cfg.customLibraryRoot));
}

function libraryRoot() {
  const cfg = readAppConfig();
  if (cfg.customLibraryRoot && fs.existsSync(cfg.customLibraryRoot)) {
    fs.mkdirSync(path.join(cfg.customLibraryRoot, 'Covers'), { recursive: true });
    fs.mkdirSync(path.join(cfg.customLibraryRoot, '.cache'), { recursive: true });
    return cfg.customLibraryRoot;
  }
  const dir = path.join(app.getPath('documents'), 'EchoRead');
  fs.mkdirSync(path.join(dir, 'Books'), { recursive: true });
  fs.mkdirSync(path.join(dir, 'Covers'), { recursive: true });
  fs.mkdirSync(path.join(dir, '.cache'), { recursive: true });
  if (!didMigrateLegacyRoot) {
    didMigrateLegacyRoot = true;
    migrateLegacyWindowsLibrary(dir);
  }
  return dir;
}

function migrateLegacyWindowsLibrary(newRoot) {
  try {
    const legacy = path.join(app.getPath('userData'), 'EchoReadLibrary');
    const legacyDb = path.join(legacy, 'db.json');
    const newDb = path.join(newRoot, 'db.json');
    if (!fs.existsSync(legacyDb) || fs.existsSync(newDb)) return;
    fs.copyFileSync(legacyDb, newDb);
    const legacyBooks = path.join(legacy, 'books');
    if (fs.existsSync(legacyBooks)) {
      const targetBooks = path.join(newRoot, '.cache');
      for (const entry of fs.readdirSync(legacyBooks)) {
        const src = path.join(legacyBooks, entry);
        const dst = path.join(targetBooks, entry);
        if (!fs.existsSync(dst)) {
          fs.cpSync(src, dst, { recursive: true });
        }
      }
    }
  } catch {
    // Non-fatal legacy migration
  }
}

function dbPath() {
  return path.join(libraryRoot(), 'db.json');
}

function manifestPath() {
  return path.join(libraryRoot(), 'library-data.json');
}

function defaultDB() {
  return {
    books: [],
    highlights: [],
    bookmarks: [],
    collections: ['默认分组'],
    settings: {
      theme: 'malt',
      fontSize: 19,
      lineHeight: 1.75,
      fontFamily: 'wenkai',
      fontWeight: 'regular',
      horizontalPadding: 48,
      paragraphSpacing: 0.75,
      firstLineIndent: false,
      pageLayout: 'single',
      turnMode: 'paginated',
      speechSpeed: 1.0,
      speechVoiceURI: ''
    }
  };
}

function loadDB() {
  let db = defaultDB();
  try {
    const raw = fs.readFileSync(dbPath(), 'utf8');
    const parsed = JSON.parse(raw);
    db = {
      ...db,
      ...parsed,
      settings: { ...db.settings, ...(parsed.settings || {}) }
    };
  } catch {
    // Fresh DB
  }

  // Auto-recognize `library-data.json` copied over from iPhone / iPad / Mac / another PC!
  try {
    const mp = manifestPath();
    if (fs.existsSync(mp)) {
      const manifest = JSON.parse(fs.readFileSync(mp, 'utf8'));
      const merged = mergeFromUnifiedManifest(db, manifest);
      if (merged.addedBooks > 0 || merged.addedHighlights > 0) {
        db = merged.db;
        saveDB(db);
      }
    }
  } catch {
    // Ignore unreadable external manifest
  }

  return db;
}

function saveDB(db) {
  const p = dbPath();
  const tmp = `${p}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(db, null, 2), 'utf8');
  fs.renameSync(tmp, p);

  // Zero-overhead cross-platform manifest (~20 KB, < 2ms, never overwrites external manifest when empty)
  if (db.books && db.books.length > 0) {
    try {
      const mp = manifestPath();
      const mtmp = `${mp}.tmp`;
      fs.writeFileSync(mtmp, JSON.stringify(toUnifiedManifest(db), null, 2), 'utf8');
      fs.renameSync(mtmp, mp);
    } catch {
      // Non-fatal
    }
  }
}

async function importSingleFile(filePath, db, targetCollectionName = '') {
  const parsed = await parseBookFile(filePath);
  const existing = db.books.find(b => b.hash === parsed.hash);
  if (existing) {
    if (targetCollectionName && existing.collectionName !== targetCollectionName) {
      existing.collectionName = targetCollectionName;
    }
    return { skipped: true, book: existing };
  }

  const id = crypto.randomUUID();
  const root = libraryRoot();
  const ext = (path.extname(filePath) || (parsed.format === 'pdf' ? '.pdf' : '.epub')).toLowerCase();
  const relativeFilePath = `Books/${parsed.hash}${ext}`;
  const storedBookPath = path.join(root, relativeFilePath);
  if (!fs.existsSync(storedBookPath)) {
    fs.copyFileSync(filePath, storedBookPath);
  }

  const cacheDir = path.join(root, '.cache', id);
  fs.mkdirSync(cacheDir, { recursive: true });
  if (parsed.format !== 'pdf') {
    fs.writeFileSync(path.join(cacheDir, 'chapters.json'), JSON.stringify(parsed.chapters), 'utf8');
  }

  let coverRelativePath = null;
  if (parsed.coverDataUrl && parsed.coverDataUrl.startsWith('data:')) {
    const comma = parsed.coverDataUrl.indexOf(',');
    if (comma !== -1) {
      const header = parsed.coverDataUrl.slice(0, comma).toLowerCase();
      const cExt = header.includes('png') ? 'png' : 'jpg';
      coverRelativePath = `Covers/${parsed.hash}.${cExt}`;
      const coverDest = path.join(root, coverRelativePath);
      if (!fs.existsSync(coverDest)) {
        fs.writeFileSync(coverDest, Buffer.from(parsed.coverDataUrl.slice(comma + 1), 'base64'));
      }
    }
  }

  const record = {
    id,
    hash: parsed.hash,
    format: parsed.format,
    title: parsed.title,
    author: parsed.author,
    relativeFilePath,
    coverRelativePath,
    hasCover: Boolean(coverRelativePath),
    totalChapters: parsed.format === 'pdf' ? 1 : parsed.chapters.length,
    currentChapterIndex: 0,
    currentScrollOffset: 0,
    currentPDFPage: 0,
    progressFraction: 0,
    readingSeconds: 0,
    lastSpokenChapterIndex: 0,
    lastSpokenSentenceIndex: 0,
    isPinned: false,
    collectionName: targetCollectionName || '',
    addedAt: Date.now(),
    lastOpenedAt: Date.now()
  };
  db.books.unshift(record);
  return { skipped: false, book: record };
}

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1240,
    height: 820,
    minWidth: 820,
    minHeight: 580,
    title: '阅声',
    icon: path.join(__dirname, '..', 'assets', 'icon.png'),
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false
    }
  });

  mainWindow.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  mainWindow.on('closed', () => {
    if (powerBlockerId !== null && powerSaveBlocker.isStarted(powerBlockerId)) {
      powerSaveBlocker.stop(powerBlockerId);
      powerBlockerId = null;
    }
    mainWindow = null;
  });
}

app.whenReady().then(() => {
  Menu.setApplicationMenu(null);
  createWindow();
  initAutoUpdater();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

// IPC Handlers
async function scanLibraryFolderInPlace() {
  const root = libraryRoot();
  const db = loadDB();
  const knownPaths = new Set((db.books || []).map(b => b.relativeFilePath).filter(Boolean));
  const knownHashes = new Set((db.books || []).map(b => b.hash).filter(Boolean));
  const ignoredHashes = new Set(db.ignoredHashes || []);
  const colSet = new Set(db.collections || ['默认分组']);
  let added = 0;

  function collectFiles(dir, relPrefix) {
    const results = [];
    let entries = [];
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return results; }
    for (const entry of entries) {
      if (entry.name.startsWith('.') || entry.name === 'Covers' || entry.name === 'Cache') continue;
      const full = path.join(dir, entry.name);
      const rel = relPrefix ? `${relPrefix}/${entry.name}` : entry.name;
      if (entry.isDirectory()) {
        results.push(...collectFiles(full, rel));
      } else if (entry.isFile()) {
        const ext = path.extname(entry.name).toLowerCase();
        if (SUPPORTED_SCAN_EXTS.has(ext)) results.push({ full, rel });
      }
    }
    return results;
  }

  const candidates = collectFiles(root, '');
  for (const { full, rel } of candidates) {
    if (knownPaths.has(rel)) continue;
    try {
      const parsed = await parseBookFile(full);
      if (knownHashes.has(parsed.hash) || ignoredHashes.has(parsed.hash)) continue;
      const id = crypto.randomUUID();
      const cacheDir = path.join(root, '.cache', id);
      fs.mkdirSync(cacheDir, { recursive: true });
      if (parsed.format !== 'pdf') {
        fs.writeFileSync(path.join(cacheDir, 'chapters.json'), JSON.stringify(parsed.chapters), 'utf8');
      }
      let coverRelativePath = null;
      if (parsed.coverDataUrl && parsed.coverDataUrl.startsWith('data:')) {
        const comma = parsed.coverDataUrl.indexOf(',');
        if (comma !== -1) {
          const header = parsed.coverDataUrl.slice(0, comma).toLowerCase();
          const cExt = header.includes('png') ? 'png' : 'jpg';
          coverRelativePath = `Covers/${parsed.hash}.${cExt}`;
          const coverDest = path.join(root, coverRelativePath);
          if (!fs.existsSync(coverDest)) {
            fs.writeFileSync(coverDest, Buffer.from(parsed.coverDataUrl.slice(comma + 1), 'base64'));
          }
        }
      }
      const parts = rel.split('/');
      let collectionName = '';
      if (parts.length >= 2 && parts[0].toLowerCase() !== 'books' && !parts[0].startsWith('.')) {
        collectionName = parts[0];
        if (!colSet.has(collectionName)) {
          db.collections.push(collectionName);
          colSet.add(collectionName);
        }
      }
      db.books.unshift({
        id,
        hash: parsed.hash,
        format: parsed.format,
        title: parsed.title,
        author: parsed.author,
        relativeFilePath: rel,
        coverRelativePath,
        hasCover: Boolean(coverRelativePath),
        totalChapters: parsed.format === 'pdf' ? 1 : parsed.chapters.length,
        currentChapterIndex: 0,
        currentScrollOffset: 0,
        currentPDFPage: 0,
        progressFraction: 0,
        readingSeconds: 0,
        lastSpokenChapterIndex: 0,
        lastSpokenSentenceIndex: 0,
        collectionName,
        addedAt: Date.now(),
        lastOpenedAt: null
      });
      knownPaths.add(rel);
      knownHashes.add(parsed.hash);
      added += 1;
    } catch {
      // Skip unreadable/corrupt file
    }
  }
  if (added > 0) saveDB(db);
  return added;
}

ipcMain.handle('library:load', async () => {
  await scanLibraryFolderInPlace();
  const db = loadDB();
  const root = libraryRoot();
  const booksWithCovers = db.books.map(b => {
    let coverDataUrl = null;
    if (b.coverRelativePath) {
      const cp = path.join(root, b.coverRelativePath);
      if (fs.existsSync(cp)) {
        const mime = cp.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
        coverDataUrl = `data:${mime};base64,${fs.readFileSync(cp).toString('base64')}`;
      }
    }
    if (!coverDataUrl && b.hasCover) {
      const legacyCp = path.join(root, '.cache', b.id, 'cover.txt');
      if (fs.existsSync(legacyCp)) coverDataUrl = fs.readFileSync(legacyCp, 'utf8');
    }
    return { ...b, coverDataUrl };
  });
  return { ...db, books: booksWithCovers };
});

ipcMain.handle('library:open-folder', () => {
  shell.openPath(libraryRoot());
  return true;
});

ipcMain.handle('library:choose-folder', async () => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: '选择本地电子书文件夹（不会拷贝或删除你的原文件）',
    properties: ['openDirectory', 'createDirectory']
  });
  if (res.canceled || !res.filePaths.length) return { changed: false };
  const chosen = res.filePaths[0];
  const oldRoot = libraryRoot();
  const isSame = path.resolve(oldRoot).toLowerCase() === path.resolve(chosen).toLowerCase();
  const currentDb = loadDB();
  let migrated = false;

  if (!isSame && currentDb.books && currentDb.books.length > 0) {
    const choice = dialog.showMessageBoxSync(mainWindow, {
      type: 'question',
      buttons: ['迁移全部数据到新目录（推荐）', '仅切换目录', '取消'],
      defaultId: 0,
      cancelId: 2,
      title: '迁移原书库数据',
      message: `是否将原书库的数据一并移动到「${path.basename(chosen)}」？`,
      detail: '阅声会自动把原来的书籍、封面、笔记与阅读设置全部迁过去，同时扫描新目录里已有的电子书，无需手动挑选文件。'
    });
    if (choice === 2) return { changed: false };
    if (choice === 0) {
      saveDB(currentDb);
      for (const sub of ['Books', 'Covers', '.cache']) {
        const src = path.join(oldRoot, sub);
        const dst = path.join(chosen, sub);
        if (fs.existsSync(src)) {
          fs.mkdirSync(dst, { recursive: true });
          fs.cpSync(src, dst, { recursive: true, force: false });
        }
      }
      for (const file of ['db.json', 'library-data.json']) {
        const src = path.join(oldRoot, file);
        const dst = path.join(chosen, file);
        if (fs.existsSync(src) && !fs.existsSync(dst)) {
          fs.copyFileSync(src, dst);
        }
      }
      migrated = true;
    }
  }

  writeAppConfig({ ...readAppConfig(), customLibraryRoot: chosen });
  const added = await scanLibraryFolderInPlace();
  return { changed: true, migrated, folderName: path.basename(chosen), added };
});

ipcMain.handle('library:scan-folder', async () => {
  const added = await scanLibraryFolderInPlace();
  return { added };
});

ipcMain.handle('library:save-db', (_, nextDb) => {
  const cleanBooks = (nextDb.books || []).map(({ coverDataUrl, ...rest }) => rest);
  saveDB({ ...nextDb, books: cleanBooks });
  return true;
});

ipcMain.handle('library:import-dialog', async (_, targetCollectionName = '') => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: '导入本地电子书',
    properties: ['openFile', 'multiSelections'],
    filters: [
      {
        name: '支持的所有电子书与文档',
        extensions: ['epub', 'pdf', 'mobi', 'prc', 'azw', 'azw3', 'fb2', 'cbz', 'txt', 'md', 'markdown', 'html', 'htm', 'rtf', 'docx', 'odt']
      },
      { name: '所有文件', extensions: ['*'] }
    ]
  });
  if (res.canceled || !res.filePaths.length) return { imported: 0, skipped: 0, errors: [] };
  return importFilesBatch(res.filePaths, targetCollectionName);
});

ipcMain.handle('library:import-paths', async (_, payload) => {
  const filePaths = Array.isArray(payload) ? payload : (payload && payload.paths) || [];
  const targetCollectionName = Array.isArray(payload) ? '' : ((payload && payload.collectionName) || '');
  return importFilesBatch(filePaths, targetCollectionName);
});

async function importFilesBatch(filePaths, targetCollectionName = '') {
  const db = loadDB();
  if (targetCollectionName && !(db.collections || []).includes(targetCollectionName)) {
    db.collections = [...(db.collections || ['默认分组']), targetCollectionName];
  }
  let imported = 0;
  let skipped = 0;
  const errors = [];
  for (const fp of filePaths) {
    try {
      const r = await importSingleFile(fp, db, targetCollectionName);
      if (r.skipped) skipped += 1;
      else imported += 1;
    } catch (err) {
      errors.push(`${path.basename(fp)}: ${err.message}`);
    }
  }
  saveDB(db);
  return { imported, skipped, errors };
}

ipcMain.handle('library:get-book-content', async (_, bookId) => {
  const root = libraryRoot();
  const db = loadDB();
  const record = db.books.find(b => b.id === bookId);
  const cacheDir = path.join(root, '.cache', bookId);

  // 1. Check original file in unified `Books/` folder (works for both Windows-imported & Apple-copied books!)
  if (record && record.relativeFilePath) {
    const origPath = path.join(root, record.relativeFilePath);
    if (fs.existsSync(origPath)) {
      if (record.format === 'pdf' || origPath.toLowerCase().endsWith('.pdf')) {
        const pdfChapPath = path.join(cacheDir, 'pdf-chapters.json');
        let chapters = [];
        if (fs.existsSync(pdfChapPath)) {
          try { chapters = JSON.parse(fs.readFileSync(pdfChapPath, 'utf8')); } catch { chapters = []; }
        } else {
          try {
            chapters = extractPdfChapters(fs.readFileSync(origPath), record.title || 'PDF 文档');
            fs.mkdirSync(cacheDir, { recursive: true });
            fs.writeFileSync(pdfChapPath, JSON.stringify(chapters), 'utf8');
          } catch {
            chapters = [];
          }
        }
        return { format: 'pdf', fileUrl: `file://${origPath.replace(/\\/g, '/')}`, chapters };
      }
      const chapPath = path.join(cacheDir, 'chapters.json');
      if (fs.existsSync(chapPath)) {
        return { format: 'epub', chapters: JSON.parse(fs.readFileSync(chapPath, 'utf8')) };
      }
      // On-demand parse for books copied from iPhone / iPad / Mac!
      const parsed = await parseBookFile(origPath);
      fs.mkdirSync(cacheDir, { recursive: true });
      fs.writeFileSync(chapPath, JSON.stringify(parsed.chapters), 'utf8');
      return { format: 'epub', chapters: parsed.chapters };
    }
  }

  // 2. Fallback to legacy `.cache/<bookId>`
  const legacyPdf = path.join(cacheDir, 'document.pdf');
  if (fs.existsSync(legacyPdf)) {
    let chapters = [];
    try { chapters = extractPdfChapters(fs.readFileSync(legacyPdf), (record && record.title) || 'PDF 文档'); } catch { chapters = []; }
    return { format: 'pdf', fileUrl: `file://${legacyPdf.replace(/\\/g, '/')}`, chapters };
  }
  const legacyChap = path.join(cacheDir, 'chapters.json');
  if (fs.existsSync(legacyChap)) {
    return { format: 'epub', chapters: JSON.parse(fs.readFileSync(legacyChap, 'utf8')) };
  }
  throw new Error('找不到本地书籍内容，请重新导入。');
});

ipcMain.handle('library:delete-book', (_, payload) => {
  const bookId = typeof payload === 'string' ? payload : (payload && payload.bookId);
  const deleteLocalFile = typeof payload === 'object' && payload !== null
    ? Boolean(payload.deleteLocalFile)
    : !isCustomLibraryRoot();
  const db = loadDB();
  const target = db.books.find(b => b.id === bookId);
  db.books = db.books.filter(b => b.id !== bookId);
  db.highlights = db.highlights.filter(h => h.bookId !== bookId);
  db.bookmarks = db.bookmarks.filter(b => b.bookId !== bookId);
  const root = libraryRoot();
  if (deleteLocalFile) {
    if (target && target.relativeFilePath) {
      fs.rmSync(path.join(root, target.relativeFilePath), { force: true });
    }
  } else {
    // 保留本地原书文件，仅从书架移除并记录忽略，避免自动扫书重新加回
    db.ignoredHashes = Array.from(new Set([...(db.ignoredHashes || []), ...(target && target.hash ? [target.hash] : [])]));
  }
  saveDB(db);
  if (target && target.coverRelativePath) {
    fs.rmSync(path.join(root, target.coverRelativePath), { force: true });
  }
  fs.rmSync(path.join(root, '.cache', bookId), { recursive: true, force: true });
  return true;
});

ipcMain.handle('library:replace-cover', async (_, bookId) => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: '选择书籍封面图片',
    properties: ['openFile'],
    filters: [{ name: '图片文件', extensions: ['jpg', 'jpeg', 'png', 'webp'] }]
  });
  if (res.canceled || !res.filePaths.length) return { changed: false };
  const srcPath = res.filePaths[0];
  const db = loadDB();
  const target = db.books.find(b => b.id === bookId);
  if (!target) return { changed: false };
  const root = libraryRoot();
  const coversDir = path.join(root, 'Covers');
  fs.mkdirSync(coversDir, { recursive: true });
  const ext = (path.extname(srcPath) || '.jpg').toLowerCase().replace('.', '');
  const safeExt = ['png', 'webp', 'jpeg', 'jpg'].includes(ext) ? (ext === 'jpeg' ? 'jpg' : ext) : 'jpg';
  const coverRel = `Covers/${target.hash || target.id}_${Date.now()}.${safeExt}`;
  fs.copyFileSync(srcPath, path.join(root, coverRel));
  if (target.coverRelativePath && target.coverRelativePath !== coverRel) {
    try { fs.rmSync(path.join(root, target.coverRelativePath), { force: true }); } catch {}
  }
  target.coverRelativePath = coverRel;
  target.hasCover = true;
  saveDB(db);
  return { changed: true, coverRelativePath: coverRel };
});

ipcMain.handle('library:reveal-book', (_, bookId) => {
  const db = loadDB();
  const target = db.books.find(b => b.id === bookId);
  if (!target || !target.relativeFilePath) return false;
  const fullPath = path.join(libraryRoot(), target.relativeFilePath);
  if (fs.existsSync(fullPath)) {
    shell.showItemInFolder(fullPath);
    return true;
  }
  return false;
});

ipcMain.handle('library:export-markdown', async (_, { title, markdown }) => {
  const res = await dialog.showSaveDialog(mainWindow, {
    title: '导出 Markdown 笔记',
    defaultPath: `${title || '阅声'}-阅声笔记.md`,
    filters: [{ name: 'Markdown 文件', extensions: ['md'] }]
  });
  if (res.canceled || !res.filePath) return { saved: false };
  fs.writeFileSync(res.filePath, markdown, 'utf8');
  return { saved: true, path: res.filePath };
});

ipcMain.handle('library:export-backup', async () => {
  const res = await dialog.showSaveDialog(mainWindow, {
    title: '导出阅声完整本地备份',
    defaultPath: `阅声备份-${new Date().toISOString().slice(0, 10)}.zip`,
    filters: [{ name: 'ZIP 备份包', extensions: ['zip'] }]
  });
  if (res.canceled || !res.filePath) return { saved: false };

  const root = libraryRoot();
  const db = loadDB();
  const zip = new JSZip();
  zip.file('backup.json', JSON.stringify(toUnifiedManifest(db), null, 2));
  for (const folder of ['Books', 'Covers']) {
    const fullDir = path.join(root, folder);
    if (!fs.existsSync(fullDir)) continue;
    for (const entry of fs.readdirSync(fullDir, { withFileTypes: true })) {
      if (entry.isFile()) {
        zip.file(`${folder}/${entry.name}`, fs.readFileSync(path.join(fullDir, entry.name)));
      }
    }
  }
  const buf = await zip.generateAsync({ type: 'nodebuffer', compression: 'DEFLATE' });
  fs.writeFileSync(res.filePath, buf);
  return { saved: true, path: res.filePath };
});

ipcMain.handle('library:restore-backup', async () => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: '从本地备份恢复书库',
    properties: ['openFile'],
    filters: [{ name: 'ZIP 备份包', extensions: ['zip'] }]
  });
  if (res.canceled || !res.filePaths.length) return { restored: false };

  const zip = await JSZip.loadAsync(fs.readFileSync(res.filePaths[0]));
  const hasUnified = Boolean(zip.files['backup.json']);
  const hasLegacy = Boolean(zip.files['db.json']);
  if (!hasUnified && !hasLegacy) {
    throw new Error('所选压缩包不是有效的阅声备份文件');
  }
  const root = libraryRoot();
  for (const [relPath, entry] of Object.entries(zip.files)) {
    if (entry.dir || relPath.includes('..') || path.isAbsolute(relPath)) continue;
    if (relPath === 'backup.json' || relPath === 'db.json') continue;
    const dest = path.join(root, relPath);
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.writeFileSync(dest, await entry.async('nodebuffer'));
  }
  if (hasUnified) {
    const manifest = JSON.parse(await zip.files['backup.json'].async('string'));
    const merged = mergeFromUnifiedManifest(loadDB(), manifest);
    saveDB(merged.db);
  } else {
    fs.writeFileSync(dbPath(), await zip.files['db.json'].async('nodebuffer'));
  }
  return { restored: true };
});

ipcMain.handle('speech:set-power-blocker', (_, active) => {
  if (active) {
    if (powerBlockerId === null || !powerSaveBlocker.isStarted(powerBlockerId)) {
      powerBlockerId = powerSaveBlocker.start('prevent-app-suspension');
    }
  } else if (powerBlockerId !== null && powerSaveBlocker.isStarted(powerBlockerId)) {
    powerSaveBlocker.stop(powerBlockerId);
    powerBlockerId = null;
  }
  return true;
});

ipcMain.handle('app:save-image', async (_, dataUrl) => {
  if (!dataUrl || !dataUrl.startsWith('data:')) return { saved: false };
  const comma = dataUrl.indexOf(',');
  if (comma === -1) return { saved: false };
  const header = dataUrl.slice(0, comma).toLowerCase();
  const ext = header.includes('jpeg') || header.includes('jpg') ? 'jpg' : (header.includes('webp') ? 'webp' : 'png');
  const buf = Buffer.from(dataUrl.slice(comma + 1), 'base64');
  const res = await dialog.showSaveDialog(mainWindow, {
    title: '保存图片 / Save Image',
    defaultPath: `echoread-image.${ext}`,
    filters: [{ name: 'Image', extensions: [ext, 'png', 'jpg'] }]
  });
  if (res.canceled || !res.filePath) return { saved: false };
  fs.writeFileSync(res.filePath, buf);
  return { saved: true };
});

ipcMain.handle('app:open-external', (_, url) => {
  if (typeof url === 'string' && /^https:\/\/github\.com\//.test(url)) {
    shell.openExternal(url);
  }
  return true;
});

ipcMain.handle('app:get-version', () => app.getVersion());

ipcMain.handle('app:check-for-updates', async () => {
  if (!app.isPackaged) return { state: 'dev', message: '开发模式不检查更新' };
  try {
    await autoUpdater.checkForUpdates();
    return updateStatus;
  } catch (err) {
    return { state: 'error', message: err && err.message };
  }
});

// ==================== OFFLINE VOICE PACK (KOKORO 24kHz HD BILINGUAL) ====================

ipcMain.handle('voicepack:status', () => {
  return getOfflineVoiceManager().getStatus();
});

ipcMain.handle('voicepack:download', async () => {
  return getOfflineVoiceManager().startDownload();
});

ipcMain.handle('voicepack:cancel', () => {
  return getOfflineVoiceManager().cancelDownload();
});

ipcMain.handle('voicepack:import-zip', async () => {
  const res = await dialog.showOpenDialog(mainWindow, {
    title: '选择阅声离线高清语音包 (.zip)',
    properties: ['openFile'],
    filters: [{ name: 'Voice Pack ZIP', extensions: ['zip'] }]
  });
  if (res.canceled || !res.filePaths.length) return getOfflineVoiceManager().getStatus();
  return getOfflineVoiceManager().importLocalZip(res.filePaths[0]);
});

ipcMain.handle('voicepack:delete', () => {
  return getOfflineVoiceManager().deleteVoicePack();
});

ipcMain.handle('voicepack:synthesize', async (_, payload) => {
  const text = payload && payload.text ? String(payload.text) : '';
  const voiceId = (payload && payload.voiceId) || 'sherpa:zf_001';
  const speed = Number(payload && payload.speed) || 1.0;
  const wavBuf = await getOfflineVoiceManager().synthesizeToWavBuffer(text, voiceId, speed);
  return new Uint8Array(wavBuf.buffer, wavBuf.byteOffset, wavBuf.byteLength);
});

ipcMain.on('reader:show-context-menu', (event, payload) => {
  const selectedText = typeof payload === 'string' ? payload : (payload?.text || '');
  const imageSrc = typeof payload === 'object' ? (payload?.imageSrc || '') : '';
  const template = [];
  if (imageSrc) {
    template.push({
      label: '⬇ 保存图片… / Save Image…',
      click: () => event.sender.send('reader:context-action', { type: 'saveImage', imageSrc })
    });
    if (selectedText.trim()) template.push({ type: 'separator' });
  }
  if (selectedText && selectedText.trim()) {
    template.push(
      {
        label: '▶ 从这里开始朗读 / Read From Here',
        click: () => event.sender.send('reader:context-action', { type: 'readFromHere', quote: selectedText })
      },
      { type: 'separator' },
      {
        label: '明黄划线 / Yellow',
        click: () => event.sender.send('reader:context-action', { type: 'highlight', quote: selectedText, color: 'yellow' })
      },
      {
        label: '阅读蓝划线 / Blue',
        click: () => event.sender.send('reader:context-action', { type: 'highlight', quote: selectedText, color: 'blue' })
      },
      {
        label: '青绿划线 / Green',
        click: () => event.sender.send('reader:context-action', { type: 'highlight', quote: selectedText, color: 'green' })
      },
      {
        label: '浅粉划线 / Pink',
        click: () => event.sender.send('reader:context-action', { type: 'highlight', quote: selectedText, color: 'pink' })
      },
      { type: 'separator' },
      {
        label: '✎ 批注 / Add Note…',
        click: () => event.sender.send('reader:context-action', { type: 'annotate', quote: selectedText })
      },
      {
        label: '复制 / Copy',
        click: () => event.sender.send('reader:context-action', { type: 'copy', quote: selectedText })
      }
    );
  }
  if (!template.length) return;
  const menu = Menu.buildFromTemplate(template);
  menu.popup({ window: BrowserWindow.fromWebContents(event.sender) });
});
