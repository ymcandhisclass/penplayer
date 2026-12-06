import QtQuick 2.15
import "../js/theme.js" as Theme
import "." as C

// 屏幕内虚拟键盘：设备没有实体键盘，网络地址/Cookie 都靠它输入。
// 通过 target（TextInput）的 insert/remove/cursorPosition 直接编辑，不抢焦点。
Item {
    id: root
    property bool open: false
    property string title: "输入"
    property string hint: ""
    property var target: null
    property bool symbolPage: false
    property bool shift: false

    signal closed()

    visible: open
    z: 100

    Component.onCompleted: rebuild()

    onOpenChanged: {
        if (open) {
            shift = false;
            symbolPage = false;
            rebuild();
        }
    }
    onSymbolPageChanged: rebuild()
    onShiftChanged: rebuild()

    function targetText() {
        return target && target.text !== undefined ? String(target.text) : "";
    }

    function cursorPreview() {
        var text = targetText();
        if (!target)
            return text;
        var pos = target.cursorPosition !== undefined ? target.cursorPosition : text.length;
        if (pos < 0) pos = 0;
        if (pos > text.length) pos = text.length;
        return text.slice(0, pos) + "▏" + text.slice(pos);
    }

    function insertText(ch) {
        if (!target) return;
        var pos = target.cursorPosition !== undefined ? target.cursorPosition : targetText().length;
        target.insert(pos, ch);
        target.cursorPosition = pos + ch.length;
        if (shift) shift = false;
    }

    function backspace() {
        if (!target) return;
        var pos = target.cursorPosition !== undefined ? target.cursorPosition : targetText().length;
        if (pos <= 0) return;
        target.remove(pos - 1, pos);
        target.cursorPosition = pos - 1;
    }

    function close() {
        open = false;
        closed();
    }

    // ── 键盘布局 ────────────────────────────────────────────
    property var rows: []

    function key(label, weight, action, text) {
        return { label: label, weight: weight, action: action || "", text: text || "" };
    }

    function rebuild() {
        var letters = root.symbolPage ? symbolRows() : letterRows();
        var width = (panel.width > 200 ? panel.width : 800) - 16;
        var gap = 3;
        var out = [];
        for (var r = 0; r < letters.length; ++r) {
            var keys = letters[r];
            var totalWeight = 0;
            for (var i = 0; i < keys.length; ++i) totalWeight += keys[i].weight;
            var avail = width - gap * (keys.length - 1);
            var row = [];
            for (var j = 0; j < keys.length; ++j) {
                row.push({
                    label: keys[j].action === "@space" ? "空格" : keys[j].label,
                    action: keys[j].action,
                    text: keys[j].text,
                    width: Math.floor(avail * keys[j].weight / totalWeight)
                });
            }
            out.push(row);
        }
        rows = out;
    }

    function letterRows() {
        return [
            [key("1", 1), key("2", 1), key("3", 1), key("4", 1), key("5", 1), key("6", 1), key("7", 1), key("8", 1), key("9", 1), key("0", 1)],
            shift
                ? [key("Q", 1, "", "Q"), key("W", 1, "", "W"), key("E", 1, "", "E"), key("R", 1, "", "R"), key("T", 1, "", "T"),
                   key("Y", 1, "", "Y"), key("U", 1, "", "U"), key("I", 1, "", "I"), key("O", 1, "", "O"), key("P", 1, "", "P")]
                : [key("q", 1, "", "q"), key("w", 1, "", "w"), key("e", 1, "", "e"), key("r", 1, "", "r"), key("t", 1, "", "t"),
                   key("y", 1, "", "y"), key("u", 1, "", "u"), key("i", 1, "", "i"), key("o", 1, "", "o"), key("p", 1, "", "p")],
            shift
                ? [key("A", 1, "", "A"), key("S", 1, "", "S"), key("D", 1, "", "D"), key("F", 1, "", "F"), key("G", 1, "", "G"),
                   key("H", 1, "", "H"), key("J", 1, "", "J"), key("K", 1, "", "K"), key("L", 1, "", "L"), key("⌫", 1.4, "@back")]
                : [key("a", 1, "", "a"), key("s", 1, "", "s"), key("d", 1, "", "d"), key("f", 1, "", "f"), key("g", 1, "", "g"),
                   key("h", 1, "", "h"), key("j", 1, "", "j"), key("k", 1, "", "k"), key("l", 1, "", "l"), key("⌫", 1.4, "@back")],
            shift
                ? [key("⇧", 1.4, "@shift"), key("Z", 1, "", "Z"), key("X", 1, "", "X"), key("C", 1, "", "C"), key("V", 1, "", "V"),
                   key("B", 1, "", "B"), key("N", 1, "", "N"), key("M", 1, "", "M"), key(":", 1, "", ":"), key("-", 1, "", "-")]
                : [key("⇧", 1.4, "@shift"), key("z", 1, "", "z"), key("x", 1, "", "x"), key("c", 1, "", "c"), key("v", 1, "", "v"),
                   key("b", 1, "", "b"), key("n", 1, "", "n"), key("m", 1, "", "m"), key(":", 1, "", ":"), key("-", 1, "", "-")],
            [key("?123", 1.4, "@page"), key("空格", 4, "@space"), key("完成", 1.6, "@done")]
        ];
    }

    function symbolRows() {
        return [
            [key(":", 1, "", ":"), key("/", 1, "", "/"), key(".", 1, "", "."), key("?", 1, "", "?"), key("=", 1, "", "="),
             key("&", 1, "", "&"), key(";", 1, "", ";"), key("_", 1, "", "_"), key("@", 1, "", "@"), key("⌫", 1.4, "@back")],
            [key("%", 1, "", "%"), key("+", 1, "", "+"), key("#", 1, "", "#"), key("~", 1, "", "~"), key("*", 1, "", "*"),
             key("(", 1, "", "("), key(")", 1, "", ")"), key("[", 1, "", "["), key("]", 1, "", "]"), key("{", 1, "", "{")],
            [key("!", 1, "", "!"), key("$", 1, "", "$"), key("^", 1, "", "^"), key("|", 1, "", "|"), key("\"", 1, "", "\""),
             key("'", 1, "", "'"), key("<", 1, "", "<"), key(">", 1, "", ">"), key("\\", 1, "", "\\"), key("}", 1, "", "}")],
            [key("abc", 1.4, "@page"), key("空格", 4, "@space"), key("完成", 1.6, "@done")]
        ];
    }

    function pressKey(item) {
        if (!item) return;
        var action = item.action;
        if (action === "@back") backspace();
        else if (action === "@space") insertText(" ");
        else if (action === "@shift") shift = !shift;
        else if (action === "@page") symbolPage = !symbolPage;
        else if (action === "@done") close();
        else insertText(item.text.length > 0 ? item.text : item.label);
    }

    // ── 视觉 ────────────────────────────────────────────────
    Rectangle {
        anchors.fill: parent
        color: Theme.withAlpha(Theme.bg, 0.72)
        MouseArea {
            anchors.fill: parent
            onClicked: root.close()
        }
    }

    Rectangle {
        id: panel
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 214
        color: Theme.bgElevated
        radius: Theme.radiusLg
        border.width: 1
        border.color: Theme.line
        MouseArea { anchors.fill: parent; onClicked: {} }

        Column {
            anchors.fill: parent
            anchors.margins: 8
            spacing: 4

            Item {
                width: parent.width
                height: 24
                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.title
                    color: Theme.textDim
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 120
                    anchors.right: doneButtonItem.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.hint
                    color: Theme.textFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                }
                C.IconButton {
                    id: doneButtonItem
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "check"
                    label: "完成"
                    size: 24
                    iconSize: 14
                    active: true
                    onClicked: root.close()
                }
            }

            Rectangle {
                width: parent.width
                height: 26
                radius: Theme.radiusSm
                color: Theme.surface
                border.width: 1
                border.color: Theme.withAlpha(Theme.accent, 0.45)
                Text {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    verticalAlignment: Text.AlignVCenter
                    text: root.cursorPreview()
                    color: root.targetText().length > 0 ? Theme.text : Theme.textFaint
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: 12
                    elide: Text.ElideLeft
                }
            }

            Repeater {
                model: root.rows
                delegate: Row {
                    spacing: 3
                    width: panel.width - 16
                    height: 26
                    Repeater {
                        model: modelData
                        delegate: Rectangle {
                            width: modelData.width
                            height: 26
                            radius: 5
                            color: {
                                if (modelData.action === "@done") return Theme.withAlpha(Theme.accent, 0.85);
                                if (modelData.action === "@space") return Theme.withAlpha("#ffffff", 0.14);
                                if (mouseArea.pressed) return Theme.withAlpha("#ffffff", 0.28);
                                return Theme.withAlpha("#ffffff", 0.09);
                            }
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: modelData.action === "@done" ? "#ffffff" : Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.weight: modelData.action === "@done" ? Font.DemiBold : Font.Normal
                            }
                            MouseArea {
                                id: mouseArea
                                anchors.fill: parent
                                onClicked: root.pressKey(modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
