# mpv 兼容层：让「会调用 mpv 的软件」直接调用 PenPlayer

PenPlayer 提供两个兼容入口，目标是让现有 `mpv` 调用方**不改代码**就能用：

1. **命令行**：`<应用>/bin/mpv`（包装脚本），参数与 mpv 基本一致
2. **JSON IPC**：`--input-ipc-server=<路径>`（Unix socket；本实现额外支持 `tcp://host:port`）

不支持的部分（Lua 脚本、`--wid` 嵌入、截图命令等）会在日志里告警并忽略，不会让调用方卡死。

---

## 1. 命令行

```sh
# 设备上（把 bin 目录加进 PATH，或直接用绝对路径）
export PATH=/userdisk/PenPlayer/bin:$PATH

mpv /userdisk/Music/a.mp4
mpv --start=50% --pause /userdisk/Music/a.mp4
mpv --no-video /userdisk/Music/a.flac
mpv --http-header-fields="Cookie: SESSDATA=xxx,Referer: https://www.bilibili.com/" "https://example.com/a.m3u8"
mpv --input-ipc-server=/userdisk/mpv.sock --idle
mpv --input-ipc-server=tcp://0.0.0.0:6600 --idle        # PenPlayer 扩展，方便跨机调试
mpv --version
```

### 1.1 支持的选项

| 选项 | 行为 |
| --- | --- |
| 位置参数（多个） | 播放列表，按顺序播放 |
| `--start=<秒/时:分:秒/百分比/±相对>` | 起播位置（百分比在 duration 出来后换算） |
| `--end=<时间>` | 到点停止（暂未实现，接受参数） |
| `--speed=<x>` | 播放速度 |
| `--pause` / `--no-pause` | 起播即暂停 |
| `--loop=<N/yes/inf>`、`--loop-file`、`--loop-playlist` | 循环（单文件/列表） |
| `--no-video` / `--vid=no` / `--vo=null` | 强制音频模式（不显示视频层） |
| `--no-audio` / `--aid=no` | 接受参数（当前引擎无静音开关，音频照常输出，日志告警） |
| `--volume=<0-100>`、`--mute` | 只维护状态值（设备音量由固件控制，无实际增益） |
| `--sub-file=<路径>` | 外挂字幕（ASS/SSA/LRC 原生，SRT/VTT 自动转 ASS） |
| `--http-header-fields="Cookie: a=b,Referer: ...,User-Agent: ..."` | 请求头（支持多次/换行） |
| `--referrer=<url>` / `--referer=<url>` | Referer |
| `--user-agent=<ua>` | User-Agent |
| `--input-ipc-server=<路径或 tcp://host:port>` | 开启 JSON IPC |
| `--idle` / `--keep-open` | 播放结束不退出 / 停在最后一帧 |
| `--title=<文本>` | 窗口标题（设备上显示在顶栏） |
| `--log-file=<路径>` | 兼容层日志 |
| `--fullscreen`、`--fs`、`--no-border`、`--terminal`、`--quiet`、`--really-quiet`、`--msg-level`、`--config`、`--input-conf`、`--hwdec`、`--cache`、`--demuxer-max-bytes` 等 | 接受并忽略（设备本来就是全屏 Wayland） |
| `--version` | 输出 `mpv <版本> (PenPlayer mpv-compat)` |

不支持的选项会以 `mpv-compat: 忽略不支持的选项 --xxx` 写入日志，播放继续。
未列出的选项同样被忽略（宽松模式，优先保证调用方不被卡住）。

### 1.2 退出行为

- 播放到结尾且没有 `--loop/--idle/--keep-open` → 退出码 0（与 mpv 默认一致）
- 播放失败 → `end-file` 事件 `reason=error`，退出码 0（IPC 客户端可通过事件判断）
- 参数错误（没有任何输入且没有 `--idle`）→ 退出码 2

---

## 2. JSON IPC

开启：

