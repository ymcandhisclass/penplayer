// Node 侧单测：直接加载 qml/js/*.js 里的纯函数并断言。
// 运行： node --test tests/js/run_tests.mjs  或  node tests/js/run_tests.mjs
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, "../..");

function loadQmlJs(relPath, sandbox) {
  const full = resolve(root, relPath);
  const source = readFileSync(full, "utf8")
    .split("\n")
    .filter((line) => !line.trimStart().startsWith(".pragma"))
    .join("\n");
  vm.runInContext(source, sandbox, { filename: full });
  return sandbox;
}

const sandbox = vm.createContext({ console });
loadQmlJs("qml/js/interaction.js", sandbox);
loadQmlJs("qml/js/net.js", sandbox);
loadQmlJs("qml/js/subtitle.js", sandbox);

const {
  formatTime, formatBytes, formatSpeed, nextSpeed, speedLabel, seekSpanSeconds,
  dragSeekTarget, canDragSeek, toggleZoom, zoomScale, classifyDrag, clampPan,
  progressFraction, seekDeltaLabel, canZoom, normalizedSeekSpan, clamp,
} = sandbox;
const {
  normalizeUrl, isNetworkUrl, isLocalUrl, isStreamUrl, parseCookie, cookieCount,
  buildHeaders, headerSummary, isBilibiliUrl, bilibiliDefaults, displayNameFromUrl,
  extensionOf, isAudioExtension, audioHintFromUrl,
} = sandbox;
const {
  parseTimestamp, formatAssTime, convertToAss, prepare, autoPickSubtitle,
  delayLabel, isNativeFormat, isSubtitleFile, baseNameNoExt,
} = sandbox;

let passed = 0;
const failures = [];

function check(name, actual, expected) {
  const ok = JSON.stringify(actual) === JSON.stringify(expected);
  if (ok) passed += 1;
  else failures.push(`${name}\n  expected: ${JSON.stringify(expected)}\n  actual:   ${JSON.stringify(actual)}`);
}

function ok(name, condition) {
  check(name, Boolean(condition), true);
}

function throws(name, fn) {
  try {
    fn();
    failures.push(`${name}\n  expected throw, got none`);
  } catch (e) {
    passed += 1;
  }
}

// ── interaction ─────────────────────────────────────────────
check("formatTime(0)", formatTime(0), "00:00");
check("formatTime(65)", formatTime(65), "01:05");
check("formatTime(3661)", formatTime(3661), "1:01:01");
check("formatTime(unknown)", formatTime(NaN), "--:--");
check("formatTime(negative)", formatTime(-1), "--:--");
check("formatBytes(0)", formatBytes(0), "0 B");
check("formatBytes(1536)", formatBytes(1536), "1.5 KB");
check("formatBytes(5242880)", formatBytes(5242880), "5 MB");
check("formatSpeed(2048)", formatSpeed(2048), "2 KB/s");
check("formatSpeed(0)", formatSpeed(0), "");
check("nextSpeed(1)", nextSpeed(1), 1.25);
check("nextSpeed(2)", nextSpeed(2), 0.5);
check("nextSpeed(0.5)", nextSpeed(0.5), 0.75);
check("speedLabel(1)", speedLabel(1), "1x");
check("speedLabel(1.25)", speedLabel(1.25), "1.25x");
check("seekSpanSeconds(7200,60)", seekSpanSeconds(7200, 60), 60);
check("seekSpanSeconds(30,60)", seekSpanSeconds(30, 60), 15);
check("seekSpanSeconds(0,60)", seekSpanSeconds(0, 60), 60);
check("seekSpanSeconds(4,60)", seekSpanSeconds(4, 60), 8);
check("dragSeekTarget 中点", dragSeekTarget(100, 400, 800, 7200, 60), 130);
check("dragSeekTarget 左边界", dragSeekTarget(5, -800, 800, 7200, 60), 0);
check("dragSeekTarget 右边界", dragSeekTarget(7195, 800, 800, 7200, 60), 7200);
check("dragSeekTarget 未知时长", dragSeekTarget(3, 800, 800, 0, 60) > 3, true);
check("canDragSeek basic", canDragSeek({ zoomed: false, audioMode: false, duration: 100, playing: true }), true);
check("canDragSeek zoomed", canDragSeek({ zoomed: true, audioMode: false, duration: 100, playing: true }), false);
check("canDragSeek audio", canDragSeek({ zoomed: false, audioMode: true, duration: 100, playing: true }), false);
check("canDragSeek no duration", canDragSeek({ zoomed: false, audioMode: false, duration: 0, playing: true }), false);
check("canDragSeek stopped", canDragSeek({ zoomed: false, audioMode: false, duration: 100, playing: false }), false);
check("canDragSeek buffering", canDragSeek({ zoomed: false, audioMode: false, duration: 100, playing: true, buffering: true }), false);
check("canDragSeek empty", canDragSeek(null), false);
check("toggleZoom(0)", toggleZoom(0), 1);
check("toggleZoom(1)", toggleZoom(1), 0);
check("toggleZoom(0.5)", toggleZoom(0.5), 0);
check("zoomScale(0)", zoomScale(0), 1);
check("zoomScale(1)", zoomScale(1), 2);
check("classifyDrag horizontal", classifyDrag(30, 2, 14), 1);
check("classifyDrag vertical", classifyDrag(2, 30, 14), 2);
check("classifyDrag tiny", classifyDrag(5, 5, 14), 0);
check("classifyDrag diagonal", classifyDrag(18, 18, 14), 0);
check("clampPan", clampPan(500, 400, 800), 200);
check("clampPan small content", clampPan(50, 800, 800), 0);
check("progressFraction", progressFraction(25, 100), 0.25);
check("progressFraction unknown", progressFraction(25, 0), -1);
check("progressFraction clamp", progressFraction(200, 100), 1);
check("seekDeltaLabel sec", seekDeltaLabel(12), "+12s");
check("seekDeltaLabel min", seekDeltaLabel(-65), "-01:05");
check("canZoom ok", canZoom(false, false, true), true);
check("canZoom audio", canZoom(true, false, true), false);
check("canZoom loading", canZoom(false, true, true), false);
check("normalizedSeekSpan bad", normalizedSeekSpan(0), 60);
check("normalizedSeekSpan cap", normalizedSeekSpan(9999), 600);
check("clamp", clamp(5, 0, 3), 3);

