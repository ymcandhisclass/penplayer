#!/usr/bin/env python3
"""从 Rime 词典生成 PenPlayer 拼音输入法字典（share/pinyin.dict）。

输入（已缓存在 tools/cache/，缺失时会自动下载）：
  luna_pinyin.dict.yaml  字/词的拼音（rime-luna-pinyin）
  essay.txt              词频表（rime-essay）
  pinyin.txt             单字读音常用度（mozillazg/pinyin-data）
  TSCharacters.txt       OpenCC 繁->简单字表
输出：
  share/pinyin.dict       紧凑二进制，运行时由 src/pinyin.cpp 直接读

二进制格式（小端）：
  magic  8B   "PNPYDICT"
  u32    version = 2
  u32    nWords
  u32    nSyllables
  u32    segCost                        整句切分：每个片段的对数概率基线
  u32    lenCost                        整句切分：每字的长度惩罚
  u32    syllableOffsets[nSyllables+1]   -> syllableBlob（ASCII，音节表）
  u32    keyOffsets[nWords+1]            -> keyBlob（ASCII，全拼，已排序）
  u32    wordOffsets[nWords+1]           -> wordBlob（UTF-8 词条）
  u16    freqs[nWords]                   （0..65535，K·ln(词频) 的截断）
  blob   syllableBlob | keyBlob | wordBlob

词条按 (key 升序, freq 降序) 排列，运行时用二分查找做精确/前缀查询。
"""
import argparse
import collections
import io
import math
import os
import struct
import sys
import unicodedata

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(REPO, "tools", "cache")

# 只保留 ASCII 小写字母的拼音音节
VALID = set("abcdefghijklmnopqrstuvwxyz")


def read_luna(path):
    """返回 (char_readings, word_readings, char_weights)。

    luna 每行是 `文字\t拼音\t权重%`，权重是该读音在语料里的占比。
    按权重降序排、丢掉 0% 的读音：否则「我」的第一个读音是 e(0%)，
    组合「我的」会拼成 ede/edi。权重另外返回给 build_reading_tables 用：
    只有权重 >= 1% 的附加读音才拿去组词。
    """
    chars = collections.defaultdict(list)   # 单字 -> [(拼音, 权重)]
    words = {}                              # 词 -> [(拼音, 权重)]
    started = False
    with io.open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not started:
                if line.strip() == "...":
                    started = True
                continue
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) < 2:
                continue
            text, reading = parts[0], parts[1].strip()
            weight = 1.0
            if len(parts) > 2:
                token = parts[2].strip().rstrip("%")
                try:
                    weight = float(token)
                except ValueError:
                    weight = 1.0
            syllable_list = reading.split()
            if not syllable_list:
                continue
            if any(c not in VALID for syl in syllable_list for c in syl):
                continue
            if len(text) == 1:
                bucket = chars[text]
            else:
                if len(syllable_list) != len(text):
                    continue
                bucket = words.setdefault(text, [])
            if all(reading != item[0] for item in bucket):
                bucket.append((reading, weight))

    def rank(entries):
        """按权重降序；有 >0 的读音时丢掉 0% 的那些。"""
        entries = sorted(entries, key=lambda item: -item[1])
        if any(weight > 0 for _, weight in entries):
            entries = [item for item in entries if item[1] > 0]
        return entries

    char_readings, char_weights = {}, {}
    for ch, items in chars.items():
        kept = rank(items)
        char_readings[ch] = [reading for reading, _ in kept]
        char_weights[ch] = {reading: weight for reading, weight in kept}
    word_readings = {word: [reading for reading, _ in rank(items)]
                     for word, items in words.items()}
    return char_readings, word_readings, char_weights


def read_pinyin_data(path):
    """读 mozillazg/pinyin-data 的 pinyin.txt：`U+4EF7: jià,jie,jiè  # 价`。

    读音按常用度排序，第一个就是主读音。这里去掉声调、ü 写成 v，
    只保留纯 a-z 音节；解析不了的行直接跳过。
    """
    chars = {}
    if not path or not os.path.exists(path):
        return chars
    with io.open(path, encoding="utf-8") as fh:
        for line in fh:
            if not line.startswith("U+") or ":" not in line:
                continue
            code, _, rest = line.partition(":")
            body = rest.split("#")[0].strip()
            if not body:
                continue
            try:
                ch = chr(int(code[2:], 16))
            except ValueError:
                continue
            readings = []
            for raw in body.split(","):
                syl = ascii_syllable(raw)
                if syl and syl not in readings:
                    readings.append(syl)
            if readings:
                chars[ch] = readings
    return chars


