# 验收清单

分三层：**纯逻辑**（秒级、无需设备）、**QML 交互**（本机或 CI，用真实 Qt 5.15 跑真实 QML）、
**设备实机**（词典笔上逐条操作）。前两层已进 CI，每次 push 自动执行。

## 0. 一键验收（电脑上）

```bash
cd penplayer

# 1) 逻辑单测：缩放/拖动进度/音频禁用/地址与 Cookie/字幕转换
node tests/js/run_tests.mjs
# 期望：✓ 全部通过：115 项断言

# 2) QML 与手势（用 PyQt5 自带的 Qt 5.15 加载真实 qml/main.qml）
pip install PyQt5==5.15.11
python tools/qml_check.py --verbose
# 期望：✓ QML 检查通过：44 项
# 想用仓库里的真实词库（49.4 万条）验证整句候选，加 --real-dict：
python tools/qml_check.py --real-dict
# 期望：✓ QML 检查通过：49 项

# 3) 拼音词典本身（格式、首选词、整句切分）
python tools/test_pinyin_dict.py
# 期望：34 项全绿

# 4) CI（两个 job 全绿 + 产物 sha256）
gh run watch -R ymcandhisclass/penplayer
gh run download -R ymcandhisclass/penplayer --name PenPlayer-aarch64 -D dist
```

`tools/qml_check.py` 实际做了什么（对应验收标准）：

| 检查 | 对应需求 |
| --- | --- |
| 加载 `main.qml`、首页/播放页存在 | 应用可运行 |
| `openLocal` 后进入播放页、引擎收到 `open()` | 本地视频可播 |
| 自动加载并转换字幕（SRT→ASS，`Dialogue:` 出现） | 字幕可用 |
| `QTest.mouseDClick` → `zoomed == true`；再双击 → `false` | 双击放大/还原 |
| 未放大时 `mousePress/mouseMove/mouseRelease` → 引擎收到 `seek()` | 未放大时左右拖动调整进度 |
| 放大后同样拖动 → **没有** 新增 `seek()`，但 `panX` 变化 | 放大后不触发拖动进度 |
| `hasVideo=false` → `audioMode == true`、音频面板可见 | 纯音频模式识别 |
| 音频模式下双击不放大、拖动不 seek | 音频不适用交互被禁用 |
| `openNetwork` 后 `lastHeaders` 含 Cookie / Referer | 网络播放 + 可选 Cookie |
| 键盘拼音页：`nihao` → 候选含多字词、整串 `woxihuanni` → 整句候选 | 一次性打多个字 |
| 候选提交写入输入框、提交后拼音串与候选都清空 | 上屏行为 |
| 拼音页按 `1` 选第 1 个候选；退格只删拼音不删正文 | 键盘交互 |
| `hu` 首选「胡」、`renmin` 首选「人民」、`shi` 首选「是」；`woxihuanni` 出「我喜欢你」 | 候选按匹配度降序（精确 > 补全 > 整句切分） |
| 英语只挂 `yingyu`、银行只挂 `yinhang`、长大挂 `zhangda` | 多音字词读音正确（phrase-pinyin-data） |
| `--real-dict`：真实词库下 `nihao→你好`、`woxihuanni→我喜欢你` 首选正确 | 真实词库质量 |

## 1. 设备实机验收

前置：电脑已装 `adb`，词典笔已连接（`adb devices` 能看到设备）；应用已部署到 `/userdisk/PenPlayer`。

```bash
adb shell "cd /userdisk/PenPlayer && ./run.sh"
adb shell "tail -n 60 /userdisk/PenPlayer/penplayer.log"
```

启动日志应包含（关键字）：

```text
PenPlayer 0.1.0 启动: exe=...
QML 已加载，进入事件循环
```

### 1.1 本地视频

1. 准备素材：`adb push sample.mp4 /userdisk/Music/`
2. 首页「本地」→ `/userdisk/Music` → 点 `sample.mp4`
3. 期望：进入播放页，画面出现；顶部有标题与「硬解」标记（H.264/HEVC 时）
4. 点暂停/播放、`-10`/`+10`、拖进度条；画面与时间同步
5. 日志中不应出现 `error` / `failed`

