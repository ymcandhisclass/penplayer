# PenPlayer

面向 **有道词典笔（Rockchip RK3326 / aarch64 / glibc 2.27 / Wayland / 800×254 触控屏）** 的现代化播放器，
用来替代设备上「mpv 二进制 + Lua 脚本」的播放方案。

- 本地视频 / 本地音频，网络视频 / 网络音频（HTTP/HTTPS、HLS、DASH、RTMP）
- 网络请求可带 **Cookie / Referer / User-Agent**（可选）
- 字幕：ASS/SSA/LRC 原生渲染，**SRT/VTT 自动转换成 ASS** 后交给 libass
- 手势：**双击画面放大 / 再双击还原**；**未放大时左右拖动调整进度**；放大后拖动变为平移，**不再触发进度拖动**
- 纯音频模式：自动识别（无视频轨），双击缩放、画面拖动进度等不适用交互被禁用，进度条拖拽/按钮跳转仍然可用
- 屏幕内虚拟键盘：设备没有实体键盘，网络地址与 Cookie 都在设备上输入
- **拼音输入**：键盘自带拼音页，全拼整串打「woxihuanni」直接出「我喜欢你」，点候选或按数字键上屏；词库是仓库内的 49 万条离线词典，不依赖系统输入法

解码引擎使用 **FFmpegPlayer** QML 插件（FFmpeg 3.4.8 + Rockchip MPP 硬件解码 + libass），
本仓库提供完整的应用层、C++ 宿主、构建/打包/部署工具与验收脚本。

---

## 1. 为什么选这个技术栈

| 方案 | 结论 | 原因 |
| --- | --- | --- |
| mpv 二进制 + Lua UI（现状） | 不采用 | 需要额外打包一整套 mpv + 依赖（约 31MB），UI 是脚本拼的，手势/缩放要绕开 mpv 自己的输入系统，和词典笔的 800×254 触控交互不贴合 |
| 纯 Qt（QMediaPlayer） | 不采用 | 设备 Qt 不带可用的 GStreamer/FFmpeg 后端，格式覆盖极窄，几乎只能播固件自带编码 |
| 自己写 FFmpeg 解码 + 渲染 | 不采用 | 需要自己处理 RK3326 的 MPP 硬解、DRM PRIME 零拷贝、音视频时钟、缓冲与 seek，工作量大且容易退化成软解 |
| **Qt Quick UI + FFmpegPlayer 插件** | **采用** | 插件已解决 MPP 硬解、DMA-BUF 渲染、ALSA 输出、ASS 字幕、HLS/DASH 与请求头；Qt Quick 负责 800×254 触控 UI 与手势；交付包只有自己的 `penplayer` 二进制（约 300KB）+ 13MB 插件，运行时直接用固件自带 Qt |

技术栈：**C++17 / Qt 5.15.2（Qt Quick，无 Qt Quick Controls 依赖）/ xmake + zig 交叉编译（aarch64-linux-gnu.2.27）/ QML + 纯 JS 逻辑层**。
选择「无 Qt Quick Controls」是为了不依赖设备 Qt 的额外模块，所有控件用 `Rectangle / Text / MouseArea / Canvas` 手写，深浅色与 250px 高度都可控。
交互与格式逻辑放在 `qml/js/`，不依赖 Qt，可以直接用 Node 跑单测。

## 2. 项目结构

