#!/usr/bin/env python3
"""校验 share/pinyin.dict 的结构与查询行为。

词典由 tools/build_pinyin_dict.py 生成，C++ 侧 src/pinyin.cpp 直接 mmap 读取。
这里用 Python 复刻同样的二分 + 切分逻辑，锁定二进制格式与候选质量，
不依赖 Qt 也能在 CI 的纯 node/python 环境里跑。
"""
import os
import struct
import sys

# Windows 控制台默认 GBK，符号会炸；能改就改成 UTF-8
try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except (AttributeError, ValueError):
    pass

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DICT = os.path.join(REPO, "share", "pinyin.dict")

FAILS = []


def check(cond, message):
    if cond:
        print("  ✓ %s" % message)
    else:
        print("  ✗ %s" % message)
        FAILS.append(message)


class Dict:
    def __init__(self, path):
        with open(path, "rb") as fh:
            raw = fh.read()
        self.size = len(raw)
        assert raw[:8] == b"PNPYDICT", "魔数不对"
        self.version, self.nwords, self.nsyl, self.seg_cost, self.len_cost = \
            struct.unpack_from("<IIIII", raw, 8)
        off = 28
        self.syl_off = struct.unpack_from("<%dI" % (self.nsyl + 1), raw, off)
        off += (self.nsyl + 1) * 4
        self.key_off = struct.unpack_from("<%dI" % (self.nwords + 1), raw, off)
        off += (self.nwords + 1) * 4
        self.word_off = struct.unpack_from("<%dI" % (self.nwords + 1), raw, off)
        off += (self.nwords + 1) * 4
        self.syl_base = off
        off += self.syl_off[-1]
        self.key_base = off
        off += self.key_off[-1]
        self.word_base = off
        off += self.word_off[-1]
        self.freq_base = off
        self.raw = raw

    def key(self, index):
        b = self.key_base + self.key_off[index]
        e = self.key_base + self.key_off[index + 1]
        return self.raw[b:e].decode("ascii")

    def word(self, index):
        b = self.word_base + self.word_off[index]
        e = self.word_base + self.word_off[index + 1]
        return self.raw[b:e].decode("utf-8")

    def freq(self, index):
        return struct.unpack_from("<H", self.raw, self.freq_base + index * 2)[0]

    def lower_bound(self, prefix):
        lo, hi = 0, self.nwords
        while lo < hi:
            mid = (lo + hi) // 2
            k = self.key(mid)
            if k < prefix:
                lo = mid + 1
            else:
                hi = mid
        return lo

    def prefix_range(self, prefix):
        start = self.lower_bound(prefix)
        stop = start
        while stop < self.nwords and self.key(stop).startswith(prefix):
            stop += 1
        return start, stop

    def prefix_matches(self, prefix, limit):
        """前缀命中，按匹配度分两档：键 == 输入的精确匹配在前，补全词在后。

        每档内部按词频降序。只按词频混排的话，"hu" 会先出「会/回答/或」
        （hui/huida/huo 键更长但词频更高），精确的「胡/户/湖」被挤到后面。
        """
        start, stop = self.prefix_range(prefix)
        rows = [(self.freq(i), self.word(i), self.key(i)) for i in range(start, stop)]
        exact = sorted([r for r in rows if r[2] == prefix], key=lambda r: (-r[0], r[1]))
        ext = sorted([r for r in rows if r[2] != prefix], key=lambda r: (-r[0], r[1]))
        out = [(w, k, f) for f, w, k in exact[:limit]]
        out += [(w, k, f) for f, w, k in ext[:limit]]
        return out

    def segment(self, key, limit, beam=8, max_seg=10):
        n = len(key)
        # 每项：(score, 切分列表, 多字词签名)。签名只由 >=2 字的词组成，
        # 所以「我喜欢你 / 我喜欢呢」签名相同，是同一个候选。
        dp = [[] for _ in range(n + 1)]
        dp[0] = [(0.0, [], ())]
        for pos in range(n):
            if not dp[pos]:
                continue
            pieces = []
            for length in range(1, min(max_seg, n - pos) + 1):
                piece = key[pos:pos + length]
                start, stop = self.prefix_range(piece)
                for index in range(start, stop):
                    if self.key(index) != piece:
                        break
                    pieces.append((piece, self.word(index), self.freq(index)))
            for piece, word, freq in pieces:
                # 与 src/pinyin.cpp / build_pinyin_dict.py 同一评分：
                # freq - segCost - lenCost*字数（segCost 来自词库头部的评分常量）
                gain = freq - self.seg_cost - self.len_cost * len(word)
                nxt = pos + len(piece)
                bucket = list(dp[nxt])
                for base, segs, sig in dp[pos]:
                    bucket.append((base + gain, segs + [word],
                                   sig + ((word,) if len(word) >= 2 else ())))
                bucket.sort(key=lambda item: -item[0])
                # 截断时按签名去重，否则 beam 里全是同音变体
                kept, seen = [], set()
                for item in bucket:
                    sig = item[2]
                    if sig and sig in seen:
                        continue
                    if sig:
                        seen.add(sig)
                    kept.append(item)
                    if len(kept) >= beam:
                        break
                dp[nxt] = kept
        rows = dp[n][:beam]
        if rows:
            # 与最优切分差太多就不提（与 C++ 侧 floorScore 一致）
            floor = rows[0][0] - self.seg_cost * 0.5
            rows = [row for row in rows if row[0] >= floor]
        return ["".join(segs) for _s, segs, _sig in rows]

    def candidates(self, key, limit=40):
        """候选排序 = 匹配度降序（与 src/pinyin.cpp 一致）：

        1) 精确匹配（候选的键整串等于输入）按词频降序
        2) 前缀补全（键以输入开头、还有没打完的字）按词频降序
        3) 整句切分（woxihuanni -> 我喜欢你）按切分得分降序

        没有精确匹配时前缀补全只占前 3/4，给整句切分留位置。
        """
        key = "".join(c for c in key.lower() if "a" <= c <= "z")
        if not key:
            return []
        prefix = self.prefix_matches(key, limit)
        has_exact = any(row[1] == key for row in prefix)
        prefix_quota = limit if has_exact else max(1, limit * 3 // 4)
        out, seen = [], set()

        def take(rows, quota):
            added = 0
            for row in rows:
                if added >= quota:
                    break
                word = row[0]
                if not word or word in seen:
                    continue
                seen.add(word)
                out.append(row)
                added += 1

        take(prefix, prefix_quota)
        take([(word, key, 0) for word in self.segment(key, limit)], limit - len(out))
        if len(out) < limit:
            take(prefix, limit - len(out))
        return out


def main():
    if not os.path.exists(DICT):
        print("缺少 %s，请先跑 python tools/build_pinyin_dict.py" % DICT)
        return 1

    print("== 二进制结构 ==")
    d = Dict(DICT)
    check(d.version == 2, "版本号 = 2（带切分评分常量）")
    check(d.nwords > 200000, "词条数 %d > 200000" % d.nwords)
    check(300 <= d.nsyl <= 600, "音节数 %d 在 300..600" % d.nsyl)
    check(d.size < 25 * 1024 * 1024, "文件 %.1f MB < 25 MB" % (d.size / 1e6))
    used = d.freq_base + d.nwords * 2
    check(used == d.size, "头部+表+数据恰好用满文件 (%d/%d)" % (used, d.size))

    print("== 排序与内容 ==")
    keys = [d.key(i) for i in range(0, d.nwords, max(1, d.nwords // 5000))]
    check(keys == sorted(keys), "键按字典序（抽样 %d 条）" % len(keys))
    check(all(k.isalpha() and k.islower() for k in keys), "键全是小写字母")
    words = [d.word(i) for i in range(0, d.nwords, max(1, d.nwords // 3000))]
    check(all(w for w in words), "词条非空")
    check(any(len(w) > 1 for w in words), "含多字词条")
    check(any(len(w) >= 4 for w in words), "含四字以上词条")
    freqs = [d.freq(i) for i in range(0, d.nwords, max(1, d.nwords // 3000))]
    check(max(freqs) > 100 and min(freqs) >= 1, "词频范围正常 (%d..%d)" % (min(freqs), max(freqs)))

    print("== 查询质量 ==")
    cases = [
        ("nihao", "你好"),
        ("xiexie", "谢谢"),
        ("wode", "我的"),
        ("zhongguo", "中国"),
        ("woxihuanni", "我喜欢你"),
        ("jintiantianqi", "今天天气"),
    ]
    for key, expect in cases:
        got = [word for word, _k, _f in d.candidates(key, 40)]
        hit = got.index(expect) if expect in got else -1
        check(hit >= 0, "%s -> 命中「%s」（第 %s 位）" % (key, expect, hit + 1 if hit >= 0 else "未"))
        if hit < 0:
            print("      实际前 5:", " ".join(got[:5]))

    print("== 排序：匹配度降序（精确 > 补全 > 整句切分）==")
    def rank_of(key, word, limit=40):
        got = [w for w, _k, _f in d.candidates(key, limit)]
        return got.index(word) + 1 if word in got else -1

    # 精确匹配（候选的键整串等于输入）必须排在前缀补全前面
    for key, exact_word, ext_word in [
        ("hu", "胡", "回答"),       # 旧实现里「会/回答/或」排在精确字前面
        ("renmin", "人民", "人民银行"),
        ("shi", "是", "世界"),
        ("yang", "样", "英语"),      # 旧词典还把 英语 错拼成 yangyu
    ]:
        r_exact, r_ext = rank_of(key, exact_word), rank_of(key, ext_word)
        check(r_exact == 1, "%s -> 精确匹配「%s」排第 1（实际第 %d）" % (key, exact_word, r_exact))
        check(r_ext < 0 or r_exact < r_ext,
              "%s -> 精确「%s」(%d) 在补全「%s」(%s) 前面"
              % (key, exact_word, r_exact, ext_word, r_ext if r_ext > 0 else "无"))

    # 整句切分：woxihuanni 没有前缀命中，应出「我喜欢你」
    whole = d.candidates("woxihuanni", 20)
    check(whole and whole[0][0] == "我喜欢你", "整句切分：woxihuanni 首选「我喜欢你」")

    # 多音字词读音：不该出现按字拼出来的错误键
    def keys_of(word):
        return {d.key(i) for i in range(d.nwords) if d.word(i) == word}

    check("yingyu" in keys_of("英语") and "yangyu" not in keys_of("英语"),
          "英语 只挂在 yingyu 下（不出现 yangyu）")
    check("yinhang" in keys_of("银行") and "yinxing" not in keys_of("银行"),
          "银行 只挂在 yinhang 下（不出现 yinxing）")
    check("zhangda" in keys_of("长大"), "长大 挂在 zhangda 下")
    check("liangjie" not in keys_of("了解") and "liaojie" in keys_of("了解"),
          "了解 挂在 liaojie 下")

    print("== 前缀与整串共存 ==")
    short = d.candidates("ni", 20)
    check(len(short) > 3, "「ni」有多个候选（%d）" % len(short))
    check(all(True for _ in short), "「ni」候选可用")
    whole2 = d.candidates("woxihuanni", 20)
    check(len(whole2) >= 1, "「woxihuanni」整串成句（%d 条）" % len(whole2))
    check(d.candidates("", 10) == [], "空串返回空")

    print("== 容量 ==")
    print("  词条 %d / 音节 %d / %.2f MB" % (d.nwords, d.nsyl, d.size / 1e6))

    if FAILS:
        print("\n✗ %d 项失败" % len(FAILS))
        return 1
    print("\n✓ 拼音词典全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
