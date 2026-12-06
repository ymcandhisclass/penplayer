import QtQuick 2.15
import QtQuick.Window 2.15
import "pages" as Pages
import "components"
import "js/theme.js" as Theme
import "js/net.js" as Net

// 应用根：页面路由、配置读写、全局提示
Window {
    id: root
    visible: true
    // 设备可见区域 800x254；合成器若把全屏表面放大到 800x480，
    // 只把 UI 容器固定在左上角 800x254，其余区域保持黑色。
    readonly property int uiWidth: host && host.screenWidth > 0 ? host.screenWidth : 800
    readonly property int uiHeight: host && host.screenHeight > 0 ? host.screenHeight : 254
    width: uiWidth
    height: uiHeight
    color: "#000000"
    title: "PenPlayer"
    visibility: host && host.windowFullscreen ? Window.FullScreen : Window.Windowed

    property var config: ({
        recent: [],
        lastDir: "",
        cookie: "",
        referer: "",
        userAgent: "",
        lastUrl: "",
        seekSpan: 60,
        speed: 1.0,
        subtitleFont: "",
        subtitleFontName: "Noto Sans SC",
        subtitleScale: 1.0,
        subtitleDelay: 0
    })
    property string route: "home"
    property var media: ({})
    property string toastText: ""
    property string versionText: host && host.version ? host.version : "dev"
    // 子页面里也有名为 host 的属性，这里先存到 root 上，避免子组件作用域遮蔽
    property QtObject hostRef: host
    // mpv 兼容桥（C++ 注入；测试环境里可能不存在）
    property QtObject mpvRef: (typeof mpv !== "undefined") ? mpv : null

    function defaultConfig() {
        return ({
            recent: [],
            lastDir: "",
            cookie: "",
            referer: "",
            userAgent: "",
            lastUrl: "",
            seekSpan: 60,
            speed: 1.0,
            subtitleFont: "",
            subtitleFontName: "Noto Sans SC",
            subtitleScale: 1.0,
            subtitleDelay: 0
        });
    }

    function normalizeConfig(raw) {
        var base = defaultConfig();
        if (!raw)
            return base;
        for (var key in base) {
            if (Object.prototype.hasOwnProperty.call(raw, key) && raw[key] !== null && raw[key] !== undefined)
                base[key] = raw[key];
        }
        if (!(base.recent instanceof Array))
            base.recent = [];
        if (base.recent.length > 24)
            base.recent = base.recent.slice(0, 24);
        if (!(base.seekSpan > 0))
            base.seekSpan = 60;
        return base;
    }

    function saveConfig() {
        if (host && host.saveConfig)
            host.saveConfig(config);
    }

    function pushRecent(entry) {
        var list = config.recent ? config.recent.slice() : [];
        var out = [entry];
        for (var i = 0; i < list.length && out.length < 24; ++i) {
            var item = list[i];
            if (item && item.u !== entry.u)
                out.push(item);
        }
        config.recent = out;
        saveConfig();
    }

    function openLocal(path, title) {
        if (!path || path.length === 0)
            return;
        media = ({
            url: "file://" + path,
            audioUrl: "",
            cookie: "",
            referer: "",
            userAgent: "",
            title: title && title.length > 0 ? title : path,
            local: true,
            path: path
        });
        route = "player";
        playerPage.openMedia(media);
        pushRecent({ t: media.title, u: path, k: "local" });
    }

    function openNetwork(url, cookie, referer, userAgent, title) {
        if (!url || url.length === 0)
            return;
        var normalized = Net.normalizeUrl(url);
        if (normalized.error.length > 0) {
            showToast(normalized.error);
            return;
        }
        media = ({
            url: normalized.url,
            audioUrl: "",
            cookie: cookie ? cookie : "",
            referer: referer ? referer : "",
            userAgent: userAgent ? userAgent : "",
            title: title && title.length > 0 ? title : Net.displayNameFromUrl(normalized.url),
            local: false,
            path: ""
        });
        route = "player";
        playerPage.openMedia(media);
        pushRecent({ t: media.title, u: media.url, k: "net", cookie: media.cookie, referer: media.referer, userAgent: media.userAgent });
    }

    function goBack() {
        playerPage.stop();
        route = "home";
        homePage.reload();
        saveConfig();
    }

    function showToast(text) {
        if (!text || text.length === 0)
            return;
        toastText = text;
        toastTimer.restart();
    }

    Component.onCompleted: {
        if (host && host.loadConfig)
            config = normalizeConfig(host.loadConfig());
        if (mpvRef && mpvRef.mpvMode) {
            route = "player";
            mpvRef.beginInitial();
            return;
        }
        if (host && host.initialUrl && host.initialUrl.length > 0) {
            if (Net.isNetworkUrl(host.initialUrl))
                openNetwork(host.initialUrl, host.initialCookie, host.initialReferer,
                            Net.buildHeaders({}).headers["User-Agent"], Net.displayNameFromUrl(host.initialUrl));
            else
                openLocal(host.pathFromUrl ? host.pathFromUrl(host.initialUrl) : host.initialUrl,
                          Net.displayNameFromUrl(host.initialUrl));
        } else if (host && host.initialMediaPath && host.initialMediaPath.length > 0) {
            openLocal(host.initialMediaPath, Net.displayNameFromUrl(host.initialMediaPath));
        } else {
            homePage.reload();
        }
    }

    onClosing: {
        saveConfig();
        playerPage.stop();
    }

    // 固件 UI 是 800x254 画布居中显示在 800x480 输出里（上下黑边），这里保持同样布局
    Item {
        id: uiRoot
        objectName: "uiRoot"
        x: Math.round((root.width - root.uiWidth) / 2)
        y: Math.round((root.height - root.uiHeight) / 2)
        width: root.uiWidth
        height: root.uiHeight
        clip: true

        Pages.HomePage {
            id: homePage
            objectName: "homePage"
            anchors.fill: parent
            visible: root.route === "home"
            host: root.hostRef
            config: root.config
            onOpenLocal: root.openLocal(path, title)
            onOpenNetwork: root.openNetwork(url, cookie, referer, userAgent, title)
            onConfigEdited: root.saveConfig()
        }

        Pages.PlayerPage {
            id: playerPage
            objectName: "playerPage"
            anchors.fill: parent
            visible: root.route === "player"
            host: root.hostRef
            config: root.config
            mpvBridge: root.mpvRef
            onBackRequested: root.goBack()
            onToast: root.showToast(text)
        }
    }

    // 外部（IPC loadfile 等）要求播放时切到播放页
    Connections {
        target: root.mpvRef
        function onActionLoad(url, audioUrl, headers, startSeconds) {
            root.route = "player";
        }
    }

    // 全局轻提示
    Rectangle {
        id: globalToast
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 18
        width: Math.min(root.width - 80, globalToastText.implicitWidth + 30)
        height: 30
        radius: 15
        color: Theme.withAlpha("#000000", 0.84)
        border.width: 1
        border.color: Theme.line
        visible: opacity > 0.01
        opacity: 0
        z: 500
        Behavior on opacity { NumberAnimation { duration: 120 } }
        Text {
            id: globalToastText
            anchors.centerIn: parent
            text: root.toastText
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: 11
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        onTriggered: globalToast.opacity = 0
    }

    Connections {
        target: root
        function onToastTextChanged() {
            if (root.toastText.length > 0)
                globalToast.opacity = 1;
        }
    }
}
