const { app, BrowserWindow, ipcMain, dialog, Menu, powerSaveBlocker, shell } = require('electron');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const JSZip = require('jszip');
const { parseBookFile } = require('./parsers');
const { autoUpdater } = require('electron-updater');

let mainWindow = null;
let powerBlockerId = null;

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

function libraryRoot() {
  const dir = path.join(app.getPath('userData'), 'EchoReadLibrary');
  fs.mkdirSync(path.join(dir, 'books'), { recursive: true });
  return dir;
}

function dbPath() {
  return path.join(libraryRoot(), 'db.json');
}

function defaultDB() {
  return {
    books: [],
    highlights: [],
    bookmarks: [],
    collections: ['默认分组'],
    settings: {
      theme: 'warm',
      fontSize: 19,
      lineHeight: 1.75,
      fontFamily: 'songti',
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
  try {
    const raw = fs.readFileSync(dbPath(), 'utf8');
    const parsed = JSON.parse(raw);
    return {
      ...defaultDB(),
      ...parsed,
      settings: { ...defaultDB().settings, ...(parsed.settings || {}) }
    };
  } catch {
    return defaultDB();
  }
}

function saveDB(db) {
  const p = dbPath();
  const tmp = `${p}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(db, null, 2), 'utf8');
  fs.renameSync(tmp, p);
}

async function importSingleFile(filePath, db) {
  const parsed = await parseBookFile(filePath);
  const existing = db.books.find(b => b.hash === parsed.hash);
  if (existing) {
    return { skipped: true, book: existing };
  }

  const id = crypto.randomUUID();
  const bookDir = path.join(libraryRoot(), 'books', id);
  fs.mkdirSync(bookDir, { recursive: true });

  if (parsed.format === 'pdf') {
    fs.writeFileSync(path.join(bookDir, 'document.pdf'), parsed.pdfBuffer);
  } else {
    fs.writeFileSync(path.join(bookDir, 'chapters.json'), JSON.stringify(parsed.chapters), 'utf8');
  }

  if (parsed.coverDataUrl) {
    fs.writeFileSync(path.join(bookDir, 'cover.txt'), parsed.coverDataUrl, 'utf8');
  }

  const record = {
    id,
    hash: parsed.hash,
    format: parsed.format,
    title: parsed.title,
    author: parsed.author,
    hasCover: Boolean(parsed.coverDataUrl),
    totalChapters: parsed.format === 'pdf' ? 1 : parsed.chapters.length,
    currentChapterIndex: 0,
    currentScrollOffset: 0,
    progressFraction: 0,
    readingSeconds: 0,
    lastSpokenChapterIndex: 0,
    lastSpokenSentenceIndex: 0,
    collectionName: '',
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
ipcMain.handle('library:load', () => {
  const db = loadDB();
  const booksWithCovers = db.books.map(b => {
    let coverDataUrl = null;
    if (b.hasCover) {
      const cp = path.join(libraryRoot(), 'books', b.id, 'cover.txt');
      if (fs.existsSync(cp)) coverDataUrl = fs.readFileSync(cp, 'utf8');
    }
    return { ...b, coverDataUrl };
  });
  return { ...db, books: booksWithCovers };
});

ipcMain.handle('library:save-db', (_, nextDb) => {
  const cleanBooks = (nextDb.books || []).map(({ coverDataUrl, ...rest }) => rest);
  saveDB({ ...nextDb, books: cleanBooks });
  return true;
});

ipcMain.handle('library:import-dialog', async () => {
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
  return importFilesBatch(res.filePaths);
});

ipcMain.handle('library:import-paths', async (_, filePaths) => {
  return importFilesBatch(filePaths || []);
});

async function importFilesBatch(filePaths) {
  const db = loadDB();
  let imported = 0;
  let skipped = 0;
  const errors = [];
  for (const fp of filePaths) {
    try {
      const r = await importSingleFile(fp, db);
      if (r.skipped) skipped += 1;
      else imported += 1;
    } catch (err) {
      errors.push(`${path.basename(fp)}: ${err.message}`);
    }
  }
  saveDB(db);
  return { imported, skipped, errors };
}

ipcMain.handle('library:get-book-content', (_, bookId) => {
  const bookDir = path.join(libraryRoot(), 'books', bookId);
  const pdfPath = path.join(bookDir, 'document.pdf');
  if (fs.existsSync(pdfPath)) {
    return { format: 'pdf', fileUrl: `file://${pdfPath.replace(/\\/g, '/')}` };
  }
  const chapPath = path.join(bookDir, 'chapters.json');
  if (!fs.existsSync(chapPath)) {
    throw new Error('找不到本地书籍内容，请重新导入。');
  }
  const chapters = JSON.parse(fs.readFileSync(chapPath, 'utf8'));
  return { format: 'epub', chapters };
});

ipcMain.handle('library:delete-book', (_, bookId) => {
  const db = loadDB();
  db.books = db.books.filter(b => b.id !== bookId);
  db.highlights = db.highlights.filter(h => h.bookId !== bookId);
  db.bookmarks = db.bookmarks.filter(b => b.bookId !== bookId);
  saveDB(db);
  const bookDir = path.join(libraryRoot(), 'books', bookId);
  fs.rmSync(bookDir, { recursive: true, force: true });
  return true;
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
  const zip = new JSZip();
  function addDir(dir, prefix) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.isDirectory()) addDir(full, rel);
      else zip.file(rel, fs.readFileSync(full));
    }
  }
  addDir(root, '');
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
  if (!zip.files['db.json']) {
    throw new Error('所选压缩包不是有效的阅声备份文件');
  }
  const root = libraryRoot();
  for (const [relPath, entry] of Object.entries(zip.files)) {
    if (entry.dir || relPath.includes('..') || path.isAbsolute(relPath)) continue;
    const dest = path.join(root, relPath);
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.writeFileSync(dest, await entry.async('nodebuffer'));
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
