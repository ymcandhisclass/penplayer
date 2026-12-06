#!/usr/bin/env python3
"""从词典笔抓屏（读取 /dev/fb0 帧缓冲），生成 PNG。

用法：
    python tools/device_screenshot.py out.png [--width 800] [--height 254] [--format bgra]

说明：设备不是 Android，没有 screencap；Wayland 下也无法直接抓合成器输出，
所以直接读 frame buffer。若 /dev/fb0 无读权限，脚本会提示改用
`adb exec-out su -c cat /dev/fb0` 或由 root shell 执行。
"""
import argparse
import os
import subprocess
import sys

def adb(args, binary=True):
    cmd = ["adb"] + args
    return subprocess.run(cmd, capture_output=True, check=False, text=not binary).stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output")
    parser.add_argument("--width", type=int, default=800)
    parser.add_argument("--height", type=int, default=254)
    parser.add_argument("--format", default="bgra", choices=["bgra", "rgba", "rgb565", "abgr"])
    parser.add_argument("--fb", default="/dev/fb0")
    args = parser.parse_args()

    raw = adb(["exec-out", "cat", args.fb])
    if not raw:
        print("读取 %s 失败（可能无权限）。试试：adb shell su -c 'cat /dev/fb0' | ..." % args.fb, file=sys.stderr)
        return 1

    try:
        from PIL import Image
    except ImportError:
        print("需要 Pillow: pip install pillow", file=sys.stderr)
        return 2

    w, h = args.width, args.height
    expected = w * h * (2 if args.format == "rgb565" else 4)
    if len(raw) < expected:
        print(f"帧缓冲长度 {len(raw)} < 期望 {expected}，宽高/格式可能不对", file=sys.stderr)
        return 3
    raw = raw[:expected]

    modes = {"bgra": "BGRA", "rgba": "RGBA", "abgr": "ABGR"}
    if args.format == "rgb565":
        img = Image.frombytes("RGB", (w, h), raw, "raw", "BGR;16")
    else:
        img = Image.frombytes("RGBA", (w, h), raw, "raw", modes[args.format])
    img.convert("RGB").save(args.output)
    print("saved", args.output, img.size)
    return 0


if __name__ == "__main__":
    sys.exit(main())