```text
penplayer/
├── src/                         C++ 宿主（Qt Quick 应用外壳）
│   ├── main.cpp                 命令行、日志、QML 引擎、字体、平台参数
│   ├── host.hpp / host.cpp      暴露给 QML 的宿主 API：目录浏览、配置读写、
│   │                            字幕候选、路径换算、屏幕尺寸、拼音候选
│   ├── pinyin.hpp / pinyin.cpp  拼音词典：mmap 二进制词库 + 前缀命中 + 整串切分
│   ├── mpv.hpp / mpv.cpp        mpv 兼容层：命令行选项子集 + JSON IPC + 播放列表
├── qml/
│   ├── main.qml                 页面路由（首页/播放页）、配置持久化、全局提示
│   ├── pages/
│   │   ├── HomePage.qml         本地文件浏览 / 网络地址+Cookie / 最近播放
│   │   └── PlayerPage.qml       视频播放（手势+控制层）、音频模式、字幕面板
│   ├── components/              自绘控件：Icon(Canvas)、IconButton、SeekBar、Keyboard
│   └── js/
│       ├── interaction.js       缩放/拖动进度/手势判定等纯逻辑
│       ├── net.js               地址归一化、Cookie 解析、请求头构造
│       ├── subtitle.js          SRT/VTT -> ASS、字幕候选挑选
│       └── theme.js             设计令牌
├── tests/
│   ├── js/run_tests.mjs         Node 单测（115 断言）
│   ├── stub/FFmpegPlayer/       纯 QML 的插件替身（本机/CI 用）
│   └── ../tools/qml_check.py    用 PyQt5(Qt 5.15) 加载真实 QML 并模拟手势（44 项）
├── packaging/                   设备侧 run.sh / install.sh / uninstall.sh
├── tools/
│   ├── build_pinyin_dict.py     从 Rime luna_pinyin + 词频语料生成 share/pinyin.dict
│   ├── test_pinyin_dict.py      词典格式与整句候选回归（CI 跑）
│   ├── package.sh               组装设备发布包
│   ├── deploy.sh                adb 部署 / 卸载
│   ├── qml_check.py             本机 QML 交互验收
│   └── push.py                  Git Data API 推送（本机 git https 不可用时）
├── docs/                        架构、支持范围、验收清单、设备 AI 指南
├── xmake.lua                    宿主程序构建
├── VERSION
└── .github/workflows/build.yml  CI：Node 单测 + QML 交互检查 + aarch64 交叉编译打包
```

## 3. 依赖

### 3.1 设备（词典笔）

| 依赖 | 说明 |
| --- | --- |
| 固件自带 Qt 5.15 | 设备 `/userdisk/Qtlib`（Wayland 平台 `xdg-shell-v6`） |
| 固件自带 `librockchip_mpp.so.1` / `libdrm.so.2` | 硬件解码；**不要**用从新源码编译的 MPP 替换，会和 4.4 内核的 VPU ioctl 不匹配 |
| 固件自带 ALSA | 播放时插件会在 `/tmp/audio_wakelocks/` 建锁文件，避免和系统播放器抢声卡 |
| 字体 | 默认用 `/usr/lib/fonts/NotoSansSC-Regular.otf`；也可把字体放进 `<应用>/fonts/` 或用 `subtitleFont` 指定 |
| 磁盘 | 应用约 15MB（`libffmpegplayerplugin.so` 13MB + 宿主/QML）+ 拼音词库 14MB |

应用本体不需要在设备上安装任何包，解压即用。

### 3.2 开发机（交叉编译）

- Linux x86_64（CI 用 ubuntu-24.04）：`g++ make patch pkg-config curl unzip zip`、`xmake`、`zig`（0.15.x）
- aarch64 Qt 5.15.2 SDK（CI 用 `Redbeanw44602/aarch64-linux-qt-5.15.2` 的 release）
- 本机验收（可选）：Python 3 + `PyQt5==5.15.11`（自带 Qt 5.15 QML 运行时，不需要设备）
- 纯逻辑单测（可选）：Node 18+

## 4. 构建

### 4.1 GitHub Actions（推荐，干净环境一条命令出包）

仓库自带 `.github/workflows/build.yml`，push 到 `main` 或手动 `workflow_dispatch` 即可：

```bash
gh workflow run build -R ymcandhisclass/penplayer
gh run watch -R ymcandhisclass/penplayer
gh run download -R ymcandhisclass/penplayer --name PenPlayer-aarch64 -D dist
```

产物：`PenPlayer-<version>-aarch64.tar.gz`（含 sha256）。CI 同时跑两类质量门：

- `Logic & QML checks`：Node 单测 + 用 PyQt5 的真实 Qt 5.15 加载 `qml/main.qml`，模拟双击/拖动验证手势，并跑一遍拼音词典回归
- `Build aarch64 package`：zig 交叉编译 → 校验 `AArch64` → 打包 → 上传 artifact

### 4.2 本地交叉编译

