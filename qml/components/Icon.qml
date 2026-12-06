import QtQuick 2.15

// 纯 Canvas 绘制的线性图标，避免引入图片资源与字体符号依赖。
// 用法：Icon { name: "play"; color: "#fff"; size: 20 }
Item {
    id: root
    property string name: "play"
    property color color: "#ffffff"
    property real size: 20
    property real lineWidth: 2
    property bool filled: false

    implicitWidth: size
    implicitHeight: size
    width: size
    height: size

    onNameChanged: canvas.requestPaint()
    onColorChanged: canvas.requestPaint()
    onSizeChanged: canvas.requestPaint()
    onLineWidthChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        antialiasing: true
        renderStrategy: Canvas.Cooperative

        onPaint: {
            var ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            if (width <= 0 || height <= 0)
                return;
            ctx.save();
            ctx.scale(width / 24.0, height / 24.0);
            ctx.strokeStyle = root.color;
            ctx.fillStyle = root.color;
            ctx.lineWidth = Math.max(1.2, Math.min(3.2, root.lineWidth));
            ctx.lineCap = "round";
            ctx.lineJoin = "round";

            function path(points, close) {
                ctx.beginPath();
                ctx.moveTo(points[0][0], points[0][1]);
                for (var i = 1; i < points.length; ++i)
                    ctx.lineTo(points[i][0], points[i][1]);
                if (close) ctx.closePath();
                ctx.stroke();
            }
            function fillPath(points) {
                ctx.beginPath();
                ctx.moveTo(points[0][0], points[0][1]);
                for (var i = 1; i < points.length; ++i)
                    ctx.lineTo(points[i][0], points[i][1]);
                ctx.closePath();
                ctx.fill();
            }
            function roundRect(x, y, w, h, r) {
                ctx.beginPath();
                ctx.moveTo(x + r, y);
                ctx.lineTo(x + w - r, y);
                ctx.quadraticCurveTo(x + w, y, x + w, y + r);
                ctx.lineTo(x + w, y + h - r);
                ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
                ctx.lineTo(x + r, y + h);
                ctx.quadraticCurveTo(x, y + h, x, y + h - r);
                ctx.lineTo(x, y + r);
                ctx.quadraticCurveTo(x, y, x + r, y);
                ctx.closePath();
            }
            function circle(cx, cy, r) {
                ctx.beginPath();
                ctx.arc(cx, cy, r, 0, Math.PI * 2, false);
            }

            var n = root.name;
            if (n === "play") {
                fillPath([[8.5, 5.5], [19, 12], [8.5, 18.5]]);
            } else if (n === "pause") {
                roundRect(7, 5, 3.8, 14, 1.4); ctx.fill();
                roundRect(13.2, 5, 3.8, 14, 1.4); ctx.fill();
            } else if (n === "stop") {
                roundRect(6.5, 6.5, 11, 11, 2); ctx.fill();
            } else if (n === "back") {
                path([[15, 5], [8, 12], [15, 19]]);
            } else if (n === "forward") {
                path([[9, 5], [16, 12], [9, 19]]);
            } else if (n === "close") {
                path([[6, 6], [18, 18]]);
                path([[18, 6], [6, 18]]);
            } else if (n === "chevron-down") {
                path([[6, 9.5], [12, 15.5], [18, 9.5]]);
            } else if (n === "chevron-up") {
                path([[6, 14.5], [12, 8.5], [18, 14.5]]);
            } else if (n === "chevron-right") {
                path([[9.5, 6], [15.5, 12], [9.5, 18]]);
            } else if (n === "arrow-left") {
                path([[20, 12], [5, 12]]);
                path([[10.5, 5.5], [4.5, 12], [10.5, 18.5]]);
            } else if (n === "arrow-right") {
                path([[4, 12], [19, 12]]);
                path([[13.5, 5.5], [19.5, 12], [13.5, 18.5]]);
            } else if (n === "rewind") {
                fillPath([[11, 6], [3.5, 12], [11, 18]]);
                fillPath([[20.5, 6], [13, 12], [20.5, 18]]);
            } else if (n === "forward") {
                fillPath([[3.5, 6], [11, 12], [3.5, 18]]);
                fillPath([[13, 6], [20.5, 12], [13, 18]]);
            } else if (n === "subtitle") {
                roundRect(2.5, 5.5, 19, 13, 3); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(6, 11); ctx.lineTo(12, 11); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(6, 15); ctx.lineTo(18, 15); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(15, 11); ctx.lineTo(18, 11); ctx.stroke();
            } else if (n === "speed") {
                circle(12, 13, 8); ctx.stroke();
                path([[12, 13], [16, 8.5]]);
                ctx.beginPath(); ctx.moveTo(12, 5); ctx.lineTo(12, 6.6); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(5.2, 12.8); ctx.lineTo(6.8, 12.8); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(17.2, 12.8); ctx.lineTo(18.8, 12.8); ctx.stroke();
            } else if (n === "zoom-in") {
                circle(10.5, 10.5, 6.5); ctx.stroke();
                path([[15.5, 15.5], [20.5, 20.5]]);
                path([[7.5, 10.5], [13.5, 10.5]]);
                path([[10.5, 7.5], [10.5, 13.5]]);
            } else if (n === "zoom-out") {
                circle(10.5, 10.5, 6.5); ctx.stroke();
                path([[15.5, 15.5], [20.5, 20.5]]);
                path([[7.5, 10.5], [13.5, 10.5]]);
            } else if (n === "expand") {
                path([[9, 4], [4, 4], [4, 9]]);
                path([[15, 4], [20, 4], [20, 9]]);
                path([[9, 20], [4, 20], [4, 15]]);
                path([[15, 20], [20, 20], [20, 15]]);
            } else if (n === "collapse") {
                path([[4, 9], [9, 9], [9, 4]]);
                path([[20, 9], [15, 9], [15, 4]]);
                path([[4, 15], [9, 15], [9, 20]]);
                path([[20, 15], [15, 15], [15, 20]]);
            } else if (n === "folder") {
                ctx.beginPath();
                ctx.moveTo(3, 7.5);
                ctx.lineTo(9.5, 7.5);
                ctx.lineTo(11.5, 9.5);
                ctx.lineTo(21, 9.5);
                ctx.lineTo(21, 18.5);
                ctx.lineTo(3, 18.5);
                ctx.closePath();
                ctx.fill();
            } else if (n === "video") {
                roundRect(2.5, 5, 19, 14, 2.5); ctx.stroke();
                fillPath([[10, 9], [15.5, 12], [10, 15]]);
            } else if (n === "music") {
                path([[10.5, 17.2], [10.5, 5.2], [18.5, 3.6], [18.5, 15.4]]);
                circle(8.2, 18.2, 2.6); ctx.fill();
                circle(16.2, 16.4, 2.6); ctx.fill();
            } else if (n === "file") {
                path([[6, 3.5], [14, 3.5], [18, 7.5], [18, 20.5], [6, 20.5], [6, 3.5]]);
                path([[14, 3.5], [14, 7.5], [18, 7.5]]);
            } else if (n === "refresh") {
                ctx.beginPath();
                ctx.arc(12, 12, 7.5, Math.PI * 0.35, Math.PI * 1.75, false);
                ctx.stroke();
                fillPath([[17.5, 4.2], [19.6, 9.4], [14.2, 8.2]]);
            } else if (n === "up") {
                path([[12, 19], [12, 5]]);
                path([[5.5, 11.5], [12, 5], [18.5, 11.5]]);
            } else if (n === "net") {
                circle(12, 12, 8); ctx.stroke();
                ctx.save();
                ctx.translate(12, 12);
                ctx.scale(0.45, 1.0);
                ctx.beginPath();
                ctx.arc(0, 0, 8, 0, Math.PI * 2, false);
                ctx.restore();
                ctx.stroke();
                ctx.beginPath(); ctx.moveTo(4, 12); ctx.lineTo(20, 12); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(5.2, 7.6); ctx.lineTo(18.8, 7.6); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(5.2, 16.4); ctx.lineTo(18.8, 16.4); ctx.stroke();
            } else if (n === "check") {
                path([[5, 12.5], [10, 17.5], [19, 6.5]]);
            } else if (n === "delete") {
                path([[4.5, 6.5], [19.5, 6.5]]);
                path([[9.5, 6.5], [9.5, 4.2], [14.5, 4.2], [14.5, 6.5]]);
                path([[6.5, 6.5], [7.4, 20], [16.6, 20], [17.5, 6.5]]);
                path([[10.5, 10], [10.5, 16.5]]);
                path([[13.5, 10], [13.5, 16.5]]);
            } else if (n === "clock") {
                circle(12, 12, 8); ctx.stroke();
                path([[12, 7.5], [12, 12], [15.5, 14]]);
            } else if (n === "download") {
                path([[12, 4], [12, 15]]);
                path([[7, 10.5], [12, 15.5], [17, 10.5]]);
                path([[5, 19.5], [19, 19.5]]);
            } else if (n === "wifi") {
                circle(12, 19, 1.4); ctx.fill();
                ctx.beginPath(); ctx.arc(12, 16.5, 4.5, Math.PI * 1.25, Math.PI * 1.75, false); ctx.stroke();
                ctx.beginPath(); ctx.arc(12, 16.5, 8, Math.PI * 1.25, Math.PI * 1.75, false); ctx.stroke();
            } else if (n === "link") {
                path([[10, 14], [14, 10]]);
                path([[13.5, 6.5], [15.5, 4.5], [19.5, 8.5], [17.5, 10.5]]);
                path([[10.5, 17.5], [8.5, 19.5], [4.5, 15.5], [6.5, 13.5]]);
            } else if (n === "dot") {
                circle(12, 12, 3); ctx.fill();
            } else {
                // 未知图标：画一个圆点兜底，避免空白
                circle(12, 12, 4); ctx.fill();
            }
            ctx.restore();
        }
    }
}
