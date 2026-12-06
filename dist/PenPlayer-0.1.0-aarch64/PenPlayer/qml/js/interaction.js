.pragma library

// 纯函数交互逻辑，不依赖 Qt/QML，可在 Node 中直接单测。
// 约定：
//   - 「缩放」= 双击画面把视频放大到 2 倍并允许拖动平移（pan）；
//   - 未缩放时水平拖动调整播放进度；缩放后与音频模式下不触发拖动进度。

var SPEEDS = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
var DEFAULT_SEEK_SPAN = 60;   // 拖过整个画面宽度对应的秒数（上限）
var MIN_SEEK_SPAN = 8;        // 极短媒体也至少允许 8 秒的安全跨度
var DEFAULT_ZOOM_LEVEL = 1;   // 1 = 2 倍
var DRAG_THRESHOLD = 14;      // 逻辑像素；超过后才判定为拖动而不是点击

function isFiniteNumber(v) {
    return typeof v === "number" && isFinite(v);
}

function clamp(v, lo, hi) {
    var n = isFiniteNumber(v) ? v : lo;
    if (n < lo) return lo;
    if (n > hi) return hi;
    return n;
}

function safeDuration(duration) {
    return isFiniteNumber(duration) && duration > 0 ? duration : 0;
}

// 拖动进度的时间跨度：默认全宽 60 秒，但不超过媒体时长的一半，
// 否则短片拖一下就会跨到片尾。
function seekSpanSeconds(duration, configuredSpan) {
    var span = isFiniteNumber(configuredSpan) && configuredSpan > 0 ? configuredSpan : DEFAULT_SEEK_SPAN;
    var d = safeDuration(duration);
    if (d > 0)
        span = Math.min(span, Math.max(MIN_SEEK_SPAN, d * 0.5));
    return span;
}

// 起始位置 + 横向位移 -> 目标位置（已夹紧到 [0, duration]）
function dragSeekTarget(startPosition, dx, width, duration, configuredSpan) {
    var start = isFiniteNumber(startPosition) ? startPosition : 0;
    var w = Math.max(1, isFiniteNumber(width) ? width : 1);
    var span = seekSpanSeconds(duration, configuredSpan);
    var target = start + (dx / w) * span;
    var d = safeDuration(duration);
    if (target < 0) target = 0;
    if (d > 0 && target > d) target = d;
    if (!isFinite(target)) target = 0;
    return target;
}

// 0 = 未形成手势，1 = 水平拖动（进度），2 = 垂直拖动（控制层）
function classifyDrag(dx, dy, threshold) {
    var t = isFiniteNumber(threshold) && threshold > 0 ? threshold : DRAG_THRESHOLD;
    var ax = Math.abs(isFiniteNumber(dx) ? dx : 0);
    var ay = Math.abs(isFiniteNumber(dy) ? dy : 0);
    if (ax <= t && ay <= t) return 0;
    if (ax > ay * 1.25) return 1;
    if (ay > ax * 1.25) return 2;
    return 0;
}

// 是否可以开始「拖动画面调进度」。
// zoomed：已双击放大 -> 不允许；audioMode：纯音频 -> 不允许；
// 只有播放中或暂停中、且已知时长时才允许。
function canDragSeek(opts) {
    if (!opts) return false;
    if (opts.zoomed) return false;
    if (opts.audioMode) return false;
    if (safeDuration(opts.duration) <= 0) return false;
    if (!opts.playing) return false;
    if (opts.buffering) return false;
    return true;
}

// 双击：放大 -> 还原（level 0/1）
function toggleZoom(currentLevel, maxLevel) {
    var level = isFiniteNumber(currentLevel) ? currentLevel : 0;
    var maxLevelSafe = isFiniteNumber(maxLevel) && maxLevel > 0 ? maxLevel : DEFAULT_ZOOM_LEVEL;
    return level > 0 ? 0 : maxLevelSafe;
}

