const fs = require('fs');
const path = require('path');
const readline = require('readline');
const { spawn } = require('child_process');

const SUQING_VOICE_ID = 'mili:suqing';
const LINXI_VOICE_ID = 'mili:linxi';
const LUCHUAN_VOICE_ID = 'mili:luchuan';

const BUILT_IN_VOICES = [
  { id: SUQING_VOICE_ID, index: 0, shortNameZh: '苏晴', shortNameEn: 'Suqing', subtitleZh: '温润自然女声 · 中英双语', subtitleEn: 'Warm natural female · ZH/EN' },
  { id: LINXI_VOICE_ID, index: 1, shortNameZh: '林溪', shortNameEn: 'Linxi', subtitleZh: '清朗柔和女声 · 中英双语', subtitleEn: 'Clear gentle female · ZH/EN' },
  { id: LUCHUAN_VOICE_ID, index: 2, shortNameZh: '陆川', shortNameEn: 'Luchuan', subtitleZh: '沉稳磁性男声 · 中英双语', subtitleEn: 'Calm rich male · ZH/EN' }
];

const TRUNK_FILENAME = 'mili-tts-zh-en-v0.3.0-trunk-pn1p0-q8_0.gguf';

function isMiliVoiceId(id) {
  return typeof id === 'string' && id.startsWith('mili:');
}

function migrateLegacyVoiceId(id) {
  if (id === 'sherpa:zf_001') return SUQING_VOICE_ID;
  if (id === 'sherpa:zm_009') return LUCHUAN_VOICE_ID;
  return id || '';
}

function voiceIndex(voiceId) {
  const migrated = migrateLegacyVoiceId(voiceId);
  if (migrated === LINXI_VOICE_ID) return 1;
  if (migrated === LUCHUAN_VOICE_ID) return 2;
  return 0;
}

function resolveModelsDir() {
  const candidates = [];
  if (process.resourcesPath) {
    candidates.push(path.join(process.resourcesPath, 'MiliTTS'));
  }
  candidates.push(path.join(__dirname, '..', '..', 'Sources', 'Resources', 'MiliTTS'));
  candidates.push(path.join(__dirname, '..', 'assets', 'MiliTTS'));
  for (const dir of candidates) {
    if (fs.existsSync(path.join(dir, TRUNK_FILENAME))) {
      return dir;
    }
  }
  return null;
}

function resolveWorkerPath() {
  const exe = process.platform === 'win32' ? 'echo-mili-tts-worker.exe' : 'echo-mili-tts-worker';
  const candidates = [];
  if (process.resourcesPath) {
    candidates.push(path.join(process.resourcesPath, 'bin', exe));
  }
  candidates.push(path.join(__dirname, '..', 'assets', 'bin', exe));
  candidates.push(path.join(__dirname, '..', '..', 'Rust', 'echo_mili_tts', 'target', 'release', exe));
  for (const p of candidates) {
    if (fs.existsSync(p)) {
      return p;
    }
  }
  return null;
}

// MARK: - Text preprocessing (number / year / percent / camelCase normalization)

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
    idx += 1;
  }
  return groups.reverse().join(' ');
}

function englishDecimalToWords(raw) {
  const segs = String(raw).split('.');
  const first = englishIntToWords(segs[0] || 0);
  const rest = segs.slice(1).map((part) => {
    if (segs.length > 2) return englishIntToWords(part);
    return part.split('').map((d) => englishIntToWords(d)).join(' ');
  });
  return [first, ...rest].join(' point ');
}

