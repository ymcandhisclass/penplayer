import QtQuick 2.15
import "../components"
import "../js/theme.js" as Theme
import "../js/net.js" as Net
import "../js/interaction.js" as Ix

// 首页：本地文件浏览 / 网络地址（含 Cookie）/ 最近播放
Item {
    id: page
    property QtObject host
    property var config: ({})
    property int tab: 0            // 0 本地，1 网络，2 最近
    property string filter: "all"  // all / video / audio
    property string cwd: ""
    property string urlText: ""
    property string cookieText: ""
    property string refererText: ""
    property string userAgentText: ""
    property string statusText: ""
    property var entries: []
    property int editingField: 0   // 1 url, 2 cookie, 3 referer
    property bool rootsOpen: false
    property bool keyboardOpen: false

    signal openLocal(string path, string title)
    signal openNetwork(string url, string cookie, string referer, string userAgent, string title)
    signal configEdited()

    function reload() {
        if (!host)
            return;
        if (!cwd || cwd.length === 0)
            cwd = config && config.lastDir ? config.lastDir : defaultRoot();
        loadDir(cwd);
        if (config) {
            cookieText = config.cookie ? config.cookie : "";
            refererText = config.referer ? config.referer : "";
            userAgentText = config.userAgent ? config.userAgent : "";
        }
        syncInputs();
        refreshRecent();
    }

    function defaultRoot() {
        var roots = host && host.mediaRoots ? host.mediaRoots : [];
        if (roots.length > 0) return roots[0];
        return "/userdisk";
    }

    function loadDir(path) {
        if (!host || path === undefined || path === null || path.length === 0)
            return;
        var result = host.listDir(path, filter);
        if (!result || !result.ok) {
            statusText = (result && result.error) ? result.error : "无法读取目录";
            toast("无法读取目录: " + path);
            return;
        }
        cwd = result.path;
        entries = result.entries;
        if (config) config.lastDir = cwd;
        statusText = entries.length + " 项";
        pathFlick.contentX = Math.max(0, pathFlick.contentWidth - pathFlick.width);
    }

    function openEntry(entry) {
        if (!entry) return;
        if (entry.isDir) {
            loadDir(entry.path);
            return;
        }
        configEdited();
        openLocal(entry.path, entry.name);
    }

    function cycleFilter() {
        filter = filter === "all" ? "video" : (filter === "video" ? "audio" : "all");
        loadDir(cwd);
    }

    // 页面属性 -> 隐藏 TextInput
    function syncInputs() {
        if (urlInput.text !== urlText) urlInput.text = urlText;
        if (cookieInput.text !== cookieText) cookieInput.text = cookieText;
        if (refererInput.text !== refererText) refererInput.text = refererText;
        if (urlInput.cursorPosition !== urlInput.text.length) urlInput.cursorPosition = urlInput.text.length;
        if (cookieInput.cursorPosition !== cookieInput.text.length) cookieInput.cursorPosition = cookieInput.text.length;
        if (refererInput.cursorPosition !== refererInput.text.length) refererInput.cursorPosition = refererInput.text.length;
    }

    function clearNetworkFields() {
        urlText = "";
        cookieText = "";
        refererText = "";
        userAgentText = "";
        syncInputs();
    }

    function refreshRecent() {
        recentList.model = config && config.recent ? config.recent : [];
    }

    function playNetwork() {
        var normalized = Net.normalizeUrl(urlText);
        if (normalized.error.length > 0) {
            toast(normalized.error);
            return;
        }
        var build = Net.buildHeaders({
            cookie: cookieText,
            referer: refererText,
            userAgent: userAgentText
        });
        for (var i = 0; i < build.warnings.length; ++i)
            toast(build.warnings[i]);
        if (config) {
            config.cookie = cookieText;
            config.referer = refererText;
            config.userAgent = userAgentText;
            configEdited();
        }
        openNetwork(normalized.url, build.headers.Cookie ? build.headers.Cookie : "",
                    build.headers.Referer ? build.headers.Referer : "",
                    build.headers["User-Agent"] ? build.headers["User-Agent"] : "",
                    Net.displayNameFromUrl(normalized.url));
    }

    function applyBilibiliPreset() {
        var d = Net.bilibiliDefaults();
        if (refererText.length === 0) refererText = d.referer;
        if (userAgentText.length === 0) userAgentText = d.userAgent;
        toast("已填入 B 站 Referer / UA，别忘了 Cookie");
    }

    function toast(text) {
        rootToast.show(text);
    }

    function fieldPlaceholder(text) {
        return text;
    }

    function tapField(field) {
        editingField = field;
        syncInputs();
        keyboardOpen = true;
    }

    function keyboardTitle() {
        if (editingField === 1) return "网络地址";
        if (editingField === 2) return "Cookie（可选）";
        if (editingField === 3) return "Referer（可选）";
        return "输入";
    }

    function keyboardHint() {
        if (editingField === 1) return "http(s):// 或直链，支持 HLS/DASH";
        if (editingField === 2) return "形如 SESSDATA=xxx; bili_jct=yyy";
        return "从哪个页面发起的请求";
    }

    Component.onCompleted: reload()
    onVisibleChanged: if (visible) reload()

    // ── 顶部栏 ──────────────────────────────────────────────
    Rectangle {
        id: topBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Theme.tabHeight
        color: Theme.bgElevated

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            Rectangle {
                width: 24
                height: 24
                radius: 8
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.gradientStart }
                    GradientStop { position: 1; color: Theme.gradientEnd }
                }
                Text {
                    anchors.centerIn: parent
                    text: "P"
                    color: "#ffffff"
                    font.pixelSize: 14
                    font.weight: Font.Black
                    font.family: Theme.fontFamily
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "PenPlayer"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: host && host.version ? "v" + host.version : ""
                color: Theme.textFaint
                font.family: Theme.fontFamily
                font.pixelSize: 10
            }
        }

        Row {
            anchors.centerIn: parent
            spacing: 4
            Repeater {
                model: [{ t: "本地", i: 0, icon: "folder" }, { t: "网络", i: 1, icon: "net" }, { t: "最近", i: 2, icon: "clock" }]
                delegate: Rectangle {
                    width: 86
                    height: 26
                    radius: 13
                    color: page.tab === modelData.i ? Theme.accentSoft : "transparent"
                    border.width: page.tab === modelData.i ? 1 : 0
                    border.color: Theme.withAlpha(Theme.accent, 0.5)
                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        Icon {
                            name: modelData.icon
                            size: 13
                            color: page.tab === modelData.i ? Theme.accent : Theme.textDim
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: modelData.t
                            color: page.tab === modelData.i ? Theme.accent : Theme.textDim
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            page.tab = modelData.i;
                            if (modelData.i === 2) page.refreshRecent();
                            page.rootsOpen = false;
                        }
                    }
                }
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            IconButton {
                visible: page.tab === 0
                icon: "refresh"
                size: 28
                iconSize: 15
                subtle: true
                onClicked: page.reload()
            }
            IconButton {
                visible: page.tab === 0
                icon: "chevron-down"
                label: page.filter === "all" ? "全部" : (page.filter === "video" ? "视频" : "音频")
                size: 28
                iconSize: 12
                onClicked: page.cycleFilter()
            }
            IconButton {
                visible: page.tab === 1
                icon: "close"
                label: "清空"
                size: 28
                iconSize: 12
                onClicked: page.clearNetworkFields()
            }
            IconButton {
                icon: "close"
                size: 28
                iconSize: 14
                subtle: true
                onClicked: {
                    if (host && host.quit) host.quit();
                }
            }
        }
    }

    // ── 本地文件列表 ────────────────────────────────────────
    Item {
        id: localPane
        visible: page.tab === 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: topBar.bottom
        anchors.bottom: bottomBar.top

        Rectangle {
            id: pathRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 34
            color: "transparent"

            IconButton {
                id: upButton
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                icon: "up"
                size: 26
                iconSize: 14
                onClicked: {
                    var up = host ? host.parentOf(page.cwd) : "";
                    if (up && up.length > 0) page.loadDir(up);
                }
            }
            IconButton {
                anchors.left: upButton.right
                anchors.leftMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                icon: "folder"
                size: 26
                iconSize: 14
                subtle: true
                onClicked: page.rootsOpen = !page.rootsOpen
            }
            Flickable {
                id: pathFlick
                anchors.left: parent.left
                anchors.leftMargin: 78
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                height: 20
                contentWidth: pathText.width
                clip: true
                interactive: false
                Text {
                    id: pathText
                    text: page.cwd
                    color: Theme.textDim
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: 11
                    verticalAlignment: Text.AlignVCenter
                    height: 20
                }
            }
            MouseArea {
                anchors.fill: parent
                visible: false
            }
        }

        ListView {
            id: fileList
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: pathRow.bottom
            anchors.bottom: parent.bottom
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            clip: true
            model: page.entries
            spacing: 4
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
                width: fileList.width
                height: Theme.rowHeight
                radius: Theme.radiusSm
                color: entryMouse.pressed ? Theme.surfacePress : (index % 2 === 0 ? Theme.surface : "transparent")
                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10
                    Icon {
                        name: modelData.isDir ? "folder" : (Net.isAudioExtension(modelData.name) ? "music" : "video")
                        size: 17
                        color: modelData.isDir ? Theme.warning : Theme.accent
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        Text {
                            text: modelData.name
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                            width: fileList.width - 190
                            elide: Text.ElideMiddle
                        }
                        Text {
                            text: modelData.isDir ? "文件夹" : (modelData.ext ? modelData.ext.toUpperCase() : "")
                            color: Theme.textFaint
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                        }
                    }
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.isDir ? "" : Ix.formatBytes(modelData.size)
                    color: Theme.textFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                }
                MouseArea {
                    id: entryMouse
                    anchors.fill: parent
                    onClicked: page.openEntry(modelData)
                }
            }

            Text {
                anchors.centerIn: parent
                visible: page.entries.length === 0
                text: "这里是空的，换个目录或调整筛选（" + page.cwd + "）"
                color: Theme.textFaint
                font.family: Theme.fontFamily
                font.pixelSize: 12
            }
        }

        // 位置选择弹层
        Rectangle {
            id: rootsPopup
            visible: page.rootsOpen
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.top: pathRow.bottom
            width: 320
            height: Math.min(150, 12 + rootColumn.height)
            radius: Theme.radius
            color: Theme.surfaceHi
            border.width: 1
            border.color: Theme.line
            z: 20
            Column {
                id: rootColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2
                Repeater {
                    model: host && host.mediaRoots ? host.mediaRoots : []
                    delegate: Rectangle {
                        width: rootColumn.width
                        height: 26
                        radius: 6
                        color: rootMouse.pressed ? Theme.surfacePress : "transparent"
                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            Icon { name: "folder"; size: 13; color: Theme.warning; anchors.verticalCenter: parent.verticalCenter }
                            Text {
                                text: modelData
                                color: page.cwd === modelData ? Theme.accent : Theme.text
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: 11
                                elide: Text.ElideMiddle
                                width: 250
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                        MouseArea {
                            id: rootMouse
                            anchors.fill: parent
                            onClicked: {
                                page.rootsOpen = false;
                                page.loadDir(modelData);
                            }
                        }
                    }
                }
            }
        }
    }

    // ── 网络面板 ────────────────────────────────────────────
    Item {
        id: networkPane
        visible: page.tab === 1
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: topBar.bottom
        anchors.bottom: bottomBar.top
        anchors.margins: 10

        Column {
            anchors.fill: parent
            spacing: 6

            Rectangle {
                width: parent.width
                height: 34
                radius: Theme.radiusSm
                color: Theme.surface
                border.width: 1
                border.color: Theme.withAlpha(Theme.accent, 0.4)
                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Icon { name: "link"; size: 15; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 30
                        text: page.urlText.length > 0 ? page.urlText : "点击输入网络地址（支持直链 / m3u8 / mpd）"
                        color: page.urlText.length > 0 ? Theme.text : Theme.textFaint
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: 12
                        elide: Text.ElideMiddle
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: page.tapField(1) }
            }

            Rectangle {
                width: parent.width
                height: 30
                radius: Theme.radiusSm
                color: Theme.surface
                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Icon { name: "check"; size: 14; color: Theme.success; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            var n = Net.cookieCount(page.cookieText);
                            if (n > 0) return "Cookie 已设置 " + n + " 项（点击修改）";
                            return "Cookie（可选，点击设置，例如 SESSDATA=...）";
                        }
                        color: Net.cookieCount(page.cookieText) > 0 ? Theme.text : Theme.textFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: page.tapField(2) }
            }

            Rectangle {
                width: parent.width
                height: 30
                radius: Theme.radiusSm
                color: Theme.surface
                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Icon { name: "net"; size: 14; color: Theme.textDim; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        id: refererLabel
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 100
                        text: page.refererText.length > 0 ? page.refererText : "Referer（可选，B 站通常填 https://www.bilibili.com/）"
                        color: page.refererText.length > 0 ? Theme.text : Theme.textFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: page.tapField(3) }
            }

            Row {
                width: parent.width
                height: 34
                spacing: 8
                IconButton {
                    icon: "dot"
                    label: "B 站预设"
                    size: 32
                    iconSize: 8
                    onClicked: page.applyBilibiliPreset()
                }
                Item { width: parent.width - 300; height: 1 }
                Rectangle {
                    width: 160
                    height: 34
                    radius: 17
                    gradient: Gradient {
                        GradientStop { position: 0; color: Theme.gradientStart }
                        GradientStop { position: 1; color: Theme.gradientEnd }
                    }
                    Row {
                        anchors.centerIn: parent
                        spacing: 6
                        Icon { name: "play"; size: 14; color: "#ffffff"; anchors.verticalCenter: parent.verticalCenter }
                        Text {
                            text: "开始播放"
                            color: "#ffffff"
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    scale: playMouse.pressed ? 0.96 : 1
                    Behavior on scale { NumberAnimation { duration: 80 } }
                    MouseArea { id: playMouse; anchors.fill: parent; onClicked: page.playNetwork() }
                }
            }
        }
    }

    // ── 最近播放 ────────────────────────────────────────────
    Item {
        id: recentPane
        visible: page.tab === 2
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: topBar.bottom
        anchors.bottom: bottomBar.top
        anchors.leftMargin: 8
        anchors.rightMargin: 8

        ListView {
            id: recentList
            anchors.fill: parent
            clip: true
            spacing: 4
            model: []
            delegate: Rectangle {
                width: recentList.width
                height: 40
                radius: Theme.radiusSm
                color: recentMouse.pressed ? Theme.surfacePress : Theme.surface
                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10
                    Icon {
                        name: modelData.k === "net" ? "net" : (Net.isAudioExtension(modelData.u) ? "music" : "video")
                        size: 16
                        color: modelData.k === "net" ? Theme.accent : Theme.warning
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        Text {
                            text: modelData.t ? modelData.t : modelData.u
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            width: recentList.width - 120
                            elide: Text.ElideMiddle
                        }
                        Text {
                            text: modelData.k === "net" ? "网络" : "本地"
                            color: Theme.textFaint
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                        }
                    }
                }
                IconButton {
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "delete"
                    size: 26
                    iconSize: 13
                    subtle: true
                    onClicked: page.removeRecent(index)
                }
                MouseArea {
                    id: recentMouse
                    anchors.fill: parent
                    anchors.rightMargin: 34
                    onClicked: page.playRecent(index)
                }
            }
            Text {
                anchors.centerIn: parent
                visible: recentList.count === 0
                text: "还没有播放记录"
                color: Theme.textFaint
                font.family: Theme.fontFamily
                font.pixelSize: 12
            }
        }
    }

    function removeRecent(index) {
        if (!config || !config.recent) return;
        var list = config.recent.slice();
        list.splice(index, 1);
        config.recent = list;
        recentList.model = list;
        configEdited();
    }

    function playRecent(index) {
        if (!config || !config.recent) return;
        var item = config.recent[index];
        if (!item) return;
        if (item.k === "net")
            openNetwork(item.u, item.cookie ? item.cookie : "", item.referer ? item.referer : "",
                        item.userAgent ? item.userAgent : "", item.t ? item.t : "");
        else
            openLocal(item.u, item.t ? item.t : "");
    }

    // ── 底栏 ────────────────────────────────────────────────
    Rectangle {
        id: bottomBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 24
        color: Theme.bgElevated
        Text {
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: page.statusText
            color: Theme.textFaint
            font.family: Theme.fontFamily
            font.pixelSize: 10
        }
        Text {
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: host && host.dataDir ? host.dataDir : ""
            color: Theme.textFaint
            font.family: Theme.fontFamilyMono
            font.pixelSize: 9
        }
    }

    // ── 轻提示 ──────────────────────────────────────────────
    Item {
        id: rootToast
        anchors.fill: parent
        z: 200
        visible: false
        property string text: ""
        function show(text) {
            rootToast.text = text;
            rootToast.visible = true;
            toastTimer.restart();
        }
        Timer {
            id: toastTimer
            interval: 2400
            onTriggered: rootToast.visible = false
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 34
            width: Math.min(parent.width - 60, toastText.implicitWidth + 28)
            height: 30
            radius: 15
            color: Theme.withAlpha("#000000", 0.82)
            border.width: 1
            border.color: Theme.line
            Text {
                id: toastText
                anchors.centerIn: parent
                text: rootToast.text
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 11
            }
        }
    }

    // ── 虚拟键盘 ────────────────────────────────────────────
    Keyboard {
        id: keyboard
        anchors.fill: parent
        open: page.keyboardOpen
        title: page.keyboardTitle()
        hint: page.keyboardHint()
        target: page.editingField === 1 ? urlInput : (page.editingField === 2 ? cookieInput : refererInput)
        onClosed: {
            page.keyboardOpen = false;
            if (page.editingField === 2 && config)
                config.cookie = page.cookieText;
            if (page.editingField === 3 && config)
                config.referer = page.refererText;
            if (page.editingField === 1 && config)
                config.lastUrl = page.urlText;
        }
    }

    // 隐藏的输入载体：键盘直接编辑它们，文本再同步回页面属性（单向，避免绑定循环）
    TextInput {
        id: urlInput
        visible: false
        text: ""
        onTextChanged: {
            if (page.urlText !== text) page.urlText = text;
        }
    }
    TextInput {
        id: cookieInput
        visible: false
        text: ""
        onTextChanged: {
            if (page.cookieText !== text) page.cookieText = text;
        }
    }
    TextInput {
        id: refererInput
        visible: false
        text: ""
        onTextChanged: {
            if (page.refererText !== text) page.refererText = text;
        }
    }
}
