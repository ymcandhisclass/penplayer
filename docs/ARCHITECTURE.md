# 架构与实现说明

## 1. 分层

```text
┌────────────────────────────────────────────────────────────┐
│ Qt Quick 应用层（qml/）                                     │
│   main.qml          路由 / 配置 / 全局提示                  │
│   pages/HomePage    本地浏览、网络地址+Cookie、最近播放      │
│   pages/PlayerPage  视频+手势+控制层 / 音频模式 / 字幕面板   │
│   components/       自绘 Icon(Canvas)、SeekBar、Keyboard…   │
│   js/               纯 JS 逻辑（可在 Node 单测）             │
├────────────────────────────────────────────────────────────┤
│ C++ 宿主（src/）   penplayer 可执行文件                     │
│   QGuiApplication + QQmlApplicationEngine                  │
│   Host：目录浏览 / config.json / 字幕候选 / 路径换算 / 屏幕 │
├────────────────────────────────────────────────────────────┤
│ 解码引擎：FFmpegPlayer QML 插件（预编译，aarch64）          │
│   FFmpeg 3.4.8(+补丁) / libass / ALSA / Rockchip MPP / DRM  │
│   VideoPlayer：demux→(MPP)decode→YUV/DRM-PRIME 纹理渲染     │
│               音视频时钟、缓冲、seek、变速、字幕图层         │
└────────────────────────────────────────────────────────────┘
```

宿主程序只有约 300KB；插件约 13MB（静态链接 FFmpeg/libass/OpenSSL，符号被
`--version-script` 隐藏，不与固件里的旧 FFmpeg 冲突）。运行时使用**固件自带 Qt 5.15**，
不额外打包 Qt。

## 2. 数据流

### 2.1 打开本地文件

```text
HomePage 点文件
  → main.openLocal(path, title)
    → PlayerPage.openMedia({url: "file://"+path, local:true, path})
      → VideoPlayer.open(url, "", headers)          // 引擎异步打开
        → 引擎加载出 duration / hasVideo / 轨道信息
          → PlayerPage 自动加载字幕（host.findSubtitles + js/subtitle.js）
```

### 2.2 打开网络媒体

```text
HomePage 网络页输入 URL / Cookie / Referer
  → js/net.js normalizeUrl + buildHeaders
    → main.openNetwork(...)
      → PlayerPage.openMedia({url, cookie, referer, userAgent, local:false})
        → VideoPlayer.open(url, "", {Cookie, Referer, User-Agent})
```

Cookie 以请求头形式注入，等价于 mpv 的 `--http-header-fields="Cookie: ..."`；
`--cookie @file` 支持 Netscape cookie 文件（解析 7 字段行拼成同一条 Cookie 头）。

### 2.3 字幕

```text
srt/vtt → host.readTextFile (UTF-8，带 GB18030 回退)
        → js/subtitle.js prepare() → 生成 ASS 文本（含 PlayRes 800×254、字体、样式）
        → VideoPlayer.setSubtitleText(ass, "ass")
ass/ssa/lrc → VideoPlayer.subtitleSource = "file://..."
```

字幕渲染由 libass 在插件内部完成，所以缩放/平移时字幕跟随视频变换（插件按 QML 变换同步图层）。

## 3. 手势状态机（qml/pages/PlayerPage.qml + qml/js/interaction.js）

| 状态 | 进入条件 | 单击 | 双击 | 左右拖动 | 长按 |
| --- | --- | --- | --- | --- | --- |
| `idle`（未放大） | `zoomed=false`，有视频轨 | 切换控制层 | 放大到 ×2 | 调整进度（预览→松手 seek） | 临时 2× 速 |
| `zoomed`（放大） | 双击或点缩放按钮 | 切换控制层 | 还原 | **平移画面**（不 seek） | — |
| `audio`（纯音频） | `hasVideo == false` | — | 忽略（不放大） | 忽略（不 seek） | — |

判定细节：

