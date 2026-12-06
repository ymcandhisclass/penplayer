# 支持范围（编解码 / 容器 / 协议 / 字幕）

PenPlayer 本身不做解码，格式能力由内嵌的 FFmpegPlayer 插件决定。该插件的 FFmpeg 用
`--disable-everything` 精确裁剪（为减小体积、避免全量 FFmpeg 的符号冲突），
所以下表就是这个播放器的**真实**格式面，而不是「FFmpeg 理论上能做什么」。

## 容器

| 容器 | 扩展名 | 支持 |
| --- | --- | --- |
| MP4 / MOV | `.mp4 .m4v .mov .3gp .3g2` | ✅ |
| Matroska / WebM | `.mkv .mka .webm` | ✅ |
| FLV | `.flv .f4v` | ✅ |
| MPEG-TS | `.ts .m2ts .mts` | ✅ |
| MPEG-PS | `.mpg .mpeg .vob .mpe .m1v .m2v` | ✅ |
| AVI | `.avi` | ✅ |
| ASF / WMV | `.asf .wmv` | 视频可播，**WMA 音频不支持**（无 wmav1/wmav2 解码器） |
| RealMedia | `.rm .rmvb` | ✅（RV40） |
| HLS | `.m3u8` | ✅ 点播（无直播/回看） |
| DASH | `.mpd` | ✅ 点播 |
| 原始流 | `.h264 .264 .hevc .265` | ✅ |
| MJPEG / 图片序列 | `.mjpeg .jpg` 序列 | ✅（仅 JPEG，PNG 未编入） |
| MP3 / OGG / WAV / AAC(ADTS) / FLAC | 同名扩展名 | ✅ |
| AV1 / ProRes / DNxHD / H.266 / APE / DSD | — | ❌ 未编入解码器 |

## 视频编码

| 编码 | 解码 | 硬解（RK3326 MPP） |
| --- | --- | --- |
| H.264 / AVC | ✅ | ✅ `h264_rkmpp`，失败自动回退软解 |
| H.265 / HEVC | ✅ | ✅ `hevc_rkmpp`，失败自动回退软解 |
| VP8 | ✅ | ✅ `vp8_rkmpp` |
| VP9 | ✅ | 软解 |
| MPEG-1 / MPEG-2 | ✅ | 软解 |
| MPEG-4 Part 2 (DivX/Xvid) | ✅ | 软解 |
| VC-1 | ✅ | 软解 |
| WMV3 | ✅ | 软解 |
| RV40 | ✅ | 软解 |
| MJPEG | ✅ | 软解 |

高码率 4K 超出 RK3326 能力；**1080p H.264/HEVC 是稳妥范围**。
`FFPLAYER_HWDEC=0` 可强制软解，`FFPLAYER_GL=0` 可强制 CPU 转 RGBA（排障用）。

## 音频编码

AAC、MP3、Opus、FLAC、Vorbis、AC-3、E-AC-3、DTS ✅
WMA（wmav1/2）、AMR、Speex、APE、TAK ❌

音频固定走 ALSA（设备 rk817 codec），输出 48kHz/立体声，插件内部做重采样。

## 网络与请求头

| 能力 | 说明 |
| --- | --- |
| HTTP / HTTPS | ✅，HTTPS 默认校验证书链与主机名（`SSL_CERT_FILE` / `SSL_CERT_DIR` 可覆盖 CA） |
| HLS / DASH | ✅，点播；AES-HLS 分片由 `crypto` 协议支持 |
| RTMP / RTMPS / RTSP / RTP / UDP | ✅（对端需可用） |
| Cookie | ✅ 作为 `Cookie` 请求头注入（`--cookie` 或应用内输入，支持 Netscape cookie 文件） |
| Referer / Origin / User-Agent | ✅ 同上 |
| 断线重连 / 磁盘缓存 | ❌ 不做（内存缓冲默认前向 30MiB、后向 15MiB） |
| 直播 | ❌ 仅点播流 |

## 字幕

| 格式 | 支持方式 |
| --- | --- |
| `.ass` / `.ssa` | libass 原生渲染（特效、定位、样式生效） |
| `.lrc` | 引擎内置歌词解析（整行，支持一行多时间戳、双语合并、offset） |
| `.srt` | 应用读取后转成 ASS 文本，交给 libass（保留换行、基础斜体标签被清理） |
| `.vtt` | 同上（忽略 cue 设置里的对齐参数） |
| 内嵌字幕轨 | ❌ 插件不解复用容器内字幕流 |
| 网络字幕 | ❌ 需先下载到本地同目录 |
| 字体 | 默认 `/usr/lib/fonts/NotoSansSC-Regular.otf`，可用 `<应用>/fonts/` 或配置项覆盖 |

自动加载规则：与媒体同名前缀的候选里按优先级 `ass > ssa > lrc > srt > vtt` 选一个；
没有同名时，只有一个字幕候选才会自动用；否则在播放页「字幕」面板手动挑。