function expandEnglishNumbers(text) {
  if (!/[0-9]/.test(text)) return text;
  let out = text;
  out = out.replace(/\bv(\d+(?:\.\d+)+)\b/gi, (_, ver) => `version ${englishDecimalToWords(ver)}`);
  out = out.replace(/(?<![0-9.])(\d+\.\d+(?:\.\d+)*)(?![0-9.])/g, (_, dec) => englishDecimalToWords(dec));
  out = out.replace(/(?<![0-9])(\d{1,3}(?:,\d{3})*|\d+)%/g, (_, num) => `${englishIntToWords(num.replace(/,/g, ''))} percent`);
  out = out.replace(/\$(\d{1,3}(?:,\d{3})*|\d+)/g, (_, num) => {
    const val = Number(num.replace(/,/g, ''));
    return `${englishIntToWords(val)} ${val === 1 ? 'dollar' : 'dollars'}`;
  });
  out = out.replace(/\b(\d{1,4})(st|nd|rd|th)\b/gi, (m, numStr) => {
    const n = Number(numStr);
    if (!Number.isInteger(n) || n < 1 || n > 9999) return m;
    const parts = englishIntToWords(n).split(' ');
    const last = parts[parts.length - 1];
    const special = { one: 'first', two: 'second', three: 'third', five: 'fifth', eight: 'eighth', nine: 'ninth', twelve: 'twelfth' };
    if (special[last]) parts[parts.length - 1] = special[last];
    else if (last.endsWith('y')) parts[parts.length - 1] = last.slice(0, -1) + 'ieth';
    else parts[parts.length - 1] = last + 'th';
    return parts.join(' ');
  });
  out = out.replace(/(?<![0-9,])(19\d{2}|20\d{2})(?![0-9])(?!,\d)/g, (_, yStr) => {
    const y = Number(yStr);
    const hi = Math.floor(y / 100);
    const lo = y % 100;
    if (y === 2000) return 'two thousand';
    if (y >= 2001 && y <= 2009) return `two thousand ${englishIntToWords(lo)}`;
    if (lo === 0) return `${englishIntToWords(hi)} hundred`;
    if (lo < 10) return `${englishIntToWords(hi)} oh ${englishIntToWords(lo)}`;
    return `${englishIntToWords(hi)} ${englishIntToWords(lo)}`;
  });
  out = out.replace(/(?<![0-9])(\d{1,3}(?:,\d{3})+|\d{1,9})(?![0-9])/g, (_, num) => englishIntToWords(num.replace(/,/g, '')));
  return out;
}

const HAN_DIGITS = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
function intToChinese(n) {
  n = Math.floor(Number(n));
  if (!Number.isFinite(n) || n === 0) return '零';
  const units = ['', '十', '百', '千'];
  const section = (val) => {
    let v = val;
    let res = '';
    let pos = 0;
    let zero = true;
    while (v > 0) {
      const d = v % 10;
      if (d === 0) {
        if (!zero) { zero = true; res = '零' + res; }
      } else {
        zero = false;
        res = HAN_DIGITS[d] + units[pos] + res;
      }
      pos += 1;
      v = Math.floor(v / 10);
    }
    return res;
  };
  const wan = Math.floor(n / 10000);
  const rest = n % 10000;
  let out = '';
  if (wan > 0) {
    out += section(wan) + '万';
    if (rest > 0 && rest < 1000) out += '零';
  }
  if (rest > 0) out += section(rest);
  if (out.startsWith('一十')) out = out.slice(1);
  return out;
}

function chineseNumberString(raw) {
  const parts = String(raw).split('.');
  let out = intToChinese(parts[0] || 0);
  if (parts.length === 2 && parts[1].length > 0) {
    out += '点' + parts[1].split('').map((c) => HAN_DIGITS[Number(c)] ?? c).join('');
  }
  return out;
}

function preprocessForMili(raw) {
  if (!raw) return '';
  let result = String(raw).replace(/([a-z])([A-Z])/g, '$1 $2');
  const hasHan = /[\u4E00-\u9FFF]/.test(result);
  if (!hasHan) {
    return expandEnglishNumbers(result);
  }
  result = result.replace(/(?<![0-9A-Za-z])(\d+(?:\.\d+)?)%/g, (_, num) => '百分之' + chineseNumberString(num));
  result = result.replace(/(?<![0-9])(19\d{2}|20\d{2})(?=年)/g, (_, yr) => yr.split('').map((c) => HAN_DIGITS[Number(c)] ?? c).join(''));
  result = result.replace(/(?<![0-9A-Za-z.])([1-9]\d{0,7}(?:\.\d+)?|0\.\d+)(?![0-9A-Za-z.])/g, (_, num) => chineseNumberString(num));
  return result;
}

// MARK: - Persistent Rust mili-tts worker manager

class WindowsOfflineVoiceManager {
  constructor(_userDataDir, onStatusChange) {
    this.onStatusChange = typeof onStatusChange === 'function' ? onStatusChange : () => {};
    this.child = null;
    this.rl = null;
    this.readyPromise = null;
    this.nextId = 1;
    this.pending = new Map();
    this.modelsDir = resolveModelsDir();
    this.workerPath = resolveWorkerPath();
  }

  isAvailable() {
    this.modelsDir = this.modelsDir || resolveModelsDir();
    this.workerPath = this.workerPath || resolveWorkerPath();
    return Boolean(this.modelsDir && this.workerPath);
  }

