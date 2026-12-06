#!/usr/bin/env python3
"""验收用的本地 HTTP 媒体服务器（支持 Range，方便测试网络播放与拖动进度）。

用法：
    python tools/test_media_server.py --dir testdata --port 8000
    # 需要 Cookie 的地址： http://<host>:8000/protected/sample_h264_aac.mp4
    # 需要 Referer 的地址：http://<host>:8000/needs-referer/sample_h264_aac.mp4
    # 普通地址：          http://<host>:8000/sample_h264_aac.mp4

配合 adb reverse：
    adb reverse tcp:8000 tcp:8000
    设备上访问 http://127.0.0.1:8000/...

鉴权规则（故意简单，便于验收）：
    /protected/...      必须带 Cookie: SESSDATA=...
    /needs-referer/...  必须带 Referer: https://www.bilibili.com/
"""

import argparse
import os
import re
import sys

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

REQUIRED_COOKIE_KEY = "SESSDATA="
REQUIRED_REFERER = "bilibili.com"


class Handler(BaseHTTPRequestHandler):
    server_version = "PenPlayerTestServer/1.0"
    root = "."

    def log_message(self, fmt, *args):
        sys.stdout.write("[%s] %s %s\n" % (self.log_date_time_string(), self.address_string(), fmt % args))
        sys.stdout.flush()

    def _fail(self, code, message):
        body = message.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        self.log_message("-> %d %s", code, message)

    def _check_auth(self, path):
        if path.startswith("/protected/"):
            cookie = self.headers.get("Cookie", "")
            if REQUIRED_COOKIE_KEY not in cookie:
                self._fail(403, "Cookie 缺失：需要 Cookie 头里包含 %s" % REQUIRED_COOKIE_KEY)
                return False
        if path.startswith("/needs-referer/"):
            referer = self.headers.get("Referer", "")
            if REQUIRED_REFERER not in referer.lower():
                self._fail(403, "Referer 缺失：需要 %s" % REQUIRED_REFERER)
                return False
        return True

    def _resolve(self, path):
        rel = unquote(path)
        for prefix in ("/protected/", "/needs-referer/"):
            if rel.startswith(prefix):
                rel = rel[len(prefix) - 1:]
                break
        rel = rel.lstrip("/")
        target = os.path.abspath(os.path.join(self.root, rel))
        if not target.startswith(os.path.abspath(self.root)):
            return None
        return target

    def do_HEAD(self):
        self._serve(include_body=False)

    def do_GET(self):
        self._serve(include_body=True)

    def _serve(self, include_body):
        parsed = urlparse(self.path)
        path = parsed.path
        if not self._check_auth(path):
            return
        if path == "/" or path == "":
            body = "PenPlayer test server\n普通: /sample_h264_aac.mp4\n需要 Cookie: /protected/sample_h264_aac.mp4\n需要 Referer: /needs-referer/sample_h264_aac.mp4\n".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if include_body:
                self.wfile.write(body)
            return

        target = self._resolve(path)
        if not target or not os.path.isfile(target):
            self._fail(404, "Not Found: " + path)
            return

        size = os.path.getsize(target)
        start, end = 0, size - 1
        status = 200
        range_header = self.headers.get("Range")
        if range_header:
            m = re.match(r"bytes=(\d*)-(\d*)$", range_header.strip())
            if m:
                if m.group(1):
                    start = int(m.group(1))
                    end = int(m.group(2)) if m.group(2) else size - 1
                elif m.group(2):
                    start = max(0, size - int(m.group(2)))
                if start >= size or end < start:
                    self.send_response(416)
                    self.send_header("Content-Range", "bytes */%d" % size)
                    self.end_headers()
                    return
                end = min(end, size - 1)
                status = 206

        length = end - start + 1
        self.send_response(status)
        self.send_header("Content-Type", self.guess_type(target))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(length))
        if status == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
        self.end_headers()
        if not include_body:
            return
        with open(target, "rb") as fh:
            fh.seek(start)
            remaining = length
            while remaining > 0:
                chunk = fh.read(min(64 * 1024, remaining))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    return
                remaining -= len(chunk)
        self.log_message("-> %d bytes %d-%d/%d %s", status, start, end, size, os.path.basename(target))

    @staticmethod
    def guess_type(path):
        ext = os.path.splitext(path)[1].lower()
        return {
            ".mp4": "video/mp4",
            ".m4a": "audio/mp4",
            ".mkv": "video/x-matroska",
            ".webm": "video/webm",
            ".ts": "video/mp2t",
            ".mp3": "audio/mpeg",
            ".flac": "audio/flac",
            ".m4s": "video/iso.segment",
            ".m3u8": "application/vnd.apple.mpegurl",
            ".mpd": "application/dash+xml",
        }.get(ext, "application/octet-stream")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", default="testdata")
    parser.add_argument("--port", type=int, default=8000)
    parser.add_argument("--bind", default="0.0.0.0")
    args = parser.parse_args()
    Handler.root = os.path.abspath(args.dir)
    if not os.path.isdir(Handler.root):
        raise SystemExit("目录不存在: " + Handler.root)
    server = ThreadingHTTPServer((args.bind, args.port), Handler)
    print(f"serving {Handler.root} on http://{args.bind}:{args.port}")
    print("  普通:      /sample_h264_aac.mp4")
    print("  需要Cookie: /protected/sample_h264_aac.mp4   (Cookie: SESSDATA=xxx)")
    print("  需要Referer:/needs-referer/sample_h264_aac.mp4 (Referer: https://www.bilibili.com/)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("bye")


if __name__ == "__main__":
    main()