def ascii_syllable(raw):
    """`lǜ` -> `lv`，`jià` -> `jia`；不是纯字母就当无效。"""
    text = unicodedata.normalize("NFD", raw.strip().lower())
    out = []
    for ch in text:
        if ch == "\u0308":          # 分音符：u + ¨ = ü
            if out and out[-1] == "u":
                out[-1] = "v"
            else:
                out.append("v")
        elif unicodedata.combining(ch):
            continue                # 其余声调符号丢掉
        else:
            out.append(ch)
    syl = "".join(out)
    # pinyin-data 把「嗯」记成 n/ng，这类鼻音写成常规拼法，否则会被切成碎片
    syl = {"n": "en", "ng": "eng"}.get(syl, syl)
    if not syl or any(c not in VALID for c in syl):
        return ""
    return syl


def build_reading_tables(pinyin_data, luna_chars, luna_weights, luna_words=None):
    """返回 (single_readings, word_only, legal)。

    pinyin-data 的读音按常用度排序（第一个是主读音），但会把生僻读音也列出来
    （英 yāng、将 yáng、许 hǔ、活 guō…）；luna 的单字权重不可靠（圣→ku 100%），
    但它「有没有这个读音」是靠谱的。所以：

      主读音       = pinyin-data 的第一个
      附加读音     = luna 里确实存在（权重 > 0 或未标权重）的其余读音
      组词的附加读音 = 上面这些里 luna 权重 >= 1% 的（大 dai 0.15%、强 jiang 0.01%
                     不该拿去组成「强大/强大」这类词）

    没有 pinyin-data 的字退回 luna 的读音表。
    """
    legal = {reading.replace(" ", "") for readings in luna_chars.values()
             for reading in readings}
    for readings in (luna_words or {}).values():
        for reading in readings:
            legal.update(reading.split())
    legal = {syl for syl in legal if syl and all(c in VALID for c in syl)}

    single, word_only = {}, {}
    for ch in set(pinyin_data) | set(luna_chars):
        pd = [r for r in pinyin_data.get(ch, []) if r in legal]
        lu = [r for r in luna_chars.get(ch, []) if r in legal]
        weights = luna_weights.get(ch, {})
        if pd:
            primary = pd[0]
            rest = [r for r in lu if r != primary]
            single[ch] = [primary] + rest
            word_only[ch] = [primary] + [r for r in rest if weights.get(r, 100.0) >= 1.0]
        elif lu:
            single[ch] = list(lu)
            strong = [r for r in lu if weights.get(r, 100.0) >= 1.0]
            word_only[ch] = strong or lu[:1]
    return single, word_only, legal


def read_phrases(path, legal):
    """读 mozillazg/phrase-pinyin-data 的 pinyin.txt：`英语: yīng yǔ`。

    多音字词（银行/重庆/音乐/了解/目的/长大）的读音在这份表里是权威的，
    查得到就直接用它的拼音，不再按字拼组合，避免「英语→yangyu」这类错误键。
    """
    out = {}
    if not path or not os.path.exists(path):
        return out
    with io.open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or ":" not in line:
                continue
            text, _, reading = line.partition(":")
            text = text.strip()
            if len(text) < 2:
                continue
            syls = [ascii_syllable(raw) for raw in reading.split()]
            if len(syls) != len(text) or not all(syls):
                continue
            if any(syl not in legal for syl in syls):
                continue
            out[text] = "".join(syls)
    return out


def read_t2s(path):
    """OpenCC 繁->简 单字表；不提供就返回空表（词典保持原样）。"""
    table = {}
    if not path or not os.path.exists(path):
        return table
    with io.open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line or line.startswith("#") or "\t" not in line:
                continue
            key, _, value = line.partition("\t")
            value = value.split()[0] if value.split() else ""
            if len(key) == 1 and len(value) == 1:
                table[key] = value
    return table


def simplify(text, table):
    if not table:
        return text
    return "".join(table.get(ch, ch) for ch in text)


def read_essay(path):
    """返回 [(词, 频次)]，按频次降序。"""
    out = []
    with io.open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line or "\t" not in line:
                continue
            word, _, freq = line.partition("\t")
            if not word or not freq.isdigit():
                continue
            out.append((word, int(freq)))
    out.sort(key=lambda item: -item[1])
    return out


