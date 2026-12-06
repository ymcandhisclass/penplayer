#pragma once

#include <QObject>
#include <QHash>
#include <QList>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantMap>

class QLocalServer;
class QLocalSocket;
class QTcpServer;
class QTcpSocket;

// mpv 兼容层：命令行子集 + JSON IPC（--input-ipc-server）+ 播放列表状态机。
// QML 侧只需把动作信号接到播放器，并用 reportProperty/notify 回报状态。

struct MpvOptions {
  QStringList files;        // 位置参数（播放列表）
  QStringList audioFiles;   // --audio-file
  QString subtitleFile;     // --sub-file
  QString ipcServer;        // --input-ipc-server（路径或 tcp://host:port）
  QString title;            // --title
  QString referer;          // --referrer/--referer
  QString userAgent;        // --user-agent
  QString cookie;           // 由 --http-header-fields 里的 Cookie 提取
  QStringList headerFields; // --http-header-fields（逗号分隔或多次）
  double startSeconds = 0;  // --start
  bool startPercent = false;
  double endSeconds = -1;   // --end
  double speed = 1.0;       // --speed
  double volume = 100.0;    // --volume
  bool muted = false;       // --mute
  bool pause = false;       // --pause
  bool idle = false;        // --idle
  bool keepOpen = false;    // --keep-open
  bool noVideo = false;     // --no-video / --vid=no / --vo=null
  bool noAudio = false;     // --no-audio / --aid=no / --ao=null
  bool noBorder = false;    // --no-border
  bool terminal = true;     // --terminal
  QString loopMode = "no";  // --loop
  int loopCount = 0;        // --loop=N，-1 表示无限
  bool loopFile = false;    // --loop-file
  bool loopPlaylist = false;// --loop-playlist
  QString logFile;          // --log-file
  QStringList warnings;     // 不支持的选项（继续播放，只告警）
};

// basename(argv[0]) == "mpv" 或显式 --mpv 时进入兼容模式
bool looksLikeMpvInvocation(int argc, char **argv);
MpvOptions parseMpvOptions(const QStringList &args);

class MpvBridge : public QObject {
  Q_OBJECT

  Q_PROPERTY(bool mpvMode READ mpvMode CONSTANT)
  Q_PROPERTY(bool idle READ idleMode CONSTANT)
  Q_PROPERTY(bool keepOpen READ keepOpen CONSTANT)
  Q_PROPERTY(bool forceAudioOnly READ forceAudioOnly CONSTANT)
  Q_PROPERTY(bool startPaused READ startPaused CONSTANT)
  Q_PROPERTY(double startPosition READ startPosition CONSTANT)
  Q_PROPERTY(double endPosition READ endPosition CONSTANT)
  Q_PROPERTY(double initialSpeed READ initialSpeed CONSTANT)
  Q_PROPERTY(QString title READ title CONSTANT)
  Q_PROPERTY(QString subtitleFile READ subtitleFile CONSTANT)
  Q_PROPERTY(QString ipcServer READ ipcServer CONSTANT)

 public:
  explicit MpvBridge(const MpvOptions &options, bool mpvMode, QObject *parent = nullptr);
  ~MpvBridge() override;

  bool startIpc();  // 按 --input-ipc-server 建监听；失败返回 false

  bool mpvMode() const { return mpv_mode_; }
  bool idleMode() const { return options_.idle; }
  bool keepOpen() const { return options_.keepOpen; }
  bool forceAudioOnly() const { return options_.noVideo; }
  bool startPaused() const { return options_.pause; }
  double startPosition() const { return options_.startSeconds; }
  double endPosition() const { return options_.endSeconds; }
  double initialSpeed() const { return options_.speed; }
  QString title() const { return options_.title; }
  QString subtitleFile() const { return options_.subtitleFile; }
  QString ipcServer() const { return options_.ipcServer; }

  // 非 mpv 模式下也要能内嵌 IPC，这里给出开关
  void setIpcEnabled(bool enabled) { ipc_enabled_ = enabled; }

  // ── 给 QML 的回调 ───────────────────────────────────────
  Q_INVOKABLE void reportProperty(const QString &name, const QVariant &value);
  Q_INVOKABLE void notifyFileLoaded(const QVariantMap &media);
  Q_INVOKABLE void notifyEnded(const QString &reason);  // eof / stop / error / quit / redirect
  Q_INVOKABLE void notifyError(const QString &message);
  Q_INVOKABLE void notifyPlaybackRestart();
  Q_INVOKABLE void notifyIdle();
  Q_INVOKABLE void quitApp(int code);

  QString currentUrl() const;
  Q_INVOKABLE bool wantsPauseOnLoad() const { return pause_on_load_; }
  Q_INVOKABLE void clearPauseOnLoad() { pause_on_load_ = false; }

  // QML 侧：初始播放 / 取 --start 规格（百分比需要等 duration 出来再算）
  Q_INVOKABLE void beginInitial();
  Q_INVOKABLE QVariantMap takeStartSpec();

 signals:
  void actionLoad(const QString &url, const QString &audioUrl, const QVariantMap &headers,
                  double startSeconds);
  void actionSeek(double seconds);
  void actionSetPause(bool paused);
  void actionSetSpeed(double speed);
  void actionSetSubtitle(const QString &path);
  void actionSetSubtitleDelay(double delay);
  void actionSetSubVisibility(bool visible);
  void actionStop();
  void actionQuit(int code);

 private:
  struct Client {
    QTcpSocket *tcp = nullptr;
    QLocalSocket *local = nullptr;
    QByteArray buffer;
    QHash<int, QString> observed;  // client 侧 id -> 属性名
    bool used = false;
  };

  void onNewLocalConnection();
  void onNewTcpConnection();
  void onClientData(Client *client);
  void handleMessage(Client *client, const QVariantMap &message);
  void sendReply(Client *client, int requestId, const QString &error, const QVariant &data,
                 bool hasData = false);
  void sendEvent(const QVariantMap &event);
  void sendPropertyChange(const QString &name);
  void writeClient(Client *client, const QVariantMap &object);

  bool setProperty(const QString &name, const QVariant &value, QString *error);
  void playIndex(int index);
  void playNext(bool force);
  void playPrev();
  void advanceAfterEnded();
  QVariantMap headersFor(const QString &url, const QString &cookie) const;

  MpvOptions options_;
  bool mpv_mode_ = false;
  bool ipc_enabled_ = false;
  QLocalServer *local_server_ = nullptr;
  QTcpServer *tcp_server_ = nullptr;
  QList<Client *> clients_;
  QHash<QString, QVariant> properties_;
  QStringList playlist_;
  int playlist_index_ = -1;
  int loop_played_ = 0;
  QHash<QString, QVariantMap> per_file_headers_;
  QHash<QString, double> per_file_start_;
  double pending_start_ = -1;
  bool start_percent_ = false;
  bool pause_on_load_ = false;
  bool file_loaded_ = false;
  bool eof_reached_ = false;
  bool idle_active_ = true;
};
