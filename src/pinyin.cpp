#include "pinyin.hpp"

#include <QFileInfo>
#include <QRegularExpression>
#include <QSet>
#include <QVariantMap>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <queue>
#include <vector>

namespace {

constexpr char kMagic[8] = {'P', 'N', 'P', 'Y', 'D', 'I', 'C', 'T'};
constexpr quint32 kVersion = 2;
// magic(8) + version/nWords/nSyllables/segCost/lenCost(5*4)
constexpr int kHeaderBytes = 28;

quint32 readU32(const uchar *p) {
  return static_cast<quint32>(p[0]) | (static_cast<quint32>(p[1]) << 8) |
         (static_cast<quint32>(p[2]) << 16) | (static_cast<quint32>(p[3]) << 24);
}

quint16 readU16(const uchar *p) {
  return static_cast<quint16>(p[0]) | (static_cast<quint16>(p[1]) << 8);
}

struct Hit {
  QByteArray word;
  QByteArray key;
  quint16 freq = 0;
};

// UTF-8 字符个数（CJK 一个字符 3 字节，用字节数当长度会让长词惩罚偏重）
int utf8Length(const QByteArray &text) {
  int count = 0;
  for (char c : text) {
    if ((static_cast<unsigned char>(c) & 0xC0) != 0x80) ++count;
  }
  return count;
}

// 词频最高的 max 条（堆维护，避免对超大前缀区间整体排序）
void keepTop(std::vector<Hit> *hits, int max) {
  if (max <= 0 || static_cast<int>(hits->size()) <= max) return;
  auto worse = [](const Hit &a, const Hit &b) { return a.freq > b.freq; };
  std::priority_queue<Hit, std::vector<Hit>, decltype(worse)> heap(worse);
  for (const Hit &hit : *hits) {
    if (static_cast<int>(heap.size()) < max) {
      heap.push(hit);
    } else if (hit.freq > heap.top().freq) {
      heap.pop();
      heap.push(hit);
    }
  }
  hits->clear();
  while (!heap.empty()) {
    hits->push_back(heap.top());
    heap.pop();
  }
  std::sort(hits->begin(), hits->end(), [](const Hit &a, const Hit &b) { return a.freq > b.freq; });
}

}  // namespace

PinyinDict::~PinyinDict() {
  if (data_) file_.unmap(const_cast<uchar *>(data_));
}

bool PinyinDict::mapFile(const QString &path) {
  if (!file_.isOpen()) {
    file_.setFileName(path);
    if (!file_.open(QIODevice::ReadOnly)) {
      error_ = QStringLiteral("无法打开 %1: %2").arg(path, file_.errorString());
      return false;
    }
  }
  size_ = file_.size();
  if (size_ < kHeaderBytes) {
    error_ = QStringLiteral("词典文件太小: %1 字节").arg(size_);
    return false;
  }
  data_ = file_.map(0, size_);
  if (!data_) {
    error_ = QStringLiteral("映射词典失败: %1").arg(path);
    return false;
  }
  return true;
}

bool PinyinDict::load(const QString &path) {
  path_ = path;
  if (data_) return true;
  if (!QFileInfo::exists(path)) {
    error_ = QStringLiteral("找不到词典 %1").arg(path);
    return false;
  }
  if (!mapFile(path)) return false;
  if (std::memcmp(data_, kMagic, sizeof(kMagic)) != 0) {
    error_ = QStringLiteral("词典魔数不匹配: %1").arg(path);
    return false;
  }
  const quint32 version = readU32(data_ + 8);
  if (version != kVersion) {
    error_ = QStringLiteral("词典版本 %1 不受支持").arg(version);
    return false;
  }
  word_count_ = readU32(data_ + 12);
  syllable_count_ = readU32(data_ + 16);
  seg_cost_ = static_cast<int>(readU32(data_ + 20));
  len_cost_ = static_cast<int>(readU32(data_ + 24));

  qint64 cursor = kHeaderBytes;
  syllable_offsets_ = cursor;
  cursor += (static_cast<qint64>(syllable_count_) + 1) * 4;
  key_offsets_ = cursor;
  cursor += (static_cast<qint64>(word_count_) + 1) * 4;
  word_offsets_ = cursor;
  cursor += (static_cast<qint64>(word_count_) + 1) * 4;

  const quint32 syllable_bytes =
      readU32(data_ + syllable_offsets_ + static_cast<qint64>(syllable_count_) * 4);
  const quint32 key_bytes = readU32(data_ + key_offsets_ + static_cast<qint64>(word_count_) * 4);
  const quint32 word_bytes = readU32(data_ + word_offsets_ + static_cast<qint64>(word_count_) * 4);

  syllable_blob_ = cursor;
  cursor += syllable_bytes;
  key_blob_ = cursor;
  cursor += key_bytes;
  word_blob_ = cursor;
  cursor += word_bytes;
  freq_table_ = cursor;

  const qint64 expected = freq_table_ + static_cast<qint64>(word_count_) * 2;
  if (word_count_ == 0 || expected > size_) {
    error_ = QStringLiteral("词典结构损坏（期望 %1 字节，实际 %2）").arg(expected).arg(size_);
    data_ = nullptr;
    return false;
  }
  return true;
}

