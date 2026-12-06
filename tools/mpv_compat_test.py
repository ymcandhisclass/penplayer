#!/usr/bin/env python3
"""mpv 兼容层验收：启动宿主（mpv 模式 + TCP IPC），用 JSON IPC 跑一遍关键命令。

用法：
    python tools/mpv_compat_test.py build/host-native/penplayer [--qml qml]
    python tools/mpv_compat_test.py build/host-native/penplayer --tcp 127.0.0.1:6601

只依赖标准库；用 tests/stub 里的 FFmpegPlayer 替身，所以 x86 上也能跑。
"""

import argparse
import json
import os
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STUB = os.path.join(ROOT, "tests", "stub")


class Client:
    def __init__(self, host, port, timeout=5.0):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.timeout = timeout
        self.sock.settimeout(0.5)
        self.buffer = b""
        self.request_id = 0
        self.event_queue = []

    def send(self, command, request_id=None):
        payload = {"command": command}
        if request_id is not None:
            payload["request_id"] = request_id
        self.sock.sendall(json.dumps(payload).encode() + b"\n")

    def read(self):
        while b"\n" not in self.buffer:
            try:
                chunk = self.sock.recv(65536)
            except socket.timeout:
                return None
            if not chunk:
                return None
            self.buffer += chunk
        line, self.buffer = self.buffer.split(b"\n", 1)
        return json.loads(line.decode())

    def command(self, *args):
        self.request_id += 1
        rid = self.request_id
        deadline = time.time() + self.timeout
        self.send(list(args), rid)
        while time.time() < deadline:
            message = self.read()
            if message is None:
                continue
            if "event" in message:
                self.event_queue.append(message)   # 命令等待期间的事件不能丢
                continue
            if message.get("request_id") == rid:
                return message
        raise TimeoutError(f"命令超时: {args[0]}")

    def next_event(self, deadline):
        if self.event_queue:
            return self.event_queue.pop(0)
        while time.time() < deadline:
            message = self.read()
            if message is None:
                continue
            if "event" in message:
                return message
        return None

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


class Checker:
    def __init__(self):
        self.passed = 0
        self.failed = []

    def check(self, name, condition, detail=""):
        if condition:
            self.passed += 1
            print(f"  ok   {name}")
        else:
            self.failed.append(f"{name} {detail}")
            print(f"  FAIL {name} {detail}")

    def summary(self):
        print()
        if self.failed:
            print(f"✗ mpv 兼容层测试失败：{len(self.failed)} 项 / 共 {self.passed + len(self.failed)}")
            for item in self.failed:
                print("   - " + item)
            return 1
        print(f"✓ mpv 兼容层测试通过：{self.passed} 项")
        return 0


