#include "host.hpp"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QTimer>
#include <QJsonObject>
#include <QSaveFile>
#include <QStandardPaths>
#include <QProcess>
#include <QProcessEnvironment>
#include <QTextCodec>
#include <QUrl>
#include <QDebug>

namespace {

const QStringList kVideoExt = {
    "mp4", "mkv", "webm", "avi", "ts", "m2ts", "m4v", "mov", "flv",  "f4v",
    "mpg", "mpeg", "mpe", "m1v", "m2v", "vob", "3gp", "3g2", "rm",   "rmvb",
    "asf", "wmv", "ogv", "dv",  "mts", "mxf"};

const QStringList kAudioExt = {
    "mp3", "flac", "wav", "m4a", "aac", "ogg", "oga", "opus", "ac3",
    "eac3", "dts", "mka", "wma", "amr", "mp2", "ape", "wv",  "alac"};

const QStringList kSubtitleExt = {"ass", "ssa", "srt", "vtt", "lrc", "sub"};

bool containsIgnoreCase(const QStringList &list, const QString &value) {
  return list.contains(value, Qt::CaseInsensitive);
}

QString classifyExtension(const QString &ext) {
  if (containsIgnoreCase(kVideoExt, ext)) return QStringLiteral("video");
  if (containsIgnoreCase(kAudioExt, ext)) return QStringLiteral("audio");
  return QString();
}

QString childPath(const QString &parent, const QString &name) {
  if (parent.endsWith('/')) return parent + name;
  return parent + "/" + name;
}

}  // namespace

Host::Host(QObject *parent) : QObject(parent) {}

void Host::setDataDir(const QString &dir) {
  data_dir_ = dir;
  QDir().mkpath(data_dir_);
  detectMediaRoots();
  detectSubtitleFont();
}
void Host::setInitial(const QString &url, const QString &cookie, const QString &referer,
                      const QString &mediaPath, const QString &subtitle) {
  initial_url_ = url;
  initial_cookie_ = cookie;
  initial_referer_ = referer;
  initial_media_path_ = mediaPath;
  initial_subtitle_ = subtitle;
}

void Host::detectMediaRoots() {
  media_roots_.clear();
  const QStringList candidates = {
      "/userdisk/Music",
      "/userdisk/Video",
      "/userdisk/Videos",
      "/userdisk/Movies",
      "/userdisk/Download",
      "/userdisk/Downloads",
      "/userdisk/Music/Download",
      "/userdisk/PenPlayer/media",
      data_dir_ + "/media",
      "/storage/emulated/0/Music",
      "/storage/emulated/0/Download",
  };
  QDir dir;
  for (const QString &path : candidates) {
    if (dir.exists(path) && !media_roots_.contains(path)) media_roots_.append(path);
  }
  if (media_roots_.isEmpty() && QFileInfo::exists("/userdisk")) media_roots_.append("/userdisk");
  if (media_roots_.isEmpty()) {
    // 开发/桌面环境兜底：用户家目录
    QString home = QDir::homePath();
    if (!home.isEmpty()) media_roots_.append(home);
  }
}

void Host::detectSubtitleFont() {
  default_subtitle_font_.clear();
  const QStringList candidates = {
      "/usr/lib/fonts/NotoSansSC-Regular.otf",
      "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
      "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
      app_dir_ + "/fonts/NotoSansSC-Regular.otf",
      data_dir_ + "/fonts/NotoSansSC-Regular.otf",
  };
  for (const QString &path : candidates) {
    if (QFileInfo::exists(path)) {
      default_subtitle_font_ = path;
      return;
    }
  }
  // <app>/fonts 下任意字体文件
  QDir fontDir(app_dir_ + "/fonts");
  const QFileInfoList fonts = fontDir.entryInfoList({"*.otf", "*.ttf", "*.ttc"}, QDir::Files);
  if (!fonts.isEmpty()) default_subtitle_font_ = fonts.first().absoluteFilePath();
}

