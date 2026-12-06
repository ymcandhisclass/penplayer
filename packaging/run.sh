#!/bin/sh
# PenPlayer 设备启动脚本（aarch64 词典笔 / Wayland）
# 用法：
#   ./run.sh                      打开首页（本地 / 网络 / 最近）
#   ./run.sh /userdisk/a.mp4      直接播放本地文件
#   ./run.sh --url https://... --cookie "SESSDATA=xxx" [--referer https://www.bilibili.com/]
set -e
unset LD_PRELOAD 2>/dev/null || true

APP_DIR=$(cd "$(dirname "$0")" && pwd)
DATA_DIR="${PENPLAYER_DATA_DIR:-/userdisk/PenPlayer}"
QT_LIB_DIR="${PENPLAYER_QT_LIB:-/userdisk/Qtlib}"

mkdir -p "$DATA_DIR" 2>/dev/null || true
mkdir -p /tmp/audio_wakelocks 2>/dev/null || true

# Qt / Wayland 运行环境（设备固件自带 Qt 5.15）
[ -d "$QT_LIB_DIR" ] && export LD_LIBRARY_PATH="$QT_LIB_DIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-wayland}"
export QT_WAYLAND_SHELL_INTEGRATION="${QT_WAYLAND_SHELL_INTEGRATION:-xdg-shell-v6}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/var/run}"
export QML2_IMPORT_PATH="$APP_DIR/qml/modules${QML2_IMPORT_PATH:+:$QML2_IMPORT_PATH}"
export ALSA_CONFIG_PATH="${ALSA_CONFIG_PATH:-/usr/share/alsa/alsa.conf}"
export PENPLAYER_DATA_DIR="$DATA_DIR"
# 部分固件需要显式指定字体目录
[ -d /usr/share/fonts ] && export FONTCONFIG_PATH="${FONTCONFIG_PATH:-/etc/fonts}"

exec "$APP_DIR/bin/penplayer" --qml "$APP_DIR/qml" --log-file "$DATA_DIR/penplayer.log" "$@"
