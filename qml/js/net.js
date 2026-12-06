.pragma library

// 网络地址与请求头的纯逻辑，可单测。
// 支持：http(s) 直链 / HLS(.m3u8) / DASH(.mpd) / rtmp(s) / 本地 file://。
// Cookie 以请求头形式注入（"--http-header-fields Cookie: ..." 等价能力）。

var URL_SCHEMES = ["http://", "https://", "rtmp://", "rtmps://", "rtsp://", "file://"];
var DEFAULT_USER_AGENT = "Mozilla/5.0 (Linux; Android 9; PenPlayer) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

function trim(s) {
    if (s === null || s === undefined) return "";
    return String(s).replace(/^\s+|\s+$/g, "");
}

function startsWithAny(value, prefixes) {
    var v = trim(value).toLowerCase();
    for (var i = 0; i < prefixes.length; ++i) {
        if (v.indexOf(prefixes[i]) === 0) return true;
    }
    return false;
}

function hasScheme(value) {
    return /^[a-z][a-z0-9+.-]*:\/\//i.test(trim(value));
}

// 输入 -> { url, error }
// 允许省略协议：域名/路径会补 https://，本机路径会转成 file://。
function normalizeUrl(input) {
    var raw = trim(input).replace(/[\r\n\t]+/g, "");
    if (raw.length === 0) return { url: "", error: "请输入地址" };
    if (raw.length > 4096) return { url: "", error: "地址过长" };

    if (hasScheme(raw)) {
        var lower = raw.toLowerCase();
        var ok = false;
        for (var i = 0; i < URL_SCHEMES.length; ++i) {
            if (lower.indexOf(URL_SCHEMES[i]) === 0) {
                ok = true;
                break;
            }
        }
        if (!ok) return { url: "", error: "暂不支持该协议（支持 http/https/rtmp/rtsp/file）" };
        if (raw.indexOf(" ") >= 0) return { url: "", error: "地址中不能有空格" };
        return { url: raw, error: "" };
    }

    // 本机绝对路径
    if (raw.charAt(0) === "/") {
        if (raw.indexOf(" ") >= 0) return { url: "", error: "路径中不能有空格" };
        return { url: "file://" + raw, error: "" };
    }

    // 形如 www.example.com/a.mp4 或 b23.tv/xxx
    if (raw.indexOf(".") > 0 && raw.indexOf(" ") < 0)
        return { url: "https://" + raw, error: "" };

    return { url: "", error: "无法识别的地址，请以 http:// 或 https:// 开头" };
}

function isNetworkUrl(url) {
    return startsWithAny(url, ["http://", "https://", "rtmp://", "rtmps://", "rtsp://"]);
}

function isLocalUrl(url) {
    var u = trim(url).toLowerCase();
    if (u.indexOf("file://") === 0) return true;
    return !hasScheme(u) && u.charAt(0) === "/";
}

function isStreamUrl(url) {
    var u = trim(url).toLowerCase().split("?")[0].split("#")[0];
    return /\.(m3u8|mpd)$/.test(u);
}

// 解析 Cookie 文本：支持 "a=b; c=d"、多行、"Cookie: a=b" 前缀。
// 返回 { pairs: [{name, value}], header: "a=b; c=d", warnings: [] }
function parseCookie(text) {
    var raw = String(text === null || text === undefined ? "" : text);
    raw = raw.replace(/^\s*Cookie\s*:\s*/i, "");
    var lines = raw.split(/[\n\r;]/);
    var pairs = [];
    var warnings = [];
    var seen = {};
    for (var i = 0; i < lines.length; ++i) {
        var part = trim(lines[i]);
        if (part.length === 0) continue;
        var eq = part.indexOf("=");
        if (eq <= 0) {
            warnings.push("已忽略无效 Cookie 片段: " + part.slice(0, 24));
            continue;
        }
        var name = trim(part.slice(0, eq));
        var value = trim(part.slice(eq + 1));
        if (!/^[A-Za-z0-9_.\-]+$/.test(name)) {
            warnings.push("已忽略非法 Cookie 名: " + name.slice(0, 24));
            continue;
        }
        if (name in seen) {
            pairs[seen[name]].value = value;
            continue;
        }
        seen[name] = pairs.length;
        pairs.push({ name: name, value: value });
    }
    var parts = [];
    for (var j = 0; j < pairs.length; ++j)
        parts.push(pairs[j].name + "=" + pairs[j].value);
    return { pairs: pairs, header: parts.join("; "), warnings: warnings };
}

