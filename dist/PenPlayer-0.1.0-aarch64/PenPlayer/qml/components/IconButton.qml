import QtQuick 2.15
import "../js/theme.js" as Theme

// 触控友好的图标/文字按钮：无文字时是圆形，有文字时是胶囊。
Rectangle {
    id: root
    property string icon: ""
    property string label: ""
    property real size: 34
    property real iconSize: 18
    property bool active: false
    property bool subtle: false
    property color fg: Theme.text
    property color accentColor: Theme.accent

    signal clicked()

    width: label.length > 0 ? pillWidth() : size
    height: size
    radius: height / 2
    color: {
        if (active) return Theme.withAlpha(accentColor, 0.22);
        if (subtle) return "transparent";
        return mouse.pressed ? Theme.withAlpha("#ffffff", 0.16) : Theme.withAlpha("#ffffff", 0.07);
    }
    border.width: active ? 1 : 0
    border.color: Theme.withAlpha(accentColor, 0.55)
    opacity: enabled ? 1.0 : 0.35

    Behavior on color { ColorAnimation { duration: 100 } }

    function pillWidth() {
        var w = 16 + (icon.length > 0 ? iconSize + 6 : 0) + labelText.implicitWidth;
        return Math.max(size, w + 14);
    }

    Row {
        anchors.centerIn: parent
        spacing: 6
        Icon {
            visible: root.icon.length > 0
            name: root.icon
            size: root.iconSize
            color: root.active ? root.accentColor : root.fg
            anchors.verticalCenter: parent.verticalCenter
        }
        Text {
            id: labelText
            visible: root.label.length > 0
            text: root.label
            color: root.active ? root.accentColor : root.fg
            font.family: Theme.fontFamily
            font.pixelSize: 12
            font.weight: Font.DemiBold
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled
        onClicked: root.clicked()
    }

    scale: mouse.pressed ? 0.94 : 1.0
    Behavior on scale { NumberAnimation { duration: 80 } }
}
