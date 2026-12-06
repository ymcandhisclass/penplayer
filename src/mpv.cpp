#include "mpv.hpp"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHostAddress>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QLocalServer>
#include <QLocalSocket>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>
#include <QDebug>

namespace {

QString baseName(const QString &path) {
  const int slash = path.lastIndexOf('/');
  return slash >= 0 ? path.mid(slash + 1) : path;
}

// "12.5" / "1:30" / "00:01:30" / "50%" / "+30" / "-30" -> 秒
double parseTimeValue(const QString &raw, bool *percent, bool *relative) {
  QString text = raw.trimmed();
  if (percent) *percent = false;
  if (relative) *relative = false;
  if (text.isEmpty()) return 0;
  if (text.endsWith('%')) {
    if (percent) *percent = true;
    text.chop(1);
    return text.toDouble();
  }
  if (text.startsWith('+') || text.startsWith('-')) {
    if (relative) *relative = true;
  }
  const QStringList parts = text.split(':');
  if (parts.size() == 1) return text.toDouble();
  double seconds = 0;
  for (const QString &part : parts) {
    seconds = seconds * 60 + part.toDouble();
  }
  return seconds;
}

bool truthy(const QString &value) {
  const QString v = value.trimmed().toLower();
  return v.isEmpty() || v == "yes" || v == "true" || v == "1" || v == "on";
}

QString mediaTitleForUrl(const QString &url) {
  QUrl u(url);
  if (u.isLocalFile()) {
    const QString name = QFileInfo(u.toLocalFile()).fileName();
    if (!name.isEmpty()) return name;
  }
  QString path = u.path();
  const int slash = path.lastIndexOf('/');
  if (slash >= 0 && slash + 1 < path.size()) {
    path = path.mid(slash + 1);
    return QUrl::fromPercentEncoding(path.toUtf8());
  }
  return url;
}

}  // namespace

bool looksLikeMpvInvocation(int argc, char **argv) {
  if (argc > 0) {
    const QString name = baseName(QString::fromLocal8Bit(argv[0]));
    if (name == "mpv" || name.startsWith("mpv.")) return true;
  }
  for (int i = 1; i < argc; ++i) {
    const QString arg = QString::fromLocal8Bit(argv[i]);
    if (arg == "--mpv-compat" || arg == "--mpv") return true;
  }
  return false;
}

