import QtQuick 2.15
import "../js/theme.js" as Theme
import "." as C

// 屏幕内虚拟键盘：设备没有实体键盘，网络地址/Cookie 都靠它输入。
// 通过 target（TextInput）的 insert/remove/cursorPosition 直接编辑，不抢焦点。
Item {
    id: root
    objectName: "keyboard"
    property bool open: false
    property string title: "输入"
    property string hint: ""
    property var target: null
    property int pageMode: 0          // 0=英文 1=符号 2=拼音
    property bool shift: false

    signal closed()

    visible: open
    z: 100

    Component.onCompleted: rebuild()

    onOpenChanged: {
        if (open) {
            shift = false;
            pageMode = 0;
            composition = "";
            candidates = [];
            rebuild();
        }
    }
    onPageModeChanged: rebuild()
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

    // ── 拼音状态 ────────────────────────────────────────────
    property string composition: ""   // 当前拼音串，例如 "nihao"
    property var candidates: []       // [{word,key,freq}, ...]
    property int maxCandidates: 40

    function hasComposition() {
        return composition.length > 0;
    }

    // 向宿主要候选；host 或该方法缺失时静默退化为空列表
    function refreshCandidates() {
        if (composition.length === 0) { candidates = []; return; }
        var list = [];
        try {
            if (typeof host !== "undefined" && host && typeof host.pinyinCandidates === "function")
                list = host.pinyinCandidates(composition, maxCandidates) || [];
        } catch (e) { list = []; }
        candidates = list;
    }

    function commitCandidate(index) {
        if (index < 0 || index >= candidates.length) return;
        insertText(String(candidates[index].word));
        composition = "";
        refreshCandidates();
    }

    function compositionBackspace() {
        composition = composition.substr(0, composition.length - 1);
        refreshCandidates();
    }

    function pinyinInput(ch) {
        if (!ch) return;
        for (var i = 0; i < ch.length; ++i) {
            var c = ch.charAt(i);
            if ((c >= "a" && c <= "z") || c === "'") composition += c;
        }
        refreshCandidates();
    }

    // ── 键盘布局 ────────────────────────────────────────────
    property var rows: []

    function key(label, weight, action, text) {
        return { label: label, weight: weight, action: action || "", text: text || "" };
    }

    function rebuild() {
        var letters = root.pageMode === 2 ? pinyinRows()
                    : (root.pageMode === 1 ? symbolRows() : letterRows());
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
            [key("中", 1.3, "@lang"), key("?123", 1.3, "@page"), key("空格", 3.6, "@space"), key("完成", 1.4, "@done")]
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
            [key("中", 1.3, "@lang"), key("abc", 1.3, "@page"), key("空格", 3.6, "@space"), key("完成", 1.4, "@done")]
        ];
    }

    function pinyinRows() {
        return [
            [key("1", 1), key("2", 1), key("3", 1), key("4", 1), key("5", 1), key("6", 1), key("7", 1), key("8", 1), key("9", 1), key("0", 1)],
            [key("q", 1, "", "q"), key("w", 1, "", "w"), key("e", 1, "", "e"), key("r", 1, "", "r"), key("t", 1, "", "t"),
             key("y", 1, "", "y"), key("u", 1, "", "u"), key("i", 1, "", "i"), key("o", 1, "", "o"), key("p", 1, "", "p")],
            [key("a", 1, "", "a"), key("s", 1, "", "s"), key("d", 1, "", "d"), key("f", 1, "", "f"), key("g", 1, "", "g"),
             key("h", 1, "", "h"), key("j", 1, "", "j"), key("k", 1, "", "k"), key("l", 1, "", "l"), key("⌫", 1.4, "@back")],
            [key("z", 1, "", "z"), key("x", 1, "", "x"), key("c", 1, "", "c"), key("v", 1, "", "v"), key("b", 1, "", "b"),
             key("n", 1, "", "n"), key("m", 1, "", "m"), key("'", 1, "", "'"), key("⌫", 1.4, "@back")],
            [key("英", 1.3, "@lang"), key("?123", 1.3, "@page"), key("空格", 3.6, "@space"), key("完成", 1.4, "@done")]
        ];
    }

    function pressKey(item) {
        if (!item) return;
        var action = item.action;
        if (action === "@back") {
            if (root.hasComposition()) root.compositionBackspace(); else root.backspace();
        } else if (action === "@space") {
            if (root.hasComposition() && root.candidates.length > 0) root.commitCandidate(0);
            else root.insertText(" ");
        } else if (action === "@shift") {
            shift = !shift;
        } else if (action === "@page") {
            pageMode = pageMode === 1 ? 0 : 1;
            composition = ""; refreshCandidates();
            rebuild();
        } else if (action === "@lang") {
            pageMode = pageMode === 2 ? 0 : 2;
            composition = ""; refreshCandidates();
            rebuild();
        } else if (action === "@done") {
            close();
        } else if (root.pageMode === 2 && root.hasComposition() && item.label.length === 1
                   && item.label >= "1" && item.label <= "9") {
            // 拼音态下数字键直接选第 N 个候选
            root.commitCandidate(parseInt(item.label, 10) - 1);
        } else if (root.pageMode === 2) {
            root.pinyinInput(item.text.length > 0 ? item.text : item.label);
        } else {
            root.insertText(item.text.length > 0 ? item.text : item.label);
        }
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
        height: root.pageMode === 2 ? 250 : 214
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
                    text: root.composition.length > 0 ? root.composition + "▏" : root.cursorPreview()
                    color: root.composition.length > 0
                           ? Theme.accent
                           : (root.targetText().length > 0 ? Theme.text : Theme.textFaint)
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: 12
                    elide: Text.ElideLeft
                }
            }

            // 候选栏：只在拼音页出现；26px 让 24+26+26+130+7×4 = 234 正好填满 250-16
            Rectangle {
                width: parent.width
                height: 26
                visible: root.pageMode === 2
                radius: Theme.radiusSm
                color: Theme.surface
                border.width: 1
                border.color: Theme.withAlpha(Theme.line, 1)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 6
                    visible: root.candidates.length === 0
                    text: "输入拼音…"
                    color: Theme.textFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                }

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 3
                    contentWidth: row.width
                    flickableDirection: Flickable.HorizontalFlick
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: row
                        spacing: 4
                        height: parent.height

                        Repeater {
                            model: root.candidates
                            delegate: Rectangle {
                                height: row.height
                                width: Math.max(38, labelText.implicitWidth + 14)
                                radius: 4
                                color: Theme.withAlpha("#ffffff", 0.10)
                                Text {
                                    id: labelText
                                    anchors.centerIn: parent
                                    text: modelData.word
                                    color: Theme.text
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 13
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: root.commitCandidate(index)
                                }
                            }
                        }
                    }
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
                                // 拼音态：数字键提示"可按序号选候选"
                                if (root.pageMode === 2 && root.hasComposition()
                                        && modelData.label.length === 1
                                        && modelData.label >= "1" && modelData.label <= "9")
                                    return Theme.withAlpha(Theme.accent, 0.22);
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