```sh
mpv --input-ipc-server=/userdisk/mpv.sock --idle
# 跨机（PenPlayer 扩展）：
mpv --input-ipc-server=tcp://0.0.0.0:6600 --idle
```

协议与 mpv 相同：一行一个 JSON 对象，客户端发 `{"command":[...],"request_id":N}`，
服务端回 `{"request_id":N,"error":"success"|"...","data":...}`，事件是 `{"event":"...", ...}`。

### 2.1 命令

| 命令 | 说明 |
| --- | --- |
| `loadfile <url> [replace\|append\|append-play] [options]` | 加载文件/URL；`options` 支持 `http-header-fields`、`start` |
| `loadlist <文件> [replace\|append]` | 从文本文件加载播放列表（一行一个地址） |
| `playlist-next` / `playlist-prev` / `playlist-play-index <i>` | 列表切换 |
| `playlist-clear` / `playlist-remove <i>` | 列表编辑 |
| `seek <目标> [absolute\|relative\|percent-absolute\|percent-relative]` | 跳转 |
| `get_property <名>` / `set_property <名> <值>` | 属性读写 |
| `observe_property <id> <名>` / `unobserve_property <id>` | 属性观察（会先推一次当前值） |
| `cycle <名> [up\|down]` | `pause` / `mute` 切换 |
| `stop` | 停止当前文件 |
| `quit [退出码]` | 退出（先回 reply，再发 `shutdown` 事件） |
| `keypress` / `mouse` | 接受但无效果（返回 success） |

### 2.2 属性

`pause`、`volume`、`mute`、`speed`、`time-pos`、`duration`、`media-title`、`path`、
`filename`、`playlist-pos`、`playlist-count`、`idle-active`、`eof-reached`、
`core-idle`、`paused-for-cache`、`width`、`height`、`video-params/w`、`video-params/h`、
`sub-delay`、`sub-visibility`。

可写属性：`pause`、`time-pos`（跳转）、`speed`、`volume`（仅状态）、`mute`（仅状态）、
`sub-delay`、`sub-visibility`、`playlist-pos`、`media-title`。

### 2.3 事件

`start-file`、`file-loaded`、`playback-restart`、`end-file`（`reason`：`eof`/`error`/`stop`/`quit`）、
`property-change`、`idle`、`shutdown`。

### 2.4 客户端示例

Python（仓库内带现成客户端，可当模块用）：

```bash
python tools/mpv_ipc_client.py --socket /userdisk/mpv.sock command get_property duration
python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 command loadfile /userdisk/Music/a.mp4
python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 observe time-pos 1
```

```python
from mpv_ipc_client import MpvIpc
mpv = MpvIpc(socket_path="/userdisk/mpv.sock")   # 或 tcp=("192.168.1.82", 6600)
print(mpv.get_property("duration"))
mpv.observe("time-pos", 1)
mpv.command("loadfile", "/userdisk/Music/a.mp4")
for event in mpv.events():
    print(event)          # {"event":"property-change","id":1,"name":"time-pos","data":12.3}
    if event.get("event") == "end-file":
        break
mpv.command("quit")
```

Node（用 `net` 直接发一行 JSON）：

```js
const net = require("net");
const sock = net.connect("/userdisk/mpv.sock");
sock.write(JSON.stringify({command: ["loadfile", "/userdisk/Music/a.mp4"], request_id: 1}) + "\n");
sock.on("data", (d) => process.stdout.write(d));
```

任意语言只要「连上 socket + 一行 JSON」即可，和 mpv 的客户端库（`python-mpv`、`node-mpv` 等）行为一致。

---

## 3. 和真 mpv 的差异（重要）