MpvOptions parseMpvOptions(const QStringList &args) {
  MpvOptions options;
  for (int i = 0; i < args.size(); ++i) {
    QString arg = args.at(i);
    if (arg == "--") {
      for (++i; i < args.size(); ++i) options.files << args.at(i);
      break;
    }
    if (!arg.startsWith("--")) {
      if (arg.startsWith('-')) continue;  // 短选项忽略
      options.files << arg;
      continue;
    }
    QString key = arg.mid(2);
    QString value;
    const int eq = key.indexOf('=');
    if (eq >= 0) {
      value = key.mid(eq + 1);
      key = key.left(eq);
    }
    bool negated = false;
    if (key.startsWith("no-")) {
      negated = true;
      key = key.mid(3);
    }
    const auto takeValue = [&]() -> QString {
      if (!value.isNull()) return value;
      if (i + 1 < args.size() && !args.at(i + 1).startsWith("--")) return args.at(++i);
      return QString();
    };

    // 这些是「有值但我们忽略」的选项：用空格写法时也要吃掉值，否则会被当成文件名
    const QStringList ignoredWithValue = {
        "vo", "ao", "hwdec", "gpu-api", "gpu-context", "video-sync", "cache",
        "cache-dir", "cache-on-disk", "demuxer-max-bytes", "demuxer-max-back-bytes",
        "demuxer-lavf-o", "audio-buffer", "audio-device", "alang", "slang",
        "display-fps", "vd-lavc-threads", "tls-verify", "ytdl", "ytdl-format",
        "config-dir", "input-conf", "script", "script-opts", "input-terminal",
        "terminal", "msg-level", "log-file", "geometry", "screen", "ontop",
        "osd-level", "sub-pos", "sub-font", "sub-font-size", "panscan",
        "video-zoom", "video-pan-x", "video-pan-y", "network-timeout",
        "hls-bitrate", "demuxer", "demuxer-thread", "audio-channels", "playlist",
        "include", "external-file", "sub-auto", "audio-file-paths", "sub-file-paths",
        // PenPlayer 自己的选项，别让它们后面的值被当成文件名
        "qml", "data-dir", "screenshot", "screenshot-delay", "width", "height"};
    if (ignoredWithValue.contains(key) && value.isNull() && i + 1 < args.size() &&
        !args.at(i + 1).startsWith("--")) {
      ++i;  // 吃掉值
    }
    if (key == "version" || key == "v") {
      options.warnings << "__version__";
    } else if (key == "mpv" || key == "mpv-compat") {
      continue;
    } else if (key == "start") {
      bool percent = false;
      bool relative = false;
      options.startSeconds = parseTimeValue(takeValue(), &percent, &relative);
      options.startPercent = percent;
    } else if (key == "end") {
      options.endSeconds = parseTimeValue(takeValue(), nullptr, nullptr);
    } else if (key == "speed" || key == "playback-speed") {
      options.speed = takeValue().toDouble();
      if (options.speed <= 0) options.speed = 1.0;
    } else if (key == "volume") {
      options.volume = takeValue().toDouble();
    } else if (key == "mute") {
      options.muted = negated ? false : (value.isNull() ? true : truthy(value));
    } else if (key == "pause") {
      options.pause = negated ? false : (value.isNull() ? true : truthy(value));
    } else if (key == "idle") {
      options.idle = negated ? false : (value.isNull() ? true : truthy(value));
    } else if (key == "keep-open") {
      const QString v = value.isNull() ? QString() : value.toLower();
      options.keepOpen = negated ? false : (v.isEmpty() ? true : (v == "yes" || v == "always" || v == "true"));
    } else if (key == "fullscreen" || key == "fs") {
      // 设备本来就是全屏，仅接受
    } else if (key == "title") {
      options.title = takeValue();
    } else if (key == "sub-file" || key == "subfile") {
      options.subtitleFile = takeValue();
    } else if (key == "audio-file" || key == "audiofile") {
      options.audioFiles << takeValue();
    } else if (key == "http-header-fields" || key == "http-header-fields-append") {
      const QString v = takeValue();
      for (const QString &part : v.split('\n')) {
        for (const QString &item : part.split(',')) {
          const QString trimmed = item.trimmed();
          if (!trimmed.isEmpty()) options.headerFields << trimmed;
        }
      }
    } else if (key == "referrer" || key == "referer") {
      options.referer = takeValue();
    } else if (key == "user-agent") {
      options.userAgent = takeValue();
    } else if (key == "input-ipc-server") {
      options.ipcServer = takeValue();
    } else if (key == "video" || key == "vid") {
      const QString v = negated ? QString() : value;
      if (negated || v == "no" || v == "0" || v == "none") options.noVideo = true;
    } else if (key == "audio" || key == "aid") {
      const QString v = negated ? QString() : value;
      if (negated || v == "no" || v == "0" || v == "none") options.noAudio = true;
    } else if (key == "vo" || key == "ao" || key == "hwdec" || key == "gpu-api" ||
               key == "gpu-context" || key == "video-sync" || key == "cache" ||
               key == "demuxer-max-bytes" || key == "demuxer-max-back-bytes" ||
               key == "audio-buffer" || key == "audio-device" || key == "alang" ||
               key == "slang" || key == "display-fps" || key == "vd-lavc-threads" ||
               key == "opengl" || key == "tls-verify" || key == "ytdl" ||
               key == "config" || key == "input-conf" || key == "script" ||
               key == "input-terminal" || key == "terminal" || key == "really-quiet" ||
               key == "quiet" || key == "msg-level" || key == "log-file" ||
               key == "no-border" || key == "border" || key == "force-window" ||
               key == "geometry" || key == "screen" || key == "ontop" ||
               key == "no-osc" || key == "osc" || key == "osd-level" ||
               key == "no-sub" || key == "sub" || key == "sub-delay" ||
               key == "sub-visibility" || key == "sub-pos" || key == "sub-font" ||
               key == "sub-font-size" || key == "no-keepaspect" || key == "keepaspect" ||
               key == "panscan" || key == "video-zoom" || key == "video-pan-x" ||
               key == "video-pan-y" || key == "loop" || key == "loop-file" ||
               key == "loop-playlist" || key == "no-loop" || key == "no-loop-file" ||
               key == "no-loop-playlist" || key == "playlist" || key == "demuxer-lavf-o" ||
               key == "cache-on-disk" || key == "network-timeout" || key == "hls-bitrate") {
      if (key == "log-file") options.logFile = takeValue();
      else if (key == "loop") {
        if (negated) options.loopCount = 0;
        else {
          const QString v = value.isNull() ? QString() : value.toLower();
          if (v.isEmpty()) options.loopCount = -1;
          else options.loopCount = (v == "inf" || v == "yes" || v == "true" || v == "always") ? -1 : v.toInt();
        }
      }
      else if (key == "loop-file") {
        const QString v = value.isNull() ? QString() : value.toLower();
        options.loopFile = !negated && (v.isEmpty() ? true : (v == "inf" || v == "yes" || v == "always" || v.toInt() > 0));
        if (v == "inf" || v == "yes" || v == "always") options.loopCount = -1;
      } else if (key == "loop-playlist") {
        const QString v = value.isNull() ? QString() : value.toLower();
        options.loopPlaylist = !negated && (v.isEmpty() ? true : (v == "inf" || v == "yes" || v == "always"));
        if (v == "inf" || v == "yes" || v == "always") options.loopCount = -1;
      }
      else { options.warnings << (QStringLiteral("忽略不支持的选项 --") + key); }
    } else if (key == "no-loop" || key == "no-loop-file" || key == "no-loop-playlist") {
      continue;
    } else {
      options.warnings << (QStringLiteral("忽略不支持的选项 --") + (negated ? "no-" : "") + key);
    }
  }
  // 从 header-fields 里提取 Cookie
  for (const QString &field : options.headerFields) {
    if (field.toLower().startsWith("cookie:")) {
      const QString cookie = field.mid(7).trimmed();
      if (!cookie.isEmpty()) options.cookie = cookie;
    }
  }
  return options;
}

