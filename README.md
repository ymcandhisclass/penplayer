# PenPlayer

面向有道词典笔（Rockchip RK3326 / aarch64 / Wayland）的现代化播放器，目标是替代设备上的 mpv 方案：

- 本地音视频、网络音视频（含 Cookie / Referer）、字幕（ASS/SSA/SRT/VTT/LRC）、
- 双击画面放大/还原、未放大时左右拖动调整进度、放大后不触发进度拖动、
- 纯音频模式自动禁用不适用交互。

解码引擎使用 FFmpegPlayer QML 插件（FFmpeg 3.4.8 + Rockchip MPP 硬解），
本仓库提供完整应用层（Qt Quick UI）、C++ 宿主、构建/部署/验收工具链。

> 文档正在随首次构建补齐，完整说明见提交后的 README。
