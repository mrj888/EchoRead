const { contextBridge, ipcRenderer } = require('electron');
const polyphones = require('./polyphones');

contextBridge.exposeInMainWorld('echoAPI', {
  correctChinesePolyphones: (text) => polyphones.apply(text),
  loadLibrary: () => ipcRenderer.invoke('library:load'),
  saveDB: (db) => ipcRenderer.invoke('library:save-db', db),
  importDialog: (collectionName) => ipcRenderer.invoke('library:import-dialog', collectionName || ''),
  importPaths: (paths, collectionName) => ipcRenderer.invoke('library:import-paths', collectionName ? { paths, collectionName } : paths),
  getBookContent: (bookId) => ipcRenderer.invoke('library:get-book-content', bookId),
  deleteBook: (bookId) => ipcRenderer.invoke('library:delete-book', bookId),
  replaceBookCover: (bookId) => ipcRenderer.invoke('library:replace-cover', bookId),
  revealBookFile: (bookId) => ipcRenderer.invoke('library:reveal-book', bookId),
  exportMarkdown: (payload) => ipcRenderer.invoke('library:export-markdown', payload),
  exportBackup: () => ipcRenderer.invoke('library:export-backup'),
  restoreBackup: () => ipcRenderer.invoke('library:restore-backup'),
  openLibraryFolder: () => ipcRenderer.invoke('library:open-folder'),
  chooseLibraryFolder: () => ipcRenderer.invoke('library:choose-folder'),
  scanLibraryFolder: () => ipcRenderer.invoke('library:scan-folder'),
  setPowerBlocker: (active) => ipcRenderer.invoke('speech:set-power-blocker', active),
  saveImage: (dataUrl) => ipcRenderer.invoke('app:save-image', dataUrl),
  openExternal: (url) => ipcRenderer.invoke('app:open-external', url),
  getAppVersion: () => ipcRenderer.invoke('app:get-version'),
  checkForUpdates: () => ipcRenderer.invoke('app:check-for-updates'),
  onUpdateStatus: (cb) => {
    ipcRenderer.removeAllListeners('update:status');
    ipcRenderer.on('update:status', (_, payload) => cb(payload));
  },
  showContextMenu: (payload) => ipcRenderer.send('reader:show-context-menu', payload),
  onContextAction: (cb) => {
    ipcRenderer.removeAllListeners('reader:context-action');
    ipcRenderer.on('reader:context-action', (_, payload) => cb(payload));
  },
  voicePackStatus: () => ipcRenderer.invoke('voicepack:status'),
  voicePackDownload: () => ipcRenderer.invoke('voicepack:download'),
  voicePackCancel: () => ipcRenderer.invoke('voicepack:cancel'),
  voicePackImportZip: () => ipcRenderer.invoke('voicepack:import-zip'),
  voicePackDelete: () => ipcRenderer.invoke('voicepack:delete'),
  voicePackSynthesize: (payload) => ipcRenderer.invoke('voicepack:synthesize', payload),
  onVoicePackStatus: (cb) => {
    ipcRenderer.removeAllListeners('voicepack:status');
    ipcRenderer.on('voicepack:status', (_, payload) => cb(payload));
  }
});