QByteArray PinyinDict::keyAt(quint32 index) const {
  if (!data_ || index >= word_count_) return QByteArray();
  const uchar *table = data_ + key_offsets_;
  const quint32 begin = readU32(table + static_cast<qint64>(index) * 4);
  const quint32 end = readU32(table + static_cast<qint64>(index + 1) * 4);
  if (end <= begin) return QByteArray();
  return QByteArray(reinterpret_cast<const char *>(data_ + key_blob_ + begin),
                    static_cast<int>(end - begin));
}

QByteArray PinyinDict::wordAt(quint32 index) const {
  if (!data_ || index >= word_count_) return QByteArray();
  const uchar *table = data_ + word_offsets_;
  const quint32 begin = readU32(table + static_cast<qint64>(index) * 4);
  const quint32 end = readU32(table + static_cast<qint64>(index + 1) * 4);
  if (end <= begin) return QByteArray();
  return QByteArray(reinterpret_cast<const char *>(data_ + word_blob_ + begin),
                    static_cast<int>(end - begin));
}

quint16 PinyinDict::freqAt(quint32 index) const {
  if (!data_ || index >= word_count_) return 0;
  return readU16(data_ + freq_table_ + static_cast<qint64>(index) * 2);
}

quint32 PinyinDict::lowerBound(const QByteArray &prefix) const {
  quint32 lo = 0;
  quint32 hi = word_count_;
  const int n = prefix.size();
  const uchar *table = data_ + key_offsets_;
  while (lo < hi) {
    const quint32 mid = lo + (hi - lo) / 2;
    const quint32 begin = readU32(table + static_cast<qint64>(mid) * 4);
    const quint32 end = readU32(table + static_cast<qint64>(mid + 1) * 4);
    const uchar *text = data_ + key_blob_ + begin;
    const quint32 len = end - begin;
    const int cmpLen = static_cast<int>(std::min<quint32>(len, static_cast<quint32>(n)));
    const int cmp = cmpLen > 0 ? std::memcmp(text, prefix.constData(), static_cast<size_t>(cmpLen)) : 0;
    if (cmp < 0 || (cmp == 0 && len < static_cast<quint32>(n)))
      lo = mid + 1;
    else
      hi = mid;
  }
  return lo;
}

void PinyinDict::prefixRange(const QByteArray &prefix, quint32 *begin, quint32 *end) const {
  const quint32 start = lowerBound(prefix);
  const int n = prefix.size();
  quint32 stop = start;
  const uchar *table = data_ + key_offsets_;
  while (stop < word_count_) {
    const quint32 b = readU32(table + static_cast<qint64>(stop) * 4);
    const quint32 e = readU32(table + static_cast<qint64>(stop + 1) * 4);
    if (e - b < static_cast<quint32>(n)) break;
    if (std::memcmp(data_ + key_blob_ + b, prefix.constData(), static_cast<size_t>(n)) != 0) break;
    ++stop;
  }
  *begin = start;
  *end = stop;
}

void PinyinDict::appendPrefixMatches(const QByteArray &key, int max, QVariantList *out) const {
  quint32 begin = 0;
  quint32 end = 0;
  prefixRange(key, &begin, &end);
  if (end == begin) return;

  // 前缀命中分两档：键和输入完全相等的（精确匹配）排前面，
  // 键比输入长的（补全词）排后面。只按词频混排的话，"hu" 会先出「会/回答/或」
  // （hui/huida/huo 这些键更长但词频更高），精确的「胡/户/湖/和」反而在后面。
  std::vector<Hit> exact;
  std::vector<Hit> extended;
  for (quint32 i = begin; i < end; ++i) {
    Hit hit;
    hit.word = wordAt(i);
    if (hit.word.isEmpty()) continue;
    hit.key = keyAt(i);
    hit.freq = freqAt(i);
    if (hit.key == key) {
      exact.push_back(std::move(hit));
    } else {
      extended.push_back(std::move(hit));
    }
  }
  keepTop(&exact, max);
  keepTop(&extended, max);

  for (const std::vector<Hit> *group : {&exact, &extended}) {
    for (const Hit &hit : *group) {
      QVariantMap item;
      item.insert(QStringLiteral("word"), QString::fromUtf8(hit.word));
      item.insert(QStringLiteral("key"), QString::fromUtf8(hit.key));
      item.insert(QStringLiteral("freq"), static_cast<int>(hit.freq));
      item.insert(QStringLiteral("source"), QStringLiteral("prefix"));
      out->append(item);
      if (out->size() >= max) return;
    }
  }
}

