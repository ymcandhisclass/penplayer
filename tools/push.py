#!/usr/bin/env python3
"""用 GitHub Git Data API 把本地目录推成一个仓库（本机 git https 不可用时的替代方案）。

用法： python push_penplayer.py [--repo owner/name] [--message "msg"] [--dry-run]
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

LOCAL = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_REPO = "ymcandhisclass/penplayer"
SKIP_DIRS = {".git", "build", "vendor", "dist", "testdata", "__pycache__", ".pytest_cache", ".idea",
             "logs", "cache"}
SKIP_EXT = {".pyc", ".log"}
BINARY_HINT = {".png", ".jpg", ".jpeg", ".ttf", ".otf", ".so", ".zip", ".gz"}


def token():
    out = subprocess.run(["gh", "auth", "token"], capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit("gh auth token 失败: " + out.stderr)
    return out.stdout.strip()


class Api:
    def __init__(self, tok):
        self.tok = tok
        self.base = "https://api.github.com"

    def call(self, method, path, payload=None, allow=(200, 201, 204), raw=False):
        url = self.base + path
        data = None
        headers = {
            "Authorization": "token " + self.tok,
            "Accept": "application/vnd.github+json",
            "User-Agent": "penplayer-push",
        }
        if payload is not None:
            data = json.dumps(payload).encode()
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                body = resp.read()
                return resp.status, (body if raw else json.loads(body or b"{}"))
        except urllib.error.HTTPError as exc:
            body = exc.read().decode(errors="replace")
            if exc.code in allow:
                return exc.code, body
            raise RuntimeError(f"{method} {path} -> {exc.code}: {body[:400]}") from exc


def collect_files(root):
    out = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root).replace("\\", "/")
            ext = os.path.splitext(name)[1].lower()
            if ext in SKIP_EXT:
                continue
            out.append((rel, full))
    return sorted(out)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=DEFAULT_REPO)
    parser.add_argument("--message", default="")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    api = Api(token())
    owner, name = args.repo.split("/")

    files = collect_files(LOCAL)
    print(f"本地文件 {len(files)} 个")

    status, _ = api.call("GET", f"/repos/{owner}/{name}", allow=(200, 404))
    if status == 404:
        print("创建仓库", args.repo)
        if args.dry_run:
            return
        api.call("POST", "/user/repos", {
            "name": name,
            "description": "PenPlayer：面向有道词典笔（aarch64/Wayland）的现代化播放器，替代 mpv",
            "private": False,
            "has_issues": True,
        })
    else:
        print("仓库已存在")

    # 现有 HEAD；空仓库需要先用 Contents API 造一个提交，Git Data API 才能用
    status, ref = api.call("GET", f"/repos/{owner}/{name}/git/ref/heads/main", allow=(200, 404, 409))
    if status != 200:
        print("空仓库，写入引导提交")
        if args.dry_run:
            return
        api.call("PUT", f"/repos/{owner}/{name}/contents/.bootstrap", {
            "message": "init",
            "content": base64.b64encode(b"PenPlayer\n").decode(),
        })
        status, ref = api.call("GET", f"/repos/{owner}/{name}/git/ref/heads/main")
    parent_sha = ref.get("object", {}).get("sha")
    print("HEAD:", parent_sha)

    tree_entries = []
    for rel, full in files:
        with open(full, "rb") as fh:
            content = fh.read()
        payload = {
            "content": base64.b64encode(content).decode(),
            "encoding": "base64",
        }
        st, blob = api.call("POST", f"/repos/{owner}/{name}/git/blobs", payload)
        mode = "100755" if rel.endswith(".sh") or rel.endswith(".py") else "100644"
        tree_entries.append({"path": rel, "mode": mode, "type": "blob", "sha": blob["sha"]})
        print(f"  blob {rel} ({len(content)}B)")

    if args.dry_run:
        print("dry-run，结束")
        return

    st, tree = api.call("POST", f"/repos/{owner}/{name}/git/trees", {"tree": tree_entries})
    print("tree:", tree["sha"])

    import datetime
    message = args.message or (
        "PenPlayer 初始实现：QML 现代播放器 + C++ 宿主 + CI\n\n"
        f"生成时间 {datetime.datetime.now().isoformat(timespec='seconds')}"
    )
    parents = [parent_sha] if parent_sha else []
    st, commit = api.call("POST", f"/repos/{owner}/{name}/git/commits",
                          {"message": message, "tree": tree["sha"], "parents": parents})
    print("commit:", commit["sha"])

    if parent_sha:
        api.call("PATCH", f"/repos/{owner}/{name}/git/refs/heads/main",
                 {"sha": commit["sha"], "force": True})
    else:
        api.call("POST", f"/repos/{owner}/{name}/git/refs",
                 {"ref": "refs/heads/main", "sha": commit["sha"]})
    print("已更新 refs/heads/main")

    # 校验：远端 tree 文件集合与本地一致
    st, remote = api.call("GET", f"/repos/{owner}/{name}/git/trees/{commit['sha']}?recursive=1")
    remote_paths = {e["path"] for e in remote["tree"] if e["type"] == "blob"}
    local_paths = {rel for rel, _ in files}
    missing = local_paths - remote_paths
    extra = remote_paths - local_paths
    if missing or extra:
        print("VERIFY FAILED", "missing:", sorted(missing)[:5], "extra:", sorted(extra)[:5])
        return 1
    print(f"VERIFY: OK ({len(remote_paths)} files)")
    print("https://github.com/" + args.repo)
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)