def wait_port(host, port, timeout=15.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            socket.create_connection((host, port), timeout=0.5).close()
            return True
        except OSError:
            time.sleep(0.2)
    return False


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary")
    parser.add_argument("--qml", default=os.path.join(ROOT, "qml"))
    parser.add_argument("--port", type=int, default=6601)
    parser.add_argument("--cli-case", action="store_true", help="额外验证 --start/--pause 解析")
    parser.add_argument("--keep-log", action="store_true")
    args = parser.parse_args()

    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass

    checker = Checker()
    log_path = tempfile.mktemp(prefix="penplayer-mpv-", suffix=".log")
    env = dict(os.environ)
    env.update({
        "QT_QPA_PLATFORM": "offscreen",
        "QT_QUICK_BACKEND": "software",
        "QML2_IMPORT_PATH": STUB,
    })
    cmd = [
        args.binary, "--mpv", "--idle",
        "--input-ipc-server", f"tcp://127.0.0.1:{args.port}",
        "--qml", args.qml,
        "--log-file", log_path,
    ]
    print("启动:", " ".join(cmd))
    proc = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    try:
        if not wait_port("127.0.0.1", args.port):
            print("✗ IPC 端口未就绪")
            out = proc.stdout.read() if proc.stdout else ""
            print(out[-3000:])
            return 1

        client = Client("127.0.0.1", args.port)

        idle_value = None
        deadline = time.time() + 5
        while time.time() < deadline:
            reply = client.command("get_property", "idle-active")
            idle_value = reply.get("data")
            if idle_value is True:
                break
            time.sleep(0.2)
        if idle_value is not True:
            diag = {}
            for name in ("playlist-count", "playlist-pos", "path", "media-title", "pause", "core-idle"):
                diag[name] = client.command("get_property", name).get("data")
            print("  诊断:", diag)
        checker.check("idle-active=true", idle_value is True, f"idle-active={idle_value}")

        reply = client.command("observe_property", 1, "pause")
        checker.check("observe_property 成功", reply.get("error") == "success", str(reply))
        event = client.next_event(time.time() + 3)
        checker.check("observe 立即推送当前值",
                      event.get("event") == "property-change" and event.get("id") == 1 and event.get("data") is False,
                      str(event))

        fake_media = os.path.join(ROOT, "tests", "stub", "fake.mp4")
        reply = client.command("loadfile", fake_media, "replace")
        checker.check("loadfile 返回 success", reply.get("error") == "success", str(reply))

        events = []
        deadline = time.time() + 8
        while time.time() < deadline:
            event = client.next_event(deadline)
            events.append(event.get("event"))
            if event.get("event") == "file-loaded":
                break
        checker.check("收到 start-file", "start-file" in events, str(events))
        checker.check("收到 file-loaded", "file-loaded" in events, str(events))

        duration = 0.0
        deadline = time.time() + 5
        while time.time() < deadline:
            reply = client.command("get_property", "duration")
            duration = float(reply.get("data") or 0)
            if duration > 0:
                break
            time.sleep(0.3)
        checker.check("duration 可用", duration > 0, f"duration={duration}")

        reply = client.command("set_property", "pause", False)
        checker.check("set pause no 成功", reply.get("error") == "success", str(reply))
        time.sleep(0.3)
        reply = client.command("set_property", "pause", True)
        checker.check("set pause yes 成功", reply.get("error") == "success", str(reply))
        deadline = time.time() + 3
        paused_event = None
        while time.time() < deadline:
            event = client.next_event(deadline)
            if event is None:
                break
            if event.get("name") == "pause" and event.get("data") is True:
                paused_event = event
                break
        checker.check("pause 属性变化事件", paused_event is not None, str(paused_event))

        reply = client.command("seek", 30, "absolute")
        checker.check("seek 成功", reply.get("error") == "success", str(reply))
        time.sleep(0.6)
        reply = client.command("get_property", "time-pos")
        position = float(reply.get("data") or 0)
        checker.check("seek 后 time-pos≈30", abs(position - 30.0) < 3.0, f"time-pos={position}")

        reply = client.command("set_property", "speed", 1.5)
        checker.check("set speed 成功", reply.get("error") == "success", str(reply))

        reply = client.command("observe_property", 2, "not-a-property")
        checker.check("未知属性返回 property not found", reply.get("error") == "property not found", str(reply))

        reply = client.command("bogus-command")
        checker.check("未知命令返回 invalid parameter", reply.get("error") == "invalid parameter", str(reply))

        reply = client.command("quit")
        checker.check("quit 成功", reply.get("error") == "success", str(reply))
        shutdown = client.next_event(time.time() + 3)
        checker.check("收到 shutdown 事件", shutdown.get("event") == "shutdown", str(shutdown))

        try:
            code = proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            code = -9
        checker.check("进程按 mpv 语义退出", code == 0, f"exit={code}")
        client.close()

        # CLI 解析回归：布尔选项不能吞掉文件名
        if args.cli_case:
            media = os.path.join(ROOT, "tests", "stub", "fake.mp4")
            proc2 = subprocess.Popen(
                [args.binary, "--mpv", "--start=5", "--pause", media,
                 "--input-ipc-server", f"tcp://127.0.0.1:{args.port + 1}",
                 "--qml", args.qml, "--log-file", log_path + ".cli"],
                env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if not wait_port("127.0.0.1", args.port + 1):
                checker.check("CLI 解析子进程启动", False, "IPC 未就绪")
            else:
                cli = Client("127.0.0.1", args.port + 1)
                path_value = ""
                deadline = time.time() + 6
                while time.time() < deadline:
                    reply = cli.command("get_property", "path")
                    path_value = str(reply.get("data") or "")
                    if path_value.endswith("fake.mp4"):
                        break
                    time.sleep(0.3)
                checker.check("--pause 没有吞掉文件名", path_value.endswith("fake.mp4"), f"path={path_value}")
                pause_value = None
                deadline = time.time() + 4
                while time.time() < deadline:
                    reply = cli.command("get_property", "pause")
                    pause_value = reply.get("data")
                    if pause_value is True:
                        break
                    time.sleep(0.2)
                checker.check("--pause 起播暂停", pause_value is True, f"pause={pause_value}")
                reply = cli.command("get_property", "time-pos")
                checker.check("--start=5 生效", float(reply.get("data") or 0) >= 4.0, str(reply))
                cli.command("quit")
                cli.close()
                try:
                    proc2.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc2.kill()
    finally:
        if proc.poll() is None:
            proc.kill()
        if not args.keep_log:
            try:
                os.unlink(log_path)
            except OSError:
                pass

    return checker.summary()


if __name__ == "__main__":
    sys.exit(main())