// 整串切分：把 "woxihuanni" 切成 我/喜欢/你 这样的词典片段组合，
// 每段取词频对数得分、按字数轻微惩罚长词，用 beam 搜索保留最优若干条。
void PinyinDict::appendSegmentations(const QByteArray &key, int max, QVariantList *out) const {
  const int n = key.size();
  if (n < 2 || n > 64) return;

  struct Node {
    double score = 0.0;
    int prev = -1;
    QByteArray word;
    // 这条切分里「多字词」组合的哈希（只换一个单字的同音变体哈希相同）
    quint64 sig = 0;
  };
  constexpr int kBeam = 8;
  constexpr int kMaxSegment = 10;

  std::vector<Node> pool;
  std::vector<std::vector<int>> dp(static_cast<size_t>(n) + 1);
  pool.push_back(Node{0.0, -1, QByteArray(), 0});
  dp[0].push_back(0);

  for (int pos = 0; pos < n; ++pos) {
    if (dp[static_cast<size_t>(pos)].empty()) continue;
    const int limit = std::min(kMaxSegment, n - pos);
    std::vector<Hit> hits;
    // 枚举 rest 的每个前缀（= 词典里可能以它开头的键），精确查一次
    for (int len = 1; len <= limit; ++len) {
      const QByteArray piece = key.mid(pos, len);
      const quint32 begin = lowerBound(piece);
      for (quint32 i = begin; i < word_count_; ++i) {
        const QByteArray k = keyAt(i);
        if (k != piece) break;
        Hit hit;
        hit.key = k;
        hit.word = wordAt(i);
        hit.freq = freqAt(i);
        if (!hit.word.isEmpty()) hits.push_back(std::move(hit));
        if (hits.size() > 512) break;
      }
      if (hits.size() > 512) break;
    }
    if (hits.empty()) continue;

    for (const Hit &hit : hits) {
      const int next = pos + hit.key.size();
      if (next > n) continue;
      // 与 build_pinyin_dict.py 同一刻度：一个片段贡献 log P(word)，
      // 即 freq - segCost（segCost = scale*log(总词频)），再按字数扣长度惩罚。
      // 少了 segCost 这一项，把句子切成更多短词反而得分更高，候选栏里全是碎片。
      const double gain = static_cast<double>(hit.freq) - static_cast<double>(seg_cost_) -
                          static_cast<double>(len_cost_) * utf8Length(hit.word);
      const bool multiChar = utf8Length(hit.word) >= 2;
      for (int index : dp[static_cast<size_t>(pos)]) {
        Node node;
        node.score = pool[static_cast<size_t>(index)].score + gain;
        node.prev = index;
        node.word = hit.word;
        // 多字词参与签名；单字不参与，所以「我喜欢你/我喜欢呢」签名相同
        const quint64 wordHash = multiChar ? qHash(QString::fromUtf8(hit.word)) : 0;
        node.sig = multiChar ? (pool[static_cast<size_t>(index)].sig * 1315423911ULL + wordHash + 1)
                             : pool[static_cast<size_t>(index)].sig;
        pool.push_back(node);
        auto &bucket = dp[static_cast<size_t>(next)];
        bucket.push_back(static_cast<int>(pool.size()) - 1);
      }
      // 截断时按「签名」去重：同签名只留分最高的那条，
      // 否则 beam 里 8 条全是"我喜欢X"，别的切分（我/喜欢/你）全被挤掉
      auto &bucket = dp[static_cast<size_t>(next)];
      if (static_cast<int>(bucket.size()) > kBeam) {
        std::sort(bucket.begin(), bucket.end(), [&pool](int a, int b) {
          return pool[static_cast<size_t>(a)].score > pool[static_cast<size_t>(b)].score;
        });
        std::vector<int> kept;
        QSet<quint64> seen;
        for (int index : bucket) {
          const quint64 sig = pool[static_cast<size_t>(index)].sig;
          if (sig != 0 && seen.contains(sig)) continue;
          if (sig != 0) seen.insert(sig);
          kept.push_back(index);
          if (static_cast<int>(kept.size()) >= kBeam) break;
        }
        bucket.swap(kept);
      }
    }
  }

  auto &finals = dp[static_cast<size_t>(n)];
  std::sort(finals.begin(), finals.end(), [&pool](int a, int b) {
    return pool[static_cast<size_t>(a)].score > pool[static_cast<size_t>(b)].score;
  });

  int emitted = 0;
  // 已经接受的切分里出现过的「多字词组合」。只换一个单字的同音候选（我喜欢你/我喜欢呢）
  // 不提供新信息，直接丢掉；换成不同的多字词（今天天气/今天天启）才算新候选。
  QSet<QString> acceptedSignatures;
  // 与最优切分差太多的直接不提（"woxihuanni" 的 窝气还你 这类）：差一个 segCost 的一半
  // 就认为不是一个量级的候选了。
  const double floorScore =
      finals.empty() ? 0.0 : pool[static_cast<size_t>(finals.front())].score - seg_cost_ * 0.5;
  for (int index : finals) {
    if (emitted >= kBeam) break;
    if (pool[static_cast<size_t>(index)].score < floorScore) break;
    QByteArray word;
    QString signature;
    int cursor = index;
    int guard = 0;
    while (cursor >= 0 && guard++ < 64) {
      const Node &node = pool[static_cast<size_t>(cursor)];
      if (node.prev < 0) break;
      if (utf8Length(node.word) >= 2) signature.prepend(QString::fromUtf8(node.word) + QLatin1Char('/'));
      word.prepend(node.word);
      cursor = node.prev;
    }
    if (word.isEmpty()) continue;
    bool duplicate = false;
    for (const QVariant &existing : *out) {
      if (existing.toMap().value(QStringLiteral("word")).toString() == QString::fromUtf8(word)) {
        duplicate = true;
        break;
      }
    }
    if (duplicate) continue;
    if (!signature.isEmpty()) {
      if (acceptedSignatures.contains(signature)) continue;
      acceptedSignatures.insert(signature);
    }
    QVariantMap item;
    item.insert(QStringLiteral("word"), QString::fromUtf8(word));
    item.insert(QStringLiteral("key"), QString::fromUtf8(key));
    // freq 只是给 QML/命令行看的参考值：把切分总分夹回 0..65535
    item.insert(QStringLiteral("freq"),
                static_cast<int>(std::max(0.0, std::min(65535.0,
                    pool[static_cast<size_t>(index)].score))));
    item.insert(QStringLiteral("source"), QStringLiteral("segment"));
    out->append(item);
    ++emitted;
    if (out->size() >= max) return;
  }
}

