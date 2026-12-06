.pragma library

// 字幕处理：SRT / WebVTT -> ASS 转换（交给 libass 渲染），ASS/LRC 原样透传。
// 纯逻辑，无 Qt 依赖，可在 Node 中单测。

var SUBTITLE_EXTENSIONS = ["ass", "ssa", "srt", "vtt", "lrc", "sub"];
// 同名字幕的优先级：libass 原生格式 > 歌词 > 需要转换的文本字幕
var PRIORITY = ["ass", "ssa", "lrc", "srt", "vtt", "sub"];

function trim(s) {
    if (s === null || s === undefined) return "";
    return String(s).replace(/^\s+|\s+$/g, "");
}

function extensionOf(path) {
    var p = trim(path);
    var q = p.split("?")[0].split("#")[0];
    var slash = Math.max(q.lastIndexOf("/"), q.lastIndexOf("\\"));
    var base = slash >= 0 ? q.slice(slash + 1) : q;
    var dot = base.lastIndexOf(".");
    if (dot < 0 || dot === base.length - 1) return "";
    return base.slice(dot + 1).toLowerCase();
}

function baseName(path) {
    var p = trim(path);
    var slash = Math.max(p.lastIndexOf("/"), p.lastIndexOf("\\"));
    return slash >= 0 ? p.slice(slash + 1) : p;
}

function baseNameNoExt(path) {
    var base = baseName(path);
    var dot = base.lastIndexOf(".");
    return dot > 0 ? base.slice(0, dot) : base;
}

function isSubtitleFile(path) {
    return SUBTITLE_EXTENSIONS.indexOf(extensionOf(path)) >= 0;
}

function isNativeFormat(ext) {
    var e = trim(ext).toLowerCase();
    return e === "ass" || e === "ssa" || e === "lrc";
}

function stripBom(text) {
    var t = String(text === null || text === undefined ? "" : text);
    if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
    return t.replace(/\r\n/g, "\n").replace(/\r/g, "\n");
}

// "00:01:02,500" / "1:02:03.5" / "01:02.500"(VTT mm:ss) -> 秒；失败返回 -1
function parseTimestamp(raw) {
    var s = trim(raw);
    if (s.length === 0) return -1;
    var m = /^(\d{1,3}):(\d{1,2})(?::(\d{1,2}))?[,.](\d{1,3})$/.exec(s);
    if (!m) return -1;
    var a = parseInt(m[1], 10);
    var b = parseInt(m[2], 10);
    var c = m[3] === undefined ? -1 : parseInt(m[3], 10);
    var fracText = m[4];
    var frac = parseInt(fracText, 10);
    if (fracText.length === 1) frac = frac * 100;
    else if (fracText.length === 2) frac = frac * 10;
    else if (fracText.length > 3) frac = Math.round(frac / Math.pow(10, fracText.length - 3));

    var hours = 0;
    var minutes = 0;
    var seconds = 0;
    if (c >= 0) {
        hours = a;
        minutes = b;
        seconds = c;
    } else {
        // mm:ss.mmm
        minutes = a;
        seconds = b;
        if (minutes > 59) {
            hours = Math.floor(minutes / 60);
            minutes = minutes % 60;
        }
    }
    if (minutes > 59 || seconds > 59) return -1;
    return hours * 3600 + minutes * 60 + seconds + frac / 1000.0;
}

function twoDigits(n) {
    var v = Math.floor(Math.abs(n));
    return v < 10 ? "0" + v : String(v);
}

// 秒 -> ASS 时间 "H:MM:SS.cc"
function formatAssTime(seconds) {
    var t = typeof seconds === "number" && isFinite(seconds) && seconds > 0 ? seconds : 0;
    var totalCs = Math.round(t * 100);
    var cs = totalCs % 100;
    var totalSec = (totalCs - cs) / 100;
    var s = totalSec % 60;
    var totalMin = (totalSec - s) / 60;
    var m = totalMin % 60;
    var h = (totalMin - m) / 60;
    return h + ":" + twoDigits(m) + ":" + twoDigits(s) + "." + twoDigits(cs);
}

function decodeEntities(text) {
    return String(text)
        .replace(/&nbsp;/gi, " ")
        .replace(/&lt;/gi, "<")
        .replace(/&gt;/gi, ">")
        .replace(/&quot;/gi, "\"")
        .replace(/&#39;/gi, "'")
        .replace(/&amp;/gi, "&");
}

// 清理一条字幕文本：去掉 HTML/内联标记，换行转 ASS 的 \N，尖括号花括号转全角避免被当成标签
function sanitizeText(lines) {
    var out = [];
    for (var i = 0; i < lines.length; ++i) {
        var line = String(lines[i]);
        line = line.replace(/<br\s*\/?>/gi, "\n");
        line = line.replace(/<[^>]*>/g, "");
        line = line.replace(/\{\\[^}]*\}/g, "");
        line = decodeEntities(line);
        line = line.replace(/\{/g, "｛").replace(/\}/g, "｝");
        line = trim(line);
        if (line.length > 0) out.push(line);
    }
    return out;
}

