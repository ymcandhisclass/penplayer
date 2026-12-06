#!/usr/bin/env bash
# 从电脑通过 adb 把 PenPlayer 部署到词典笔。
# 用法：
#   tools/deploy.sh                 # 使用 build/ 下最新的 tar.gz
#   tools/deploy.sh path/to.tar.gz  # 指定包
#   tools/deploy.sh --purge         # 卸载（删除 /userdisk/PenPlayer）
# 环境变量：
#   ADB          adb 可执行文件（默认 adb）
#   DEVICE_DIR   设备安装目录（默认 /userdisk/PenPlayer）
#   ADB_PASSWORD 设备 adb 密码（可选，配合 adb shell auth 使用）
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
ADB="${ADB:-adb}"
DEVICE_DIR="${DEVICE_DIR:-/userdisk/PenPlayer}"
TMP_DIR="/userdisk/.penplayer-install"

if [ "${1:-}" = "--purge" ]; then
  echo "== 卸载 PenPlayer =="
  "$ADB" shell "sh $DEVICE_DIR/uninstall.sh --purge" || true
  exit 0
fi

PKG="${1:-}"
if [ -z "$PKG" ]; then
  PKG=$(ls -t "$ROOT"/build/PenPlayer-*-aarch64.tar.gz 2>/dev/null | head -n 1 || true)
fi
if [ -z "$PKG" ] || [ ! -f "$PKG" ]; then
  echo "找不到发布包，请先运行 CI 或本地打包" >&2
  exit 1
fi

echo "== 检查设备 =="
"$ADB" wait-for-device
if [ -n "${ADB_PASSWORD:-}" ]; then
  "$ADB" shell "auth $ADB_PASSWORD" >/dev/null 2>&1 || true
fi
"$ADB" devices -l

echo "== 上传 $PKG =="
"$ADB" shell "mkdir -p $TMP_DIR"
"$ADB" push "$PKG" "$TMP_DIR/penplayer.tar.gz"

echo "== 解包到 $DEVICE_DIR =="
"$ADB" shell "
  set -e
  rm -rf $TMP_DIR/extract && mkdir -p $TMP_DIR/extract
  cd $TMP_DIR/extract
  tar -xzf $TMP_DIR/penplayer.tar.gz
  rm -rf $DEVICE_DIR
  mv PenPlayer $DEVICE_DIR
  chmod +x $DEVICE_DIR/run.sh $DEVICE_DIR/bin/penplayer $DEVICE_DIR/install.sh $DEVICE_DIR/uninstall.sh
  ls -l $DEVICE_DIR
"

echo "== 安装固件「播放器」入口 =="
"$ADB" shell "
  if [ -f /userdisk/VideoPlayer ] && [ ! -f /userdisk/VideoPlayer.pre-penplayer ]; then
    cp -f /userdisk/VideoPlayer /userdisk/VideoPlayer.pre-penplayer
  fi
  cp -f $DEVICE_DIR/VideoPlayer /userdisk/VideoPlayer
  chmod +x /userdisk/VideoPlayer
  mkdir -p /userdisk/mpv/bin /userdisk/mpv/config
  ln -sfn $DEVICE_DIR/bin/mpv /userdisk/mpv/bin/mpv
  echo 'VideoPlayer -> PenPlayer 已就绪'
"

echo "== 安装校验 =="
"$ADB" shell "sh $DEVICE_DIR/install.sh"

echo
echo "部署完成。启动："
echo "  $ADB shell 'cd $DEVICE_DIR && ./run.sh'"
echo "验收："
echo "  $ADB shell 'tail -n 40 $DEVICE_DIR/penplayer.log'"