QVariantList PinyinDict::candidates(const QString &rawKey, int max) const {
  QVariantList out;
  if (!data_) return out;
  QString lowered = rawKey.toLower();
  lowered.remove(QRegularExpression(QStringLiteral("[^a-z]")));
  if (lowered.isEmpty()) return out;
  const QByteArray key = lowered.toUtf8();
  const int limit = max > 0 ? max : 40;

  // 排序 = 匹配度降序：
  //   1) 精确匹配（候选的键整串等于输入）——按词频降序
  //   2) 前缀补全（候选的键以输入开头、还有没打完的字）——按词频降序
  //   3) 整句切分（输入被切成多个词，如 woxihuanni -> 我喜欢你）——按切分得分降序
  // 没有精确匹配时，前缀补全只占前 3/4 位置，剩下留给整句切分，
  // 否则最常见的补全词会把「整串能拼成一句话」的候选全挤掉。
  QVariantList prefixHits;
  appendPrefixMatches(key, limit, &prefixHits);

  bool hasExact = false;
  for (const QVariant &item : prefixHits) {
    if (item.toMap().value(QStringLiteral("key")).toString() == lowered) {
      hasExact = true;
      break;
    }
  }
  const int prefixQuota = hasExact ? limit : std::max(1, limit * 3 / 4);

  QSet<QString> seen;
  auto take = [&out, &seen, limit](const QVariantList &src, int quota) {
    int added = 0;
    for (const QVariant &item : src) {
      if (added >= quota) break;
      const QString word = item.toMap().value(QStringLiteral("word")).toString();
      if (word.isEmpty() || seen.contains(word)) continue;
      seen.insert(word);
      out.append(item);
      ++added;
    }
  };

  take(prefixHits, prefixQuota);

  QVariantList segments;
  appendSegmentations(key, limit, &segments);
  take(segments, limit - out.size());

  // 仍有空位时把前缀命中的其余词补回来
  if (out.size() < limit) take(prefixHits, limit - out.size());
  return out;
}