function cookieCount(text) {
    return parseCookie(text).pairs.length;
}

// 构造传给播放器的请求头。只输出非空项。
// opts: { cookie, referer, userAgent, origin }
function buildHeaders(opts) {
    var o = opts || {};
    var headers = {};
    var warnings = [];

    var cookie = parseCookie(o.cookie);
    for (var i = 0; i < cookie.warnings.length; ++i)
        warnings.push(cookie.warnings[i]);
    if (cookie.header.length > 0) headers["Cookie"] = cookie.header;

    var referer = trim(o.referer);
    if (referer.length > 0) {
        if (!/^https?:\/\//i.test(referer)) warnings.push("Referer 必须以 http(s):// 开头，已忽略");
        else headers["Referer"] = referer;
    }

    var origin = trim(o.origin);
    if (origin.length > 0 && /^https?:\/\//i.test(origin)) headers["Origin"] = origin;

    var ua = trim(o.userAgent);
    headers["User-Agent"] = ua.length > 0 ? ua : DEFAULT_USER_AGENT;

    return { headers: headers, warnings: warnings };
}

function headerSummary(headers) {
    var names = [];
    for (var k in headers) {
        if (Object.prototype.hasOwnProperty.call(headers, k)) names.push(k);
    }
    return names.join(" / ");
}

function isBilibiliUrl(url) {
    return /(^|\.)bilibili\.com|(^|\.)bilivideo\.com|(^|\.)b23\.tv/i.test(trim(url));
}

function bilibiliDefaults() {
    return {
        referer: "https://www.bilibili.com/",
        userAgent: DEFAULT_USER_AGENT
    };
}

// 从地址里猜一个显示名
function displayNameFromUrl(url) {
    var u = trim(url);
    if (u.length === 0) return "网络媒体";
    var noQuery = u.split("?")[0].split("#")[0];
    var parts = noQuery.split("/");
    for (var i = parts.length - 1; i >= 0; --i) {
        if (parts[i].length > 0) {
            var name = parts[i];
            try {
                name = decodeURIComponent(name);
            } catch (e) {
                // 保留原始片段
            }
            if (name.length > 0) return name;
        }
    }
    return u;
}

function hostOf(url) {
    var m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#]+)/i.exec(trim(url));
    return m ? m[1] : "";
}

var AUDIO_EXTENSIONS = ["mp3", "flac", "wav", "m4a", "aac", "ogg", "oga", "opus", "ac3", "eac3", "dts", "mka", "ape", "wma", "amr", "mp2"];

function extensionOf(path) {
    var p = trim(path);
    var q = p.split("?")[0].split("#")[0];
    var slash = Math.max(q.lastIndexOf("/"), q.lastIndexOf("\\"));
    var base = slash >= 0 ? q.slice(slash + 1) : q;
    var dot = base.lastIndexOf(".");
    if (dot < 0 || dot === base.length - 1) return "";
    return base.slice(dot + 1).toLowerCase();
}

function isAudioExtension(path) {
    return AUDIO_EXTENSIONS.indexOf(extensionOf(path)) >= 0;
}

function audioHintFromUrl(url) {
    if (!isNetworkUrl(url)) return isAudioExtension(url);
    var ext = extensionOf(url);
    return AUDIO_EXTENSIONS.indexOf(ext) >= 0;
}