MpvBridge::MpvBridge(const MpvOptions &options, bool mpvMode, QObject *parent)
    : QObject(parent), options_(options), mpv_mode_(mpvMode) {
  properties_.insert("pause", options.pause);
  properties_.insert("volume", options.volume);
  properties_.insert("mute", options.muted);
  properties_.insert("speed", options.speed);
  properties_.insert("time-pos", 0.0);
  properties_.insert("duration", 0.0);
  properties_.insert("idle-active", true);
  properties_.insert("eof-reached", false);
  properties_.insert("playlist-pos", -1);
  properties_.insert("playlist-count", 0);
  properties_.insert("media-title", options.title);
  properties_.insert("path", QString());
  properties_.insert("filename", QString());
  properties_.insert("width", 0);
  properties_.insert("height", 0);
  properties_.insert("core-idle", true);
  properties_.insert("paused-for-cache", false);
  properties_.insert("video-params/w", 0);
  properties_.insert("video-params/h", 0);
  properties_.insert("sub-delay", 0.0);
  properties_.insert("sub-visibility", true);
  playlist_ = options.files;
  playlist_.removeAll(QString());
  pending_start_ = options.startSeconds > 0 ? options.startSeconds : -1;
  pause_on_load_ = options.pause;
  properties_.insert("playlist-count", playlist_.size());
}

MpvBridge::~MpvBridge() {
  if (local_server_) local_server_->close();
  if (tcp_server_) tcp_server_->close();
  qDeleteAll(clients_);
}