  getStatus() {
    const available = this.isAvailable();
    return {
      state: available ? 'ready' : 'unavailable',
      available,
      voices: BUILT_IN_VOICES,
      detail: available ? 'Built-in 8 MB bilingual ZH/EN offline TTS ready' : 'Built-in offline TTS engine or model files not found'
    };
  }

  _failAllPending(err) {
    for (const [, entry] of this.pending) {
      clearTimeout(entry.timer);
      entry.reject(err);
    }
    this.pending.clear();
  }

  _ensureWorker() {
    if (this.child && !this.child.killed && this.readyPromise) {
      return this.readyPromise;
    }
    if (!this.isAvailable()) {
      return Promise.reject(new Error('未找到阅声内置离线语音引擎（echo-mili-tts-worker / MiliTTS）'));
    }

    this.readyPromise = new Promise((resolve, reject) => {
      let settled = false;
      let stderrBuf = '';

      const child = spawn(this.workerPath, [this.modelsDir], {
        stdio: ['pipe', 'pipe', 'pipe'],
        windowsHide: true
      });
      this.child = child;

      const startTimer = setTimeout(() => {
        if (!settled) {
          settled = true;
          this.dispose();
          reject(new Error('内置离线语音引擎启动超时'));
        }
      }, 20000);

      child.stderr.on('data', (chunk) => {
        stderrBuf += chunk.toString('utf8');
        if (stderrBuf.length > 2000) stderrBuf = stderrBuf.slice(-2000);
      });

      const rl = readline.createInterface({ input: child.stdout });
      this.rl = rl;

      rl.on('line', (line) => {
        const trimmed = line.trim();
        if (!trimmed) return;
        let msg;
        try {
          msg = JSON.parse(trimmed);
        } catch {
          return;
        }
        if (msg.ready) {
          if (!settled) {
            settled = true;
            clearTimeout(startTimer);
            resolve();
          }
          return;
        }
        if (typeof msg.id === 'number') {
          const entry = this.pending.get(msg.id);
          if (entry) {
            this.pending.delete(msg.id);
            clearTimeout(entry.timer);
            if (msg.ok && msg.wav_b64) {
              entry.resolve(Buffer.from(msg.wav_b64, 'base64'));
            } else {
              entry.reject(new Error(msg.error || '离线语音合成失败'));
            }
          }
        }
      });

      const handleExit = (err) => {
        clearTimeout(startTimer);
        if (this.child === child) {
          this.child = null;
          this.rl = null;
          this.readyPromise = null;
        }
        const finalErr = err || new Error(`内置离线语音进程意外退出${stderrBuf ? ': ' + stderrBuf.trim() : ''}`);
        if (!settled) {
          settled = true;
          reject(finalErr);
        }
        this._failAllPending(finalErr);
      };

      child.on('error', (err) => handleExit(err));
      child.on('exit', () => handleExit(null));
    });

    return this.readyPromise;
  }

  async synthesizeToWavBuffer(text, voiceId = SUQING_VOICE_ID, speed = 1.0) {
    const cleaned = preprocessForMili(String(text || '').trim());
    if (!cleaned) {
      throw new Error('合成文本为空');
    }
    await this._ensureWorker();
    const id = this.nextId++;
    const vIdx = voiceIndex(voiceId);
    const clampedSpeed = Math.min(Math.max(Number(speed) || 1.0, 0.5), 2.0);

    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error('离线语音合成超时'));
      }, 30000);
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.child.stdin.write(JSON.stringify({ id, text: cleaned, voice: vIdx, speed: clampedSpeed }) + '\n');
      } catch (err) {
        clearTimeout(timer);
        this.pending.delete(id);
        reject(err);
      }
    });
  }

  dispose() {
    if (this.rl) {
      try { this.rl.close(); } catch { /* ignore */ }
      this.rl = null;
    }
    if (this.child) {
      try { this.child.stdin.end(); } catch { /* ignore */ }
      try { this.child.kill(); } catch { /* ignore */ }
      this.child = null;
    }
    this.readyPromise = null;
    this._failAllPending(new Error('离线语音引擎已关闭'));
  }
}

module.exports = {
  SUQING_VOICE_ID,
  LINXI_VOICE_ID,
  LUCHUAN_VOICE_ID,
  BUILT_IN_VOICES,
  isMiliVoiceId,
  migrateLegacyVoiceId,
  voiceIndex,
  preprocessForMili,
  resolveModelsDir,
  resolveWorkerPath,
  WindowsOfflineVoiceManager
};
