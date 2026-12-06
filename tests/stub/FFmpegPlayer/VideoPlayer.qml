import QtQuick 2.15

// 仅用于本机/CI 的 QML 静态与交互检查：模拟 FFmpegPlayer 插件对外暴露的 API。
// 不参与设备构建，也不会被打进发布包。
Rectangle {
    id: root
    color: "#0d0d0d"

    enum PlaybackState { StoppedState, PlayingState, PausedState, LoadingState }
    enum FillMode { PreserveAspectFit, PreserveAspectCrop, Stretch }

    property url source: ""
    property url audioSource: ""
    property var httpHeaders: ({})
    property bool loading: false
    property bool seeking: false
    property bool buffering: false
    property real bufferProgress: 0
    property real bufferedDuration: 0
    property real bufferedPosition: 0
    property real downloadSpeed: 0
    property bool cacheEnabled: true
    property int cacheForwardBytes: 31457280
    property int cacheBackwardBytes: 15728640
    property real networkBufferSeconds: 30
    property real cachedStartPosition: 0
    property real cachedEndPosition: 0
    property int cacheUsedBytes: 0
    property real playbackRate: 1.0
    property real boostRate: 2.0
    property bool boosted: false
    property bool autoPlay: false
    property int playbackState: StoppedState
    property real duration: 0
    property real position: 0
    property bool progressBarEnabled: false
    property color progressBarColor: "#80cfff"
    property color progressBarBackgroundColor: "transparent"
    property real progressBarHeight: 2
    property real progressBarPosition: -1
    property int videoWidth: 0
    property int videoHeight: 0
    property bool downsamplingEnabled: true
    property int fillMode: PreserveAspectFit
    property int rotation: 0
    property bool hasVideo: false
    property bool hasAudio: false
    property string errorString: ""
    property string videoDecoder: "h264 (simulated)"
    property bool hardwareDecoding: true
    property url subtitleSource: ""
    property bool subtitlesEnabled: true
    property real subtitleDelay: 0
    property url subtitleFontFile: ""
    property real subtitleFontScale: 1.0
    property bool subtitleLoading: false
    property string subtitleErrorString: ""

    // 测试辅助
    property var calls: []
    property var lastHeaders: ({})
    property var lastSubtitleText: ""
    property var lastSubtitleFormat: ""
    property bool simulateHasVideo: true
    property real simulateDuration: 120

    signal errorOccurred(string error)
    signal endOfMedia()
    signal bufferStatsChanged()
    signal mediaStatusChanged()
    signal videoSizeChanged()

    function record(name, data) {
        var entry = { name: name };
        if (data) {
            for (var k in data)
                entry[k] = data[k];
        }
        calls = calls.concat([entry]);
    }

    Timer {
        id: loadTimer
        interval: 80
        onTriggered: {
            root.loading = false;
            root.duration = root.simulateDuration;
            root.hasVideo = root.simulateHasVideo;
            root.hasAudio = true;
            root.videoWidth = root.simulateHasVideo ? 1280 : 0;
            root.videoHeight = root.simulateHasVideo ? 720 : 0;
            root.bufferedPosition = root.duration;
            root.playbackState = root.autoPlay ? VideoPlayer.PlayingState : VideoPlayer.PausedState;
            root.mediaStatusChanged();
        }
    }

    Timer {
        id: tickTimer
        interval: 250
        repeat: true
        running: root.playbackState === VideoPlayer.PlayingState
        onTriggered: {
            root.position = Math.min(root.duration, root.position + 0.25);
        }
    }

    function open(video, audio, headers) {
        lastHeaders = headers ? headers : ({});
        record("open", { video: String(video), audio: String(audio) });
        source = video;
        audioSource = audio ? audio : "";
        loading = true;
        playbackState = VideoPlayer.LoadingState;
        loadTimer.restart();
    }

    function play() {
        record("play");
        playbackState = VideoPlayer.PlayingState;
    }
    function pause() {
        record("pause");
        playbackState = VideoPlayer.PausedState;
    }
    function togglePlayPause() {
        record("togglePlayPause");
        if (playbackState === VideoPlayer.PlayingState) pause();
        else play();
    }
    function stop() {
        record("stop");
        playbackState = VideoPlayer.StoppedState;
        loading = false;
    }
    function seek(seconds) {
        record("seek", { seconds: seconds });
        seeking = true;
        position = Math.max(0, Math.min(duration, seconds));
        seeking = false;
    }
    function seekForward(delta) { seek(position + (delta ? delta : 10)); }
    function seekBackward(delta) { seek(position - (delta ? delta : 10)); }
    function beginBoost() {
        record("beginBoost");
        boosted = true;
    }
    function endBoost() {
        record("endBoost");
        boosted = false;
    }
    function setSubtitleText(text, format) {
        lastSubtitleText = text;
        lastSubtitleFormat = format;
        record("setSubtitleText", { format: format, length: text ? text.length : 0 });
        subtitlesEnabled = true;
    }
    function clearSubtitles() {
        record("clearSubtitles");
        lastSubtitleText = "";
        subtitleSource = "";
    }
}