bool MpvBridge::startIpc() {
  if (options_.ipcServer.isEmpty()) return true;
  ipc_enabled_ = true;
  const QString spec = options_.ipcServer;
  if (spec.startsWith("tcp://")) {
    const QUrl url(spec);
    tcp_server_ = new QTcpServer(this);
    const QString host = url.host();
    const quint16 port = static_cast<quint16>(url.port(6600));
    const QHostAddress address = host.isEmpty() || host == "any" ? QHostAddress::Any
                                                                 : QHostAddress(host);
    if (!tcp_server_->listen(address, port)) {
      qWarning() << "IPC TCP 监听失败:" << spec << tcp_server_->errorString();
      return false;
    }
    connect(tcp_server_, &QTcpServer::newConnection, this, &MpvBridge::onNewTcpConnection);
    qInfo() << "mpv IPC 已监听:" << spec;
    return true;
  }
  QLocalServer::removeServer(spec);
  QDir().mkpath(QFileInfo(spec).absolutePath());
  local_server_ = new QLocalServer(this);
  if (!local_server_->listen(spec)) {
    qWarning() << "IPC 监听失败:" << spec << local_server_->errorString();
    return false;
  }
  connect(local_server_, &QLocalServer::newConnection, this, &MpvBridge::onNewLocalConnection);
  qInfo() << "mpv IPC 已监听:" << spec;
  return true;
}

void MpvBridge::onNewLocalConnection() {
  while (local_server_->hasPendingConnections()) {
    auto *socket = local_server_->nextPendingConnection();
    auto *client = new Client;
    client->local = socket;
    client->used = true;
    clients_.append(client);
    connect(socket, &QLocalSocket::readyRead, this, [this, client]() { onClientData(client); });
    connect(socket, &QLocalSocket::disconnected, this, [this, client]() {
      clients_.removeAll(client);
      delete client;
    });
  }
}

void MpvBridge::onNewTcpConnection() {
  while (tcp_server_->hasPendingConnections()) {
    auto *socket = tcp_server_->nextPendingConnection();
    auto *client = new Client;
    client->tcp = socket;
    client->used = true;
    clients_.append(client);
    connect(socket, &QTcpSocket::readyRead, this, [this, client]() { onClientData(client); });
    connect(socket, &QTcpSocket::disconnected, this, [this, client]() {
      clients_.removeAll(client);
      delete client;
    });
  }
}

void MpvBridge::onClientData(Client *client) {
  QByteArray chunk;
  if (client->local) chunk = client->local->readAll();
  else if (client->tcp) chunk = client->tcp->readAll();
  if (chunk.isEmpty()) return;
  client->buffer += chunk;
  while (true) {
    const int newline = client->buffer.indexOf('\n');
    if (newline < 0) break;
    const QByteArray line = client->buffer.left(newline).trimmed();
    client->buffer.remove(0, newline + 1);
    if (line.isEmpty()) continue;
    QJsonParseError error{};
    const QJsonDocument doc = QJsonDocument::fromJson(line, &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject()) {
      qWarning() << "mpv IPC 非法 JSON:" << line.left(200);
      continue;
    }
    handleMessage(client, doc.object().toVariantMap());
  }
}

void MpvBridge::writeClient(Client *client, const QVariantMap &object) {
  QByteArray data = QJsonDocument(QJsonObject::fromVariantMap(object)).toJson(QJsonDocument::Compact);
  data.append('\n');
  if (client->local) client->local->write(data);
  else if (client->tcp) client->tcp->write(data);
}

void MpvBridge::sendReply(Client *client, int requestId, const QString &error,
                          const QVariant &data, bool hasData) {
  if (!client || !client->used) return;
  QVariantMap reply;
  if (requestId > 0) reply.insert("request_id", requestId);
  reply.insert("error", error.isEmpty() ? QStringLiteral("success") : error);
  if (hasData) reply.insert("data", data);
  writeClient(client, reply);
}

void MpvBridge::sendEvent(const QVariantMap &event) {
  for (Client *client : clients_) writeClient(client, event);
}

