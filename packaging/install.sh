#!/bin/sh
# 设备端安装/校验脚本：依赖已解压到 /userdisk/PenPlayer 的目录结构。
# 用法： sh install.sh
set -e

APP_DIR=$(cd "$(dirname "$0")" && pwd)
DATA_DIR="${PENPLAYER_DATA_DIR:-/userdisk/PenPlayer}"

echo "== PenPlayer 安装校验 =="
for f in bin/penplayer run.sh qml/main.qml qml/modules/FFmpegPlayer/libffmpegplayerplugin.so; do
  if [ ! -f "$APP_DIR/$f" ]; then
    echo "缺少文件: $f" >&2
    exit 1
  fi
done

mkdir -p "$DATA_DIR"
mkdir -p /tmp/audio_wakelocks 2>/dev/null || true

chmod +x "$APP_DIR/bin/penplayer" "$APP_DIR/run.sh"
echo "应用目录: $APP_DIR"
echo "数据目录: $DATA_DIR"
echo "版本: $(cat "$APP_DIR/VERSION" 2>/dev/null || echo unknown)"
echo
echo "启动： $APP_DIR/run.sh"
echo "卸载： $APP_DIR/uninstall.sh"