QVariantMap Host::listDir(const QString &path, const QString &kind) {
  QVariantMap out;
  QString abs = QDir::cleanPath(path.isEmpty() ? QDir::homePath() : path);
  QFileInfo info(abs);
  if (!info.isDir()) {
    abs = info.absolutePath();
    info = QFileInfo(abs);
  }
  out.insert("path", abs);
  out.insert("parent", parentOf(abs));
  QVariantList entries;

  QDir dir(abs);
  if (!dir.exists()) {
    out.insert("ok", false);
    out.insert("error", QStringLiteral("目录不存在: ") + abs);
    out.insert("entries", entries);
    return out;
  }

  const QFileInfoList infos = dir.entryInfoList(
      QDir::Dirs | QDir::Files | QDir::NoDotAndDotDot | QDir::Readable,
      QDir::DirsFirst | QDir::Name | QDir::IgnoreCase);

  for (const QFileInfo &fi : infos) {
    if (fi.fileName().startsWith('.')) continue;
    const bool isDir = fi.isDir();
    QString ext = isDir ? QString() : fi.suffix().toLower();
    if (!isDir) {
      const QString category = classifyExtension(ext);
      if (kind == "video" && category != "video") continue;
      if (kind == "audio" && category != "audio") continue;
      if (kind.isEmpty() || kind == "all") {
        if (category.isEmpty()) continue;  // «全部» 也只列音视频，避免夹杂无关文件
      }
    }
    QVariantMap entry;
    entry.insert("name", fi.fileName());
    entry.insert("path", fi.absoluteFilePath());
    entry.insert("isDir", isDir);
    entry.insert("size", static_cast<qlonglong>(isDir ? 0 : fi.size()));
    entry.insert("ext", ext);
    entries.append(entry);
    if (entries.size() >= 500) break;
  }
  out.insert("ok", true);
  out.insert("entries", entries);
  return out;
}

QString Host::configFilePath() const { return childPath(data_dir_, "config.json"); }

QVariantMap Host::loadConfig() {
  QVariantMap out;
  QFile file(configFilePath());
  if (!file.exists() || !file.open(QIODevice::ReadOnly)) return out;
  const QByteArray data = file.readAll();
  file.close();
  QJsonParseError error{};
  const QJsonDocument doc = QJsonDocument::fromJson(data, &error);
  if (error.error != QJsonParseError::NoError || !doc.isObject()) {
    qWarning() << "config.json 解析失败:" << error.errorString();
    return out;
  }
  return doc.object().toVariantMap();
}

bool Host::saveConfig(const QVariantMap &config) {
  if (data_dir_.isEmpty()) return false;
  QDir().mkpath(data_dir_);
  QSaveFile file(configFilePath());
  if (!file.open(QIODevice::WriteOnly)) {
    qWarning() << "无法写入配置:" << configFilePath();
    return false;
  }
  file.write(QJsonDocument(QJsonObject::fromVariantMap(config)).toJson(QJsonDocument::Indented));
  return file.commit();
}

QString Host::readTextFile(const QString &path) {
  QFile file(path);
  if (!file.open(QIODevice::ReadOnly)) {
    qWarning() << "读取失败:" << path;
    return QString();
  }
  constexpr qint64 kMax = 4 * 1024 * 1024;
  QByteArray data = file.size() > kMax ? file.read(kMax) : file.readAll();
  file.close();
  QString text = QString::fromUtf8(data);
  if (text.contains(QChar::ReplacementCharacter)) {
    if (QTextCodec *codec = QTextCodec::codecForName("GB18030")) {
      const QString alt = codec->toUnicode(data);
      if (!alt.contains(QChar::ReplacementCharacter)) text = alt;
    }
  }
  return text;
}