void MpvBridge::sendPropertyChange(const QString &name) {
  if (!ipc_enabled_) return;
  for (Client *client : clients_) {
    for (auto it = client->observed.constBegin(); it != client->observed.constEnd(); ++it) {
      if (it.value() != name) continue;
      QVariantMap event;
      event.insert("event", QStringLiteral("property-change"));
      event.insert("id", it.key());
      event.insert("name", name);
      if (properties_.contains(name)) event.insert("data", properties_.value(name));
      writeClient(client, event);
    }
  }
}

void MpvBridge::reportProperty(const QString &name, const QVariant &value) {
  const QVariant previous = properties_.value(name);
  const bool changed = (previous != value) || (previous.type() != value.type());
  properties_.insert(name, value);
  if (changed) {
    if (name == "playlist-count" || name == "playlist-pos") {
      // 播放列表变化单独广播
    }
    sendPropertyChange(name);
  }
}

void MpvBridge::notifyFileLoaded(const QVariantMap &media) {
  file_loaded_ = true;
  idle_active_ = false;
  eof_reached_ = false;
  const QString url = currentUrl();
  if (media.contains("duration")) reportProperty("duration", media.value("duration"));
  if (media.contains("width")) reportProperty("width", media.value("width"));
  if (media.contains("height")) reportProperty("height", media.value("height"));
  if (media.contains("hasVideo")) {
    reportProperty("video-params/w", media.value("hasVideo").toBool() ? media.value("width") : 0);
    reportProperty("video-params/h", media.value("hasVideo").toBool() ? media.value("height") : 0);
  }
  const QString title = media.value("title").toString().isEmpty()
                            ? (options_.title.isEmpty() ? mediaTitleForUrl(url) : options_.title)
                            : media.value("title").toString();
  reportProperty("media-title", title);
  reportProperty("path", url);
  reportProperty("filename", mediaTitleForUrl(url));
  reportProperty("playlist-pos", playlist_index_);
  reportProperty("playlist-count", playlist_.size());
  reportProperty("core-idle", false);
  reportProperty("eof-reached", false);
  QVariantMap start;
  start.insert("event", QStringLiteral("start-file"));
  start.insert("playlist_entry_id", playlist_index_ + 1);
  sendEvent(start);
  QVariantMap loaded;
  loaded.insert("event", QStringLiteral("file-loaded"));
  sendEvent(loaded);
  idle_active_ = false;
  reportProperty("idle-active", false);
}

void MpvBridge::notifyPlaybackRestart() {
  if (!ipc_enabled_) return;
  QVariantMap event;
  event.insert("event", QStringLiteral("playback-restart"));
  sendEvent(event);
}

void MpvBridge::notifyIdle() {
  idle_active_ = true;
  reportProperty("idle-active", true);
  reportProperty("core-idle", true);
  QVariantMap event;
  event.insert("event", QStringLiteral("idle"));
  sendEvent(event);
}

void MpvBridge::notifyError(const QString &message) {
  qWarning() << "mpv 播放错误:" << message;
  QVariantMap event;
  event.insert("event", QStringLiteral("end-file"));
  event.insert("reason", QStringLiteral("error"));
  event.insert("error", message);
  sendEvent(event);
  notifyEnded(QStringLiteral("error"));
}

void MpvBridge::notifyEnded(const QString &reason) {
  if (eof_reached_) return;
  eof_reached_ = true;
  reportProperty("eof-reached", true);
  QVariantMap event;
  event.insert("event", QStringLiteral("end-file"));
  event.insert("reason", reason);
  sendEvent(event);
  file_loaded_ = false;
  advanceAfterEnded();
}

