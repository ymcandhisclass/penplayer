#!/usr/bin/env bash
# 把 aarch64 构建产物、QML、引擎插件、启动脚本打成设备可用的发布包。
# 用法： tools/package.sh [输出目录]
# 环境变量：
#   ENGINE_DIR  已解压的 FFmpegPlayer 插件目录（含 libffmpegplayerplugin.so 与 qmldir）
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="${1:-$ROOT/build/package}"
VERSION=$(tr -d '\r\n' < "$ROOT/VERSION")
ENGINE_DIR="${ENGINE_DIR:-$ROOT/build/engine/FFmpegPlayer}"

BIN=$(find "$ROOT/build" -maxdepth 6 -type f -name penplayer | head -n 1)
if [ -z "${BIN}" ]; then
  echo "找不到 penplayer 可执行文件，请先构建" >&2
  exit 1
fi
if [ ! -f "$ENGINE_DIR/libffmpegplayerplugin.so" ] || [ ! -f "$ENGINE_DIR/qmldir" ]; then
  echo "引擎插件不完整: $ENGINE_DIR" >&2
  exit 1
fi

APP="$OUT/PenPlayer"
rm -rf "$OUT"
mkdir -p "$APP/bin" "$APP/qml/modules/FFmpegPlayer" "$APP/fonts" "$APP/docs" "$APP/share"

cp "$BIN" "$APP/bin/penplayer"
chmod +x "$APP/bin/penplayer"
cp -a "$ROOT/qml/main.qml" "$ROOT/qml/pages" "$ROOT/qml/components" "$ROOT/qml/js" "$APP/qml/"
cp -a "$ENGINE_DIR/." "$APP/qml/modules/FFmpegPlayer/"
if [ -f "$ROOT/share/pinyin.dict" ]; then
  cp "$ROOT/share/pinyin.dict" "$APP/share/pinyin.dict"
else
  echo "缺少 share/pinyin.dict，拼音输入会不可用（先跑 tools/build_pinyin_dict.py）" >&2
fi
cp -a "$ROOT/packaging/run.sh" "$ROOT/packaging/install.sh" "$ROOT/packaging/uninstall.sh" "$APP/"
cp -a "$ROOT/packaging/mpv" "$APP/bin/mpv"
cp -a "$ROOT/packaging/VideoPlayer" "$APP/VideoPlayer"
chmod +x "$APP/run.sh" "$APP/install.sh" "$APP/uninstall.sh" "$APP/bin/mpv" "$APP/VideoPlayer"
printf '%s\n' "$VERSION" > "$APP/VERSION"
cp "$ROOT/README.md" "$APP/docs/README.md" 2>/dev/null || true
for doc in ACCEPTANCE.md FORMATS.md ARCHITECTURE.md DEVICE.md MPV-COMPAT.md; do
  [ -f "$ROOT/docs/$doc" ] && cp "$ROOT/docs/$doc" "$APP/docs/"
done
[ -f "$ROOT/LICENSE" ] && cp "$ROOT/LICENSE" "$APP/docs/"

# 结构与架构断言，避免把坏包发出去
[ -f "$APP/bin/penplayer" ] || { echo "缺少 penplayer" >&2; exit 1; }
[ -f "$APP/qml/main.qml" ] || { echo "缺少 qml/main.qml" >&2; exit 1; }
[ -f "$APP/qml/modules/FFmpegPlayer/libffmpegplayerplugin.so" ] || { echo "缺少引擎插件" >&2; exit 1; }
if command -v readelf >/dev/null 2>&1; then
  readelf -h "$APP/bin/penplayer" | grep -Fq 'AArch64' || { echo "宿主程序不是 AArch64" >&2; exit 1; }
fi

ARCHIVE="$ROOT/build/PenPlayer-${VERSION}-aarch64.tar.gz"
( cd "$OUT" && tar --owner=0 --group=0 -czf "$ARCHIVE" PenPlayer )
( cd "$ROOT/build" && sha256sum "PenPlayer-${VERSION}-aarch64.tar.gz" > "PenPlayer-${VERSION}-aarch64.tar.gz.sha256" )
echo "== 发布包 =="
ls -l "$ARCHIVE" "$ARCHIVE.sha256"
tar -tzf "$ARCHIVE" | head -n 30 || true
