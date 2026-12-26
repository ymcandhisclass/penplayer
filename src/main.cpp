#include <QGuiApplication>
#include <QImage>
#include <QQuickWindow>
#include <QDateTime>
#include <cstdio>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFontDatabase>
#include <QJsonDocument>
#include <QMutex>
#include <QMutexLocker>
#include <QStandardPaths>
#include <QTextStream>
#include <QTimer>
#include <QDebug>

#include "host.hpp"
#include "mpv.hpp"

#ifndef PENPLAYER_VERSION
#define PENPLAYER_VERSION "dev"
#endif

namespace {

QFile g_log_file;
QMutex g_log_mutex;

void messageHandler(QtMsgType type, const QMessageLogContext &context, const QString &message) {
  Q_UNUSED(context);
  const char *level = "info";
  switch (type) {
    case QtDebugMsg: level = "debug"; break;
    case QtInfoMsg: level = "info"; break;
    case QtWarningMsg: level = "warn"; break;
    case QtCriticalMsg: level = "crit"; break;
    case QtFatalMsg: level = "fatal"; break;
  }
  const QString line = QStringLiteral("[%1] %2 %3")
                           .arg(QDateTime::currentDateTime().toString("hh:mm:ss.zzz"))
                           .arg(level)
                           .arg(message);
  fprintf(stderr, "%s\n", line.toLocal8Bit().constData());
  fflush(stderr);
  QMutexLocker locker(&g_log_mutex);
  if (g_log_file.isOpen()) {
    g_log_file.write(line.toUtf8());
    g_log_file.write("\n");
    g_log_file.flush();
  }
}

QString readCookieSpec(const QString &spec) {
  if (!spec.startsWith('@')) return spec;
  const QString path = spec.mid(1);
  QFile file(path);
  if (!file.open(QIODevice::ReadOnly)) {
    qWarning() << "Cookie 文件读取失败:" << path;
    return QString();
  }
  const QString text = QString::fromUtf8(file.readAll());
  file.close();
  // Netscape cookie 文件：domain flag path secure expiry name value
  QStringList pairs;
  const QStringList lines = text.split('\n', Qt::SkipEmptyParts);
  for (const QString &raw : lines) {
    const QString line = raw.trimmed();
    if (line.isEmpty() || line.startsWith('#')) continue;
    const QStringList fields = line.split('\t');
    if (fields.size() >= 7) {
      const QString name = fields[5].trimmed();
      const QString value = fields[6].trimmed();
      if (!name.isEmpty() && !value.isEmpty()) pairs << (name + "=" + value);
    }
  }
  if (!pairs.isEmpty()) return pairs.join("; ");
  return text.trimmed();  // 直接当作 "a=b; c=d" 文本
}

QString firstExisting(const QStringList &candidates) {
  for (const QString &path : candidates) {
    if (!path.isEmpty() && QFileInfo::exists(path)) return path;
  }
  return QString();
}

QString resolveQmlDir(const QString &explicitDir, const QString &appDir, const QString &exeDir) {
  if (!explicitDir.isEmpty()) return explicitDir;
  const QString env = qEnvironmentVariable("PENPLAYER_QML_DIR");
  if (!env.isEmpty()) return env;
  const QString found = firstExisting({
      appDir + "/qml",
      exeDir + "/qml",
      exeDir + "/../share/penplayer/qml",
      QDir::currentPath() + "/qml",
  });
  return found;
}

QString defaultDataDir() {
  const QString env = qEnvironmentVariable("PENPLAYER_DATA_DIR");
  if (!env.isEmpty()) return env;
  if (QFileInfo::exists("/userdisk")) {
    const QString candidate = "/userdisk/PenPlayer";
    if (QDir().mkpath(candidate)) {
      QFile probe(candidate + "/.write-test");
      if (probe.open(QIODevice::WriteOnly)) {
        probe.close();
        probe.remove();
        return candidate;
      }
    }
  }
  const QString standard = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
  QDir().mkpath(standard);
  return standard.isEmpty() ? QDir::homePath() + "/.penplayer" : standard;
}

void loadBundledFonts(const QString &appDir, const QString &dataDir) {
  QFontDatabase database;
  const QStringList families = database.families();
  if (families.contains("Noto Sans SC")) return;
  const QStringList dirs = {appDir + "/fonts", dataDir + "/fonts"};
  QString firstFamily;
  for (const QString &dir : dirs) {
    QDir fontDir(dir);
    const QFileInfoList fonts =
        fontDir.entryInfoList({"*.otf", "*.ttf", "*.ttc"}, QDir::Files, QDir::Name);
    for (const QFileInfo &fi : fonts) {
      const int id = QFontDatabase::addApplicationFont(fi.absoluteFilePath());
      if (id < 0) continue;
      const QStringList loaded = QFontDatabase::applicationFontFamilies(id);
      if (!loaded.isEmpty() && firstFamily.isEmpty()) firstFamily = loaded.first();
    }
  }
  if (!firstFamily.isEmpty()) {
    QFont font = QGuiApplication::font();
    font.setFamily(firstFamily);
    QGuiApplication::setFont(font);
    qInfo() << "已加载字体:" << firstFamily;
  }
}

struct Options {
  QString url;
  QString cookie;
  QString referer;
  QString media;
  QString subtitle;
  QString dataDir;
  QString qmlDir;
  QString logFile;
  int width = 0;
  int height = 0;
  int fullscreen = -1;  // -1 未指定
  QString screenshot;   // 抓取自身窗口为 PNG（验收/排障用）
  int screenshotDelay = 1500;
  bool screenshotExit = false;
  bool showVersion = false;
  bool showHelp = false;
  QString pinyinKey;    // --pinyin <拼音串>：打印候选后退出（自检/CI 用）
  QString pinyinDict;   // --pinyin-dict <文件>：覆盖词典路径
  int pinyinLimit = 10;
};

Options parseOptions(int argc, char **argv) {
  Options options;
  const auto valueOf = [](const QString &arg) {
    const int eq = arg.indexOf('=');
    return eq >= 0 ? arg.mid(eq + 1) : QString();
  };
  for (int i = 1; i < argc; ++i) {
    QString arg = QString::fromLocal8Bit(argv[i]);
    if (!arg.startsWith('-')) {
      if (options.media.isEmpty()) options.media = arg;
      continue;
    }
    QString key = arg;
    QString value = valueOf(arg);
    const int eq = arg.indexOf('=');
    if (eq >= 0) key = arg.left(eq);
    const auto nextValue = [&](QString &target) {
      if (!value.isEmpty()) {
        target = value;
      } else if (i + 1 < argc) {
        target = QString::fromLocal8Bit(argv[++i]);
      }
    };
    if (key == "--url") nextValue(options.url);
    else if (key == "--cookie" || key == "--cookie-file") nextValue(options.cookie);
    else if (key == "--referer") nextValue(options.referer);
    else if (key == "--media") nextValue(options.media);
    else if (key == "--sub" || key == "--subtitle") nextValue(options.subtitle);
    else if (key == "--data-dir") nextValue(options.dataDir);
    else if (key == "--qml") nextValue(options.qmlDir);
    else if (key == "--log-file") nextValue(options.logFile);
    else if (key == "--width") {
      nextValue(value);
      options.width = value.toInt();
    } else if (key == "--height") {
      nextValue(value);
      options.height = value.toInt();
    }
    else if (key == "--windowed") options.fullscreen = 0;
    else if (key == "--fullscreen") options.fullscreen = 1;
    else if (key == "--screenshot") nextValue(options.screenshot);
    else if (key == "--screenshot-delay") {
      nextValue(value);
      options.screenshotDelay = value.toInt();
    } else if (key == "--screenshot-exit") options.screenshotExit = true;
    else if (key == "--version" || key == "-v") options.showVersion = true;
    else if (key == "--help" || key == "-h") options.showHelp = true;
    else if (key == "--pinyin") nextValue(options.pinyinKey);
    else if (key == "--pinyin-dict") nextValue(options.pinyinDict);
    else if (key == "--pinyin-limit") {
      nextValue(value);
      options.pinyinLimit = value.toInt();
    }
  }
  return options;
}

void printHelp() {
  QTextStream out(stdout);
  out << "PenPlayer " << PENPLAYER_VERSION << "\n"
      << "用法: penplayer [选项] [媒体文件]\n\n"
      << "  --url <地址>        直接打开网络/本地地址（http/https/m3u8/mpd/rtmp/file）\n"
      << "  --cookie <值|@文件> Cookie 请求头；@文件 支持 Netscape cookie 文本\n"
      << "  --referer <地址>    Referer 请求头\n"
      << "  --media <路径>      本地媒体文件（等价于位置参数）\n"
      << "  --sub <路径>        指定字幕文件\n"
      << "  --data-dir <目录>   配置与日志目录（默认 /userdisk/PenPlayer）\n"
      << "  --qml <目录>        覆盖 QML 目录（调试/开发用）\n"
      << "  --log-file <路径>   日志文件\n"
      << "  --width/--height    窗口尺寸（默认 800x254）\n"
      << "  --windowed          不使用全屏\n"
      << "  --screenshot <文件> 启动后抓取自身窗口为 PNG（排障/自动化验收）\n"
      << "  --screenshot-delay <毫秒>  截图延迟，默认 1500\n"
      << "  --screenshot-exit   截图后退出\n"
      << "  --version / --help  版本与帮助\n"
      << "  --pinyin <拼音>     打印该拼音的候选词后退出（自检/CI 用）\n"
      << "  --pinyin-dict <文件>  覆盖拼音词典路径\n";
}

}  // namespace