### 1.2 本地音频

1. `adb push sample.flac /userdisk/Music/`
2. 点该文件
3. 期望：进入**音频模式**（显示曲目信息、频谱装饰），没有黑屏视频区
4. 双击画面：**没有**放大（无变化）
5. 在画面上左右拖动：**不**调整进度
6. 拖动底部进度条 / 点 `-10`/`+10`：可以跳转

### 1.3 字幕

1. 与视频同目录放 `sample.srt`（UTF-8）与 `sample.ass`
2. 播放 `sample.mp4`
3. 期望：自动选中 `sample.ass`（同优先级更高）；若只有 `.srt` 则自动转换后显示
4. 播放页点「字幕」按钮 → 面板列出同目录字幕 → 可切换、可开关、可 `±0.5s` 调延迟

### 1.4 网络播放 + Cookie

```bash
# 直链 / HLS
adb shell "cd /userdisk/PenPlayer && ./run.sh --url 'https://example.com/video.mp4'"
# 带 Cookie / Referer（B 站）
adb shell "cd /userdisk/PenPlayer && ./run.sh \
  --url 'https://www.bilibili.com/video/BVxxxx' \
  --cookie 'SESSDATA=xxx; bili_jct=yyy' \
  --referer 'https://www.bilibili.com/'"
```

期望：

- 状态提示「正在打开…」→ 缓冲百分比与下载速度（KB/s）
- 起播后拖进度条可跳转
- **对照实验**：同 URL 不带 Cookie 时，需要鉴权的地址应失败并在界面显示错误

### 1.5 手势（视频，未放大）

| 步骤 | 期望 |
| --- | --- |
| 双击画面中部 | 画面放大 ×2，顶部提示「已放大 ×2 · 双击还原」，控制层自动隐藏 |
| 放大后左右拖动 | 画面平移，**时间不跳变** |
| 再双击 | 还原到适应窗口，提示消失 |
| 未放大时按住画面从左往右拖过约半屏 | 顶部出现目标时间与 `+xx` 偏移，松手后跳到该时间 |
| 长按画面约 0.5s | 进入 2× 速（提示 `2x`），松手恢复 |
| 单击画面 | 控制层显示/隐藏 |

### 1.6 返回与退出

- 播放页左上角「返回」→ 回到首页，播放器停止（日志出现 `stop`/退出解码）
- 首页「最近」应出现刚才的记录，点它可重播
- `adb shell "cd /userdisk/PenPlayer && ./uninstall.sh"` → 进程结束；`--purge` 删除目录

## 2. CI 期望

| job | 内容 | 期望 |
| --- | --- | --- |
| `Logic & QML checks` | Node 单测 + PyQt5 QML 手势检查 | success |
| `Build aarch64 package` | zig 交叉编译 + 打包 + 上传 | success，artifact 内含 `PenPlayer-0.1.0-aarch64.tar.gz` 与 `.sha256` |

产物校验：

```bash
sha256sum -c PenPlayer-0.1.0-aarch64.tar.gz.sha256
tar -tzf PenPlayer-0.1.0-aarch64.tar.gz | head
```

## 3. 失败排查

| 现象 | 先看什么 |
| --- | --- |
| 启动即退出 | `penplayer.log` 最后 20 行；是不是 `QML 加载失败`（QML2_IMPORT_PATH 不对） |
| 有窗口但黑屏 | 是否 `loading` 一直不退（网络/文件不可读）；先试本地文件 |
| 没有声音 | `/tmp/audio_wakelocks/` 是否被固件播放器占用；`ls /dev/snd` |
| 双击不放大 | 是否在音频模式；是否 `errorString` 非空；日志是否有 `open` 失败 |
| 拖动不 seek | 时长是否已知（`duration > 0`）；是否处于放大状态 |
| 硬解异常 | `FFPLAYER_HWDEC=0 ./run.sh …` 强制软解对照 |
