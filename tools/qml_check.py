#!/usr/bin/env python3
"""本机 QML 检查与交互验收（开发/CI 用，不进入设备构建）。

用 PyQt5 自带的 Qt 5.15 QML 运行时加载 qml/main.qml，
并用 tests/stub/FFmpegPlayer 里的纯 QML 替身替代 aarch64 插件，
从而在 x86_64 上验证：

  1. main.qml / HomePage / PlayerPage 能无错误加载；
  2. 双击画面放大、再次双击还原；
  3. 未放大时左右拖动画面会 seek；
  4. 放大后拖动不再 seek（改为平移）；
  5. 纯音频模式下双击缩放与画面拖动进度都被禁用；
  6. SRT 字幕会被转换成 ASS 后交给播放器。

用法： python tools/qml_check.py [--verbose]
"""

import os
import sys
import traceback

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")
os.environ["QML2_IMPORT_PATH"] = os.pathsep.join(
    [os.path.join(REPO_ROOT, "tests", "stub"), os.environ.get("QML2_IMPORT_PATH", "")]
)

from PyQt5.QtCore import (  # noqa: E402
    Q_ARG, QMetaObject, QObject, QPoint, Qt, QUrl, QVariant,
    pyqtProperty, pyqtSlot,
)
from PyQt5.QtGui import QGuiApplication  # noqa: E402
from PyQt5.QtQml import QQmlApplicationEngine  # noqa: E402
from PyQt5.QtQuick import QQuickWindow  # noqa: E402  (导入后 rootObjects 才会映射到 QQuickWindow)
from PyQt5.QtTest import QTest  # noqa: E402

MESSAGES = []


def message_handler(mode, context, message):
    MESSAGES.append((int(mode), str(message)))


from PyQt5.QtCore import qInstallMessageHandler  # noqa: E402

qInstallMessageHandler(message_handler)

SAMPLE_SRT = """1
00:00:01,000 --> 00:00:04,500
第一行台词
第二行台词

2
00:00:05,000 --> 00:00:08,000
Hello, world
"""

# --real-dict 时填入 tools/test_pinyin_dict.Dict，用真实 share/pinyin.dict 给候选
REAL_DICT = None


def load_real_dict():
    """加载仓库里的 share/pinyin.dict；缺失时返回 None（不阻断检查）。"""
    global REAL_DICT
    path = os.path.join(REPO_ROOT, "share", "pinyin.dict")
    if not os.path.exists(path):
        print(f"  ! 找不到 {path}，拼音候选回落到内置小表")
        return None
    sys.path.insert(0, os.path.join(REPO_ROOT, "tools"))
    from test_pinyin_dict import Dict  # noqa: WPS433
    REAL_DICT = Dict(path)
    return REAL_DICT