```bash
# 1. 准备 Qt 5.15.2 aarch64 SDK，解压后进入其 bin/ 编译 host qmake
cd /path/to/qt-sdk/bin && g++ -fmax-errors=1 -o qmake -D"PREFIX=\"/path/to/qt-sdk\"" qmake.cpp
export QT_ROOT=/path/to/qt-sdk
export PATH="$QT_ROOT/bin:$PATH"

# 2. 配置交叉编译（glibc 2.27）
xmake f -c -p linux -a arm64-v8a -m release \
  --toolchain=zigcc --cross=aarch64-linux-gnu.2.27 --qt="$QT_ROOT" -y

# 3. 编译宿主
xmake -v -j"$(nproc)"

# 4. 取引擎插件（版本固定 v1.0.6，sha256 在 CI 里校验）
mkdir -p build/engine && curl -L -o build/FFmpegPlayer.zip \
  https://github.com/Haikure/ffmpeg-player/releases/download/v1.0.6/FFmpegPlayer.zip
unzip -q build/FFmpegPlayer.zip -d build/engine

# 5. 打包（自动带上 share/pinyin.dict）
ENGINE_DIR="$PWD/build/engine/FFmpegPlayer" bash tools/package.sh
```

拼音词库已经在仓库里（`share/pinyin.dict`，49.4 万条 / 13MB），一般不需要重建。要改词条或换语料时：

```bash
# 依赖：pip install pyyaml opencc-python-reimplemented
python tools/build_pinyin_dict.py          # 写 share/pinyin.dict
python tools/test_pinyin_dict.py           # 34 项回归
```

源数据放在 `tools/cache/`：`luna_pinyin.dict.yaml`（Rime 词典）、`essay.txt`（词频语料）、`TSCharacters.txt`（繁→简映射），
缺了脚本会自动下载。

## 5. 运行

### 5.1 设备上

```sh
# 部署（电脑执行，需 adb 已连上词典笔）
bash tools/deploy.sh dist/PenPlayer-0.2.2-aarch64.tar.gz
```

设备上：

```sh
/userdisk/PenPlayer/run.sh                      # 打开首页（本地 / 网络 / 最近）
/userdisk/PenPlayer/run.sh /userdisk/a.mp4      # 直接播放本地文件
/userdisk/PenPlayer/run.sh --url "https://example.com/a.m3u8" \
    --cookie "SESSDATA=xxx; bili_jct=yyy" --referer "https://www.bilibili.com/"
```

`run.sh` 会处理设备需要的环境：`QT_QPA_PLATFORM=wayland`、`QT_WAYLAND_SHELL_INTEGRATION=xdg-shell-v6`、
`XDG_RUNTIME_DIR=/var/run`、`LD_LIBRARY_PATH=/userdisk/Qtlib`、`QML2_IMPORT_PATH=<应用>/qml/modules`。

### 5.2 应用内操作

| 操作 | 行为 |
| --- | --- |
| 首页「本地」 | 浏览媒体目录（默认探测 `/userdisk/Music`、`/userdisk/Video`、`/userdisk/Download` 等），点目录进入，点文件播放 |
| 首页「网络」 | 点地址栏 → 屏幕键盘输入；Cookie / Referer 可选；「B 站预设」自动填 Referer 与 UA |
| 键盘「英」/「拼」 | 切换英文 26 键与拼音页；拼音页输入全拼，候选栏实时出词 |
| 拼音输入 | 整串一次打多个字：打 `woxihuanni` → 候选第一条「我喜欢你」，点候选或按空格上屏；也可按 `1`~`9` 选对应候选 |
| 候选排序 | 按匹配度降序：完全匹配（候选拼音 = 输入）排在前缀补全前面，整句切分排在最后。打 `hu` 首选「胡」不是「会」，打 `renmin` 首选「人民」不是「人民银行」 |
| 拼音退格 | 「⌫」只删拼音串，已经上屏的正文字母不受影响 |
| 首页「最近」 | 最近 24 条播放记录，点开即播，可单条删除 |
| 单击画面 | 显示/隐藏控制层 |
| **双击画面** | 放大到 2 倍（可拖动平移）；再双击还原 |
| **未放大时左右拖动** | 调整播放进度：拖过整个画面宽度 = 60 秒（可配置），拖动时显示目标时间与相对增量，松手后跳转 |
| **放大后拖动** | 只平移画面，**不触发进度拖动** |
| 长按画面 | 临时 2 倍速，松手恢复 1.0x |
| 上下拖动 | 显示/隐藏控制层 |
| 控制层 | 播放/暂停、±10s、进度条（可拖）、字幕面板、倍速、缩放 |
| 音频模式 | 显示歌曲信息与频谱装饰；双击缩放、画面拖动进度被禁用；进度条与按钮跳转可用 |
| 字幕面板 | 列出同目录所有 `.ass/.ssa/.srt/.vtt/.lrc`，可切换；`-0.5s/+0.5s` 调延迟；开关字幕 |

