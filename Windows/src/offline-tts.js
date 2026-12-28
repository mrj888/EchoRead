const fs = require('fs');
const path = require('path');
const os = require('os');
const http = require('http');
const https = require('https');
const JSZip = require('jszip');

const PACK_ID = 'echoread-kokoro-zh-v1.1-2spks';
const FEMALE_VOICE_ID = 'sherpa:zf_001';
const MALE_VOICE_ID = 'sherpa:zm_009';
const EXPECTED_BYTES = 101 * 1024 * 1024;

const KOKORO_REQUIRED_FILES = [
  'model.int8.onnx',
  'voices.bin',
  'tokens.txt',
  'lexicon-zh.txt',
  'dict'
];

const KOKORO_ENGLISH_PATCHES = [
  ['iphone', 'ˈaɪfoʊn'],
  ['ipad', 'ˈaɪpæd'],
  ['epub', 'ˈiːpʌb'],
  ['pdf', 'pˈiːdˌiːˈɛf'],
  ['txt', 'tˈɛkst'],
  ['html', 'ˌeɪtʃtiːˌɛmˈɛl'],
  ['macos', 'mˈækoʊˈɛs'],
  ['github', 'ɡˈɪthʌb'],
  ['tts', 'tˈiːtˌiːˈɛs'],
  ['md', 'ˈɛmdˈiː'],
  ['echoread', 'ˈɛkoʊɹˈiːd']
];

const MIRROR_URLS = [
  ['魔搭国内高速', 'https://modelscope.cn/models/raymo1/echoread-voice-packs/resolve/master/echoread-kokoro-zh-v1.1-2spks.zip'],
  ['GitHub Direct', 'https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip'],
  ['国内镜像 1', 'https://ghfast.top/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip'],
  ['国内镜像 2', 'https://gh-proxy.com/https://github.com/mrj888/EchoRead/releases/download/voice-packs-v1/echoread-kokoro-zh-v1.1-2spks.zip']
];

function isValidKokoroDir(dir) {
  if (!dir || !fs.existsSync(dir)) return false;
  return KOKORO_REQUIRED_FILES.every((f) => fs.existsSync(path.join(dir, f)));
}

function resolveModelDir(packRoot) {
  if (!packRoot || !fs.existsSync(packRoot)) return null;
  if (isValidKokoroDir(packRoot)) return packRoot;
  try {
    for (const entry of fs.readdirSync(packRoot, { withFileTypes: true })) {
      if (entry.isDirectory()) {
        const sub = path.join(packRoot, entry.name);
        if (isValidKokoroDir(sub)) return sub;
      }
    }
  } catch { /* ignore */ }
  return null;
}

function calcDirSizeBytes(dir) {
  let total = 0;
  try {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) total += calcDirSizeBytes(full);
      else total += fs.statSync(full).size;
    }
  } catch { /* ignore */ }
  return total;
}

function ensureKokoroEnglishPatched(dir) {
  const lexEn = path.join(dir, 'lexicon-us-en.txt');
  if (!fs.existsSync(lexEn)) return;
  try {
    const content = fs.readFileSync(lexEn, 'utf8');
    const missing = KOKORO_ENGLISH_PATCHES.filter(([word]) => {
      const re = new RegExp(`(?:^|\\r?\\n)${word}[ \\t]`);
      return !re.test(content);
    });
    if (missing.length > 0) {
      const suffix = (content.endsWith('\n') ? '' : '\n') + missing.map(([w, ipa]) => `${w} ${ipa}`).join('\n') + '\n';
      fs.appendFileSync(lexEn, suffix, 'utf8');
    }
  } catch { /* non-fatal */ }
}

/**
 * Isolate English words from adjacent CJK characters and Chinese punctuation
 * (e.g. "（Mac / iPhone / Windows）", "「Markdown」", "EPUB/PDF") so sherpa-onnx v2.x
 * lexicon tokenizer never glues punctuation to English words as OOV.
 */
