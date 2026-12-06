#!/usr/bin/env bash
# 生成验收用的媒体素材（需要本机 ffmpeg）。
#   bash tools/make_testdata.sh [输出目录]
# 生成：1080p H.264/AAC、720p HEVC、FLAC、MP3、SRT、ASS
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="${1:-$ROOT/testdata}"
mkdir -p "$OUT"

command -v ffmpeg >/dev/null || { echo "需要 ffmpeg" >&2; exit 1; }

echo "== 1080p H.264 + AAC =="
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=1920x1080:rate=30" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000" \
  -t 12 -c:v libx264 -profile:v high -pix_fmt yuv420p -c:a aac -b:a 128k \
  "$OUT/sample_h264_aac.mp4"

echo "== 720p HEVC（硬解路径）=="
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=1280x720:rate=30" \
  -t 8 -c:v libx265 -tag:v hvc1 -pix_fmt yuv420p \
  "$OUT/sample_hevc.mp4"

echo "== FLAC / MP3 =="
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=8" -c:a flac "$OUT/sample.flac"
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=880:duration=6:sample_rate=44100" \
  -c:a libmp3lame -b:a 192k "$OUT/sample.mp3"

echo "== 字幕 =="
cat > "$OUT/sample.srt" <<'EOF'
1
00:00:00,500 --> 00:00:03,000
PenPlayer 字幕测试
第一行：中文正常显示

2
00:00:03,200 --> 00:00:06,000
第二段字幕：SRT -> ASS 转换
<i>这行是斜体标签，应被清理后正常显示</i>

3
00:00:06,500 --> 00:00:10,000
拖动进度 / 双击缩放 都在这里验证
EOF
cat > "$OUT/sample.ass" <<'EOF'
[Script Info]
ScriptType: v4.00+
PlayResX: 800
PlayResY: 254
WrapStyle: 0
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Noto Sans SC,16,&H00FFFFFF,&H00FFFFFF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,1.6,0,2,12,12,14,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:00.50,0:00:03.00,Default,,0,0,0,,PenPlayer 字幕测试\NASS 原生渲染（含描边）
Dialogue: 0,0:00:03.20,0:00:06.00,Default,,0,0,0,,这是 ASS 原生字幕\N不是 SRT 转换的
Dialogue: 0,0:00:06.50,0:00:10.00,Default,,0,0,0,,{\c&H66C8FF&}颜色标签{\c&HFFFFFF&}也应该生效
EOF

ls -lh "$OUT"
