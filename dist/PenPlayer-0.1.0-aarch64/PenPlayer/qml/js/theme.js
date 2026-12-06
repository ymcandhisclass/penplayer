.pragma library

// 设计令牌：深色、高对比，适配 800x254 触控条屏。
var bg = "#0a0c11";
var bgElevated = "#12161f";
var surface = "#171c27";
var surfaceHi = "#1f2634";
var surfacePress = "#2a3446";
var line = "#26303f";
var text = "#f2f5fa";
var textDim = "#9fadc0";
var textFaint = "#66748a";
var accent = "#5b8cff";
var accentDeep = "#3f6fe8";
var accentSoft = "#1b2740";
var gradientStart = "#5b8cff";
var gradientEnd = "#9b6bff";
var danger = "#ff5f6b";
var dangerSoft = "#3a1a20";
var success = "#3ddc97";
var warning = "#ffb638";
var videoBg = "#000000";
var overlay = "#cc070a10";
var chip = "#1c2432";

var radiusLg = 14;
var radius = 10;
var radiusSm = 7;

var fontFamily = "Noto Sans SC";
var fontFamilyMono = "Noto Sans Mono";

var tabHeight = 40;
var barHeight = 46;
var rowHeight = 42;

function withAlpha(hex, alpha) {
    var h = String(hex).replace("#", "");
    if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
    var a = Math.round(Math.max(0, Math.min(1, alpha)) * 255).toString(16);
    if (a.length < 2) a = "0" + a;
    return "#" + a + h;
}
