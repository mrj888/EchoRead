// Official cloud voices for the local preview.
// Azure: https://learn.microsoft.com/azure/ai-services/speech-service/rest-text-to-speech
// Volcengine 3.0: https://docs.volcengine.com/docs/doubao-voice/seed-tts-3-0-http-streaming
// Volcengine 2.0: https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-text-to-speech-http
// Credentials stay in localStorage. Nothing here writes them to the console.

export const CLOUD_KEY = "echoread-preview-cloud";

export const CLOUD_VOICES = [
  {
    id: "cloud:yunxi",
    label: "云希",
    provider: "azure",
    azure: "zh-CN-YunxiNeural",
    note: "微软 Azure 神经网络语音 zh-CN-YunxiNeural。",
  },
  {
    id: "cloud:xiaoxiao",
    label: "晓晓",
    provider: "azure",
    azure: "zh-CN-XiaoxiaoNeural",
    note: "微软 Azure 神经网络语音 zh-CN-XiaoxiaoNeural。",
  },
  {
    id: "cloud:wenrou",
    label: "温柔女声",
    provider: "volc3",
    voice: "multi_female_wenroushunv_v3_uranus_bigtts",
    fallback: "zh_female_wenroushunv_uranus_bigtts",
    note: "官方剪映同款「温柔淑女」。优先用 3.0；账号没有这条时改用 2.0。",
  },
  {
    id: "cloud:cixing",
    label: "磁性男声",
    provider: "volc2",
    voice: "zh_male_cixingjieshuonan_uranus_bigtts",
    note: "官方剪映同款「磁性解说男声」。官方 3.0 音色表没有同名条目，使用 2.0。",
  },
];

const VOLC3_URL = "https://voice.cn-beijing.volces.com/api/v3/text-to-speech";
const VOLC2_URL = "https://openspeech.bytedance.com/api/v3/tts/unidirectional";

export class CloudSpeechError extends Error {
  constructor(message, options = {}) {
    super(message);
    this.name = "CloudSpeechError";
    this.voiceUnavailable = Boolean(options.voiceUnavailable);
  }
}

export function cloudVoice(id) {
  return CLOUD_VOICES.find((voice) => voice.id === id) || null;
}

export function emptyCredentials() {
  return { azureKey: "", azureRegion: "", volcApiKey: "", volcAppId: "", volcAccessKey: "" };
}

export function loadCredentials() {
  const blank = emptyCredentials();
  try {
    const parsed = JSON.parse(localStorage.getItem(CLOUD_KEY) || "");
    if (!parsed || typeof parsed !== "object") return blank;
    return {
      azureKey: clean(parsed.azureKey),
      azureRegion: clean(parsed.azureRegion).toLowerCase(),
      volcApiKey: clean(parsed.volcApiKey),
      volcAppId: clean(parsed.volcAppId),
      volcAccessKey: clean(parsed.volcAccessKey),
    };
  } catch {
    return blank;
  }
}

export function saveCredentials(input) {
  const creds = {
    azureKey: clean(input.azureKey),
    azureRegion: clean(input.azureRegion).toLowerCase(),
    volcApiKey: clean(input.volcApiKey),
    volcAppId: clean(input.volcAppId),
    volcAccessKey: clean(input.volcAccessKey),
  };
  localStorage.setItem(CLOUD_KEY, JSON.stringify(creds));
  return creds;
}

export function clearCredentials() {
  localStorage.removeItem(CLOUD_KEY);
}

export function cloudReady(id) {
  const voice = cloudVoice(id);
  if (!voice) return false;
  const creds = loadCredentials();
  if (voice.provider === "azure") return Boolean(creds.azureKey && /^[a-z0-9]+$/.test(creds.azureRegion));
  return Boolean(creds.volcApiKey || (creds.volcAppId && creds.volcAccessKey));
}

export async function synthesizeCloud({ voiceId, text, rate, signal, sessionId }) {
  const voice = cloudVoice(voiceId);
  if (!voice) throw new CloudSpeechError("没有这个专业人声。");
  const spoken = String(text || "").replace(/\s+/g, " ").trim();
  if (!spoken) throw new CloudSpeechError("这一句没有可以朗读的文字。");
  const creds = loadCredentials();
  const speed = rateNumber(rate);
  if (voice.provider === "azure") return azureSpeak(voice, spoken, speed, creds, signal);
  if (voice.provider === "volc3") return wenrouSpeak(voice, spoken, speed, creds, signal, sessionId);
  return volc2Speak(voice.voice, spoken, speed, creds, signal);
}

let relayPromise = null;

function relayReady() {
  if (!relayPromise) {
    relayPromise = fetch("/cloud-tts/health", { cache: "no-store" })
      .then(async (response) => {
        if (!response.ok) return false;
        const data = await response.json().catch(() => null);
        return Boolean(data && data.ok === true);
      })
      .catch(() => false);
  }
  return relayPromise;
}