function zoomScale(level) {
    return Math.pow(2, isFiniteNumber(level) && level > 0 ? level : 0);
}

// 缩放后拖动平移的偏移量夹紧：最多让画面边缘刚好不被拖出可视区。
function clampPan(value, visibleSize, contentSize, maxPan) {
    var limit;
    if (isFiniteNumber(maxPan) && maxPan > 0)
        limit = maxPan;
    else
        limit = Math.max(0, (contentSize - visibleSize) / 2);
    if (!isFiniteNumber(limit) || limit <= 0) return 0;
    return clamp(value, -limit, limit);
}

function nextSpeed(current) {
    var idx = SPEEDS.indexOf(current);
    if (idx < 0) {
        // 与某个档位近似相等时按该档位处理
        for (var i = 0; i < SPEEDS.length; ++i) {
            if (Math.abs(SPEEDS[i] - current) < 0.001) {
                idx = i;
                break;
            }
        }
    }
    return SPEEDS[(idx + 1 + SPEEDS.length) % SPEEDS.length];
}

function speedLabel(rate) {
    var r = isFiniteNumber(rate) && rate > 0 ? rate : 1;
    var fixed = Math.round(r * 100) / 100;
    var text = fixed % 1 === 0 ? String(fixed) : String(fixed);
    return text + "x";
}

function twoDigits(n) {
    var v = Math.floor(n);
    return v < 10 ? "0" + v : String(v);
}

// 秒 -> "mm:ss" 或 "h:mm:ss"；未知时长返回 "--:--"
function formatTime(seconds) {
    if (!isFiniteNumber(seconds) || seconds < 0) return "--:--";
    var total = Math.floor(seconds);
    var h = Math.floor(total / 3600);
    var m = Math.floor((total % 3600) / 60);
    var s = total % 60;
    if (h > 0) return h + ":" + twoDigits(m) + ":" + twoDigits(s);
    return twoDigits(m) + ":" + twoDigits(s);
}

function formatBytes(bytes) {
    if (!isFiniteNumber(bytes) || bytes < 0) return "";
    if (bytes < 1024) return Math.round(bytes) + " B";
    var units = ["KB", "MB", "GB", "TB"];
    var v = bytes / 1024;
    var i = 0;
    while (v >= 1024 && i < units.length - 1) {
        v /= 1024;
        ++i;
    }
    return (v >= 100 || v % 1 === 0 ? Math.round(v) : Math.round(v * 10) / 10) + " " + units[i];
}

function formatSpeed(bytesPerSecond) {
    if (!isFiniteNumber(bytesPerSecond) || bytesPerSecond <= 0) return "";
    return formatBytes(bytesPerSecond) + "/s";
}

// 进度条上的相对位置（0..1），时长未知时返回 -1
function progressFraction(position, duration) {
    var d = safeDuration(duration);
    if (d <= 0) return -1;
    return clamp((isFiniteNumber(position) ? position : 0) / d, 0, 1);
}

// 拖动进度时的提示文本，例如 "+12s" / "-1:05"
function seekDeltaLabel(deltaSeconds) {
    var delta = isFiniteNumber(deltaSeconds) ? deltaSeconds : 0;
    var sign = delta < 0 ? "-" : "+";
    var abs = Math.abs(delta);
    if (abs < 60) return sign + Math.round(abs) + "s";
    return sign + formatTime(abs);
}

// 状态机：是否允许双击缩放。纯音频时不适用。
function canZoom(isAudioMode, loading, playing) {
    if (isAudioMode) return false;
    if (loading) return false;
    return playing === true;
}

// 把配置里的 seekSpan 归一化，坏值回落到默认值。
function normalizedSeekSpan(value) {
    var v = isFiniteNumber(value) ? value : 0;
    if (v < 5) return DEFAULT_SEEK_SPAN;
    if (v > 600) return 600;
    return v;
}
