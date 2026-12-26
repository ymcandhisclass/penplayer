#pragma once

#include "pinyin.hpp"

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

// 暴露给 QML 的宿主对象：目录浏览、配置读写、字幕候选、路径换算、日志。
// 不依赖 FFmpeg，实际解码由 FFmpegPlayer 插件负责。
class Host : public QObject {
  Q_OBJECT

  Q_PROPERTY(QString version READ version CONSTANT)
  Q_PROPERTY(QString appDir READ appDir CONSTANT)
  Q_PROPERTY(QString dataDir READ dataDir CONSTANT)
  Q_PROPERTY(QStringList mediaRoots READ mediaRoots CONSTANT)
  Q_PROPERTY(QString initialUrl READ initialUrl CONSTANT)
  Q_PROPERTY(QString initialCookie READ initialCookie CONSTANT)
  Q_PROPERTY(QString initialReferer READ initialReferer CONSTANT)
  Q_PROPERTY(QString initialMediaPath READ initialMediaPath CONSTANT)
  Q_PROPERTY(QString initialSubtitle READ initialSubtitle CONSTANT)
  Q_PROPERTY(QString defaultSubtitleFont READ defaultSubtitleFont CONSTANT)
  Q_PROPERTY(int screenWidth READ screenWidth CONSTANT)
  Q_PROPERTY(int screenHeight READ screenHeight CONSTANT)
  Q_PROPERTY(bool windowFullscreen READ windowFullscreen CONSTANT)

 public:
  explicit Host(QObject *parent = nullptr);

  QString version() const { return version_; }
  QString appDir() const { return app_dir_; }
  QString dataDir() const { return data_dir_; }
  QStringList mediaRoots() const { return media_roots_; }
  QString initialUrl() const { return initial_url_; }
  QString initialCookie() const { return initial_cookie_; }
  QString initialReferer() const { return initial_referer_; }
  QString initialMediaPath() const { return initial_media_path_; }
  QString initialSubtitle() const { return initial_subtitle_; }
  QString defaultSubtitleFont() const { return default_subtitle_font_; }
  int screenWidth() const { return screen_width_; }
  int screenHeight() const { return screen_height_; }
  bool windowFullscreen() const { return window_fullscreen_; }

  void setVersion(const QString &version) { version_ = version; }
  void setAppDir(const QString &dir) { app_dir_ = dir; }
  void setDataDir(const QString &dir);
  void setInitial(const QString &url, const QString &cookie, const QString &referer,
                  const QString &mediaPath, const QString &subtitle);
  void setScreen(int width, int height) {
    if (width > 0) screen_width_ = width;
    if (height > 0) screen_height_ = height;
  }
  void setWindowFullscreen(bool value) { window_fullscreen_ = value; }

  // 媒体分类：all / video / audio
  Q_INVOKABLE QVariantMap listDir(const QString &path, const QString &kind);
  Q_INVOKABLE QVariantMap loadConfig();
  Q_INVOKABLE bool saveConfig(const QVariantMap &config);
  Q_INVOKABLE QString readTextFile(const QString &path);
  Q_INVOKABLE QVariantList findSubtitles(const QString &mediaPath);
  Q_INVOKABLE QString parentOf(const QString &path);
  Q_INVOKABLE QString pathFromUrl(const QString &url);
  Q_INVOKABLE bool fileExists(const QString &path);
  Q_INVOKABLE void log(const QString &message);
  Q_INVOKABLE void quit();
  // 硬解卡住时用软解重开：PENPLAYER_SOFT_RETRY 防止循环
  Q_INVOKABLE bool restartWithSoftwareDecode();
  // 拼音输入：候选词列表，每项 {word, key, freq, source}
  Q_INVOKABLE QVariantList pinyinCandidates(const QString &key, int max);
  // 词典状态，供键盘提示与自检使用
  Q_INVOKABLE QVariantMap pinyinStatus();

 private:
  void detectMediaRoots();
  void detectSubtitleFont();
  QString configFilePath() const;

  QString version_ = QStringLiteral("dev");
  QString app_dir_;
  QString data_dir_;
  QStringList media_roots_;
  QString initial_url_;
  QString initial_cookie_;
  QString initial_referer_;
  QString initial_media_path_;
  QString initial_subtitle_;
  QString default_subtitle_font_;
  PinyinDict pinyin_;
  int screen_width_ = 800;
  int screen_height_ = 254;
  bool window_fullscreen_ = true;
};
