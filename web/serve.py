#!/usr/bin/env python3
"""Serve the preview, relay Volcengine TTS, and sync one local JSON file.

The browser cannot send the documented X-Api-Key or X-Api-App-Id headers:
the official gateway's CORS allow-list omits them. This process binds to
127.0.0.1, forwards only the two allowlisted voices, and does not write
keys to disk or to the log.

Library sync reads and writes only the single absolute path stored in
sync.local.json. Request bodies and file contents are not logged.
"""

from __future__ import annotations

import json
import os
import sys
import uuid
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

VOLC3_VOICES = {"multi_female_wenroushunv_v3_uranus_bigtts"}
VOLC2_VOICES = {
    "zh_female_wenroushunv_uranus_bigtts",
    "zh_male_cixingjieshuonan_uranus_bigtts",
}
VOLC3_ROOT = "https://voice.cn-beijing.volces.com/api/v3/text-to-speech"
VOLC2_URL = "https://openspeech.bytedance.com/api/v3/tts/unidirectional"
MAX_BODY = 48_000
MAX_SYNC_BODY = 8 * 1024 * 1024
SYNC_FORMAT = "echoread-preview-sync"


def sync_config_file() -> str:
    override = os.environ.get("ECHOREAD_SYNC_CONFIG", "").strip()
    if override:
        return override
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "sync.local.json")


def normalize_sync_target(value):
    if not isinstance(value, str):
        raise ValueError("请填写同步文件的绝对路径。")
    raw = value.strip()
    if not raw:
        raise ValueError("请填写同步文件的绝对路径。")
    if "\x00" in raw or not os.path.isabs(raw):
        raise ValueError("同步文件要用绝对路径。")
    if ".." in raw.split(os.sep):
        raise ValueError("路径无效。")
    normalized = os.path.normpath(raw)
    if not os.path.isabs(normalized) or os.path.basename(normalized) in ("", ".", ".."):
        raise ValueError("路径无效。")
    if not normalized.lower().endswith(".json"):
        raise ValueError("同步文件需要是 .json 文件。")
    if os.path.isdir(normalized):
        raise ValueError("这是一个文件夹，请指定 JSON 文件。")
    parent = os.path.dirname(normalized)
    if not parent or not os.path.isdir(parent):
        raise ValueError("找不到这个文件夹。请先在网盘目录里建好它所在的文件夹。")
    return normalized


def load_sync_config():
    path = sync_config_file()
    if not os.path.isfile(path):
        return None
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    target = data.get("path") if isinstance(data, dict) else ""
    if not isinstance(target, str) or not target.strip():
        return None
    return normalize_sync_target(target)


def save_sync_config(raw):
    target = normalize_sync_target(raw)
    path = sync_config_file()
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump({"path": target}, handle, ensure_ascii=False)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)
    return target


def sync_revision(target) -> str:
    if not target or not os.path.isfile(target):
        return "0"
    stat = os.stat(target)
    return f"{stat.st_mtime_ns}-{stat.st_size}"


def empty_sync_document() -> bytes:
    return json.dumps(
        {"format": SYNC_FORMAT, "version": 1, "books": {}},
        ensure_ascii=False,
    ).encode("utf-8")


def read_sync_document():
    target = load_sync_config()
    if not target:
        raise ValueError("还没有设置同步文件。")
    revision = sync_revision(target)
    if revision == "0":
        return revision, empty_sync_document()
    with open(target, "rb") as handle:
        return revision, handle.read()


def write_sync_document(body: bytes, revision: str):
    target = load_sync_config()
    if not target:
        raise ValueError("还没有设置同步文件。")
    if len(body) > MAX_SYNC_BODY:
        raise ValueError("同步文件太大。")
    current = sync_revision(target)
    if revision != current:
        raise Conflict("同步文件刚被另一台设备写过。")
    try:
        parsed = json.loads(body.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError):
        raise ValueError("同步内容不是 JSON。")
    if not isinstance(parsed, dict) or parsed.get("format") != SYNC_FORMAT or parsed.get("version") != 1:
        raise ValueError("同步内容格式不对。")
    temporary = target + ".tmp"
    with open(temporary, "wb") as handle:
        handle.write(body)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, target)
    return sync_revision(target)


