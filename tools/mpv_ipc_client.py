#!/usr/bin/env python3
"""mpv JSON IPC 小客户端（PenPlayer 兼容层同样适用）。

用法：
    # 连接 Unix socket
    python tools/mpv_ipc_client.py --socket /userdisk/mpv.sock command get_property time-pos
    python tools/mpv_ipc_client.py --socket /userdisk/mpv.sock loadfile /userdisk/Music/a.mp4

    # 连接 TCP（PenPlayer 扩展：--input-ipc-server=tcp://0.0.0.0:6600）
    python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 command loadfile https://example.com/a.mp4
    python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 command set pause yes
    python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 observe time-pos 1

也可以当模块用：
    from mpv_ipc_client import MpvIpc
    mpv = MpvIpc(tcp=("192.168.1.82", 6600))
    print(mpv.command("get_property", "duration"))
    mpv.observe("time-pos", 1)
    for event in mpv.events():
        print(event)
"""

import argparse
import json
import socket
import sys
import time


class MpvIpc:
    def __init__(self, socket_path=None, tcp=None, timeout=5.0):
        if socket_path:
            self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            self.sock.connect(socket_path)
        elif tcp:
            host, port = tcp
            self.sock = socket.create_connection((host, port), timeout=timeout)
        else:
            raise ValueError("需要 socket_path 或 tcp=(host, port)")
        self.sock.settimeout(timeout)
        self._buffer = b""
        self._request_id = 0

    def send(self, payload):
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8") + b"\n"
        self.sock.sendall(data)

    def read_message(self):
        while b"\n" not in self._buffer:
            chunk = self.sock.recv(65536)
            if not chunk:
                return None
            self._buffer += chunk
        line, self._buffer = self._buffer.split(b"\n", 1)
        return json.loads(line.decode("utf-8"))

    def events(self):
        while True:
            message = self.read_message()
            if message is None:
                return
            if "event" in message:
                yield message

    def command(self, *args, observe_reply=True):
        self._request_id += 1
        request_id = self._request_id
        self.send({"command": list(args), "request_id": request_id})
        if not observe_reply:
            return None
        while True:
            message = self.read_message()
            if message is None:
                raise RuntimeError("连接已关闭")
            if message.get("request_id") == request_id:
                return message

    def set_property(self, name, value):
        return self.command("set_property", name, value)

    def get_property(self, name):
        reply = self.command("get_property", name)
        return reply.get("data") if reply.get("error") == "success" else None

    def observe(self, name, observe_id):
        return self.command("observe_property", observe_id, name)

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket", help="Unix socket 路径")
    parser.add_argument("--tcp", help="host:port")
    sub = parser.add_subparsers(dest="mode", required=True)
    cmd = sub.add_parser("command", help="发送一条命令，例如 command get_property duration")
    cmd.add_argument("args", nargs="+")
    obs = sub.add_parser("observe", help="观察一个属性并打印事件")
    obs.add_argument("property")
    obs.add_argument("observe_id", type=int, default=1, nargs="?")
    obs.add_argument("--seconds", type=float, default=5.0)
    args = parser.parse_args()

    tcp = None
    if args.tcp:
        host, port = args.tcp.rsplit(":", 1)
        tcp = (host, int(port))
    mpv = MpvIpc(socket_path=args.socket, tcp=tcp)

    if args.mode == "command":
        reply = mpv.command(*args.args)
        print(json.dumps(reply, ensure_ascii=False, indent=2))
        return 0
    if args.mode == "observe":
        print(json.dumps(mpv.observe(args.property, args.observe_id), ensure_ascii=False))
        deadline = time.time() + args.seconds
        try:
            for event in mpv.events():
                print(json.dumps(event, ensure_ascii=False))
                if time.time() > deadline:
                    break
        except socket.timeout:
            pass
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