function englishIntToWords(nInput) {
  let n = Math.floor(Number(nInput));
  if (!Number.isFinite(n)) return String(nInput);
  if (n === 0) return 'zero';
  if (n < 0) return 'minus ' + englishIntToWords(-n);
  const ones = ['', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine',
    'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen'];
  const tens = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];
  const under1000 = (num) => {
    const parts = [];
    const h = Math.floor(num / 100);
    const rem = num % 100;
    if (h > 0) parts.push(`${ones[h]} hundred`);
    if (rem >= 20) {
      const t = tens[Math.floor(rem / 10)];
      const o = ones[rem % 10];
      parts.push(o ? `${t} ${o}` : t);
    } else if (rem > 0) {
      parts.push(ones[rem]);
    }
    return parts.join(' ');
  };
  const scales = ['', 'thousand', 'million', 'billion'];
  const groups = [];
  let idx = 0;
  while (n > 0 && idx < scales.length) {
    const chunk = n % 1000;
    if (chunk > 0) {
      const w = under1000(chunk);
      groups.push(scales[idx] ? `${w} ${scales[idx]}` : w);
    }
    n = Math.floor(n / 1000);
    idx++;
  }
  return groups.reverse().join(' ');
}

function englishDecimalToWords(raw) {
  const segs = String(raw).split('.');
  const first = englishIntToWords(parseInt(segs[0], 10) || 0);
  const rest = segs.slice(1).map((part) => (
    segs.length > 2
      ? englishIntToWords(parseInt(part, 10) || 0)
      : part.split('').map((c) => englishIntToWords(parseInt(c, 10) || 0)).join(' ')
  ));
  return [first, ...rest].join(' point ');
}

function expandEnglishNumbers(text) {
  if (!/\d/.test(text)) return text;
  let out = text;
  out = out.replace(/\bv(\d+(?:\.\d+)+)\b/gi, (_, ver) => `version ${englishDecimalToWords(ver)}`);
  out = out.replace(/(?<![0-9.])(\d+\.\d+(?:\.\d+)*)(?![0-9.])/g, (_, dec) => englishDecimalToWords(dec));
  out = out.replace(/(?<![0-9])(\d{1,3}(?:,\d{3})*|\d+)%/g, (_, num) => `${englishIntToWords(parseInt(num.replace(/,/g, ''), 10))} percent`);
  out = out.replace(/\$(\d{1,3}(?:,\d{3})*|\d+)/g, (_, num) => {
    const n = parseInt(num.replace(/,/g, ''), 10);
    return `${englishIntToWords(n)} ${n === 1 ? 'dollar' : 'dollars'}`;
  });
  out = out.replace(/\b(\d{1,4})(st|nd|rd|th)\b/gi, (m, num) => {
    const n = parseInt(num, 10);
    if (!Number.isFinite(n) || n < 1 || n > 9999) return m;
    const base = englishIntToWords(n).split(' ');
    const last = base[base.length - 1];
    const special = { one: 'first', two: 'second', three: 'third', five: 'fifth', eight: 'eighth', nine: 'ninth', twelve: 'twelfth' };
    base[base.length - 1] = special[last] || (last.endsWith('y') ? last.slice(0, -1) + 'ieth' : last + 'th');
    return base.join(' ');
  });
  out = out.replace(/(?<![0-9,])(19\d{2}|20\d{2})(?![0-9])(?!,\d)/g, (_, yr) => {
    const y = parseInt(yr, 10);
    const hi = Math.floor(y / 100);
    const lo = y % 100;
    if (y === 2000) return 'two thousand';
    if (y >= 2001 && y <= 2009) return `two thousand ${englishIntToWords(lo)}`;
    if (lo === 0) return `${englishIntToWords(hi)} hundred`;
    if (lo < 10) return `${englishIntToWords(hi)} oh ${englishIntToWords(lo)}`;
    return `${englishIntToWords(hi)} ${englishIntToWords(lo)}`;
  });
  out = out.replace(/(?<![0-9])(\d{1,3}(?:,\d{3})+|\d{1,9})(?![0-9])/g, (_, num) => englishIntToWords(parseInt(num.replace(/,/g, ''), 10)));
  return out.replace(/[ \t]{2,}/g, ' ').trim();
}