- 拖动必须超过 `DRAG_THRESHOLD=14px` 才成立；`classifyDrag` 用 `|dx| > |dy|*1.25` 判横向，否则算纵向（纵向只用于显隐控制层）。
- 可拖动进度的前置条件集中在 `interaction.canDragSeek()`：未放大、非音频、时长已知、播放/暂停中、非缓冲等待。
- 进度换算：`dragSeekTarget(startPos, dx, width, duration, span)`，默认拖满全宽 = 60s，且不超过时长的一半（短片不会一拖到底）；结果夹紧到 `[0, duration]`。
- 放大用 `scale = 2^level` + `clip` + `Translate` 平移，平移量由 `clampPan` 夹在画面边缘内。
- 双击与单击的冲突：单击延迟 280ms 定时器处理，`onDoubleClicked` 先停掉定时器。
- 所有上述函数的单测在 `tests/js/run_tests.mjs`，QML 级别的模拟在 `tools/qml_check.py`（QTest 发真实鼠标事件）。

## 4. 纯音频模式

`audioMode = loaded && !VideoPlayer.hasVideo`。加载完成后若没有视频轨：

- 画面区隐藏，显示音频面板（曲目信息、装饰频谱、进度条、播放/暂停、±10s、倍速、返回）
- 双击缩放与画面拖动进度被禁用（`canZoom` / `canDragSeek` 都返回 false）
- 进度条拖动、按钮跳转、返回等仍然可用（对音频适用）

## 5. 配置与日志

- 数据目录：`--data-dir` > `PENPLAYER_DATA_DIR` > `/userdisk/PenPlayer`（可写时）> 系统 AppData 目录
- `config.json`：`recent[]`（最近 24 条）、`lastDir`、`cookie`、`referer`、`userAgent`、`lastUrl`、`seekSpan`、`speed`、字幕相关
- `penplayer.log`：启动参数、QML 警告/错误、播放器错误（超过 2MB 自动清空重写）
- 退出时保存配置；播放页返回首页会 `player.stop()` 释放解码与 ALSA

## 6. 构建与交付

```text
CI (ubuntu-24.04)
 ├─ quality job: node tests/js/run_tests.mjs + python tools/qml_check.py
 └─ build job:
      下载 aarch64 Qt 5.15.2 SDK → 编译 host qmake
      下载 FFmpegPlayer.zip (v1.0.6, sha256 校验)
      xmake f --toolchain=zigcc --cross=aarch64-linux-gnu.2.27 --qt=$QT_ROOT
      xmake → build/linux/arm64-v8a/release/penplayer
      readelf 校验 AArch64
      tools/package.sh → PenPlayer-<ver>-aarch64.tar.gz (+sha256)
```

设备发布包结构：

```text
PenPlayer/
├── bin/penplayer             宿主程序（aarch64）
├── qml/                      main.qml / pages / components / js
│   └── modules/FFmpegPlayer/ libffmpegplayerplugin.so + qmldir
├── run.sh                    设备启动脚本（设置 Wayland/Qt 环境）
├── install.sh / uninstall.sh
├── docs/                     README、支持范围、验收清单
└── VERSION
```

## 7. 关键设计决策

| 决策 | 备选 | 理由 |
| --- | --- | --- |
| 复用 FFmpegPlayer 插件 | 打包 mpv；自己写 FFmpeg+MPP | 硬解/零拷贝/时钟/缓冲/ASS 已被验证；应用层聚焦 UI 与交互 |
| 不打包 Qt | 自带 Qt 运行库 | 固件 Qt 5.15 与被依赖插件同源，省 30MB+，也避免双 Qt 冲突 |
| QML 走文件而不是 qrc | 编进二进制 | 设备上可直接改 QML 调试；也方便排障时替换单个页面 |
| 不引入 Qt Quick Controls | 手写控件 | 固件 Qt 未必带 Controls 模块；250px 高度需要极紧凑布局 |
| 逻辑放 JS 纯函数 | 写进 QML 绑定 | 可在 Node 里 115 条断言快速回归；QML 只做绑定与绘制 |
| 字幕做格式转换 | 只支持 ASS/LRC | SRT/VTT 是最常见的下行字幕，转 ASS 后由 libass 统一渲染 |
| 发布包用 tar.gz + sha256 | 直接推二进制 | 设备端无包管理器；sha256 便于校验完整性 |