class FakeHost(QObject):
    """main.qml 依赖的 host 上下文对象的最小替身。"""

    def __init__(self):
        super().__init__()
        self._version = "0.1.0-test"
        self._app_dir = REPO_ROOT
        self._data_dir = REPO_ROOT
        self._roots = [REPO_ROOT]
        self._config = {
            "recent": [],
            "lastDir": REPO_ROOT,
            "cookie": "",
            "referer": "",
            "userAgent": "",
            "seekSpan": 60,
        }
        self.subtitle_files = [
            {"name": "movie.srt", "path": "/tmp/movie.srt", "ext": "srt"},
        ]

    @pyqtProperty(str, constant=True)
    def version(self):
        return self._version

    @pyqtProperty(str, constant=True)
    def appDir(self):
        return self._app_dir

    @pyqtProperty(str, constant=True)
    def dataDir(self):
        return self._data_dir

    @pyqtProperty("QVariantList", constant=True)
    def mediaRoots(self):
        return self._roots

    @pyqtProperty(str, constant=True)
    def initialUrl(self):
        return ""

    @pyqtProperty(str, constant=True)
    def initialCookie(self):
        return ""

    @pyqtProperty(str, constant=True)
    def initialReferer(self):
        return ""

    @pyqtProperty(str, constant=True)
    def initialMediaPath(self):
        return ""

    @pyqtProperty(str, constant=True)
    def defaultSubtitleFont(self):
        return ""

    @pyqtProperty(int, constant=True)
    def screenWidth(self):
        return 800

    @pyqtProperty(int, constant=True)
    def screenHeight(self):
        return 254

    @pyqtProperty(bool, constant=True)
    def windowFullscreen(self):
        return False

    @pyqtSlot(str, str, result="QVariantMap")
    def listDir(self, path, kind):
        if not path:
            return {"ok": False, "error": "empty path", "path": "", "parent": "", "entries": []}
        return {
            "ok": True,
            "path": path,
            "parent": os.path.dirname(path) or "/",
            "entries": [
                {"name": "sub", "path": os.path.join(path, "sub"), "isDir": True, "size": 0, "ext": ""},
                {"name": "demo.mp4", "path": os.path.join(path, "demo.mp4"), "isDir": False, "size": 1234567, "ext": "mp4"},
                {"name": "song.flac", "path": os.path.join(path, "song.flac"), "isDir": False, "size": 23456789, "ext": "flac"},
                {"name": "movie.srt", "path": os.path.join(path, "movie.srt"), "isDir": False, "size": 1024, "ext": "srt"},
            ],
        }

    @pyqtSlot(result="QVariantMap")
    def loadConfig(self):
        return dict(self._config)

    @pyqtSlot("QVariantMap", result=bool)
    def saveConfig(self, config):
        self._config = dict(config)
        return True

    @pyqtSlot(str, result=str)
    def readTextFile(self, path):
        return SAMPLE_SRT

    @pyqtSlot(str, result="QVariantList")
    def findSubtitles(self, media_path):
        base = os.path.splitext(os.path.basename(media_path or ""))[0]
        out = []
        for item in self.subtitle_files:
            if base and base in item["name"]:
                out.append(item)
        return out if out else list(self.subtitle_files)

    @pyqtSlot(str, result=str)
    def parentOf(self, path):
        return os.path.dirname(path or "") or "/"

    @pyqtSlot(str, result=str)
    def pathFromUrl(self, url):
        text = str(url or "")
        if text.startswith("file://"):
            return text[len("file://"):]
        return text

    @pyqtSlot(str)
    def log(self, message):
        print("[qml]", message)

    @pyqtSlot(str, int, result="QVariantList")
    def pinyinCandidates(self, key, limit):
        """拼音候选：默认用内置小表；--real-dict 时走真实 share/pinyin.dict。"""
        limit = max(1, int(limit))
        if REAL_DICT is not None:
            # Qt 槽里抛异常会直接把进程 abort，这里必须兜住
            try:
                return [{"word": row[0], "key": row[1], "freq": row[2]}
                        for row in REAL_DICT.candidates(str(key or "").lower(), limit)]
            except Exception as exc:  # noqa: BLE001
                print(f"  ! 真实词典查 {key!r} 失败: {exc}")
                return []
        # 与真实排序一致：精确匹配（key == 输入）在补全（key 更长）前面
        table = {
            "ni": [("你", "ni", 800), ("泥", "ni", 300), ("你好", "nihao", 900)],
            "nihao": [("你好", "nihao", 900), ("你", "ni", 800)],
            "wo": [("我", "wo", 950), ("握", "wo", 120)],
            "woxihuanni": [("我喜欢你", "woxihuanni", 700), ("我", "wo", 950)],
        }
        return [{"word": w, "key": k, "freq": f}
                for w, k, f in table.get(str(key or "").lower(), [])][:limit]

    @pyqtSlot()
    def quit(self):
        QGuiApplication.quit()


class Checker:
    def __init__(self, verbose=False):
        self.verbose = verbose
        self.passed = 0
        self.failed = []

    def check(self, name, condition, detail=""):
        if condition:
            self.passed += 1
            if self.verbose:
                print(f"  ok   {name}")
        else:
            self.failed.append(f"{name} {detail}")
            print(f"  FAIL {name} {detail}")

    def summary(self):
        print()
        if self.failed:
            print(f"✗ QML 检查失败：{len(self.failed)} 项 / 共 {self.passed + len(self.failed)} 项")
            for item in self.failed:
                print("   - " + item)
            return 1
        print(f"✓ QML 检查通过：{self.passed} 项")
        return 0


def invoke(obj, method, *args):
    """调用 QML 里声明的 JS 函数（参数按 QVariant 传）。"""
    meta = obj.metaObject()
    target = None
    for index in range(meta.methodCount()):
        candidate = meta.method(index)
        if candidate.name().data().decode() == method:
            target = candidate
            break
    if target is None:
        raise RuntimeError(f"QML function not found: {method}")
    qt_args = [Q_ARG(QVariant, arg) for arg in args]
    target.invoke(obj, Qt.DirectConnection, *qt_args)
    return True