// ── net ─────────────────────────────────────────────────────
check("normalizeUrl https", normalizeUrl("https://a.com/b.mp4").url, "https://a.com/b.mp4");
check("normalizeUrl trim", normalizeUrl("  https://a.com/b.mp4  ").url, "https://a.com/b.mp4");
check("normalizeUrl 补协议", normalizeUrl("example.com/a.mp4").url, "https://example.com/a.mp4");
check("normalizeUrl 本地路径", normalizeUrl("/userdisk/a.mp4").url, "file:///userdisk/a.mp4");
check("normalizeUrl 空", normalizeUrl("").error.length > 0, true);
check("normalizeUrl ftp", normalizeUrl("ftp://a/b").error.length > 0, true);
check("normalizeUrl 空格", normalizeUrl("http://a b").error.length > 0, true);
check("normalizeUrl 换行", normalizeUrl("https://a.com/\nstress").url, "https://a.com/stress");
ok("isNetworkUrl", isNetworkUrl("https://a.com/x") && !isNetworkUrl("file:///a"));
ok("isLocalUrl", isLocalUrl("file:///a.mp4") && isLocalUrl("/userdisk/a.mp4") && !isLocalUrl("https://a"));
ok("isStreamUrl", isStreamUrl("https://a/x.m3u8?token=1") && isStreamUrl("https://a/x.mpd") && !isStreamUrl("https://a/x.mp4"));
check("parseCookie 基本", parseCookie("SESSDATA=abc; bili_jct=def").header, "SESSDATA=abc; bili_jct=def");
check("parseCookie 前缀", parseCookie("Cookie: a=1").header, "a=1");
check("parseCookie 多行", parseCookie("a=1\nb=2").pairs.length, 2);
check("parseCookie 无效片段", parseCookie("junk; a=1").pairs.length, 1);
check("parseCookie 无效片段警告", parseCookie("junk; a=1").warnings.length, 1);
check("parseCookie 重复覆盖", parseCookie("a=1; a=2").header, "a=2");
check("cookieCount", cookieCount("a=1; b=2; c=3"), 3);
check("cookieCount 空", cookieCount(""), 0);
const h1 = buildHeaders({ cookie: "SESSDATA=abc", referer: "https://www.bilibili.com/", userAgent: "" });
check("buildHeaders cookie", h1.headers.Cookie, "SESSDATA=abc");
check("buildHeaders referer", h1.headers.Referer, "https://www.bilibili.com/");
ok("buildHeaders 默认 UA", h1.headers["User-Agent"].length > 10);
const h2 = buildHeaders({ referer: "javascript:alert(1)" });
check("buildHeaders 非法 referer 警告", h2.warnings.length, 1);
check("buildHeaders 不输出空 cookie", "Cookie" in buildHeaders({}).headers, false);
check("headerSummary", headerSummary({ Cookie: "a=1", Referer: "b" }), "Cookie / Referer");
ok("isBilibiliUrl", isBilibiliUrl("https://www.bilibili.com/video/BV1xx"));
ok("isBilibiliUrl 非", !isBilibiliUrl("https://example.com"));
ok("bilibiliDefaults", bilibiliDefaults().referer.indexOf("bilibili") > 0);
check("displayNameFromUrl", displayNameFromUrl("https://a.com/b/c%20d.mp4?x=1"), "c d.mp4");
check("extensionOf", extensionOf("/a/b/C.MP4"), "mp4");
ok("isAudioExtension", isAudioExtension("/a/b.flac") && !isAudioExtension("/a/b.mp4"));
ok("audioHintFromUrl", audioHintFromUrl("https://a/b.m4a") && !audioHintFromUrl("https://a/b.m3u8"));

