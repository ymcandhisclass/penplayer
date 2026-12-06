import QtQuick 2.15
import FFmpegPlayer 1.0
import "../components"
import "../js/theme.js" as Theme
import "../js/interaction.js" as Ix
import "../js/net.js" as Net
import "../js/subtitle.js" as Sub

// 播放页：视频（双击放大 / 未放大拖动进度 / 放大后平移）与纯音频（禁用不适用交互）
Item {
    id: page
    property QtObject host
    property var config: ({})
    property var media: ({ url: "", audioUrl: "", cookie: "", referer: "", userAgent: "", title: "", local: true, path: "" })

    property bool zoomed: false
    property real zoomLevel: 0
    property real panX: 0
    property real panY: 0
    property bool osdVisible: true
    property bool subSheetOpen: false
    property var subCandidates: []
    property string subTitle: ""
    property real seekPreview: -1
    property string zoomHint: ""
    property string statusHint: ""
    property string errorText: ""
    property QtObject mpvBridge: null       // C++ mpv 兼容桥（没有就是普通模式）
    property bool mpvReported: false        // 本轮打开是否已向 IPC 报过 file-loaded

    signal backRequested()
    signal toast(string text)

    readonly property var engine: playerItem
    readonly property bool loaded: playerItem.playbackState === VideoPlayer.PlayingState ||
                                   playerItem.playbackState === VideoPlayer.PausedState
    readonly property bool playing: playerItem.playbackState === VideoPlayer.PlayingState
    readonly property bool audioMode: (mpvBridge && mpvBridge.mpvMode && mpvBridge.forceAudioOnly) ||
                                      (loaded && !playerItem.hasVideo)
    readonly property bool mpvMode: mpvBridge !== null && mpvBridge.mpvMode
    readonly property real duration: playerItem.duration > 0 ? playerItem.duration : 0
    readonly property real positionNow: seekPreview >= 0 ? seekPreview : playerItem.position
    readonly property real seekSpan: config && config.seekSpan ? Ix.normalizedSeekSpan(config.seekSpan) : 60

    function defaultSubFont() {
        if (config && config.subtitleFont && config.subtitleFont.length > 0)
            return config.subtitleFont;
        return host && host.defaultSubtitleFont ? host.defaultSubtitleFont : "";
    }

    function stop() {
        cancelGesture();
        zoomed = false;
        zoomLevel = 0;
        panX = 0;
        panY = 0;
        seekPreview = -1;
        subCandidates = [];
        subTitle = "";
        errorText = "";
        playerItem.subtitlesEnabled = true;
        playerItem.clearSubtitles();
        playerItem.stop();
    }

    function openMedia(m) {
        media = m;
        zoomed = false;
        zoomLevel = 0;
        panX = 0;
        panY = 0;
        seekPreview = -1;
        subSheetOpen = false;
        errorText = "";
        osdVisible = true;
        subCandidates = [];
        subTitle = "";
        subtitleLoaded = false;
        mpvReported = false;
        stallSeconds = 0;
        lastStallPos = -1;

        var headers = {};
        if (m.headers && typeof m.headers === "object") {
            for (var key in m.headers) {
                if (m.headers[key] !== undefined && m.headers[key] !== null)
                    headers[key] = m.headers[key];
            }
        } else {
            if (m.cookie && m.cookie.length > 0) headers["Cookie"] = m.cookie;
            if (m.referer && m.referer.length > 0) headers["Referer"] = m.referer;
            if (m.userAgent && m.userAgent.length > 0) headers["User-Agent"] = m.userAgent;
        }
        if (!headers["User-Agent"])
            headers["User-Agent"] = Net.buildHeaders({}).headers["User-Agent"];

        var audioUrl = m.audioUrl ? m.audioUrl : "";
        // 设备可用内存经常不到 20MB：缩小缓存；网络首播不必等 30 秒缓冲
        playerItem.cacheForwardBytes = 12 * 1024 * 1024;
        playerItem.cacheBackwardBytes = 6 * 1024 * 1024;
        playerItem.networkBufferSeconds = 8;
        var font = defaultSubFont();
        playerItem.subtitleFontFile = font.length > 0 ? "file://" + font : "";
        playerItem.subtitleFontScale = (config && config.subtitleScale) ? config.subtitleScale : 1.0;
        playerItem.subtitleDelay = (config && config.subtitleDelay) ? config.subtitleDelay : 0;
        playerItem.open(m.url, audioUrl, headers);
        restartOsdTimer();
    }

    function tryReportMpvLoaded() {
        if (!mpvBridge || page.mpvReported)
            return;
        if (!page.loaded)
            return;
        page.mpvReported = true;
        page.reportMpvLoaded();
    }

    // 向 mpv 兼容层汇报本轮媒体信息，并应用 --start/--pause/--sub-file
    function reportMpvLoaded() {
        if (!mpvBridge)
            return;
        var info = ({
            duration: playerItem.duration,
            width: playerItem.videoWidth,
            height: playerItem.videoHeight,
            hasVideo: playerItem.hasVideo,
            title: page.media.title ? page.media.title : ""
        });
        mpvBridge.notifyFileLoaded(info);
        var spec = mpvBridge.takeStartSpec();
        if (spec.valid) {
            var target = spec.percent ? playerItem.duration * spec.value / 100.0 : spec.value;
            if (target > 0) playerItem.seek(target);
        }
        if (mpvBridge.wantsPauseOnLoad()) {
            playerItem.pause();
            mpvBridge.clearPauseOnLoad();
        }
        if (mpvBridge.subtitleFile && mpvBridge.subtitleFile.length > 0)
            page.loadSubtitleFile(mpvBridge.subtitleFile);
        else
            page.maybeLoadSubtitle();
    }

    // ── 字幕 ────────────────────────────────────────────────
    property bool subtitleLoaded: false

    function maybeLoadSubtitle() {
        if (subtitleLoaded || !media || media.local !== true)
            return;
        subtitleLoaded = true;
        var path = media.path ? media.path : "";
        if (!path.length && host)
            path = host.pathFromUrl(media.url);
        if (!path.length)
            return;
        subCandidates = host && host.findSubtitles ? host.findSubtitles(path) : [];
        if (subCandidates.length === 0)
            return;
        var picked = Sub.autoPickSubtitle(subCandidates, path);
        if (picked)
            loadSubtitleFile(picked.path);
    }

    function loadSubtitleFile(path) {
        if (!path || path.length === 0) return;
        var ext = Sub.extensionOf(path);
        subTitle = Sub.baseNameNoExt(path);
        playerItem.subtitlesEnabled = true;
        if (Sub.isNativeFormat(ext)) {
            playerItem.clearSubtitles();
            playerItem.subtitleSource = "file://" + path;
            return;
        }
        var text = host && host.readTextFile ? host.readTextFile(path) : "";
        if (!text || text.length === 0) {
            toast("字幕读取失败: " + path);
            return;
        }
        var prepared = Sub.prepare(text, ext, {
            playResX: 800,
            playResY: 254,
            fontName: (config && config.subtitleFontName) ? config.subtitleFontName : "Noto Sans SC"
        });
        if (prepared.mode === "ass") {
            playerItem.clearSubtitles();
            playerItem.setSubtitleText(prepared.text, "ass");
            if (prepared.warning.length > 0)
                toast(prepared.warning);
        } else if (prepared.mode === "native") {
            playerItem.clearSubtitles();
            playerItem.setSubtitleText(text, prepared.format);
        } else {
            toast(prepared.warning.length > 0 ? prepared.warning : "无法加载字幕");
        }
    }

    function toggleSubtitles() {
        playerItem.subtitlesEnabled = !playerItem.subtitlesEnabled;
        toast(playerItem.subtitlesEnabled ? "字幕已开启" : "字幕已关闭");
    }

    function adjustSubtitleDelay(delta) {
        playerItem.subtitleDelay = playerItem.subtitleDelay + delta;
        toast(Sub.delayLabel(playerItem.subtitleDelay));
    }

    function openSubtitleSheet() {
        subSheetOpen = !subSheetOpen;
        osdVisible = true;
        if (subSheetOpen && media && media.local) {
            var path = media.path ? media.path : (host ? host.pathFromUrl(media.url) : "");
            if (path && path.length > 0)
                subCandidates = host && host.findSubtitles ? host.findSubtitles(path) : [];
        }
    }

    function goBack() {
        if (mpvMode) {
            if (host && host.quit) host.quit();
            return;
        }
        backRequested();
    }

    // ── 缩放 ────────────────────────────────────────────────
    function setZoom(level) {
        if (audioMode)
            return;
        zoomLevel = level;
        zoomed = level > 0;
        panX = 0;
        panY = 0;
        if (zoomed) {
            zoomHint = "已放大 ×" + Ix.zoomScale(level).toFixed(0) + " · 双击还原";
            zoomHintTimer.restart();
            osdVisible = false;
            osdHideTimer.stop();
        } else {
            zoomHint = "";
            setOsdVisible(true);
        }
    }

    function toggleZoom() {
        if (!Ix.canZoom(audioMode, playerItem.loading, loaded))
            return;
        setZoom(Ix.toggleZoom(zoomLevel));
    }

    // ── OSD ─────────────────────────────────────────────────
    function setOsdVisible(v) {
        osdVisible = v || zoomed;
        if (osdVisible)
            restartOsdTimer();
        else
            osdHideTimer.stop();
    }

    function restartOsdTimer() {
        osdHideTimer.stop();
        if (osdVisible && !zoomed && playing && !subSheetOpen && !gestureArea.pressed)
            osdHideTimer.start();
    }

    function togglePlayPause() {
        if (!loaded) return;
        playerItem.togglePlayPause();
        setOsdVisible(true);
    }

    function seekBy(delta) {
        if (!loaded || duration <= 0) return;
        var target = playerItem.position + delta;
        if (target < 0) target = 0;
        if (target > duration) target = duration;
        playerItem.seek(target);
        statusHint = (delta > 0 ? "+" : "") + Math.round(delta) + "s";
        statusHintTimer.restart();
        setOsdVisible(true);
    }

    function cycleSpeed() {
        if (!loaded) return;
        var rate = Ix.nextSpeed(playerItem.playbackRate);
        playerItem.playbackRate = rate;
        if (config) config.speed = rate;
        toast("播放速度 " + Ix.speedLabel(rate));
    }

    function commitSeek(seconds) {
        if (!loaded || duration <= 0) return;
        var target = Math.max(0, Math.min(duration, seconds));
        playerItem.seek(target);
        seekPreview = -1;
        statusHint = Ix.formatTime(target);
        statusHintTimer.restart();
    }

    // ── 手势状态 ────────────────────────────────────────────
    function cancelGesture() {
        if (!gestureArea) return;
        gestureArea.gestureValid = false;
        gestureArea.moved = true;
        gestureArea.dragMode = 0;
        playerItem.endBoost();
        seekPreview = -1;
    }

    // 硬解失败/解码跟不上时的看门狗：8 秒没有画面就尝试软解重开
    property int stallSeconds: 0
    property real lastStallPos: -1
    Timer {
        id: stallTimer
        interval: 1000
        repeat: true
        running: playerItem.loading || playerItem.buffering
        onTriggered: {
            // 网络缓冲交给引擎，不触发本地解码重试
            if (page.media.local === false) {
                stallTimer.stop();
                return;
            }
            var pos = playerItem.position;
            if (Math.abs(pos - page.lastStallPos) < 0.02) page.stallSeconds += 1;
            else { page.stallSeconds = 0; page.lastStallPos = pos; }
            if (page.stallSeconds === 8) {
                stallTimer.stop();
                var restarted = false;
                // 只有 mpv 兼容模式（命令行带着文件）才能无状态重开；
                // 检测到任何本地文件卡住都尝试一次软解（宿主侧有防重入标记）
                if (page.mpvMode && page.media.local !== false && host && host.restartWithSoftwareDecode)
                    restarted = host.restartWithSoftwareDecode();
                if (!restarted) {
                    page.statusHint = page.media.local !== false
                        ? "解码跟不上：文件分辨率/编码可能不受支持"
                        : "缓冲中，网络较慢…";
                    page.statusHintTimer.restart();
                }
            }
        }
    }

    Timer {
        id: osdHideTimer
        interval: 3800
        repeat: false
        onTriggered: {
            if (!page.zoomed && page.playing && !page.subSheetOpen && !gestureArea.pressed)
                page.osdVisible = false;
        }
    }
    Timer {
        id: zoomHintTimer
        interval: 1800
        onTriggered: page.zoomHint = ""
    }
    Timer {
        id: statusHintTimer
        interval: 1200
        onTriggered: page.statusHint = ""
    }
    Timer {
        id: reloadTimer
        interval: 60
        onTriggered: {
            if (page.media && page.media.url && page.media.url.length > 0)
                page.maybeLoadSubtitle();
        }
    }

    // ── 视频画面 ────────────────────────────────────────────
    Item {
        id: viewport
        anchors.fill: parent
        clip: true
        visible: !page.audioMode

        VideoPlayer {
            id: playerItem
            objectName: "playerEngine"
            anchors.fill: parent
            autoPlay: true
            progressBarEnabled: false
            smooth: true
            downsamplingEnabled: !page.zoomed
            scale: Ix.zoomScale(page.zoomed ? page.zoomLevel : 0)
            transformOrigin: Item.Center
            transform: Translate { x: page.panX; y: page.panY }

            onSourceChanged: {
                page.cancelGesture();
                page.zoomed = false;
                page.zoomLevel = 0;
                page.panX = 0;
                page.panY = 0;
            }
            onPlaybackStateChanged: {
                // 属性绑定与信号处理顺序不保证，这里延后一轮再读状态
                if (playerItem.playbackState !== VideoPlayer.StoppedState && !page.subtitleLoaded)
                    Qt.callLater(page.maybeLoadSubtitle);
                if (page.mpvBridge) {
                    if (playerItem.playbackState === VideoPlayer.PlayingState)
                        page.mpvBridge.reportProperty("pause", false);
                    else if (playerItem.playbackState === VideoPlayer.PausedState)
                        page.mpvBridge.reportProperty("pause", true);
                    page.mpvBridge.reportProperty("core-idle", playerItem.playbackState === VideoPlayer.StoppedState);
                    if (!page.mpvReported)
                        Qt.callLater(page.tryReportMpvLoaded);
                }
            }
            onErrorOccurred: {
                page.errorText = error;
                page.setOsdVisible(true);
                if (page.mpvBridge) page.mpvBridge.notifyError(error);
            }
            onEndOfMedia: {
                page.setOsdVisible(true);
                if (page.mpvBridge) page.mpvBridge.notifyEnded("eof");
            }
            onPositionChanged: {
                if (page.mpvBridge) page.mpvBridge.reportProperty("time-pos", playerItem.position);
            }
        }

        // 等待/缓冲提示
        Item {
            anchors.centerIn: parent
            visible: page.audioMode ? false : (playerItem.loading || playerItem.buffering)
            Column {
                anchors.centerIn: parent
                spacing: 8
                Rectangle {
                    width: 34
                    height: 34
                    radius: 17
                    color: "transparent"
                    border.width: 3
                    border.color: Theme.withAlpha(Theme.accent, 0.25)
                    Rectangle {
                        width: 8
                        height: 8
                        radius: 4
                        color: Theme.accent
                        x: 13
                        y: -3
                    }
                    RotationAnimator on rotation {
                        from: 0
                        to: 360
                        duration: 900
                        loops: Animation.Infinite
                        running: true
                    }
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: {
                        if (playerItem.loading) return "正在打开…";
                        if (page.stallSeconds >= 8 && page.media.local !== false)
                            return page.mpvMode ? "硬解失败，正在切换软解重开…"
                                                : "解码跟不上（该分辨率/编码可能不受支持）";
                        if (page.stallSeconds >= 4 && playerItem.hardwareDecoding)
                            return "硬解异常，准备切换软解…";
                        return "缓冲中 " + Math.round(page.duration > 0 ? playerItem.bufferProgress * 100 : 0) + "%";
                    }
                    color: Theme.textDim
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: playerItem.downloadSpeed > 0 ? Ix.formatSpeed(playerItem.downloadSpeed) : ""
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                }
            }
        }

        // mpv 模式空闲等待
        Text {
            anchors.centerIn: parent
            visible: page.mpvMode && !page.loaded && page.errorText.length === 0 && !playerItem.loading
            text: "mpv 兼容模式：等待外部 loadfile / 播放列表"
            color: Theme.textFaint
            font.family: Theme.fontFamily
            font.pixelSize: 12
        }

        // 错误提示
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - 80, 460)
            height: 72
            radius: Theme.radius
            color: Theme.withAlpha(Theme.danger, 0.16)
            border.width: 1
            border.color: Theme.withAlpha(Theme.danger, 0.5)
            visible: page.errorText.length > 0
            Column {
                anchors.centerIn: parent
                spacing: 4
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "播放失败"
                    color: Theme.danger
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: page.errorText
                    color: Theme.textDim
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    width: 420
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
        }

        // 进度拖动/单击/双击/长按手势
        MouseArea {
            id: gestureArea
            objectName: "gestureArea"
            anchors.fill: parent
            enabled: page.loaded && !page.audioMode && !playerItem.loading && !page.zoomed
            pressAndHoldInterval: 420
            property bool held: false
            property bool moved: false
            property bool gestureValid: false
            property int dragMode: 0
            property real startX: 0
            property real startY: 0
            property real startPosition: 0

            onEnabledChanged: if (!enabled) cancelGesture()
            onPressed: {
                held = false;
                moved = false;
                gestureValid = true;
                dragMode = 0;
                startX = mouse.x;
                startY = mouse.y;
                startPosition = playerItem.position;
                osdHideTimer.stop();
            }
            onPositionChanged: {
                if (!pressed || !gestureValid)
                    return;
                var dx = mouse.x - startX;
                var dy = mouse.y - startY;
                if (!moved && (Math.abs(dx) > Ix.DRAG_THRESHOLD || Math.abs(dy) > Ix.DRAG_THRESHOLD)) {
                    moved = true;
                    if (held) {
                        cancelGesture();
                        return;
                    }
                    var mode = Ix.classifyDrag(dx, dy);
                    if (mode === 1 && Ix.canDragSeek({
                            zoomed: page.zoomed,
                            audioMode: page.audioMode,
                            duration: page.duration,
                            playing: page.loaded,
                            buffering: playerItem.buffering
                        })) {
                        dragMode = 1;
                    } else if (mode !== 0) {
                        dragMode = 2;
                    }
                }
                if (dragMode === 1)
                    page.seekPreview = Ix.dragSeekTarget(startPosition, dx, width, page.duration, page.seekSpan);
            }
            onPressAndHold: {
                if (gestureValid && !moved && page.playing) {
                    held = true;
                    playerItem.beginBoost();
                    page.statusHint = Ix.speedLabel(playerItem.boostRate);
                    page.statusHintTimer.restart();
                }
            }
            onReleased: {
                playerItem.endBoost();
                if (!gestureValid) {
                    return;
                }
                if (dragMode === 1) {
                    page.commitSeek(page.seekPreview);
                    dragMode = 0;
                    return;
                }
                var dy = mouse.y - startY;
                if (dragMode === 2 && Math.abs(dy) > Math.max(36, height * 0.08))
                    page.setOsdVisible(dy > 0);
                dragMode = 0;
                page.restartOsdTimer();
            }
            onCanceled: cancelGesture()
            onDoubleClicked: {
                tapTimer.stop();
                page.toggleZoom();
            }
            onClicked: {
                if (moved || held)
                    return;
                tapTimer.restart();
            }
        }

        // 放大后：拖动平移（不再触发进度拖动）
        MouseArea {
            id: panArea
            objectName: "panArea"
            anchors.fill: parent
            enabled: page.zoomed
            property real lastX: 0
            property real lastY: 0
            onPressed: {
                lastX = mouse.x;
                lastY = mouse.y;
            }
            onPositionChanged: {
                if (!pressed) return;
                var maxPanX = Math.max(0, viewport.width * (Ix.zoomScale(page.zoomLevel) - 1) / 2);
                var maxPanY = Math.max(0, viewport.height * (Ix.zoomScale(page.zoomLevel) - 1) / 2);
                page.panX = Ix.clampPan(page.panX + (mouse.x - lastX), viewport.width, viewport.width * Ix.zoomScale(page.zoomLevel), maxPanX);
                page.panY = Ix.clampPan(page.panY + (mouse.y - lastY), viewport.height, viewport.height * Ix.zoomScale(page.zoomLevel), maxPanY);
                lastX = mouse.x;
                lastY = mouse.y;
            }
            onDoubleClicked: page.setZoom(0)
        }
    }

    Timer {
        id: tapTimer
        interval: 280
        onTriggered: {
            if (!page.zoomed)
                page.setOsdVisible(!page.osdVisible);
            else
                page.osdVisible = !page.osdVisible;
        }
    }
    // ── 音频模式 ────────────────────────────────────────────
    Item {
        id: audioPane
        objectName: "audioPane"
        anchors.fill: parent
        visible: page.audioMode
        anchors.margins: 0

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0; color: "#101725" }
                GradientStop { position: 1; color: "#070a10" }
            }
        }

        // 装饰性频谱条
        Row {
            anchors.left: parent.left
            anchors.leftMargin: 24
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Repeater {
                model: 9
                delegate: Rectangle {
                    width: 4
                    radius: 2
                    color: Theme.withAlpha(Theme.accent, 0.55)
                    height: 12 + ((index * 37) % 26)
                    anchors.verticalCenter: parent.verticalCenter
                    SequentialAnimation on height {
                        loops: Animation.Infinite
                        NumberAnimation { to: 10 + ((index * 53) % 40); duration: 420 + index * 60; easing.type: Easing.InOutQuad }
                        NumberAnimation { to: 8 + ((index * 29) % 22); duration: 380 + index * 40; easing.type: Easing.InOutQuad }
                    }
                }
            }
        }

        Column {
            anchors.left: parent.left
            anchors.leftMargin: 180
            anchors.right: parent.right
            anchors.rightMargin: 24
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Row {
                spacing: 8
                Rectangle {
                    width: 20
                    height: 20
                    radius: 6
                    color: Theme.withAlpha(Theme.accent, 0.18)
                    Icon { anchors.centerIn: parent; name: "music"; size: 12; color: Theme.accent }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "音频播放"
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }
            Text {
                width: parent.width
                text: page.media.title ? page.media.title : (page.media.url ? Net.displayNameFromUrl(page.media.url) : "音频")
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 18
                font.weight: Font.DemiBold
                elide: Text.ElideMiddle
            }
            Text {
                text: "纯音频模式：双击缩放与画面拖动进度不可用，可用下方进度条拖拽跳转"
                color: Theme.textFaint
                font.family: Theme.fontFamily
                font.pixelSize: 10
            }
            Row {
                spacing: 10
                Text {
                    text: Ix.formatTime(page.positionNow)
                    color: Theme.textDim
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: 11
                }
                Text {
                    text: "/"
                    color: Theme.textFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                }
                Text {
                    text: Ix.formatTime(page.duration)
                    color: Theme.textDim
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: 11
                }
            }
            SeekBar {
                width: parent.width
                enabled: page.loaded && page.duration > 0
                position: Ix.progressFraction(page.positionNow, page.duration)
                buffered: playerItem.bufferedPosition > 0 && page.duration > 0 ? playerItem.bufferedPosition / page.duration : -1
                onSeekPreview: page.seekPreview = fraction * page.duration
                onSeekCommitted: page.commitSeek(fraction * page.duration)
            }
            Row {
                spacing: 8
                IconButton {
                    icon: page.playing ? "pause" : "play"
                    size: 38
                    iconSize: 18
                    active: true
                    onClicked: page.togglePlayPause()
                }
                IconButton { icon: "rewind"; label: "-10"; size: 30; iconSize: 13; onClicked: page.seekBy(-10) }
                IconButton { icon: "forward"; label: "+10"; size: 30; iconSize: 13; onClicked: page.seekBy(10) }
                IconButton { icon: "speed"; label: Ix.speedLabel(playerItem.playbackRate); size: 30; iconSize: 13; onClicked: page.cycleSpeed() }
                Item { width: 40; height: 1 }
                IconButton { icon: "back"; label: "返回"; size: 30; iconSize: 13; subtle: true; onClicked: page.goBack() }
            }
        }
    }

    // ── 视频控制层 ──────────────────────────────────────────
    Item {
        anchors.fill: parent
        visible: !page.audioMode
        z: 10

        // 顶栏
        Rectangle {
            id: videoTopBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 44
            visible: page.osdVisible || page.zoomed
            color: Theme.withAlpha("#000000", 0.55)
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.withAlpha("#000000", 0.75) }
                GradientStop { position: 1; color: "transparent" }
            }
            Row {
                anchors.left: parent.left
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                IconButton {
                    icon: "back"
                    size: 30
                    iconSize: 16
                    subtle: true
                    onClicked: page.goBack()
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 380
                    text: page.media.title ? page.media.title : (page.media.url ? Net.displayNameFromUrl(page.media.url) : "")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideMiddle
                }
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Rectangle {
                    visible: playerItem.hardwareDecoding
                    width: 42
                    height: 18
                    radius: 9
                    color: Theme.withAlpha(Theme.success, 0.18)
                    Text {
                        anchors.centerIn: parent
                        text: "硬解"
                        color: Theme.success
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                    }
                }
                Rectangle {
                    visible: page.zoomed
                    width: 52
                    height: 18
                    radius: 9
                    color: Theme.withAlpha(Theme.accent, 0.2)
                    Text {
                        anchors.centerIn: parent
                        text: "×" + Ix.zoomScale(page.zoomLevel).toFixed(0)
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                    }
                }
                Rectangle {
                    visible: Math.abs(playerItem.playbackRate - 1.0) > 0.01
                    width: 42
                    height: 18
                    radius: 9
                    color: Theme.withAlpha(Theme.warning, 0.18)
                    Text {
                        anchors.centerIn: parent
                        text: Ix.speedLabel(playerItem.playbackRate)
                        color: Theme.warning
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                    }
                }
            }
        }

        // 底部控制条
        Rectangle {
            id: videoBottomBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 66
            visible: page.osdVisible || page.zoomed
            color: Theme.withAlpha("#000000", 0.45)
            gradient: Gradient {
                GradientStop { position: 0; color: "transparent" }
                GradientStop { position: 1; color: Theme.withAlpha("#000000", 0.8) }
            }

            SeekBar {
                id: videoSeekBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.top: parent.top
                enabled: page.loaded && page.duration > 0
                position: Ix.progressFraction(page.positionNow, page.duration)
                buffered: playerItem.bufferedPosition > 0 && page.duration > 0 ? playerItem.bufferedPosition / page.duration : -1
                onSeekPreview: page.seekPreview = fraction * page.duration
                onSeekCommitted: page.commitSeek(fraction * page.duration)
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 6
                spacing: 8
                IconButton {
                    icon: page.playing ? "pause" : "play"
                    size: 34
                    iconSize: 17
                    active: true
                    onClicked: page.togglePlayPause()
                }
                IconButton { icon: "rewind"; label: "-10"; size: 28; iconSize: 12; onClicked: page.seekBy(-10) }
                IconButton { icon: "forward"; label: "+10"; size: 28; iconSize: 12; onClicked: page.seekBy(10) }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Ix.formatTime(page.positionNow) + " / " + Ix.formatTime(page.duration)
                    color: Theme.textDim
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: 10
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 6
                spacing: 6
                IconButton {
                    icon: "subtitle"
                    size: 28
                    iconSize: 14
                    active: playerItem.subtitlesEnabled && page.subTitle.length > 0
                    onClicked: page.openSubtitleSheet()
                }
                IconButton {
                    icon: "speed"
                    label: Ix.speedLabel(playerItem.playbackRate)
                    size: 28
                    iconSize: 12
                    onClicked: page.cycleSpeed()
                }
                IconButton {
                    icon: page.zoomed ? "zoom-out" : "zoom-in"
                    size: 28
                    iconSize: 14
                    active: page.zoomed
                    onClicked: page.toggleZoom()
                }
            }
        }

        // 双击/手势提示
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 8
            height: 24
            width: hintText.implicitWidth + 24
            radius: 12
            color: Theme.withAlpha("#000000", 0.7)
            visible: page.zoomHint.length > 0 || page.seekPreview >= 0
            Text {
                id: hintText
                anchors.centerIn: parent
                text: page.seekPreview >= 0
                      ? Ix.formatTime(page.seekPreview) + "  (" + Ix.seekDeltaLabel(page.seekPreview - page.engine.position) + ")"
                      : page.zoomHint
                color: page.seekPreview >= 0 ? Theme.accent : Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
        }

        // 短提示（倍速/跳转）
        Rectangle {
            anchors.centerIn: parent
            width: statusText.implicitWidth + 28
            height: 30
            radius: 15
            color: Theme.withAlpha("#000000", 0.72)
            visible: page.statusHint.length > 0
            Text {
                id: statusText
                anchors.centerIn: parent
                text: page.statusHint
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }

        // 字幕选择面板
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 120
            visible: page.subSheetOpen
            color: Theme.withAlpha(Theme.bgElevated, 0.97)
            radius: Theme.radiusLg
            border.width: 1
            border.color: Theme.line
            z: 30

            Column {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 4
                Row {
                    width: parent.width
                    height: 24
                    Text {
                        text: "字幕"
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Item { width: parent.width - 260; height: 1 }
                    IconButton { icon: "rewind"; label: "-0.5s"; size: 24; iconSize: 10; onClicked: page.adjustSubtitleDelay(-0.5) }
                    Item { width: 4; height: 1 }
                    IconButton { icon: "forward"; label: "+0.5s"; size: 24; iconSize: 10; onClicked: page.adjustSubtitleDelay(0.5) }
                    Item { width: 4; height: 1 }
                    IconButton {
                        icon: "close"
                        size: 24
                        iconSize: 12
                        subtle: true
                        onClicked: page.subSheetOpen = false
                    }
                }
                ListView {
                    width: parent.width
                    height: parent.height - 30
                    clip: true
                    model: page.subCandidates
                    spacing: 2
                    delegate: Rectangle {
                        width: parent.width
                        height: 26
                        radius: 6
                        color: subMouse.pressed ? Theme.surfacePress : Theme.surface
                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            Icon { name: "subtitle"; size: 12; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                            Text {
                                text: modelData.name
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                width: 600
                                elide: Text.ElideMiddle
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                        MouseArea {
                            id: subMouse
                            anchors.fill: parent
                            onClicked: {
                                page.loadSubtitleFile(modelData.path);
                                page.subSheetOpen = false;
                            }
                        }
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: page.subCandidates.length === 0
                        text: "同目录没有找到 .ass/.srt/.vtt/.lrc 字幕文件"
                        color: Theme.textFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                    }
                }
            }
        }
    }


    Connections {
        target: page.mpvBridge
        ignoreUnknownSignals: true

        function onActionLoad(url, audioUrl, headers, startSeconds) {
            page.openMedia({
                url: url,
                audioUrl: audioUrl,
                headers: headers,
                title: (page.mpvBridge && page.mpvBridge.title && page.mpvBridge.title.length > 0)
                       ? page.mpvBridge.title : Net.displayNameFromUrl(url),
                local: Net.isLocalUrl(url),
                path: (page.host ? page.host.pathFromUrl(url) : "")
            });
        }
        function onActionPause(paused) {
            if (paused) playerItem.pause();
            else playerItem.play();
        }
        function onActionSeek(seconds) {
            if (page.loaded) playerItem.seek(Math.max(0, Math.min(page.duration, seconds)));
        }
        function onActionSetSpeed(speed) {
            playerItem.playbackRate = speed;
        }
        function onActionSetSubtitle(path) {
            page.loadSubtitleFile(path);
        }
        function onActionSetSubtitleDelay(delay) {
            playerItem.subtitleDelay = delay;
        }
        function onActionSetSubVisibility(visible) {
            playerItem.subtitlesEnabled = visible;
        }
        function onActionStop() {
            page.stop();
            page.errorText = "";
        }
        function onActionQuit(code) {
            if (page.host && page.host.quit) page.host.quit();
        }
    }
}