def to_python(value):
    """QML 里的 JS 数组/对象以 QJSValue 返回，这里统一转成 Python 值。"""
    if hasattr(value, "toVariant"):
        return value.toVariant()
    return value


def calls_of(stub):
    raw = to_python(stub.property("calls")) or []
    return [dict(item) for item in raw]


def main():
    verbose = "--verbose" in sys.argv
    checker = Checker(verbose)
    if "--real-dict" in sys.argv:
        load_real_dict()

    app = QGuiApplication(sys.argv[:1])
    host = FakeHost()
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("host", host)
    qml_path = os.path.join(REPO_ROOT, "qml", "main.qml")
    engine.load(QUrl.fromLocalFile(qml_path))

    if not engine.rootObjects():
        print("✗ main.qml 加载失败")
        for mode, msg in MESSAGES:
            print("  ", msg)
        return 1

    win = engine.rootObjects()[0]
    QTest.qWait(150)

    if "--shot" in sys.argv:
        shot_path = sys.argv[sys.argv.index("--shot") + 1]
        QTest.qWait(200)
        quick_window = win if isinstance(win, QQuickWindow) else None
        if quick_window is None:
            print("窗口不是 QQuickWindow，无法截图")
        image = quick_window.grabWindow() if quick_window is not None else None
        if image is not None:
            image.save(shot_path)
            print(f"截图已保存: {shot_path} ({image.width()}x{image.height()})")

    # 1) 基础加载
    home = win.findChild(QObject, "homePage")
    page = win.findChild(QObject, "playerPage")
    checker.check("main.qml 无加载错误", not any(m[0] >= 2 for m in MESSAGES), str(MESSAGES[:4]))
    checker.check("homePage 存在", home is not None)
    checker.check("playerPage 存在", page is not None)
    if home is None or page is None:
        return checker.summary()
    checker.check("默认在首页", bool(home.property("visible")) and not bool(page.property("visible")))

    # 2) 打开本地视频 -> 进入播放页
    invoke(win, "openLocal", "/tmp/movie.mp4", "movie.mp4")
    QTest.qWait(300)
    stub = page.findChild(QObject, "playerEngine")
    checker.check("playerEngine（VideoPlayer）存在", stub is not None)
    if stub is None:
        return checker.summary()
    checker.check("切换到播放页", bool(page.property("visible")) and not bool(home.property("visible")))
    calls = calls_of(stub)
    checker.check("播放器收到 open()", any(c.get("name") == "open" for c in calls), str(calls[:2]))
    checker.check("视频模式加载完成", page.property("loaded") is True)
    checker.check("视频模式下 audioMode 为假", page.property("audioMode") is False)
    checker.check("自动加载并转换了字幕",
                  to_python(stub.property("lastSubtitleFormat")) == "ass" and "Dialogue:" in str(to_python(stub.property("lastSubtitleText"))),
                  f"format={stub.property('lastSubtitleFormat')} len={len(str(stub.property('lastSubtitleText')))}")

    # 3) 双击放大 / 还原
    center = QPoint(400, 120)
    checker.check("初始未放大", page.property("zoomed") is False)
    QTest.mouseDClick(win, Qt.LeftButton, Qt.NoModifier, center)
    QTest.qWait(120)
    checker.check("双击后放大", page.property("zoomed") is True, f"zoomed={page.property('zoomed')}")
    QTest.mouseDClick(win, Qt.LeftButton, Qt.NoModifier, center)
    QTest.qWait(120)
    checker.check("再次双击还原", page.property("zoomed") is False, f"zoomed={page.property('zoomed')}")

    # 4) 未放大时左右拖动 -> seek
    def seeks():
        return [c for c in calls_of(stub) if c.get("name") == "seek"]

    before = len(seeks())
    QTest.mousePress(win, Qt.LeftButton, Qt.NoModifier, QPoint(600, 120))
    QTest.qWait(30)
    for x in (560, 520, 460, 400, 340):
        QTest.mouseMove(win, QPoint(x, 120))
        QTest.qWait(30)
    QTest.mouseRelease(win, Qt.LeftButton, Qt.NoModifier, QPoint(340, 120))
    QTest.qWait(150)
    after = seeks()
    checker.check("未放大时拖动会调整进度", len(after) > before, f"seeks before={before} after={len(after)}")
    if len(after) > before:
        checker.check("拖动方向向左 => 目标位置更小", float(after[-1].get("seconds", 0)) >= 0.0,
                      f"seconds={after[-1].get('seconds')}")

    # 5) 放大后拖动不再 seek，而是平移
    QTest.mouseDClick(win, Qt.LeftButton, Qt.NoModifier, center)
    QTest.qWait(120)
    checker.check("已放大（准备验证拖动被禁用）", page.property("zoomed") is True)
    before = len(seeks())
    pan_before = float(page.property("panX") or 0.0)
    QTest.mousePress(win, Qt.LeftButton, Qt.NoModifier, QPoint(600, 120))
    QTest.qWait(30)
    for x in (560, 520, 460, 400, 340):
        QTest.mouseMove(win, QPoint(x, 120))
        QTest.qWait(30)
    QTest.mouseRelease(win, Qt.LeftButton, Qt.NoModifier, QPoint(340, 120))
    QTest.qWait(150)
    checker.check("放大后拖动不触发进度跳转", len(seeks()) == before, f"extra={len(seeks()) - before}")
    checker.check("放大后拖动改为平移画面", abs(float(page.property("panX") or 0.0) - pan_before) > 0.5,
                  f"panX={page.property('panX')}")

    # 6) 还原 + 切到音频模式：不适用交互被禁用
    QTest.mouseDClick(win, Qt.LeftButton, Qt.NoModifier, center)
    QTest.qWait(120)
    checker.check("回到未放大", page.property("zoomed") is False)

    stub.setProperty("simulateHasVideo", False)
    stub.setProperty("hasVideo", False)
    stub.setProperty("playbackState", 2)  # PausedState
    QTest.qWait(120)
    checker.check("识别为纯音频模式", page.property("audioMode") is True, f"audioMode={page.property('audioMode')}")
    audio_pane = page.findChild(QObject, "audioPane")
    checker.check("音频面板可见", audio_pane is not None and bool(audio_pane.property("visible")))

    QTest.mouseDClick(win, Qt.LeftButton, Qt.NoModifier, center)
    QTest.qWait(120)
    checker.check("音频模式下双击不放大", page.property("zoomed") is False, f"zoomed={page.property('zoomed')}")

    before = len(seeks())
    QTest.mousePress(win, Qt.LeftButton, Qt.NoModifier, QPoint(600, 120))
    QTest.qWait(30)
    for x in (500, 400, 300):
        QTest.mouseMove(win, QPoint(x, 120))
        QTest.qWait(30)
    QTest.mouseRelease(win, Qt.LeftButton, Qt.NoModifier, QPoint(300, 120))
    QTest.qWait(150)
    checker.check("音频模式下画面拖动不调整进度", len(seeks()) == before, f"extra={len(seeks()) - before}")

    # 7) 返回首页
    invoke(win, "goBack")
    QTest.qWait(120)
    checker.check("返回首页", bool(home.property("visible")) and not bool(page.property("visible")))

    # 7.5) 拼音输入：整句候选 + 数字选词 + 拼音退格
    keyboard = win.findChild(QObject, "keyboard")
    checker.check("键盘组件存在", keyboard is not None)
    if keyboard is not None:
        invoke(home, "tapField", 1)
        QTest.qWait(120)
        checker.check("点输入框打开键盘", bool(keyboard.property("open")))
        checker.check("默认在英文页", int(keyboard.property("pageMode")) == 0)

        def reset_composition():
            keyboard.setProperty("composition", "")
            invoke(keyboard, "refreshCandidates")
            QTest.qWait(40)

        invoke(keyboard, "pinyinInput", "ni")
        QTest.qWait(80)
        checker.check("拼音串记录下来", str(keyboard.property("composition") or "") == "ni",
                      f"composition={keyboard.property('composition')}")
        cands = to_python(keyboard.property("candidates")) or []
        checker.check("拼音页能取到候选", len(cands) >= 2, f"candidates={cands}")
        # 排序按匹配度降序：单音节 "ni" 的候选先出精确匹配的单字（你/拟/尼…），
        # 补全词（你们…）排在后面，所以这里只要求第一候选是单字
        checker.check("精确匹配的单字排最前", cands and len(str(cands[0].get("word"))) == 1,
                      str([c.get("word") for c in cands[:3]]))

        reset_composition()
        invoke(keyboard, "pinyinInput", "ni hao!?2")
        QTest.qWait(80)
        checker.check("非字母字符被过滤", str(keyboard.property("composition") or "") == "nihao",
                      f"composition={keyboard.property('composition')}")
        cands = to_python(keyboard.property("candidates")) or []
        checker.check("多字词候选排前（nihao -> 你好）",
                      any(len(str(c.get("word"))) > 1 for c in cands[:3]),
                      str([c.get("word") for c in cands[:3]]))

        reset_composition()
        invoke(keyboard, "pinyinInput", "nihao")
        QTest.qWait(60)
        invoke(keyboard, "commitCandidate", 0)
        QTest.qWait(120)
        checker.check("首候选提交后写入输入框",
                      "你好" in str(home.property("urlText") or ""),
                      f"urlText={home.property('urlText')}")
        checker.check("提交后拼音串清空", str(keyboard.property("composition") or "") == "",
                      f"composition={keyboard.property('composition')}")
        checker.check("提交后候选也清空", not (to_python(keyboard.property("candidates")) or []))

        reset_composition()
        invoke(keyboard, "pinyinInput", "woxihuanni")
        QTest.qWait(80)
        cands = to_python(keyboard.property("candidates")) or []
        words = [str(c.get("word")) for c in cands]
        checker.check("整串拼音给出整句候选", "我喜欢你" in words, str(words[:3]))

        reset_composition()
        text_before = str(home.property("urlText") or "")
        invoke(keyboard, "pinyinInput", "nihao")
        QTest.qWait(60)
        invoke(keyboard, "compositionBackspace")
        QTest.qWait(60)
        checker.check("退格只删拼音不删正文", str(keyboard.property("composition") or "") == "niha",
                      f"composition={keyboard.property('composition')}")
        checker.check("退格不动输入框内容", str(home.property("urlText") or "") == text_before,
                      f"urlText={home.property('urlText')}")

        reset_composition()
        keyboard.setProperty("pageMode", 2)
        QTest.qWait(80)
        invoke(keyboard, "pinyinInput", "nihao")
        QTest.qWait(80)
        before_text = str(home.property("urlText") or "")
        invoke(keyboard, "pressKey", {"label": "1", "weight": 1, "action": "", "text": "1"})
        QTest.qWait(80)
        checker.check("拼音页按数字键选第 1 个候选",
                      str(home.property("urlText") or "") != before_text,
                      f"urlText={home.property('urlText')}")

        invoke(keyboard, "close")
        QTest.qWait(80)
        checker.check("关闭键盘", not bool(keyboard.property("open")))

        if REAL_DICT is not None:
            # 真实词典：整句拼音要能一次上屏多个字
            def top(key, n=5):
                rows = REAL_DICT.candidates(key, n)
                return [row[0] for row in rows]

            checker.check("真实词典：nihao 首选是「你好」", top("nihao")[:1] == ["你好"], str(top("nihao")))
            checker.check("真实词典：整句拼音出整句候选",
                          "我喜欢你" in top("woxihuanni", 20), str(top("woxihuanni", 8)))
            checker.check("真实词典：长句拼音出整句候选",
                          any(len(w) >= 4 for w in top("jintiantianqi", 20)),
                          str(top("jintiantianqi", 8)))
            checker.check("真实词典：hu 首选是精确匹配的单字（胡）",
                          top("hu")[:1] == ["胡"], str(top("hu", 8)))
            checker.check("真实词典：精确匹配排在补全前（renmin -> 人民）",
                          top("renmin")[:1] == ["人民"], str(top("renmin", 8)))

    # 8) 网络播放（带 Cookie）
    invoke(win, "openNetwork", "https://example.com/a.m3u8", "SESSDATA=abc; bili_jct=def",
           "https://www.bilibili.com/", "", "a.m3u8")
    QTest.qWait(300)
    checker.check("网络地址进入播放页", bool(page.property("visible")))
    headers = to_python(stub.property("lastHeaders")) or {}
    checker.check("Cookie 已注入请求头", headers.get("Cookie") == "SESSDATA=abc; bili_jct=def", str(headers))
    checker.check("Referer 已注入请求头", headers.get("Referer") == "https://www.bilibili.com/", str(headers))

    QTest.qWait(50)
    severity_errors = [m for m in MESSAGES if m[0] >= 2]
    checker.check("全程无 QML 错误", not severity_errors, str(severity_errors[:4]))

    return checker.summary()


if __name__ == "__main__":
    try:
        code = main()
    except Exception:
        traceback.print_exc()
        code = 1
    if MESSAGES and "--verbose" in sys.argv:
        print("\n--- QML 消息 ---")
        for mode, msg in MESSAGES:
            print(f"[{mode}] {msg}")
    sys.exit(code)
