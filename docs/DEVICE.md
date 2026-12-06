# 设备部署与运维（词典笔 / aarch64）

## 1. 目标设备

| 项 | 值 |
| --- | --- |
| 芯片 | Rockchip RK3326（aarch64，glibc 2.27） |
| 屏幕 | 800×254 触控，Wayland（`xdg-shell-v6`） |
| 图形 | Mali-G31 + 系统 `libmali` |
| 视频硬解 | 系统 `librockchip_mpp.so.1` / `libdrm.so.2`（与 4.4 内核配套，**不可替换**） |
| 音频 | ALSA（rk817 codec） |
| Qt | 固件自带 Qt 5.15（`/userdisk/Qtlib`） |
| 应用目录 | `/userdisk/PenPlayer`（可写、重启保留） |
| 系统分区 | `/`、`/oem` 只读；本应用**不需要**改系统分区 |

## 2. 部署

```bash
# 电脑上（adb 已连上设备）
bash tools/deploy.sh dist/PenPlayer-0.1.0-aarch64.tar.gz
```

`deploy.sh` 做的事情：

1. `adb push` 发布包到 `/userdisk/.penplayer-install/`
2. 解包到 `/userdisk/PenPlayer`（覆盖旧版本，配置 `config.json` 与日志保留在同一目录，升级时会被一起覆盖；
   如需保留配置，先 `adb pull /userdisk/PenPlayer/config.json`）
3. `chmod +x`、运行设备端 `install.sh` 做文件完整性校验

手动部署（等价）：

```bash
adb push PenPlayer-0.1.0-aarch64.tar.gz /userdisk/
adb shell "cd /userdisk && tar -xzf PenPlayer-0.1.0-aarch64.tar.gz && mv PenPlayer /userdisk/PenPlayer"
adb shell "sh /userdisk/PenPlayer/install.sh"
```

## 3. 启动

```sh
/userdisk/PenPlayer/run.sh                         # 首页
/userdisk/PenPlayer/run.sh /userdisk/Music/a.mp4   # 直接播放
/userdisk/PenPlayer/run.sh --url "https://..." --cookie "SESSDATA=..." --referer "https://www.bilibili.com/"
```

`run.sh` 设置的环境（设备必需）：

```sh
QT_QPA_PLATFORM=wayland
QT_WAYLAND_SHELL_INTEGRATION=xdg-shell-v6
XDG_RUNTIME_DIR=/var/run
LD_LIBRARY_PATH=/userdisk/Qtlib
QML2_IMPORT_PATH=<应用>/qml/modules
ALSA_CONFIG_PATH=/usr/share/alsa/alsa.conf
```

### 3.1 如果画面没有出现

设备固件的 Wayland 合成器通常只显示一个全屏表面。如果本应用启动后没有画面：

```sh
# 1) 看合成器与现有客户端
adb shell "ps | grep -Ei 'wayland|weston|compositor|guardian'"

# 2) 停掉固件的词典应用（守护脚本会自动拉起它，先停守护）
adb shell "killall guardian_run 2>/dev/null; killall YoudaoDictPen 2>/dev/null"

# 3) 再启动本应用
adb shell "cd /userdisk/PenPlayer && ./run.sh"

# 4) 想回到固件界面：重启即可
adb shell reboot
```

本应用**不修改**固件启动脚本，所以重启一定回滚到原状态。

## 4. 卸载

```sh
# 只结束进程，保留应用与配置
adb shell "sh /userdisk/PenPlayer/uninstall.sh"

# 结束进程 + 删除 /userdisk/PenPlayer（应用、配置、日志一起删）
adb shell "sh /userdisk/PenPlayer/uninstall.sh --purge"
# 或电脑侧：
bash tools/deploy.sh --purge
```

系统分区没有任何改动，卸载即完全回滚。

## 5. 升级

```bash
# 1) 备份配置（可选）
adb pull /userdisk/PenPlayer/config.json ./config.backup.json

# 2) 覆盖安装
bash tools/deploy.sh dist/PenPlayer-<newver>-aarch64.tar.gz

# 3) 还原配置（可选）
adb push ./config.backup.json /userdisk/PenPlayer/config.json
```

## 6. 排障命令包

```sh
# 日志
adb shell "tail -n 100 /userdisk/PenPlayer/penplayer.log"
adb shell "grep -Ei 'error|fail|warn' /userdisk/PenPlayer/penplayer.log | tail -n 40"

# 进程与库
adb shell "cat /proc/\$(pidof penplayer)/maps | grep -Ei 'ffmpegplayer|Qt5Quick|mpp' | head"
adb shell "cat /proc/\$(pidof penplayer)/status | grep -E 'State|Threads'"

# 线程栈（卡住时）
adb shell "cat /proc/\$(pidof penplayer)/task/*/stack 2>/dev/null | head -n 40"

# 音频占用
adb shell "ls -l /tmp/audio_wakelocks/ 2>/dev/null"

# 强制软解 / 关闭 GL 路径
adb shell "cd /userdisk/PenPlayer && FFPLAYER_HWDEC=0 ./run.sh"
adb shell "cd /userdisk/PenPlayer && FFPLAYER_GL=0 ./run.sh"
```

## 7. 退出码与常见错误

| 退出码 | 含义 | 处理 |
| --- | --- | --- |
| 2 | QML 加载失败 | `QML2_IMPORT_PATH` 是否指向 `<应用>/qml/modules`；`qml/modules/FFmpegPlayer/` 是否存在 |
| 3 | 找不到 QML 目录 | `run.sh` 的 `--qml` 参数是否指向应用内 `qml/` |

界面上的 `errorString`（播放失败提示）会同时写入日志，常见原因：地址 403/404、
Cookie 缺失、格式不在支持范围（见 `docs/FORMATS.md`）、证书校验失败（系统时间不对）。

## 8. 给 AI 代理的速查

```text
应用根：/userdisk/PenPlayer
启动：  /userdisk/PenPlayer/run.sh [媒体路径 | --url ... --cookie ... --referer ...]
日志：  /userdisk/PenPlayer/penplayer.log
配置：  /userdisk/PenPlayer/config.json
卸载：  sh /userdisk/PenPlayer/uninstall.sh [--purge]
回滚：  重启设备（不依赖任何系统分区改动）即可回到固件原状态
部署：  电脑端 bash tools/deploy.sh <tar.gz>
mpv 兼容：/userdisk/PenPlayer/bin/mpv <选项> <文件>  （详见 docs/MPV-COMPAT.md）
IPC：   bin/mpv --input-ipc-server=/userdisk/mpv.sock --idle
固件入口：/userdisk/VideoPlayer（听力练习等调用它；参数记录在 invocations.log）
```

验收顺序建议：`install.sh` 校验 → `run.sh` 启动 → 日志出现「QML 已加载」→
本地视频 → 音频模式 → 字幕 → 网络带 Cookie → 双击缩放/拖动进度 → `uninstall.sh`。