function preprocessForKokoro(raw) {
  let text = String(raw || '');
  const hasHan = /[\u4E00-\u9FFF]/.test(text);
  text = text.replace(/([a-z])([A-Z])/g, '$1 $2');
  text = text.replace(/（/g, ' ( ').replace(/）/g, ' ) ').replace(/、/g, hasHan ? '，' : ',');
  text = text.replace(/·/g, ' ');
  text = text.replace(/\//g, hasHan ? '，' : ' ');
  text = text.replace(/([^\x00-\x7F])([A-Za-z])/g, '$1 $2');
  text = text.replace(/([A-Za-z])([^\x00-\x7F])/g, '$1 $2');
  text = text.replace(/([(\["'「『（【《])([A-Za-z])/g, '$1 $2');
  text = text.replace(/([A-Za-z])([)\]"'」』）】》])/g, '$1 $2');
  text = text.replace(/[ \t]{2,}/g, ' ').trim();
  if (!hasHan) {
    text = expandEnglishNumbers(text);
  }
  return text;
}

function trimEdgeSilence(samples, sampleRate) {
  if (!samples || samples.length === 0) return new Float32Array(0);
  const threshold = 0.0025;
  const leadKeep = Math.floor(sampleRate * 0.03);
  const tailKeep = Math.floor(sampleRate * 0.14);
  const tailPad = Math.floor(sampleRate * 0.06);
  let first = -1;
  let last = -1;
  for (let i = 0; i < samples.length; i++) {
    if (Math.abs(samples[i]) > threshold) {
      if (first === -1) first = i;
      last = i;
    }
  }
  if (first === -1) return new Float32Array(0);
  const start = Math.max(0, first - leadKeep);
  const end = Math.min(samples.length, last + tailKeep);
  const sliceLen = end - start;
  const out = new Float32Array(sliceLen + tailPad);
  out.set(samples.subarray(start, end), 0);
  return out;
}

function encodeWavPcm16(samples, sampleRate) {
  const numSamples = samples.length;
  const dataBytes = numSamples * 2;
  const buf = Buffer.alloc(44 + dataBytes);
  buf.write('RIFF', 0, 'ascii');
  buf.writeUInt32LE(36 + dataBytes, 4);
  buf.write('WAVE', 8, 'ascii');
  buf.write('fmt ', 12, 'ascii');
  buf.writeUInt32LE(16, 16); // PCM chunk size
  buf.writeUInt16LE(1, 20);  // PCM format
  buf.writeUInt16LE(1, 22);  // Mono
  buf.writeUInt32LE(sampleRate, 24);
  buf.writeUInt32LE(sampleRate * 2, 28);
  buf.writeUInt16LE(2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write('data', 36, 'ascii');
  buf.writeUInt32LE(dataBytes, 40);
  for (let i = 0; i < numSamples; i++) {
    const clamped = Math.max(-1, Math.min(1, samples[i]));
    const int16 = clamped < 0 ? Math.round(clamped * 32768) : Math.round(clamped * 32767);
    buf.writeInt16LE(int16, 44 + i * 2);
  }
  return buf;
}

function loadSherpaOnnx() {
  return require('sherpa-onnx-node');
}

class WindowsOfflineVoiceManager {
  constructor(baseDataDir, onStatusChange = null) {
    this.baseDataDir = baseDataDir;
    this.onStatusChange = typeof onStatusChange === 'function' ? onStatusChange : () => {};
    this.packRoot = path.join(baseDataDir, 'VoicePacks', PACK_ID);
    this.status = { state: 'not_installed', sizeMB: 0, progress: 0, detail: '' };
    this.abortController = null;
    this.activeRequest = null;
    this.tts = null;
    this.ttsDir = null;
    this.ttsLoadingPromise = null;
    this.synthQueue = Promise.resolve();
    this.refreshStatus();
  }

  setStatus(next) {
    this.status = { ...next };
    try { this.onStatusChange(this.status); } catch { /* ignore */ }
  }

  refreshStatus() {
    const dir = resolveModelDir(this.packRoot);
    if (dir) {
      ensureKokoroEnglishPatched(dir);
      const sizeMB = Math.max(1, Math.round(calcDirSizeBytes(dir) / (1024 * 1024)));
      this.setStatus({ state: 'installed', sizeMB, progress: 1, detail: '' });
    } else {
      this.setStatus({ state: 'not_installed', sizeMB: 0, progress: 0, detail: '' });
    }
    return this.status;
  }

  getStatus() {
    if (this.status.state !== 'downloading' && this.status.state !== 'installing') {
      return this.refreshStatus();
    }
    return this.status;
  }

  releaseEngine() {
    this.tts = null;
    this.ttsDir = null;
    this.ttsLoadingPromise = null;
  }

  cancelDownload() {
    if (this.abortController) {
      this.abortController.aborted = true;
    }
    if (this.activeRequest) {
      try { this.activeRequest.destroy(); } catch { /* ignore */ }
      this.activeRequest = null;
    }
    this.refreshStatus();
    return this.status;
  }

  deleteVoicePack() {
    this.cancelDownload();
    this.releaseEngine();
    try { fs.rmSync(this.packRoot, { recursive: true, force: true }); } catch { /* ignore */ }
    return this.refreshStatus();
  }

  async startDownload() {
    if (this.status.state === 'downloading' || this.status.state === 'installing') {
      return this.status;
    }
    const token = { aborted: false };
    this.abortController = token;

    const tmpDir = path.join(this.baseDataDir, 'VoicePacks', '.tmp');
    fs.mkdirSync(tmpDir, { recursive: true });
    const zipPath = path.join(tmpDir, `${PACK_ID}.zip.part`);
    let lastError = '';
    let downloaded = false;

    for (const [mirrorName, url] of MIRROR_URLS) {
      if (token.aborted) break;
      try { fs.rmSync(zipPath, { force: true }); } catch { /* ignore */ }
      this.setStatus({
        state: 'downloading',
        sizeMB: 0,
        progress: 0,
        detail: `${mirrorName} · 正在连接…`
      });
      try {
        await this._downloadFile(url, zipPath, token, (progress, doneMB, totalMB) => {
          const pct = Math.round(progress * 100);
          const detail = totalMB > 0
            ? `${mirrorName} · ${doneMB.toFixed(1)} / ${totalMB.toFixed(1)} MB (${pct}%)`
            : `${mirrorName} · ${doneMB.toFixed(1)} MB`;
          this.setStatus({ state: 'downloading', sizeMB: 0, progress, detail });
        });
        downloaded = true;
        break;
      } catch (err) {
        if (token.aborted) break;
        lastError = `${mirrorName}: ${err && err.message ? err.message : err}`;
      }
    }

    this.activeRequest = null;
    if (token.aborted) {
      try { fs.rmSync(zipPath, { force: true }); } catch { /* ignore */ }
      return this.refreshStatus();
    }

    if (!downloaded) {
      try { fs.rmSync(zipPath, { force: true }); } catch { /* ignore */ }
      this.setStatus({
        state: 'failed',
        sizeMB: 0,
        progress: 0,
        detail: `下载失败，请重试或选择本地 .zip 导入（${lastError}）`
      });
      return this.status;
    }

    try {
      await this.installFromZipFile(zipPath);
    } finally {
      try { fs.rmSync(zipPath, { force: true }); } catch { /* ignore */ }
    }
    return this.status;
  }

  async importLocalZip(zipFilePath) {
    if (!zipFilePath || !fs.existsSync(zipFilePath)) {
      this.setStatus({ state: 'failed', sizeMB: 0, progress: 0, detail: '找不到所选的语音包 .zip 文件' });
      return this.status;
    }
    await this.installFromZipFile(zipFilePath);
    return this.status;
  }

  async installFromZipFile(zipFilePath) {
    this.setStatus({ state: 'installing', sizeMB: 0, progress: 1, detail: '正在解压并校验 Kokoro 24kHz 高清语音包…' });
    const staging = path.join(this.baseDataDir, 'VoicePacks', `.staging_${Date.now()}`);
    try {
      fs.mkdirSync(staging, { recursive: true });
      const buf = fs.readFileSync(zipFilePath);
      const zip = await JSZip.loadAsync(buf);
      const stagingCanonical = path.resolve(staging);
      const entries = Object.values(zip.files);
      for (const entry of entries) {
        if (entry.name.startsWith('__MACOSX/') || entry.name.endsWith('/.DS_Store')) continue;
        const dest = path.resolve(staging, entry.name);
        if (!dest.startsWith(stagingCanonical + path.sep) && dest !== stagingCanonical) {
          throw new Error(`Unsafe zip entry: ${entry.name}`);
        }
        if (entry.dir) {
          fs.mkdirSync(dest, { recursive: true });
        } else {
          fs.mkdirSync(path.dirname(dest), { recursive: true });
          const data = await entry.async('nodebuffer');
          fs.writeFileSync(dest, data);
        }
      }

      const validDir = resolveModelDir(staging);
      if (!validDir) {
        throw new Error('压缩包内缺少 Kokoro 离线模型文件（model.int8.onnx / voices.bin / tokens.txt / lexicon-zh.txt / dict）');
      }

      this.releaseEngine();
      fs.rmSync(this.packRoot, { recursive: true, force: true });
      fs.mkdirSync(path.dirname(this.packRoot), { recursive: true });
      try {
        fs.renameSync(validDir, this.packRoot);
      } catch {
        fs.cpSync(validDir, this.packRoot, { recursive: true });
      }
      ensureKokoroEnglishPatched(this.packRoot);
      this.refreshStatus();
    } catch (err) {
      this.setStatus({
        state: 'failed',
        sizeMB: 0,
        progress: 0,
        detail: `安装失败：${err && err.message ? err.message : err}`
      });
    } finally {
      try { fs.rmSync(staging, { recursive: true, force: true }); } catch { /* ignore */ }
    }
  }

  _downloadFile(urlStr, destPath, token, onProgress, redirects = 0) {
    return new Promise((resolve, reject) => {
      if (token.aborted) return reject(new Error('Cancelled'));
      if (redirects > 8) return reject(new Error('Too many redirects'));
      const parsed = new URL(urlStr);
      const client = parsed.protocol === 'http:' ? http : https;
      const req = client.get(parsed, {
        headers: { 'User-Agent': 'EchoRead-Windows/2.4.4' },
        timeout: 20000
      }, (res) => {
        const code = res.statusCode || 0;
        if (code >= 300 && code < 400 && res.headers.location) {
          res.resume();
          const nextUrl = new URL(res.headers.location, parsed).toString();
          this._downloadFile(nextUrl, destPath, token, onProgress, redirects + 1).then(resolve, reject);
          return;
        }
        if (code !== 200) {
          res.resume();
          return reject(new Error(`HTTP ${code}`));
        }
        const totalBytes = Number(res.headers['content-length']) || EXPECTED_BYTES;
        const totalMB = totalBytes / (1024 * 1024);
        const out = fs.createWriteStream(destPath);
        let received = 0;
        let lastEmit = 0;
        res.on('data', (chunk) => {
          if (token.aborted) {
            req.destroy();
            return;
          }
          received += chunk.length;
          const now = Date.now();
          if (now - lastEmit >= 120) {
            lastEmit = now;
            onProgress(Math.min(1, received / totalBytes), received / (1024 * 1024), totalMB);
          }
        });
        res.on('error', (err) => { out.destroy(); reject(err); });
        out.on('error', (err) => { res.destroy(); reject(err); });
        out.on('finish', () => {
          onProgress(1, received / (1024 * 1024), totalMB);
          resolve();
        });
        res.pipe(out);
      });
      this.activeRequest = req;
      req.on('timeout', () => {
        req.destroy(new Error('连接超时'));
      });
      req.on('error', reject);
    });
  }

  async ensureEngine() {
    const dir = resolveModelDir(this.packRoot);
    if (!dir) {
      throw new Error('尚未安装阅声离线高清语音包（Kokoro 24kHz）');
    }
    if (this.tts && this.ttsDir === dir) return this.tts;
    if (this.ttsLoadingPromise) return this.ttsLoadingPromise;

    this.ttsLoadingPromise = (async () => {
      ensureKokoroEnglishPatched(dir);
      const sherpa = loadSherpaOnnx();
      const lexList = [];
      const lexEn = path.join(dir, 'lexicon-us-en.txt');
      const lexZh = path.join(dir, 'lexicon-zh.txt');
      if (fs.existsSync(lexEn)) lexList.push(lexEn);
      if (fs.existsSync(lexZh)) lexList.push(lexZh);

      const numThreads = Math.max(2, Math.min(4, (os.cpus() || []).length || 2));
      const config = {
        model: {
          kokoro: {
            model: path.join(dir, 'model.int8.onnx'),
            voices: path.join(dir, 'voices.bin'),
            tokens: path.join(dir, 'tokens.txt'),
            lexicon: lexList.join(','),
            lang: ''
          },
          numThreads,
          debug: 0,
          provider: 'cpu'
        },
        maxNumSentences: 1,
        silenceScale: 0.2
      };

      const instance = typeof sherpa.OfflineTts.createAsync === 'function'
        ? await sherpa.OfflineTts.createAsync(config)
        : new sherpa.OfflineTts(config);
      this.tts = instance;
      this.ttsDir = dir;
      return instance;
    })();

    try {
      return await this.ttsLoadingPromise;
    } finally {
      this.ttsLoadingPromise = null;
    }
  }

  /**
   * Serialized async synthesis returning a PCM16 WAV Buffer ready for <audio> playback.
   */
  synthesizeToWavBuffer(text, voiceId = FEMALE_VOICE_ID, speed = 1.0) {
    const job = this.synthQueue.then(async () => {
      const cleaned = preprocessForKokoro(text);
      if (!cleaned) return Buffer.alloc(0);
      const engine = await this.ensureEngine();
      const sid = voiceId === MALE_VOICE_ID ? 1 : 0;
      const clampedSpeed = Math.max(0.65, Math.min(2.0, Number(speed) || 1.0));
      const audio = typeof engine.generateAsync === 'function'
        ? await engine.generateAsync({ text: cleaned, sid, speed: clampedSpeed })
        : engine.generate({ text: cleaned, sid, speed: clampedSpeed });
      const sr = audio.sampleRate || engine.sampleRate || 24000;
      const trimmed = trimEdgeSilence(audio.samples, sr);
      if (!trimmed.length) return Buffer.alloc(0);
      return encodeWavPcm16(trimmed, sr);
    });
    this.synthQueue = job.catch(() => {});
    return job;
  }
}

module.exports = {
  PACK_ID,
  FEMALE_VOICE_ID,
  MALE_VOICE_ID,
  MIRROR_URLS,
  WindowsOfflineVoiceManager,
  preprocessForKokoro,
  expandEnglishNumbers,
  trimEdgeSilence,
  encodeWavPcm16,
  ensureKokoroEnglishPatched,
  isValidKokoroDir
};