function assHeader(opts) {
    var o = opts || {};
    var width = o.playResX > 0 ? Math.round(o.playResX) : 800;
    var height = o.playResY > 0 ? Math.round(o.playResY) : 254;
    var font = trim(o.fontName).length > 0 ? trim(o.fontName) : "Noto Sans SC";
    var fontSize = o.fontSize > 0 ? Math.round(o.fontSize * 10) / 10 : Math.max(12, Math.round(height * 0.062));
    var primary = trim(o.primaryColour).length > 0 ? trim(o.primaryColour) : "&H00FFFFFF";
    var outline = trim(o.outlineColour).length > 0 ? trim(o.outlineColour) : "&H00000000";
    var marginV = o.marginV >= 0 ? Math.round(o.marginV) : Math.max(6, Math.round(height * 0.03));
    return [
        "[Script Info]",
        "ScriptType: v4.00+",
        "PlayResX: " + width,
        "PlayResY: " + height,
        "WrapStyle: 0",
        "ScaledBorderAndShadow: yes",
        "",
        "[V4+ Styles]",
        "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        "Style: Default," + font + "," + fontSize + "," + primary + ",&H00FFFFFF," + outline + ",&H80000000,0,0,0,0,100,100,0,0,1,1.4,0,2,12,12," + marginV + ",1",
        "",
        "[Events]",
        "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
    ].join("\n");
}

function parseCues(text) {
    var src = stripBom(text);
    var lines = src.split("\n");
    var cues = [];
    var i = 0;
    var timePattern = /(\d{1,3}:\d{1,2}(?::\d{1,2})?[,.]\d{1,3})\s*-->\s*(\d{1,3}:\d{1,2}(?::\d{1,2})?[,.]\d{1,3})/;
    while (i < lines.length) {
        var line = lines[i];
        var m = timePattern.exec(line);
        if (!m) {
            i += 1;
            continue;
        }
        var start = parseTimestamp(m[1]);
        var end = parseTimestamp(m[2]);
        i += 1;
        var textLines = [];
        while (i < lines.length) {
            var body = lines[i];
            if (trim(body).length === 0) {
                i += 1;
                break;
            }
            // 下一条时间轴紧跟着出现时也结束当前条目
            if (timePattern.test(body)) break;
            textLines.push(body);
            i += 1;
        }
        if (start >= 0 && end > start) {
            var cleaned = sanitizeText(textLines);
            if (cleaned.length > 0) {
                cues.push({
                    start: start,
                    end: end,
                    text: cleaned.join("\\N")
                });
            }
        }
    }
    return cues;
}

// SRT / VTT -> ASS 全文。返回 {ass, count, warning}
function convertToAss(text, ext, opts) {
    var e = trim(ext).toLowerCase();
    var cues = parseCues(text);
    if (cues.length === 0)
        return { ass: "", count: 0, warning: "没有解析到字幕条目，请检查字幕格式" };
    var out = [assHeader(opts)];
    for (var i = 0; i < cues.length; ++i) {
        out.push("Dialogue: 0," + formatAssTime(cues[i].start) + "," + formatAssTime(cues[i].end) +
                 ",Default,,0,0,0,," + cues[i].text);
    }
    var warning = "";
    if (e !== "srt" && e !== "vtt") warning = "按 SRT/VTT 格式尝试解析";
    return { ass: out.join("\n") + "\n", count: cues.length, warning: warning };
}

// 统一入口：返回 { mode: "native"|"ass"|"skip", text, count, warning }
// native = 直接把原文交给播放器（ASS/LRC），ass = 转换后的 ASS 文本
function prepare(text, ext, opts) {
    var e = trim(ext).toLowerCase();
    if (e === "ass" || e === "ssa") return { mode: "native", format: "ass", text: text, count: 0, warning: "" };
    if (e === "lrc") return { mode: "native", format: "lrc", text: text, count: 0, warning: "" };
    if (e === "srt" || e === "vtt" || e === "sub") {
        var converted = convertToAss(text, e, opts);
        if (converted.count === 0)
            return { mode: "skip", format: "ass", text: "", count: 0, warning: converted.warning };
        return { mode: "ass", format: "ass", text: converted.ass, count: converted.count, warning: converted.warning };
    }
    return { mode: "skip", format: "", text: "", count: 0, warning: "不支持的字幕格式: " + e };
}

// 从同目录候选里挑最合适的字幕：
// 1) 与媒体同名（忽略大小写与扩展名）的字幕，按 PRIORITY 选；
// 2) 同名前缀（movie.chs.srt / movie.en.ass）的候选，按 PRIORITY 选；
// 3) 只有一个候选时直接用。
function autoPickSubtitle(candidates, mediaPath) {
    var list = candidates || [];
    if (list.length === 0) return null;
    var mediaBase = baseNameNoExt(mediaPath).toLowerCase();

    function rank(item) {
        var ext = trim(item.ext ? item.ext : extensionOf(item.path)).toLowerCase();
        var idx = PRIORITY.indexOf(ext);
        return idx < 0 ? PRIORITY.length : idx;
    }

    var exact = [];
    var prefix = [];
    for (var i = 0; i < list.length; ++i) {
        var item = list[i];
        var base = baseNameNoExt(item.path).toLowerCase();
        if (base === mediaBase) exact.push(item);
        else if (mediaBase.length > 0 && base.indexOf(mediaBase) === 0) prefix.push(item);
    }

    function best(items) {
        if (items.length === 0) return null;
        var out = items[0];
        for (var j = 1; j < items.length; ++j) {
            if (rank(items[j]) < rank(out)) out = items[j];
        }
        return out;
    }

    var pick = best(exact);
    if (pick) return pick;
    pick = best(prefix);
    if (pick) return pick;
    if (list.length === 1) return list[0];
    return null;
}

function delayLabel(seconds) {
    var s = typeof seconds === "number" && isFinite(seconds) ? seconds : 0;
    var sign = s >= 0 ? "+" : "-";
    var abs = Math.abs(s);
    return "字幕 " + sign + (Math.round(abs * 10) / 10) + "s";
}

function matchFontByExtension(fontPath) {
    var ext = extensionOf(fontPath);
    return ext === "ttf" || ext === "otf" || ext === "ttc";
}
