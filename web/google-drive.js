// Google sign-in for this browser only.
// The OAuth client ID and access token stay in localStorage.
// They are not part of the sync document and are not written to the console.

const CLIENT_KEY = "echoread-preview-google-client";
const TOKEN_KEY = "echoread-preview-google-token";
const FILE_NAME = "echoread-preview-sync.json";
const SCOPE = "https://www.googleapis.com/auth/drive.appdata";

let tokenClient = null;
let tokenClientId = "";
let pending = null;
let gisPromise = null;

export function loadClientId() {
  try {
    return String(localStorage.getItem(CLIENT_KEY) || "").trim();
  } catch {
    return "";
  }
}

export function saveClientId(value) {
  const clientId = String(value || "").trim();
  if (!clientId) {
    localStorage.removeItem(CLIENT_KEY);
    return "";
  }
  if (clientId.includes("@") && !clientId.includes("googleusercontent.com")) {
    throw new Error("这是邮箱，不是 OAuth 客户端 ID。请粘贴 Google Cloud 里 Web 客户端的客户端 ID。");
  }
  localStorage.setItem(CLIENT_KEY, clientId);
  return clientId;
}

export function signedIn() {
  const token = readToken();
  return Boolean(token && token.expiresAt > Date.now() + 5000);
}

export function hasStoredSession() {
  return Boolean(readToken());
}

export function signOut() {
  const token = readToken();
  localStorage.removeItem(TOKEN_KEY);
  tokenClient = null;
  pending = null;
  const revoke = window.google?.accounts?.oauth2?.revoke;
  if (token?.accessToken && typeof revoke === "function") {
    try { revoke(token.accessToken, () => {}); } catch { /* the local token is already gone */ }
  }
}

export function signIn() {
  if (!loadClientId()) {
    throw new Error("登录需要先填写 Google OAuth 客户端 ID。没有它时，登录不能用。");
  }
  return requestToken("select_account");
}

export async function pullDrive() {
  const token = await usableToken();
  if (!token) return null;
  const listed = await driveJson(
    "https://www.googleapis.com/drive/v3/files?" + new URLSearchParams({
      spaces: "appDataFolder",
      q: `name = '${FILE_NAME}' and trashed = false`,
      fields: "files(id,name)",
      pageSize: "1",
    }),
    token,
  );
  const file = listed.files && listed.files[0];
  if (!file?.id) return { id: "", etag: "0", doc: emptyDocument() };
  const meta = await driveFetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(file.id)}?fields=id`,
    token,
  );
  const etag = meta.headers.get("ETag") || "";
  const media = await driveFetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(file.id)}?alt=media`,
    token,
  );
  let doc = emptyDocument();
  const raw = await media.text();
  if (raw.trim()) {
    try { doc = JSON.parse(raw); } catch { doc = emptyDocument(); }
  }
  return { id: file.id, etag, doc };
}

export async function pushDrive(doc, cursor) {
  const token = await usableToken();
  if (!token) return null;
  const body = JSON.stringify(doc);
  if (!cursor?.id) {
    const created = await createDriveFile(token, body);
    return { id: created.id || "", etag: "0" };
  }
  const response = await fetch(
    `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(cursor.id)}?uploadType=media&fields=id`,
    {
      method: "PATCH",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
        ...(cursor.etag ? { "If-Match": cursor.etag } : {}),
      },
      body,
    },
  );
  if (response.status === 401) {
    localStorage.removeItem(TOKEN_KEY);
    throw new DriveAuth();
  }
  if (response.status === 412 || response.status === 409) throw new DriveConflict();
  if (!response.ok) throw new DriveFailure();
  return { id: cursor.id, etag: response.headers.get("ETag") || cursor.etag || "0" };
}

export class DriveConflict extends Error {
  constructor() {
    super("conflict");
    this.name = "DriveConflict";
  }
}

export class DriveAuth extends Error {
  constructor() {
    super("auth");
    this.name = "DriveAuth";
  }
}

export class DriveFailure extends Error {
  constructor() {
    super("drive");
    this.name = "DriveFailure";
  }
}

async function usableToken() {
  if (signedIn()) return readToken().accessToken;
  if (!loadClientId() || !readToken()) return "";
  try {
    const record = await requestToken("");
    return record.accessToken;
  } catch {
    return "";
  }
}

function requestToken(prompt) {
  return loadGis().then(() => new Promise((resolve, reject) => {
    const clientId = loadClientId();
    if (!clientId || !window.google?.accounts?.oauth2) {
      reject(new DriveFailure());
      return;
    }
    pending = { resolve, reject };
    if (!tokenClient || tokenClientId !== clientId) {
      tokenClientId = clientId;
      tokenClient = window.google.accounts.oauth2.initTokenClient({
        client_id: clientId,
        scope: SCOPE,
        callback: (response) => {
          if (!response || response.error) {
            settle(false, new DriveAuth());
            return;
          }
          const record = {
            accessToken: response.access_token,
            expiresAt: Date.now() + (Number(response.expires_in) || 3600) * 1000 - 60000,
          };
          try { localStorage.setItem(TOKEN_KEY, JSON.stringify(record)); } catch { /* private mode */ }
          settle(true, record);
        },
        error_callback: () => settle(false, new DriveAuth()),
      });
    }
    try {
      tokenClient.requestAccessToken({ prompt });
    } catch {
      settle(false, new DriveFailure());
    }
  }));
}

function settle(ok, value) {
  const current = pending;
  pending = null;
  if (!current) return;
  if (ok) current.resolve(value);
  else current.reject(value);
}

function loadGis() {
  if (window.google?.accounts?.oauth2) return Promise.resolve();
  if (!gisPromise) {
    gisPromise = new Promise((resolve, reject) => {
      const script = document.createElement("script");
      script.src = "https://accounts.google.com/gsi/client";
      script.async = true;
      script.onload = () => resolve();
      script.onerror = () => {
        gisPromise = null;
        reject(new DriveFailure());
      };
      document.head.appendChild(script);
    });
  }
  return gisPromise;
}

async function createDriveFile(token, json) {
  const boundary = "echoread_sync_boundary";
  const metadata = JSON.stringify({ name: FILE_NAME, parents: ["appDataFolder"] });
  const body = `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n--${boundary}\r\nContent-Type: application/json\r\n\r\n${json}\r\n--${boundary}--`;
  const response = await fetch(
    "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id",
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": `multipart/related; boundary=${boundary}`,
      },
      body,
    },
  );
  if (response.status === 401) {
    localStorage.removeItem(TOKEN_KEY);
    throw new DriveAuth();
  }
  if (!response.ok) throw new DriveFailure();
  return response.json();
}

async function driveJson(url, token) {
  const response = await driveFetch(url, token);
  return response.json();
}

async function driveFetch(url, token) {
  const response = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
  if (response.status === 401) {
    localStorage.removeItem(TOKEN_KEY);
    throw new DriveAuth();
  }
  if (!response.ok) throw new DriveFailure();
  return response;
}

function readToken() {
  try {
    const parsed = JSON.parse(localStorage.getItem(TOKEN_KEY) || "");
    if (!parsed || typeof parsed.accessToken !== "string") return null;
    return { accessToken: parsed.accessToken, expiresAt: Number(parsed.expiresAt) || 0 };
  } catch {
    return null;
  }
}

function emptyDocument() {
  return { format: "echoread-preview-sync", version: 1, books: {} };
}