int main(int argc, char **argv) {
  QGuiApplication::setAttribute(Qt::AA_EnableHighDpiScaling);
  QGuiApplication app(argc, argv);
  QCoreApplication::setApplicationName("PenPlayer");
  QCoreApplication::setOrganizationName("PenPlayer");
  QCoreApplication::setApplicationVersion(PENPLAYER_VERSION);

  const bool mpvMode = looksLikeMpvInvocation(argc, argv);
  MpvOptions mpvOptions;
  if (mpvMode) {
    QStringList mpvArgs;
    for (int i = 1; i < argc; ++i) {
      const QString arg = QString::fromLocal8Bit(argv[i]);
      if (arg == "--mpv" || arg == "--mpv-compat") continue;
      mpvArgs << arg;
    }
    mpvOptions = parseMpvOptions(mpvArgs);
    if (mpvOptions.warnings.contains(QStringLiteral("__version__"))) {
      QTextStream(stdout) << "mpv " << PENPLAYER_VERSION << " (PenPlayer mpv-compat)\n";
      return 0;
    }
    for (const QString &warning : mpvOptions.warnings) qWarning().noquote() << "mpv-compat:" << warning;
    if (mpvOptions.files.isEmpty() && !mpvOptions.idle && mpvOptions.ipcServer.isEmpty()) {
      QTextStream(stderr) << "mpv: 没有输入文件（也没有 --idle / --input-ipc-server）\n";
      return 2;
    }
  }

  // 内部选项（--qml/--log-file/--data-dir 等）两种模式都解析，未知选项忽略
  const Options options = parseOptions(argc, argv);
  if (options.showVersion) {
    QTextStream(stdout) << PENPLAYER_VERSION << "\n";
    return 0;
  }
  if (options.showHelp) {
    printHelp();
    return 0;
  }

  // --pinyin：不开窗口，直接打印候选（CI / 排障用）
  if (!options.pinyinKey.isEmpty()) {
    PinyinDict dict;
    QString dictPath = options.pinyinDict;
    if (dictPath.isEmpty()) {
      const QString exeDir = QCoreApplication::applicationDirPath();
      const QStringList candidates = {
          exeDir + "/share/pinyin.dict", exeDir + "/../share/pinyin.dict",
          QDir::currentPath() + "/share/pinyin.dict"};
      for (const QString &path : candidates) {
        if (QFileInfo::exists(path)) { dictPath = path; break; }
      }
      if (dictPath.isEmpty()) dictPath = candidates.value(0);
    }
    if (!dict.load(dictPath)) {
      QTextStream(stderr) << "pinyin: " << dict.error() << "\n";
      return 4;
    }
    const QVariantList items = dict.candidates(options.pinyinKey, options.pinyinLimit);
    QTextStream out(stdout);
    for (const QVariant &item : items) {
      const QVariantMap row = item.toMap();
      out << row.value("word").toString() << "\t" << row.value("key").toString() << "\t"
          << row.value("freq").toInt() << "\t" << row.value("source").toString() << "\n";
    }
    return items.isEmpty() ? 5 : 0;
  }

  const QString exeDir = QCoreApplication::applicationDirPath();
  QString appDir = exeDir;
  if (!QFileInfo::exists(appDir + "/qml/main.qml") && QFileInfo::exists(exeDir + "/../qml/main.qml"))
    appDir = QDir::cleanPath(exeDir + "/..");

  const QString dataDir = options.dataDir.isEmpty() ? defaultDataDir() : options.dataDir;
  QDir().mkpath(dataDir);

  const QString logPath = options.logFile.isEmpty() ? dataDir + "/penplayer.log" : options.logFile;
  if (QFileInfo(logPath).size() > 2 * 1024 * 1024) QFile::remove(logPath);
  g_log_file.setFileName(logPath);
  g_log_file.open(QIODevice::Append | QIODevice::WriteOnly);
  qInstallMessageHandler(messageHandler);

  qInfo() << "PenPlayer" << PENPLAYER_VERSION << "启动: exe=" << exeDir << "app=" << appDir
          << "data=" << dataDir << "qml=" << resolveQmlDir(options.qmlDir, appDir, exeDir);

  loadBundledFonts(appDir, dataDir);

  Host host;
  host.setVersion(QStringLiteral(PENPLAYER_VERSION));
  host.setAppDir(appDir);
  host.setDataDir(dataDir);
  QString url = options.url;
  QString cookie = options.cookie;
  QString referer = options.referer;
  QString media = options.media;
  if (url.isEmpty()) url = qEnvironmentVariable("PENPLAYER_URL");
  if (cookie.isEmpty()) cookie = qEnvironmentVariable("PENPLAYER_COOKIE");
  if (referer.isEmpty()) referer = qEnvironmentVariable("PENPLAYER_REFERER");
  if (media.isEmpty()) media = qEnvironmentVariable("PENPLAYER_MEDIA");
  QString subtitle = options.subtitle;
  if (subtitle.isEmpty()) subtitle = qEnvironmentVariable("PENPLAYER_SUB");
  if (mpvMode) {
    const QString firstFile = mpvOptions.files.value(0);
    referer = mpvOptions.referer;
    host.setInitial(firstFile, mpvOptions.cookie, referer, QString(), mpvOptions.subtitleFile);
  } else {
    host.setInitial(url, readCookieSpec(cookie), referer, media, subtitle);
  }

  int width = options.width > 0 ? options.width : qEnvironmentVariableIntValue("PENPLAYER_WIDTH");
  int height = options.height > 0 ? options.height : qEnvironmentVariableIntValue("PENPLAYER_HEIGHT");
  host.setScreen(width, height);
  if (options.fullscreen >= 0) {
    host.setWindowFullscreen(options.fullscreen != 0);
  } else {
    const QByteArray envFullscreen = qgetenv("PENPLAYER_FULLSCREEN");
    host.setWindowFullscreen(envFullscreen.isEmpty() ? true : envFullscreen != "0");
  }

  QQmlApplicationEngine engine;
  const QString qmlDir = resolveQmlDir(options.qmlDir, appDir, exeDir);
  if (qmlDir.isEmpty()) {
    qCritical() << "找不到 QML 目录，请用 --qml 指定";
    return 3;
  }
  engine.addImportPath(qmlDir + "/modules");
  engine.addImportPath(appDir + "/qml/modules");
  // 非 mpv 模式也允许用 --input-ipc-server 被外部控制
  if (!mpvMode) {
    for (int i = 1; i < argc; ++i) {
      const QString arg = QString::fromLocal8Bit(argv[i]);
      if (arg.startsWith("--input-ipc-server=")) mpvOptions.ipcServer = arg.mid(19);
    }
  }
  auto *bridge = new MpvBridge(mpvOptions, mpvMode, &engine);
  engine.rootContext()->setContextProperty("host", &host);
  engine.rootContext()->setContextProperty("mpv", bridge);

  const QString mainQml = qmlDir + "/main.qml";
  engine.load(QUrl::fromLocalFile(mainQml));
  if (engine.rootObjects().isEmpty()) {
    qCritical() << "QML 加载失败:" << mainQml;
    return 2;
  }
  qInfo() << "QML 已加载，进入事件循环";
  if (!bridge->startIpc()) qWarning() << "mpv IPC 启动失败";

  if (!options.screenshot.isEmpty()) {
    QTimer::singleShot(options.screenshotDelay > 0 ? options.screenshotDelay : 1500, &engine,
                       [&engine, options]() {
                         auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().value(0));
                         if (!window) {
                           qWarning() << "找不到窗口，无法截图";
                           return;
                         }
                         const QImage image = window->grabWindow();
                         if (image.isNull()) {
                           qWarning() << "grabWindow() 返回空图";
                         } else if (!image.save(options.screenshot)) {
                           qWarning() << "截图保存失败:" << options.screenshot;
                         } else {
                           qInfo() << "截图已保存:" << options.screenshot << image.width() << "x"
                                   << image.height();
                         }
                         if (options.screenshotExit) QCoreApplication::quit();
                       });
  }

  const int code = app.exec();
  qInfo() << "退出，code=" << code;
  return code;
}