void MpvBridge::advanceAfterEnded() {
  const bool infinite = options_.loopCount < 0;
  const int loopLimit = options_.loopCount > 0 ? options_.loopCount : 0;
  const bool canLoopFile = options_.loopFile || infinite ||
                           (loopLimit > 0 && loop_played_ < loopLimit - 1);
  if (canLoopFile && playlist_index_ >= 0 && playlist_index_ < playlist_.size()) {
    ++loop_played_;
    playIndex(playlist_index_);
    return;
  }
  if (playlist_index_ + 1 < playlist_.size()) {
    playIndex(playlist_index_ + 1);
    return;
  }
  if (options_.loopPlaylist && !playlist_.isEmpty()) {
    playlist_index_ = -1;
    playIndex(0);
    return;
  }
  if (options_.keepOpen) {
    reportProperty("core-idle", true);
    return;
  }
  if (options_.idle) {
    notifyIdle();
    return;
  }
  quitApp(0);
}

void MpvBridge::beginInitial() {
  if (playlist_.isEmpty()) {
    notifyIdle();
    return;
  }
  playIndex(0);
}

QVariantMap MpvBridge::takeStartSpec() {
  QVariantMap spec;
  spec.insert("valid", pending_start_ >= 0);
  spec.insert("value", pending_start_);
  spec.insert("percent", start_percent_);
  pending_start_ = -1;
  start_percent_ = false;
  return spec;
}

void MpvBridge::quitApp(int code) {
  if (!ipc_enabled_) {
    QCoreApplication::exit(code);
    return;
  }
  QVariantMap event;
  event.insert("event", QStringLiteral("shutdown"));
  sendEvent(event);
  QTimer::singleShot(60, QCoreApplication::instance(), [code]() { QCoreApplication::exit(code); });
}

QString MpvBridge::currentUrl() const {
  if (playlist_index_ >= 0 && playlist_index_ < playlist_.size()) return playlist_.at(playlist_index_);
  return QString();
}

QVariantMap MpvBridge::headersFor(const QString &url, const QString &cookie) const {
  Q_UNUSED(url);
  QVariantMap headers;
  if (!cookie.isEmpty()) headers.insert("Cookie", cookie);
  if (!options_.referer.isEmpty()) headers.insert("Referer", options_.referer);
  if (!options_.userAgent.isEmpty()) headers.insert("User-Agent", options_.userAgent);
  for (const QString &field : options_.headerFields) {
    const int colon = field.indexOf(':');
    if (colon <= 0) continue;
    const QString name = field.left(colon).trimmed();
    const QString value = field.mid(colon + 1).trimmed();
    if (name.toLower() == "cookie") continue;  // 已合并进 Cookie 头
    headers.insert(name, value);
  }
  return headers;
}

void MpvBridge::playIndex(int index) {
  if (index < 0 || index >= playlist_.size()) return;
  playlist_index_ = index;
  loop_played_ = 0;
  file_loaded_ = false;
  eof_reached_ = false;
  reportProperty("playlist-pos", playlist_index_);
  reportProperty("playlist-count", playlist_.size());
  reportProperty("eof-reached", false);
  reportProperty("core-idle", true);
  reportProperty("time-pos", 0.0);
  pending_start_ = options_.startSeconds > 0 ? options_.startSeconds : -1;
  start_percent_ = options_.startPercent;
  pause_on_load_ = options_.pause;
  const QString url = playlist_.at(index);
  const QString audioUrl = index < options_.audioFiles.size() ? options_.audioFiles.at(index) : QString();
  QVariantMap headers = headersFor(url, options_.cookie);
  // IPC loadfile 里带的选项优先
  if (per_file_headers_.contains(url)) headers = per_file_headers_.value(url);
  if (per_file_start_.contains(url)) {
    pending_start_ = per_file_start_.value(url);
    start_percent_ = false;
  }
  emit actionLoad(url, audioUrl, headers, pending_start_);
}

void MpvBridge::playNext(bool force) {
  Q_UNUSED(force);
  if (playlist_index_ + 1 < playlist_.size()) playIndex(playlist_index_ + 1);
  else if (options_.loopPlaylist && !playlist_.isEmpty()) playIndex(0);
}