class Conflict(Exception):
    pass


def main() -> None:
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    os.chdir(os.path.dirname(os.path.abspath(__file__)))
    server = ThreadingHTTPServer(("127.0.0.1", port), PreviewHandler)
    sys.stdout.write(f"http://127.0.0.1:{port}/\n")
    sys.stdout.flush()
    server.serve_forever()


def relay_volc3(payload, opener=None):
    voice, api_key, body = _object_fields(payload, voice_key="voice")
    if voice not in VOLC3_VOICES:
        raise ValueError("音色不在允许列表里")
    if not api_key:
        raise ValueError("缺少 API Key")
    raw = _body_bytes(body)
    url = f"{VOLC3_ROOT}/{quote(voice, safe='')}/streaming"
    headers = {
        "X-Api-Key": api_key,
        "Content-Type": "application/json",
        "X-Request-Id": str(uuid.uuid4()),
    }
    return _send(url, headers, raw, [api_key], opener)


def relay_volc2(payload, opener=None):
    if not isinstance(payload, dict):
        raise ValueError("请求格式不对")
    body = payload.get("body")
    speaker = ""
    if isinstance(body, dict):
        params = body.get("req_params")
        if isinstance(params, dict) and isinstance(params.get("speaker"), str):
            speaker = params["speaker"]
    if speaker not in VOLC2_VOICES:
        raise ValueError("音色不在允许列表里")
    api_key = _text(payload.get("apiKey"))
    app_id = _text(payload.get("appId"))
    access_key = _text(payload.get("accessKey"))
    headers = {
        "Content-Type": "application/json",
        "X-Api-Resource-Id": "seed-tts-2.0",
        "X-Api-Request-Id": str(uuid.uuid4()),
    }
    secrets = []
    if api_key:
        headers["X-Api-Key"] = api_key
        secrets.append(api_key)
    elif app_id and access_key:
        headers["X-Api-App-Id"] = app_id
        headers["X-Api-Access-Key"] = access_key
        secrets.extend([app_id, access_key])
    else:
        raise ValueError("缺少火山引擎密钥")
    return _send(VOLC2_URL, headers, _body_bytes(body), secrets, opener)


def _object_fields(payload, voice_key):
    if not isinstance(payload, dict):
        raise ValueError("请求格式不对")
    voice = payload.get(voice_key)
    api_key = _text(payload.get("apiKey"))
    body = payload.get("body")
    if not isinstance(voice, str) or not isinstance(body, dict):
        raise ValueError("请求格式不对")
    return voice, api_key, body


def _body_bytes(body):
    raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
    if len(raw) > MAX_BODY:
        raise ValueError("正文太长")
    return raw


def _send(url, headers, raw, secrets, opener):
    send = opener or _urlopen
    status, content_type, data = send(url, headers, raw)
    if status >= 400:
        data = _redact(data, secrets)
    return status, content_type or "text/plain; charset=utf-8", data


def _urlopen(url, headers, raw):
    request = Request(url, data=raw, headers=headers, method="POST")
    try:
        with urlopen(request, timeout=45) as response:
            return response.status, response.headers.get("Content-Type"), response.read()
    except HTTPError as error:
        return error.code, error.headers.get("Content-Type"), error.read()
    except URLError as error:
        raise URLError("没有连上火山引擎官方接口。") from error


def _redact(data, secrets):
    for secret in secrets:
        if secret:
            data = data.replace(secret.encode("utf-8"), b"")
    return data


def _text(value):
    return value.strip() if isinstance(value, str) else ""