### 5.3 命令行参数

```text
penplayer [选项] [媒体文件]
  --url <地址>        直接打开网络/本地地址（http/https/m3u8/mpd/rtmp/file）
  --cookie <值|@文件> Cookie 请求头；@文件 支持 Netscape cookie 文本
  --referer <地址>    Referer 请求头
  --media <路径>      本地媒体文件（等价于位置参数）
  --sub <路径>        指定字幕文件
  --data-dir <目录>   配置与日志目录（默认 /userdisk/PenPlayer）
  --qml <目录>        覆盖 QML 目录（调试/开发用）
  --log-file <路径>   日志文件
  --width/--height    窗口尺寸（默认 800x254）
  --windowed          不使用全屏
  --pinyin <拼音>     查拼音候选后直接退出（不开窗口，排查词库用）
  --pinyin-dict <文件> 指定拼音词库（默认 <应用>/share/pinyin.dict）
  --version / --help  版本与帮助
```

拼音查询示例（无需设备，x86 CI 也会跑）：

```bash
./penplayer --pinyin woxihuanni
# 我喜欢你	woxihuanni	37879	segment
```

配置保存在 `<数据目录>/config.json`（最近播放、Cookie、Referer、倍速、拖动跨度等），日志在 `<数据目录>/penplayer.log`。

## 5.4 mpv 兼容（给「会调用 mpv 的软件」用）

除了自己的 UI，PenPlayer 还提供 mpv 兼容入口，现有调用 mpv 的程序可以不改代码接进来：

```sh
# 包装脚本：参数与 mpv 基本一致（播放列表、--start、--no-video、--http-header-fields、--idle ...）
/userdisk/PenPlayer/bin/mpv /userdisk/Music/a.mp4
/userdisk/PenPlayer/bin/mpv --input-ipc-server=/userdisk/mpv.sock --idle

# JSON IPC：命令/属性/事件与 mpv 同名（loadfile / set_property / observe_property / seek / quit ...）
python tools/mpv_ipc_client.py --socket /userdisk/mpv.sock command loadfile /userdisk/Music/a.mp4
```

- 兼容范围与差异见 [docs/MPV-COMPAT.md](docs/MPV-COMPAT.md)（Lua 脚本、`--wid`、截图命令不支持；`--volume/--mute` 只维护状态）
- 也支持 `tcp://0.0.0.0:6600` 形式的 IPC（PenPlayer 扩展，方便跨机调试）
- CI 里有 x86 冒烟测试：`tools/mpv_compat_test.py`（真实启动进程 + 真 JSON IPC 往返，含 `--start/--pause` 解析回归）
- 普通模式（自己的 UI）也可以带 `--input-ipc-server=...` 被外部控制


## 6. 支持范围

详细矩阵见 [docs/FORMATS.md](docs/FORMATS.md)，摘要：

- **容器**：MP4/MOV/M4V、MKV/WebM、AVI、FLV、MPEG-TS/PS、ASF/WMV、RM/RMVB、MP3、OGG、WAV、AAC、FLAC、MKA
- **视频编码**：H.264、H.265/HEVC、VP8、VP9、MPEG-1/2/4、VC-1、WMV3、RV40、MJPEG（H.264/HEVC/VP8 走 MPP 硬解，失败自动回退软解）
- **音频编码**：AAC、MP3、Opus、FLAC、Vorbis、AC-3、E-AC-3、DTS
- **协议**：file、http(s)、HLS(m3u8)、DASH(mpd)、RTMP/RTMPS、RTSP、UDP/RTP（HLS/DASH 由 FFmpeg 解复用）
- **字幕**：外挂 ASS/SSA/LRC 原生；SRT/VTT 自动转 ASS；同名字幕自动加载
- **不适用/不支持**见「已知限制」

## 7. 已知限制

1. **不支持内嵌字幕轨**（插件不解析容器内字幕流），只能用外挂字幕文件；这是引擎层的限制，应用已通过 SRT/VTT→ASS 转换把可支持的格式面扩大。
2. **不支持直播与回看**：HLS 仅点播；没有磁盘缓存与断线重连。
3. **AV1 / ProRes / H.266** 不支持：FFmpeg 用 `--disable-everything` 精确裁剪，只带上述编码。
4. **WMA 音频不支持**（解码器未编入），WMV 文件只能出画面。
5. **硬解失败会自动软解重开**：H.264 宽度非 16 对齐（如 1926×1080）时 MPP 会连续报错并卡住，
   应用检测到 8 秒无画面会自动以 `FFPLAYER_HWDEC=0` 重启播放（软解 1080p 约 15~25fps）；4K/AV1 仍不支持。