def build(single_readings, word_only, luna_words, essay, phrases,
          max_chars, min_freq, max_combos, max_words, t2s=None):
    """把字表 + 词表合成 (key, word, freq) 条目。

    entries[(key, word)] = (原始词频, 衰减位移)。单字的附加读音带位移，
    在最后转成对数刻度之后再右移衰减：先衰减再取对数会被高频字淹没
    （和/许 这类高频字的生僻读音照样冻在 65535）。
    """
    t2s = t2s or {}
    entries = {}

    def add(word, key, freq, shift=0):
        if not key or any(c not in VALID for c in key):
            return
        old = entries.get((key, word))
        if old is None or freq > old[0]:
            entries[(key, word)] = (freq, shift)

    # 1) 单字：主读音给全字频，其余读音依次衰减（第 2 个 /4，第 3 个 /16 …）
    char_freq = {}
    for word, freq in essay:
        if len(word) == 1:
            simp = simplify(word, t2s)
            char_freq[simp] = char_freq.get(simp, 0) + freq
    for ch, readings in single_readings.items():
        freq = char_freq.get(ch, 1)
        for rank, reading in enumerate(readings):
            add(ch, reading.replace(" ", ""), freq, shift=2 * rank)

    # 2) rime 词典里的词（拼音权威）；每个词最多留两种读音
    rank_base = 20000
    for word, readings in luna_words.items():
        word = simplify(word, t2s)
        if not (2 <= len(word) <= max_chars):
            continue
        for i, reading in enumerate(readings[:2]):
            add(word, reading.replace(" ", ""), max(rank_base - i * 1000, 200))

    # 3) essay 词频表：词条拼音优先查 phrase-pinyin-data；
    #    查不到就用「主读音 + luna 认可的附加读音」组合（最多 max_combos 种）。
    #    单字词条在 1) 已经给过，这里跳过——否则生僻读音会被重新加回满词频。
    #    繁体词先转简体并合并词频，否则「謝謝」会压过「谢谢」。
    merged = {}
    for word, freq in essay:
        if not (2 <= len(word) <= max_chars):
            continue
        if freq < min_freq:
            continue
        simp = simplify(word, t2s)
        if not all(ch in word_only for ch in simp):
            continue
        merged[simp] = merged.get(simp, 0) + freq
    kept = 0
    for word, freq in sorted(merged.items(), key=lambda item: -item[1]):
        phrase_key = phrases.get(word) if phrases else None
        if phrase_key:
            add(word, phrase_key, freq)
            kept += 1
            continue
        combos = [[]]
        for ch in word:
            readings = word_only.get(ch)
            if not readings:
                combos = []
                break
            next_combos = []
            for prefix in combos:
                for reading in readings[:2]:
                    next_combos.append(prefix + [reading])
                    if len(next_combos) >= max_combos:
                        break
                if len(next_combos) >= max_combos:
                    break
            combos = next_combos
            if not combos:
                break
        if not combos:
            continue
        for combo in combos:
            add(word, "".join(combo), freq)
        kept += 1
        if max_words and kept >= max_words:
            break

    # 词频压成对数刻度（只用于排序），最小 1 避免 0
    raw_max = max((freq for freq, _ in entries.values()), default=1) or 1
    raw_total = sum(freq for freq, _ in entries.values()) or 1
    log_max = math.log1p(raw_max) or 1.0
    scale = 65535.0 / log_max          # 原始词频 -> 0..65535 的换算系数
    # 整句切分的评分常量（与 freq 同刻度）：
    #   一个片段贡献 log P(word) = log(freq) - log(total)
    #   长词再乘一点长度惩罚 0.6 / 字
    seg_cost = int(round(scale * math.log1p(raw_total)))
    len_cost = int(round(scale * 0.6))
    items = []
    for (key, word), (freq, shift) in entries.items():
        value = min(65535, int(round(scale * math.log1p(freq))))
        if shift:
            value = max(1, value >> shift)
        items.append((key, word, max(1, value)))
    items.sort(key=lambda item: (item[0], -item[2], item[1]))
    return items, seg_cost, len_cost


def write_binary(items, syllables, path, seg_cost=0, len_cost=0):
    syllables = sorted(syllables)
    syllable_blob = bytearray()
    syllable_offsets = [0]
    for syl in syllables:
        syllable_blob += syl.encode("ascii")
        syllable_offsets.append(len(syllable_blob))

    key_blob = bytearray()
    key_offsets = [0]
    word_blob = bytearray()
    word_offsets = [0]
    freqs = bytearray()
    for key, word, freq in items:
        key_blob += key.encode("ascii")
        key_offsets.append(len(key_blob))
        word_blob += word.encode("utf-8")
        word_offsets.append(len(word_blob))
        freqs += struct.pack("<H", freq)

    header = bytearray(b"PNPYDICT")
    # version 2：多了 segCost / lenCost 两个评分常量（整句切分用，和 freq 同刻度）
    header += struct.pack("<IIIII", 2, len(items), len(syllables), seg_cost, len_cost)
    for arr in (syllable_offsets, key_offsets, word_offsets):
        header += struct.pack("<%dI" % len(arr), *arr)
    body = bytes(syllable_blob) + bytes(key_blob) + bytes(word_blob) + bytes(freqs)

    with open(path, "wb") as fh:
        fh.write(bytes(header))
        fh.write(body)
    return len(header) + len(body)


