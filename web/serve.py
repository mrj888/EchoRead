#!/usr/bin/env python3
"""Serve the preview, and relay Volcengine TTS to the official hosts.

The browser cannot send the documented X-Api-Key or X-Api-App-Id headers:
the official gateway's CORS allow-list omits them. This process binds to
127.0.0.1, forwards only the two allowlisted voices, and does not write
keys to disk or to the log.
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
        if self.path.split("?", 1)[0] == "/cloud-tts/health":
            body = b'{"ok":true}'
            self._bytes(200, "application/json", body)
            return
        super().do_GET()

    def do_POST(self):
        path = self.path.split("?", 1)[0]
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

    def _bytes(self, status, content_type, body):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    main()