6. 只支持 **Linux aarch64**（设备本体）。Windows/macOS 不构建：插件依赖 ALSA / MPP / DRM PRIME。
7. 需要设备 Wayland 合成器允许新客户端表面；若固件只显示固件应用，需先停掉 `guardian_run` 守护的固件进程再启动本应用（见 docs/DEVICE.md）。
8. 网络地址里的 Cookie 不会写进日志；但 `config.json` 会明文保存最后一次输入的 Cookie（设备本地，方便复用），介意可只通过 `--cookie` 传入。
9. 4K/高码率素材受 RK3326 解码上限限制；1080p H.264/HEVC 是稳妥范围。

## 8. 验收方式

| 验收项 | 命令 / 操作 | 期望 |
| --- | --- | --- |
| 逻辑单测 | `node tests/js/run_tests.mjs` | `✓ 全部通过：115 项断言` |
| QML 与手势 | `python tools/qml_check.py` | `✓ QML 检查通过：44 项`（含双击缩放、缩放后不 seek、音频模式禁用、拼音整句输入） |
| 拼音词典 | `python tools/test_pinyin_dict.py` | 34 项全绿：`nihao→你好`、`woxihuanni→我喜欢你` 等首选正确 |
| CI 构建 | `gh run watch -R ymcandhisclass/penplayer` | 两个 job 全绿，产物含 sha256 |
| 本地视频 | 设备上 `run.sh /userdisk/xxx.mp4` | 画面出现、可暂停/跳转、日志无 `error` |
| 本地音频 | 播放 `.flac/.mp3` | 自动进入音频模式，显示音频面板 |
| 字幕 | 同目录放 `xxx.srt` 或 `.ass` | 字幕按时间显示；字幕面板可切换/关闭 |
| 网络 | `--url <直链/m3u8> --cookie ...` | 起播、缓冲进度与网速显示；不带 Cookie 时应 401/403 并显示错误 |
| 双击缩放 | 双击画面 | 放大 ×2，出现「双击还原」提示；再双击还原 |
| 拖动进度 | 未放大时左右拖 | 出现目标时间提示，松手跳转 |
| 缩放后拖动 | 放大后左右拖 | 画面平移，进度不变 |

设备端逐条验收步骤见 [docs/ACCEPTANCE.md](docs/ACCEPTANCE.md)。

## 9. 部署与卸载

```sh
# 部署（会自动校验收件）
bash tools/deploy.sh dist/PenPlayer-0.2.2-aarch64.tar.gz

# 卸载（保留配置）
adb shell "sh /userdisk/PenPlayer/uninstall.sh"

# 卸载并删除全部数据
bash tools/deploy.sh --purge
```

应用不修改系统分区，也不改固件的启动脚本，删除 `/userdisk/PenPlayer` 即完全回滚。

## 10. 排查

| 现象 | 处理 |
| --- | --- |
| 启动无画面 | 看 `/userdisk/PenPlayer/penplayer.log`；确认 `QT_QPA_PLATFORM=wayland`、`XDG_RUNTIME_DIR=/var/run`，以及合成器是否允许新表面 |
| `failed to load component` | `QML2_IMPORT_PATH` 没指到 `<应用>/qml/modules`；用 `run.sh` 启动而不是直接跑二进制 |
| 硬解失败 | 插件会自动回退软解；可 `FFPLAYER_HWDEC=0` 强制软解验证 |
| 没有声音 | 检查 `/tmp/audio_wakelocks/` 是否有固件播放器残留锁；退出固件播放器或重启 |
| Cookie 不生效 | 确认服务商要的是 `Cookie` 头且 Referer 正确；B 站需要 `SESSDATA` + `Referer` |
| 字幕不显示 | 字幕文件名需与媒体同名前缀，或从字幕面板手动选；检查 `subtitleErrorString` 对应日志 |

## 11. 许可与第三方

- 本仓库应用层代码：MIT（见 `LICENSE`）
- 解码引擎：`Haikure/ffmpeg-player` 的预编译 QML 插件（v1.0.6，构建时按 sha256 校验下载），版权与许可归其作者
- FFmpeg / libass / OpenSSL 等静态依赖由该插件内嵌