void MpvBridge::playPrev() {
  if (playlist_index_ > 0) playIndex(playlist_index_ - 1);
  else if (options_.loopPlaylist && !playlist_.isEmpty()) playIndex(playlist_.size() - 1);
}

bool MpvBridge::setProperty(const QString &name, const QVariant &value, QString *error) {
  if (name == "pause") {
    reportProperty("pause", value.toBool());
    emit actionSetPause(value.toBool());
    return true;
  }
  if (name == "time-pos") {
    emit actionSeek(value.toDouble());
    reportProperty("time-pos", value.toDouble());
    return true;
  }
  if (name == "speed") {
    double speed = value.toDouble();
    if (speed <= 0) speed = 1.0;
    reportProperty("speed", speed);
    emit actionSetSpeed(speed);
    return true;
  }
  if (name == "volume") {
    reportProperty("volume", value.toDouble());
    return true;  // 设备音量由固件控制，这里只维护状态
  }
  if (name == "mute") {
    reportProperty("mute", value.toBool());
    return true;
  }
  if (name == "sub-delay") {
    reportProperty("sub-delay", value.toDouble());
    emit actionSetSubtitleDelay(value.toDouble());
    return true;
  }
  if (name == "sub-visibility") {
    reportProperty("sub-visibility", value.toBool());
    emit actionSetSubVisibility(value.toBool());
    return true;
  }
  if (name == "playlist-pos") {
    playIndex(value.toInt());
    return true;
  }
  if (name == "media-title") {
    reportProperty("media-title", value.toString());
    return true;
  }
  if (error) *error = QStringLiteral("property not found");
  return false;
}