QVariantList Host::findSubtitles(const QString &mediaPath) {
  QVariantList out;
  const QFileInfo media(mediaPath);
  QDir dir(media.absolutePath());
  if (!dir.exists()) return out;
  const QStringList filters = [] {
    QStringList list;
    for (const QString &ext : kSubtitleExt) list << ("*." + ext);
    return list;
  }();
  const QFileInfoList infos =
      dir.entryInfoList(filters, QDir::Files | QDir::Readable, QDir::Name | QDir::IgnoreCase);
  for (const QFileInfo &fi : infos) {
    QVariantMap entry;
    entry.insert("name", fi.fileName());
    entry.insert("path", fi.absoluteFilePath());
    entry.insert("ext", fi.suffix().toLower());
    out.append(entry);
  }
  return out;
}

QString Host::parentOf(const QString &path) {
  const QString clean = QDir::cleanPath(path);
  if (clean.isEmpty() || clean == "/") return QString();
  const QString parent = QFileInfo(clean).absolutePath();
  if (parent == clean) return QString();
  return parent;
}

QString Host::pathFromUrl(const QString &url) {
  const QString text = url.trimmed();
  if (text.startsWith("file:", Qt::CaseInsensitive)) {
    const QUrl u(text);
    if (u.isLocalFile()) return u.toLocalFile();
    return text.mid(5);
  }
  if (text.contains("://")) return QString();
  return text;
}

bool Host::fileExists(const QString &path) {
  return !path.isEmpty() && QFileInfo::exists(pathFromUrl(path));
}

void Host::log(const QString &message) { qInfo().noquote() << "[qml]" << message; }

void Host::quit() { QCoreApplication::quit(); }

bool Host::restartWithSoftwareDecode() {
  if (qEnvironmentVariableIsSet("PENPLAYER_SOFT_RETRY")) {
    qWarning() << "已经在软解重试中，不再递归重启";
    return false;
  }
  const QStringList args = QCoreApplication::arguments();
  if (args.isEmpty()) return false;
  QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
  env.insert(QStringLiteral("FFPLAYER_HWDEC"), QStringLiteral("0"));
  env.insert(QStringLiteral("PENPLAYER_SOFT_RETRY"), QStringLiteral("1"));
  const QString program = args.value(0);
  const QStringList programArgs = args.mid(1);
  qInfo().noquote() << "硬解异常，使用软解重新启动:" << program;
  QProcess process;
  process.setProcessEnvironment(env);
  process.setProgram(program);
  process.setArguments(programArgs);
  process.setWorkingDirectory(QDir::currentPath());
  const bool started = process.startDetached();
  if (started) {
    // 给新进程一点时间窗口，再退出当前实例
    QTimer::singleShot(400, QCoreApplication::instance(), []() { QCoreApplication::quit(); });
  } else {
    qWarning() << "软解重启失败";
  }
  return started;
}

// ── 拼音输入法 ──────────────────────────────────────────────
QVariantList Host::pinyinCandidates(const QString &key, int max) {
  if (!pinyin_.isLoaded()) {
    QStringList paths;
    if (!data_dir_.isEmpty()) paths << childPath(data_dir_, "share/pinyin.dict");
    if (!app_dir_.isEmpty()) {
      paths << childPath(app_dir_, "share/pinyin.dict")
            << childPath(app_dir_, "qml/share/pinyin.dict");
    }
    for (const QString &path : paths) {
      if (QFileInfo::exists(path)) {
        if (pinyin_.load(path)) {
          qInfo().noquote() << "拼音词典已加载:" << path << pinyin_.wordCount() << "条";
        } else {
          qWarning().noquote() << "拼音词典加载失败:" << pinyin_.error();
        }
        break;
      }
    }
  }
  if (!pinyin_.isLoaded()) return QVariantList();
  return pinyin_.candidates(key, max > 0 ? max : 40);
}

QVariantMap Host::pinyinStatus() {
  QVariantMap out;
  out.insert(QStringLiteral("loaded"), pinyin_.isLoaded());
  out.insert(QStringLiteral("words"), pinyin_.wordCount());
  out.insert(QStringLiteral("path"), pinyin_.path());
  out.insert(QStringLiteral("error"), pinyin_.error());
  return out;
}
