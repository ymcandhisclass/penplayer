#!/usr/bin/env bash
# 在 x86_64 Linux 上编译宿主程序（只用于 CI 冒烟测试 mpv 兼容层，不是发布产物）。
# 依赖：g++ make pkg-config qtbase5-dev qtdeclarative5-dev qtbase5-dev-tools qt5-qmake
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="${1:-$ROOT/build/host-native}"
VERSION=$(tr -d '\r\n' < "$ROOT/VERSION")

mkdir -p "$OUT"
QT_BINS=$(qmake -query QT_INSTALL_BINS 2>/dev/null || echo /usr/lib/qt5/bin)
MOC="$QT_BINS/moc"
[ -x "$MOC" ] || MOC=$(command -v moc)

"$MOC" "$ROOT/src/host.hpp" -o "$OUT/moc_host.cpp"
"$MOC" "$ROOT/src/mpv.hpp" -o "$OUT/moc_mpv.cpp"

g++ -std=c++17 -O2 -fPIC -Wall -I"$ROOT/src" -DPENPLAYER_VERSION="\"$VERSION\"" \
  "$ROOT/src/main.cpp" "$ROOT/src/host.cpp" "$ROOT/src/mpv.cpp" "$ROOT/src/pinyin.cpp" \
  "$OUT/moc_host.cpp" "$OUT/moc_mpv.cpp" \
  $(pkg-config --cflags --libs Qt5Quick Qt5Qml Qt5Gui Qt5Core Qt5Network) \
  -o "$OUT/penplayer"

echo "built: $OUT/penplayer"
QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software "$OUT/penplayer" --mpv --version