void MpvBridge::handleMessage(Client *client, const QVariantMap &message) {
  const int requestId = message.value("request_id").toInt();
  const QVariantList command = message.value("command").toList();
  if (command.isEmpty()) {
    sendReply(client, requestId, QStringLiteral("invalid parameter"), QVariant(), false);
    return;
  }
  const QString name = command.value(0).toString();
  const auto arg = [&](int index) { return index < command.size() ? command.at(index) : QVariant(); };

  if (name == "loadfile") {
    const QString url = arg(1).toString();
    if (url.isEmpty()) {
      sendReply(client, requestId, QStringLiteral("invalid parameter"), QVariant(), false);
      return;
    }
    const QString mode = arg(2).toString().isEmpty() ? QStringLiteral("replace") : arg(2).toString();
    QVariantMap perFile;
    if (arg(3).type() == QVariant::Map) perFile = arg(3).toMap();
    if (perFile.contains("http-header-fields")) {
      QVariantMap headers;
      const QVariantList fields = perFile.value("http-header-fields").toList();
      for (const QVariant &field : fields) {
        const QString text = field.toString();
        const int colon = text.indexOf(':');
        if (colon > 0) headers.insert(text.left(colon).trimmed(), text.mid(colon + 1).trimmed());
      }
      per_file_headers_.insert(url, headers);
    }
    if (perFile.contains("start")) {
      bool percent = false;
      bool relative = false;
      const double start = parseTimeValue(perFile.value("start").toString(), &percent, &relative);
      if (percent) {
        Q_UNUSED(percent);
      } else if (relative) {
        per_file_start_.insert(url, properties_.value("time-pos").toDouble() + start);
      } else {
        per_file_start_.insert(url, start);
      }
    }
    if (mode == "append" || mode == "append-play") {
      playlist_ << url;
      reportProperty("playlist-count", playlist_.size());
      if (mode == "append-play" && idle_active_) playIndex(playlist_.size() - 1);
    } else {
      playlist_ = QStringList{url};
      playIndex(0);
    }
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "loadlist") {
    const QString path = arg(1).toString();
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
      sendReply(client, requestId, QStringLiteral("loading failed"), QVariant(), false);
      return;
    }
    const QStringList lines = QString::fromUtf8(file.readAll()).split('\n', Qt::SkipEmptyParts);
    const QString mode = arg(2).toString();
    if (mode != "append") playlist_.clear();
    for (const QString &line : lines) {
      const QString trimmed = line.trimmed();
      if (!trimmed.isEmpty()) playlist_ << trimmed;
    }
    reportProperty("playlist-count", playlist_.size());
    if (mode != "append") playIndex(0);
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "playlist-next") {
    playNext(true);
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "playlist-prev") {
    playPrev();
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "playlist-play-index") {
    const QVariant target = arg(1);
    if (target.toString() == "current") {
      playIndex(playlist_index_);
    } else {
      playIndex(target.toInt());
    }
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "playlist-clear") {
    playlist_.clear();
    playlist_index_ = -1;
    reportProperty("playlist-count", 0);
    reportProperty("playlist-pos", -1);
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "playlist-remove") {
    const int index = arg(1).toInt();
    if (index >= 0 && index < playlist_.size()) {
      playlist_.removeAt(index);
      if (index < playlist_index_) --playlist_index_;
      else if (index == playlist_index_) playIndex(qMin(index, playlist_.size() - 1));
    }
    reportProperty("playlist-count", playlist_.size());
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "seek") {
    const QVariant targetArg = arg(1);
    const QString flags = arg(2).toString();
    double target = targetArg.toDouble();
    const double duration = properties_.value("duration").toDouble();
    const double position = properties_.value("time-pos").toDouble();
    if (targetArg.toString().endsWith('%')) {
      QString text = targetArg.toString();
      text.chop(1);
      target = duration * text.toDouble() / 100.0;
    }
    if (flags == "relative" || (flags.isEmpty() && targetArg.toString().startsWith('+'))) {
      target = position + target;
    } else if (flags == "percent-relative") {
      target = position + duration * target / 100.0;
    } else if (flags == "percent-absolute") {
      target = duration * target / 100.0;
    }
    if (target < 0) target = 0;
    if (duration > 0 && target > duration) target = duration;
    emit actionSeek(target);
    reportProperty("time-pos", target);
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "stop") {
    emit actionStop();
    file_loaded_ = false;
    eof_reached_ = true;
    reportProperty("core-idle", true);
    reportProperty("idle-active", true);
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "quit") {
    const int code = arg(1).toInt();
    sendReply(client, requestId, QString(), QVariant(), false);
    quitApp(code);
    return;
  }
  if (name == "get_property" || name == "get_property_string") {
    const QString property = arg(1).toString();
    if (!properties_.contains(property)) {
      sendReply(client, requestId, QStringLiteral("property not found"), QVariant(), false);
      return;
    }
    sendReply(client, requestId, QString(), properties_.value(property), true);
    return;
  }
  if (name == "set_property" || name == "set_property_string") {
    const QString property = arg(1).toString();
    QString error;
    if (!setProperty(property, arg(2), &error)) {
      sendReply(client, requestId, error, QVariant(), false);
      return;
    }
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "observe_property") {
    const int id = arg(1).toInt();
    const QString property = arg(2).toString();
    if (!properties_.contains(property)) {
      sendReply(client, requestId, QStringLiteral("property not found"), QVariant(), false);
      return;
    }
    client->observed.insert(id, property);
    sendReply(client, requestId, QString(), QVariant(), false);
    QVariantMap event;
    event.insert("event", QStringLiteral("property-change"));
    event.insert("id", id);
    event.insert("name", property);
    event.insert("data", properties_.value(property));
    writeClient(client, event);
    return;
  }
  if (name == "unobserve_property") {
    client->observed.remove(arg(1).toInt());
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "cycle") {
    const QString property = arg(1).toString();
    if (property == "pause") {
      const bool paused = !properties_.value("pause").toBool();
      reportProperty("pause", paused);
      emit actionSetPause(paused);
    } else if (property == "mute") {
      const bool muted = !properties_.value("mute").toBool();
      reportProperty("mute", muted);
    }
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  if (name == "keypress" || name == "mouse" || name == "screenshot-raw") {
    sendReply(client, requestId, QString(), QVariant(), false);
    return;
  }
  sendReply(client, requestId, QStringLiteral("invalid parameter"), QVariant(), false);
}
