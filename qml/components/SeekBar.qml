import QtQuick 2.15
import "../js/theme.js" as Theme

// 通用进度条：支持拖动预览与松手提交，显示缓冲区间。
Item {
    id: root
    property real position: 0          // 0..1 已播放
    property real buffered: -1         // 0..1 已缓冲，<0 表示未知
    property bool enabled: true
    property bool showKnob: true
    property real barHeight: 4
    property color fillColor: Theme.accent
    property color trackColor: Theme.withAlpha("#ffffff", 0.18)
    property color bufferColor: Theme.withAlpha("#ffffff", 0.32)

    signal seekPreview(real fraction)
    signal seekCommitted(real fraction)

    readonly property bool dragging: seekArea.pressed
    property real previewFraction: -1
    readonly property real shownFraction: previewFraction >= 0 ? previewFraction : position

    implicitHeight: 22
    height: implicitHeight

    function clamp01(v) {
        if (!isFinite(v)) return 0;
        return v < 0 ? 0 : (v > 1 ? 1 : v);
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: root.barHeight
        radius: height / 2
        color: root.trackColor
    }

    Rectangle {
        id: bufferBar
        anchors.verticalCenter: parent.verticalCenter
        width: root.buffered > 0 ? Math.max(0, Math.min(1, root.buffered)) * parent.width : 0
        height: root.barHeight
        radius: height / 2
        color: root.bufferColor
        visible: root.buffered > 0
    }

    Rectangle {
        id: playedBar
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, root.clamp01(root.shownFraction) * parent.width)
        height: root.barHeight
        radius: height / 2
        color: root.fillColor
        opacity: root.enabled ? 1 : 0.5
    }

    Rectangle {
        id: knob
        width: 12
        height: 12
        radius: 6
        color: "#ffffff"
        visible: root.showKnob
        x: Math.max(0, Math.min(root.width - width, root.clamp01(root.shownFraction) * root.width - width / 2))
        anchors.verticalCenter: parent.verticalCenter
        scale: seekArea.pressed ? 1.3 : 1.0
        Behavior on scale { NumberAnimation { duration: 90 } }
        opacity: root.enabled ? 1 : 0.4
    }

    MouseArea {
        id: seekArea
        anchors.fill: parent
        anchors.topMargin: -8
        anchors.bottomMargin: -8
        enabled: root.enabled
        preventStealing: true

        function fractionAt(x) {
            if (root.width <= 0) return 0;
            return root.clamp01(x / root.width);
        }

        onPressed: {
            root.previewFraction = fractionAt(mouse.x);
            root.seekPreview(root.previewFraction);
        }
        onPositionChanged: {
            if (!pressed) return;
            root.previewFraction = fractionAt(mouse.x);
            root.seekPreview(root.previewFraction);
        }
        onReleased: {
            if (root.previewFraction >= 0)
                root.seekCommitted(root.previewFraction);
            root.previewFraction = -1;
        }
        onCanceled: {
            root.previewFraction = -1;
        }
    }
}