class PreviewHandler(SimpleHTTPRequestHandler):
    def log_message(self, fmt, *args):
        path = self.path.split("?", 1)[0]
        sys.stderr.write("%s %s\n" % (self.command, path))

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/cloud-tts/health":
            body = b'{"ok":true}'
            self._bytes(200, "application/json", body)
            return
        if path == "/sync/status":
            self._sync_status()
            return
        if path == "/sync/file":
            self._sync_read()
            return
        super().do_GET()

    def do_PUT(self):
        if self.path.split("?", 1)[0] != "/sync/file":
            self._bytes(404, "text/plain; charset=utf-8", "没有这个地址".encode("utf-8"))
            return
        self._sync_write()

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        if path == "/sync/config":
            self._sync_config()
            return
        if path not in ("/cloud-tts/volc3", "/cloud-tts/volc2"):
            self._bytes(404, "text/plain; charset=utf-8", "没有这个地址".encode("utf-8"))
            return
        try:
            length = int(self.headers.get("Content-Length") or "0")
        except ValueError:
            length = 0
        if length <= 0 or length > MAX_BODY:
            self._bytes(400, "text/plain; charset=utf-8", "请求太大或是空的".encode("utf-8"))
            return
        try:
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            if path.endswith("volc3"):
                status, content_type, body = relay_volc3(payload)
            else:
                status, content_type, body = relay_volc2(payload)
        except ValueError as error:
            self._bytes(400, "text/plain; charset=utf-8", str(error).encode("utf-8"))
            return
        except URLError:
            self._bytes(502, "text/plain; charset=utf-8", "没有连上火山引擎官方接口。".encode("utf-8"))
            return
        self._bytes(status, content_type, body)

    def _sync_status(self):
        try:
            target = load_sync_config()
        except (OSError, json.JSONDecodeError, ValueError):
            target = None
        body = json.dumps({
            "ok": True,
            "configured": bool(target),
            "path": target or "",
            "revision": sync_revision(target),
        }, ensure_ascii=False).encode("utf-8")
        self._bytes(200, "application/json", body)

    def _sync_config(self):
        try:
            payload = json.loads(self._read_body(MAX_BODY).decode("utf-8"))
            target = save_sync_config(payload.get("path") if isinstance(payload, dict) else "")
        except ValueError as error:
            self._bytes(400, "text/plain; charset=utf-8", str(error).encode("utf-8"))
            return
        except (OSError, json.JSONDecodeError):
            self._bytes(400, "text/plain; charset=utf-8", "没有保存同步路径。".encode("utf-8"))
            return
        body = json.dumps({"ok": True, "path": target}, ensure_ascii=False).encode("utf-8")
        self._bytes(200, "application/json", body)

    def _sync_read(self):
        try:
            revision, body = read_sync_document()
        except ValueError as error:
            self._bytes(400, "text/plain; charset=utf-8", str(error).encode("utf-8"))
            return
        except OSError:
            self._bytes(500, "text/plain; charset=utf-8", "没有读到同步文件。".encode("utf-8"))
            return
        self._bytes(200, "application/json", body, {"X-Sync-Revision": revision})

    def _sync_write(self):
        try:
            body = self._read_body(MAX_SYNC_BODY)
            revision = write_sync_document(body, self.headers.get("X-Sync-Revision") or "")
        except Conflict as error:
            self._bytes(409, "text/plain; charset=utf-8", str(error).encode("utf-8"))
            return
        except ValueError as error:
            self._bytes(400, "text/plain; charset=utf-8", str(error).encode("utf-8"))
            return
        except OSError:
            self._bytes(500, "text/plain; charset=utf-8", "同步文件没有写上。".encode("utf-8"))
            return
        payload = json.dumps({"ok": True, "revision": revision}, ensure_ascii=False).encode("utf-8")
        self._bytes(200, "application/json", payload)

    def _read_body(self, limit):
        try:
            length = int(self.headers.get("Content-Length") or "0")
        except ValueError:
            length = 0
        if length <= 0 or length > limit:
            raise ValueError("请求太大或是空的。")
        return self.rfile.read(length)

    def _bytes(self, status, content_type, body, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for name, value in (extra or {}).items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    main()