def ensure_cache(path, url):
    """缓存文件不在就下载一次（CI 与本地都能复现）。"""
    if os.path.exists(path):
        return path
    os.makedirs(os.path.dirname(path), exist_ok=True)
    print("下载 %s -> %s" % (url, os.path.basename(path)))
    import urllib.request
    with urllib.request.urlopen(url, timeout=120) as resp:
        data = resp.read()
    with open(path, "wb") as fh:
        fh.write(data)
    return path


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--luna", default=os.path.join(CACHE, "luna_pinyin.dict.yaml"))
    parser.add_argument("--essay", default=os.path.join(CACHE, "essay.txt"))
    parser.add_argument("--pinyin-data", default=os.path.join(CACHE, "pinyin.txt"),
                        help="mozillazg/pinyin-data 的 pinyin.txt，提供可靠的字音排序")
    parser.add_argument("--phrases", default=os.path.join(CACHE, "phrase_pinyin.txt"),
                        help="mozillazg/phrase-pinyin-data 的 pinyin.txt，多音字词读音")
    parser.add_argument("--t2s", default=os.path.join(CACHE, "TSCharacters.txt"),
                        help="OpenCC 繁->简单字表，用来把「謝謝」并到「谢谢」")
    parser.add_argument("--out", default=os.path.join(REPO, "share", "pinyin.dict"))
    parser.add_argument("--max-chars", type=int, default=6)
    parser.add_argument("--min-freq", type=int, default=1)
    parser.add_argument("--max-combos", type=int, default=2)
    parser.add_argument("--max-words", type=int, default=0,
                        help="只保留词频最高的 N 个 essay 词（0 = 全留）")
    parser.add_argument("--no-download", action="store_true",
                        help="缓存缺失时直接报错，不联网")
    args = parser.parse_args(argv)

    urls = {
        args.luna: "https://raw.githubusercontent.com/rime/rime-luna-pinyin/master/luna_pinyin.dict.yaml",
        args.essay: "https://raw.githubusercontent.com/rime/rime-essay/master/essay.txt",
        args.pinyin_data: "https://raw.githubusercontent.com/mozillazg/pinyin-data/master/pinyin.txt",
        args.phrases: "https://raw.githubusercontent.com/mozillazg/phrase-pinyin-data/master/pinyin.txt",
        args.t2s: "https://raw.githubusercontent.com/BYVoid/OpenCC/master/data/dictionary/TSCharacters.txt",
    }
    if not args.no_download:
        for path, url in urls.items():
            try:
                ensure_cache(path, url)
            except Exception as exc:      # noqa: BLE001
                print("  ! %s 下载失败: %s" % (os.path.basename(path), exc))

    if not os.path.exists(args.luna):
        sys.exit("缺少 %s（Rime luna_pinyin 词典）" % args.luna)
    if not os.path.exists(args.essay):
        sys.exit("缺少 %s（Rime essay 词频表）" % args.essay)

    luna_chars, luna_words, luna_weights = read_luna(args.luna)
    essay = read_essay(args.essay)
    t2s = read_t2s(args.t2s)
    pinyin_data = read_pinyin_data(args.pinyin_data)
    single_readings, word_only, legal = build_reading_tables(
        pinyin_data, luna_chars, luna_weights, luna_words)
    phrases = read_phrases(args.phrases, legal)
    only_luna = len([ch for ch in luna_chars if ch not in pinyin_data])
    print("字音 %d 字（pinyin-data %d + luna 独有 %d）, 多音词 %d, luna 词 %d, essay %d 条, 繁简表 %d 字"
          % (len(single_readings), len(pinyin_data), only_luna, len(phrases),
             len(luna_words), len(essay), len(t2s)))

    items, seg_cost, len_cost = build(single_readings, word_only, luna_words, essay, phrases,
                                      args.max_chars, args.min_freq, args.max_combos,
                                      args.max_words, t2s)
    # 音节表 = 所有合法切分单元
    syllables = {syl for syl in legal if syl and all(c in VALID for c in syl)}

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    size = write_binary(items, syllables, args.out, seg_cost, len_cost)
    print("条目 %d（%d 音节）, 输出 %.2f MB -> %s"
          % (len(items), len(syllables), size / 1e6, args.out))
    print("切分常量 segCost=%d lenCost=%d" % (seg_cost, len_cost))
    print("示例：")
    for key, word, freq in items[:3]:
        print("  ", key, word, freq)
    return 0


if __name__ == "__main__":
    sys.exit(main())