// ── subtitle ────────────────────────────────────────────────
check("parseTimestamp srt", parseTimestamp("00:00:01,500"), 1.5);
check("parseTimestamp 单数字时", parseTimestamp("0:00:01,000"), 1);
check("parseTimestamp vtt", parseTimestamp("00:01:02.250"), 62.25);
check("parseTimestamp 无小时", parseTimestamp("01:02.500"), 62.5);
check("parseTimestamp 空", parseTimestamp(""), -1);
check("parseTimestamp 乱码", parseTimestamp("abc"), -1);
check("formatAssTime 0", formatAssTime(0), "0:00:00.00");
check("formatAssTime 3661.5", formatAssTime(3661.5), "1:01:01.50");
check("formatAssTime 65.25", formatAssTime(65.25), "0:01:05.25");

const srt = [
  "1",
  "00:00:01,000 --> 00:00:03,500",
  "第一行",
  "第二行",
  "",
  "2",
  "00:00:04,000 --> 00:00:06,000",
  "<i>斜体</i> &amp; 转义",
  "",
].join("\r\n");
const converted = convertToAss(srt, "srt", { playResX: 800, playResY: 254 });
check("convertToAss count", converted.count, 2);
ok("convertToAss header", converted.ass.indexOf("[V4+ Styles]") > 0);
ok("convertToAss 第一句", converted.ass.indexOf("Dialogue: 0,0:00:01.00,0:00:03.50,Default,,0,0,0,,第一行\\N第二行") > 0);
ok("convertToAss 去标签", converted.ass.indexOf("斜体 & 转义") > 0);
check("convertToAss 空文本", convertToAss("no subtitles here", "srt").count, 0);
ok("convertToAss 空文本警告", convertToAss("x", "srt").warning.length > 0);

const vtt = [
  "WEBVTT",
  "",
  "00:00:02.000 --> 00:00:04.000 align:start position:0%",
  "VTT 字幕",
  "",
].join("\n");
check("vtt count", convertToAss(vtt, "vtt").count, 1);
check("prepare ass 透传", prepare("@...", "ass").mode, "native");
check("prepare lrc 透传", prepare("[00:01.00]x", "lrc").mode, "native");
check("prepare srt 转换", prepare(srt, "srt").mode, "ass");
check("prepare 未知", prepare(srt, "sbv").mode, "skip");
ok("isNativeFormat", isNativeFormat("ass") && isNativeFormat("lrc") && !isNativeFormat("srt"));
ok("isSubtitleFile", isSubtitleFile("/a/b.srt") && !isSubtitleFile("/a/b.mp4"));
check("baseNameNoExt", baseNameNoExt("/a/movie.chs.srt"), "movie.chs");

const candidates = [
  { path: "/v/movie.srt" },
  { path: "/v/movie.ass" },
  { path: "/v/movie.en.srt" },
  { path: "/v/other.vtt" },
];
check("autoPick 同优先级最高", autoPickSubtitle(candidates, "/v/movie.mkv").path, "/v/movie.ass");
check("autoPick 无同名时不乱选", autoPickSubtitle(candidates, "/v/something.mp4"), null);
check("autoPick 共享前缀时选同前缀", autoPickSubtitle(candidates, "/v/movie.en.mp4").path, "/v/movie.en.srt");
check("autoPick 单个候选", autoPickSubtitle([{ path: "/v/only.srt" }], "/v/none.mp4").path, "/v/only.srt");
check("autoPick 空", autoPickSubtitle([], "/v/none.mp4"), null);
check("autoPick 无候选对象", autoPickSubtitle(null, "/v/none.mp4"), null);
ok("delayLabel +", delayLabel(0.5) === "字幕 +0.5s");
ok("delayLabel -", delayLabel(-1.5) === "字幕 -1.5s");

// ── 结果 ────────────────────────────────────────────────────
if (failures.length === 0) {
  console.log(`\n✓ 全部通过：${passed} 项断言`);
} else {
  console.error(`\n✗ ${failures.length} 项失败 / 共 ${passed + failures.length} 项\n`);
  for (const f of failures) console.error(" - " + f + "\n");
  process.exitCode = 1;
}