| 能力 | PenPlayer | 说明 |
| --- | --- | --- |
| 解码/渲染 | FFmpeg + MPP 硬解 | 格式面见 `docs/FORMATS.md`（AV1/ProRes 不支持） |
| `--wid` 嵌入到别的窗口 | ❌ | 设备上永远独占全屏；不支持嵌入宿主窗口 |
| Lua 脚本 / `--script` | ❌ | 脚本选项告警后忽略 |
| `screenshot` 类命令 | ❌ | 返回 success 但不产生文件（可用 `--screenshot` 自抓） |
| 内嵌字幕轨 | ❌ | 只支持外挂字幕（同 mpv 的 `--sub-file` 用法） |
| 音视频轨切换（`aid`/`vid`/`alang`） | ❌ | 只播默认轨 |
| `--volume` / `--mute` | 仅状态 | 设备音量走固件，不由播放器控制 |
| `--ytdl` | ❌ | 直链/m3u8/mpd/rtmp 自解，YouTube 类需要先取直链 |
| 多实例 | 受限 | 同一时间建议只跑一个实例（Wayland 单全屏 + ALSA 独占） |

---

## 4. 设备上怎么给别的软件用

```sh
# 1) 安装/升级后确认两个入口
ls -l /userdisk/PenPlayer/bin/mpv /userdisk/PenPlayer/bin/penplayer

# 2) 加到 PATH（写进你自己的启动脚本；固件启动脚本只读，不要改）
export PATH=/userdisk/PenPlayer/bin:$PATH

# 3) 其他程序里把 mpv 的路径改指向它，或直接调用 `mpv`（若 PATH 生效）
```

如果调用方写死了 `/usr/bin/mpv`，可以做一个软链接（根分区只读，需 remount）：

```sh
mount -o remount,rw / && ln -sf /userdisk/PenPlayer/bin/mpv /usr/bin/mpv && sync && mount -o remount,ro /
```

（注意：写 `/usr` 属于系统分区改动，固件升级会覆盖；更推荐设置 PATH 或改调用方配置。）

---

## 4.1 词典笔固件的「播放器」入口（听力练习等模块）

词典笔固件的部分模块（例如**听力练习**里"打开文件"）不是直接调用 `mpv`，而是执行
`/userdisk/VideoPlayer` 这个约定入口。历史版本里它是 mpv_pen 的包装脚本，指向
`/userdisk/mpv/bin/mpv`；如果那套 mpv 不在，就会出现「已切换为 mpv 播放」但**没有窗口**。

安装包自带 `VideoPlayer` 脚本，`tools/deploy.sh` 会自动安装（旧文件备份为
`/userdisk/VideoPlayer.pre-penplayer`），内容：

```sh
#!/bin/sh
PLAYER=/userdisk/PenPlayer/bin/mpv
mkdir -p /tmp/audio_wakelocks
echo "$$" > /tmp/audio_wakelocks/VideoPlayer.lock
echo "$(date '+%F %T') $0 $*" >> /userdisk/PenPlayer/invocations.log
exec "$PLAYER" "$@"
```

同时会建一个兼容软链 `/userdisk/mpv/bin/mpv -> /userdisk/PenPlayer/bin/mpv`，
这样按老 mpv 目录写死的调用方也能工作。

每次被调用都会记录到 `/userdisk/PenPlayer/invocations.log`（含完整参数），
排查"没弹窗"时先看这个文件：

```sh
tail -n 20 /userdisk/PenPlayer/invocations.log
```

恢复原状：

```sh
adb shell "cp -f /userdisk/VideoPlayer.pre-penplayer /userdisk/VideoPlayer"
```

---

## 5. 自测

```bash
# 版本
/userdisk/PenPlayer/bin/mpv --version

# 直接播
/userdisk/PenPlayer/bin/mpv /userdisk/Music/small_720p.mp4

# IPC（设备上或跨机）
/userdisk/PenPlayer/bin/mpv --input-ipc-server=tcp://0.0.0.0:6600 --idle &
python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 command loadfile /userdisk/Music/small_720p.mp4
python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 command get_property duration
python tools/mpv_ipc_client.py --tcp 192.168.1.82:6600 command quit
```

自动化验收脚本：`tools/mpv_compat_test.py`（CI 的 x86 任务也会跑）。
