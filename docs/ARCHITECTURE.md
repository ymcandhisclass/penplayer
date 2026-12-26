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
│   Host：目录浏览 / config.json / 字幕候选 / 拼音候选 / 路径换算 / 屏幕 │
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

### 2.4 拼音输入

设备上没有 fcitx/ibus/rime 任何输入法守护进程，Wayland 客户端也拿不到系统输入上下文，
所以中文输入完全放在应用内（`qml/components/Keyboard.qml` 的拼音页 + `src/pinyin.cpp`）：

```text
点键盘「拼」 → pageMode=2
敲字母     → pinyinInput() 累积 composition（只收 a-z 和 '）
           → host.pinyinCandidates(composition, 40)
               ├─ appendPrefixMatches：二分定位 key 前缀区间，分成
               │    「精确匹配（key == 输入）」和「补全（key 更长）」两档
               └─ appendSegmentations：beam search 把 "woxihuanni" 切成 我/喜欢/你
           → 候选栏按匹配度降序显示，按词去重后最多 40 条
点候选/空格 → commitCandidate(0) 写入 TextInput
按 1~9    → commitCandidate(n-1)
```

**候选排序 = 匹配度降序**（`PinyinDict::candidates`）：

| 档位 | 条件 | 档内排序 | 例子（`hu`） |
| --- | --- | --- | --- |
| 1 精确匹配 | 候选的键整串等于输入 | 词频降序 | 胡、户、湖、虎… |
| 2 前缀补全 | 键以输入开头、还有没打完的字 | 词频降序 | 回答（huida）、会（hui）… |
| 3 整句切分 | 输入被切成多个词 | 切分得分降序 | `woxihuanni` → 我喜欢你 |

没有精确匹配时，前缀补全只占前 3/4 名额，剩下留给整句切分；有精确匹配时三档依次排。
早先的实现把「前缀命中」整档按词频排序，`hu` 的第一候选是「会」、`renmin` 的第一候选是
「人民银行」，精确的「胡 / 人民」被补全词挤到后面——这是已修掉的问题。

词典是仓库里的 `share/pinyin.dict`（68.7 万条 / 19MB），由 `tools/build_pinyin_dict.py`
从 Rime luna_pinyin + 词频语料生成，格式为紧凑二进制：

```text
magic "PNPYDICT" | u32 version=1 | u32 nWords | u32 nSyllables
u32 syllableOffsets[syllables+1] | u32 keyOffsets[words+1] | u32 wordOffsets[words+1]
blob(syllable | key | word) | u16 freqs[words]
```

词条按（全拼键升序，词频降序）排列，所以同键命中天然按词频有序；运行时 `mmap`
整个文件，只有真正被查到的页才会缺页读入，13MB 不会常驻内存。繁体词条在构建期就用
OpenCC 的 `TSCharacters` 折成简体，避免「謝謝」和「谢谢」分成两条。

整句切分的评分是 `freq - segCost - lenCost × 字数`，其中 `segCost`/`lenCost` 由构建脚本
算好后写进文件头部（version 2）。`freq` 已经是 `K·ln(词频)` 的对数刻度，所以
`freq - segCost = K·ln(词频/总词频)` 就是这个词的对数概率；少了 `segCost` 这一项，
把句子切成更多短词反而得分更高，候选栏里会全是「我·系·和·按·你」这类碎片。

### 2.5 词典读音从哪来

三份源数据：Rime `luna_pinyin`（词与字）、[pinyin-data](https://github.com/mozillazg/pinyin-data)
（单字读音的常用度排序）、[phrase-pinyin-data](https://github.com/mozillazg/phrase-pinyin-data)
（多音字词读音），另有 OpenCC 繁简表。

- **单字**：主读音取 pinyin-data 的第一个；附加读音只收 luna 里确实存在的其余读音
  （luna 的单字权重不可靠——「圣」只标了 ku 100%，直接用它拼不出「圣杯」；
  pinyin-data 又会把生僻读音也列出来——「许 hǔ」「活 guō」「英 yāng」，
  这些如果都进词库，`hu` / `yang` 的候选就会被污染）。
- **附加读音的权重**：转成对数刻度之后按 `>> (2×rank)` 衰减（第 2 个 /4、第 3 个 /16）。
  先衰减再取对数会被高频字淹没，高频字的生僻读音照样顶在 65535。
- **词条拼音**：先查 phrase-pinyin-data（银行、重庆、音乐、了解、目的、长大……），
  查不到才用「主读音 + luna 权重 ≥ 1% 的附加读音」按字组合（最多 2 种）。
  权重 ≥ 1% 是为了挡掉「大 dài 0.15%」「强 jiàng 0.01%」这种组出来就是错的键
  （强大 → qiangdai、英语 → yangyu 都是这么来的）。
- **词频**：真实词频（不预先截断）转 `K·ln(freq)` 的 0..65535 刻度，最高 65535 只给
  词频最大的那条，不再出现「大半个词典都是 65535、同分乱序」的情况
  （之前 `shi` 的 是/时/事 同分，谁第一看排序偶然性）。

当前词库：49.4 万条 / 423 音节 / 13.4MB，`segCost=87252`、`lenCost=2555`。
2000 词抽样（2~4 字词，按主读音拼）：**命中 99.0%，前三 88.1%，平均名次 1.88**。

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
 │              + python tools/test_pinyin_dict.py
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