async function azureSpeak(voice, text, speed, creds, signal) {
  if (!creds.azureKey || !/^[a-z0-9]+$/.test(creds.azureRegion)) {
    throw new CloudSpeechError("请先在「语音密钥」里填写 Azure 语音密钥和区域。");
  }
  const ssml = `<?xml version="1.0" encoding="UTF-8"?>` +
    `<speak version="1.0" xml:lang="zh-CN" xmlns="http://www.w3.org/2001/10/synthesis">` +
    `<voice name="${voice.azure}"><prosody rate="${speed}">${xmlEscape(text)}</prosody></voice></speak>`;
  let response;
  try {
    response = await fetch(`https://${creds.azureRegion}.tts.speech.microsoft.com/cognitiveservices/v1`, {
      method: "POST",
      signal,
      headers: {
        "Ocp-Apim-Subscription-Key": creds.azureKey,
        "Content-Type": "application/ssml+xml",
        "X-Microsoft-OutputFormat": "audio-24khz-48kbitrate-mono-mp3",
        "User-Agent": "EchoReadPreview",
      },
      body: ssml,
    });
  } catch (error) {
    if (error.name === "AbortError") throw error;
    throw new CloudSpeechError("连不上 Azure 语音服务。请检查区域和网络。");
  }
  if (!response.ok) {
    const body = await response.text();
    throw httpError(response.status, body, [creds.azureKey], "Azure");
  }
  return { blob: await response.blob(), note: "" };
}

async function wenrouSpeak(voice, text, speed, creds, signal, sessionId) {
  if (!creds.volcApiKey && !(creds.volcAppId && creds.volcAccessKey)) {
    throw new CloudSpeechError("请先在「语音密钥」里填写火山引擎 API Key，或 App ID 与 Access Token。");
  }
  if (creds.volcApiKey) {
    const body = {
      text,
      model_id: "doubao-seed-tts-3.0",
      language_code: "zh",
      enable_inline_tag: false,
      output_format: { format: "mp3", sample_rate: 24000, bit_rate: 64000 },
      voice_settings: { speed },
    };
    if (sessionId) body.session_id = sessionId;
    try {
      const blob = await requestVolc3(voice.voice, body, creds, signal);
      return { blob, note: "" };
    } catch (error) {
      if (error.name === "AbortError" || !error.voiceUnavailable) throw error;
    }
  }
  const blob = await requestVolc2(voice.fallback, text, speed, creds, signal);
  const note = creds.volcApiKey
    ? "3.0「温柔淑女」不可用，这一声改用官方 2.0。"
    : "未填写 API Key，温柔女声使用官方 2.0「温柔淑女」。";
  return { blob, note };
}

async function volc2Speak(speaker, text, speed, creds, signal) {
  if (!creds.volcApiKey && !(creds.volcAppId && creds.volcAccessKey)) {
    throw new CloudSpeechError("请先在「语音密钥」里填写火山引擎 API Key，或 App ID 与 Access Token。");
  }
  const blob = await requestVolc2(speaker, text, speed, creds, signal);
  return { blob, note: "" };
}

async function requestVolc3(voice, body, creds, signal) {
  const secrets = secretList(creds);
  const useRelay = await relayReady();
  try {
    const response = useRelay
      ? await fetch("/cloud-tts/volc3", {
        method: "POST",
        signal,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ apiKey: creds.volcApiKey, voice, body }),
      })
      : await fetch(`${VOLC3_URL}/${encodeURIComponent(voice)}/streaming`, {
        method: "POST",
        signal,
        headers: {
          "Content-Type": "application/json",
          "X-Api-Key": creds.volcApiKey,
          "X-Request-Id": crypto.randomUUID(),
        },
        body: JSON.stringify(body),
      });
    return await readVolcResponse(response, secrets);
  } catch (error) {
    if (error.name === "AbortError" || error instanceof CloudSpeechError) throw error;
    throw new CloudSpeechError(volcNetworkMessage(useRelay));
  }
}

async function requestVolc2(speaker, text, speed, creds, signal) {
  const secrets = secretList(creds);
  const body = {
    req_params: {
      text,
      speaker,
      audio_params: {
        format: "mp3",
        sample_rate: 24000,
        speech_rate: speechRate(speed),
      },
    },
  };
  const useRelay = await relayReady();
  try {
    const response = useRelay
      ? await fetch("/cloud-tts/volc2", {
        method: "POST",
        signal,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          apiKey: creds.volcApiKey,
          appId: creds.volcAppId,
          accessKey: creds.volcAccessKey,
          body,
        }),
      })
      : await fetch(VOLC2_URL, {
        method: "POST",
        signal,
        headers: volc2Headers(creds),
        body: JSON.stringify(body),
      });
    return await readVolcResponse(response, secrets);
  } catch (error) {
    if (error.name === "AbortError" || error instanceof CloudSpeechError) throw error;
    throw new CloudSpeechError(volcNetworkMessage(useRelay));
  }
}

