#pragma once

#include <QByteArray>
#include <QFile>
#include <QString>
#include <QVariantList>

// 拼音输入法词典：直接 mmap share/pinyin.dict，按全拼键二分查找。
// 文件由 tools/build_pinyin_dict.py 从 Rime luna_pinyin + essay 生成，词条按
// (全拼键升序, 词频降序) 排列，因此精确命中天然按词频排序。
class PinyinDict {
 public:
  PinyinDict() = default;
  ~PinyinDict();
  PinyinDict(const PinyinDict &) = delete;
  PinyinDict &operator=(const PinyinDict &) = delete;

  // 加载词典；失败返回 false 并把原因写进 error()。
  bool load(const QString &path);
  bool isLoaded() const { return data_ != nullptr; }
  QString error() const { return error_; }
  QString path() const { return path_; }
  int wordCount() const { return static_cast<int>(word_count_); }

  // 查询：先给"以 key 开头"的词（覆盖整个输入），再给整串可行的切分组合。
  // 返回 [{"word": QString, "key": QString, "freq": int, "source": "prefix"|"segment"}]
  QVariantList candidates(const QString &key, int max) const;

 private:
  bool mapFile(const QString &path);
  QByteArray keyAt(quint32 index) const;
  QByteArray wordAt(quint32 index) const;
  quint16 freqAt(quint32 index) const;
  // key 前缀区间的 [begin, end)
  void prefixRange(const QByteArray &prefix, quint32 *begin, quint32 *end) const;
  quint32 lowerBound(const QByteArray &prefix) const;

  void appendPrefixMatches(const QByteArray &key, int max, QVariantList *out) const;
  void appendSegmentations(const QByteArray &key, int max, QVariantList *out) const;

  QFile file_;
  const uchar *data_ = nullptr;
  qint64 size_ = 0;
  QString path_;
  QString error_;

  quint32 word_count_ = 0;
  quint32 syllable_count_ = 0;
  // 整句切分的评分常量（和 freq 同刻度，由 build_pinyin_dict.py 写进头部）
  int seg_cost_ = 0;
  int len_cost_ = 0;
  qint64 syllable_offsets_ = 0;
  qint64 key_offsets_ = 0;
  qint64 word_offsets_ = 0;
  qint64 syllable_blob_ = 0;
  qint64 key_blob_ = 0;
  qint64 word_blob_ = 0;
  qint64 freq_table_ = 0;
};