function volc2Headers(creds) {
  const headers = {
    "Content-Type": "application/json",
    "X-Api-Resource-Id": "seed-tts-2.0",
    "X-Api-Request-Id": crypto.randomUUID(),
  };
  if (creds.volcApiKey) headers["X-Api-Key"] = creds.volcApiKey;
  else {
    headers["X-Api-App-Id"] = creds.volcAppId;
    headers["X-Api-Access-Key"] = creds.volcAccessKey;
  }
  return headers;
}

async function readVolcResponse(response, secrets) {
  const type = response.headers.get("content-type") || "";
  if (response.ok && type.startsWith("audio/")) return response.blob();
  const text = await response.text();
  if (!response.ok) throw httpError(response.status, text, secrets, "火山引擎");
  return parseVolcAudio(text);
}

function parseVolcAudio(text) {
  const rows = [];
  for (const line of String(text || "").split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    try { rows.push(JSON.parse(trimmed)); } catch { /* a partial line is ignored */ }
  }
  const parts = [];
  let errorMessage = "";
  for (const event of rows) {
    if (event.event === "audio" && typeof event.audio === "string" && event.audio) parts.push(event.audio);
    if (event.event === "error") errorMessage = event.error?.message || event.message || errorMessage;
    if (event.code === 0 && typeof event.data === "string" && event.data) parts.push(event.data);
    if (typeof event.code === "number" && event.code !== 0 && event.code !== 20000000) {
      errorMessage = event.message || errorMessage;
    }
  }
  if (!parts.length) {
    throw new CloudSpeechError(
      errorMessage ? `火山引擎没有返回音频。${safeDetail(errorMessage, [])}` : "火山引擎没有返回音频。",
      { voiceUnavailable: isVoiceMissing(200, errorMessage) },
    );
  }
  return decodeChunks(parts);
}

function httpError(status, body, secrets, service) {
  const unavailable = status === 404 || isVoiceMissing(status, body);
  let message;
  if (unavailable) message = "这个音色在当前账号里不可用。";
  else if (status === 401 || status === 403) message = "密钥被拒绝，或这个音色还没有开通。";
  else if (status === 429) message = `${service}暂时限流，稍后再试。`;
  else {
    const detail = safeDetail(body, secrets);
    message = detail ? `${service}返回 ${status}。${detail}` : `${service}返回 ${status}。`;
  }
  return new CloudSpeechError(message, { voiceUnavailable: unavailable });
}

function isVoiceMissing(status, text) {
  if (status === 401) return false;
  const body = String(text || "");
  if (/unauthorized|api[-_ ]?key|access[-_ ]?key|subscription|鉴权|密钥/i.test(body)) return false;
  return /voice|speaker|音色|voice_id|resource id|model|不存在|not found/i.test(body);
}

function volcNetworkMessage(useRelay) {
  if (useRelay) return "没有连上火山引擎。请确认 web 目录里的 python3 serve.py 仍在运行，并且这台机器能访问官方接口。";
  return "浏览器拦住了发往火山引擎的请求。请在 web 目录运行 python3 serve.py，再用它打印的地址打开。这个脚本只把请求转到官方接口，不把密钥写入磁盘或日志。";
}

function decodeChunks(parts) {
  const arrays = parts.map(decodeBase64);
  const head = arrays[0] || new Uint8Array();
  const wav = head.length >= 4 && head[0] === 0x52 && head[1] === 0x49 && head[2] === 0x46 && head[3] === 0x46;
  return new Blob(arrays, { type: wav ? "audio/wav" : "audio/mpeg" });
}

function decodeBase64(value) {
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes;
}

function speechRate(speed) {
  return Math.max(-50, Math.min(100, Math.round((speed - 1) * 100)));
}

function rateNumber(rate) {
  const value = Number(rate);
  const finite = Number.isFinite(value) && value > 0 ? value : 1;
  return Math.round(Math.min(2, Math.max(0.5, finite)) * 100) / 100;
}

function xmlEscape(text) {
  return text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

function clean(value) {
  return String(value || "").trim();
}

function safeDetail(text, secrets) {
  let out = String(text || "");
  for (const secret of secrets) {
    if (secret) out = out.split(secret).join("");
  }
  return out.replace(/[A-Za-z0-9+/=_-]{16,}/g, "…").replace(/\s+/g, " ").trim().slice(0, 80);
}

function secretList(creds) {
  return [creds.azureKey, creds.azureRegion, creds.volcApiKey, creds.volcAppId, creds.volcAccessKey].filter(Boolean);
}
