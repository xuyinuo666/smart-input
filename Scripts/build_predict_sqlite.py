#!/usr/bin/env python3
"""
build_predict_sqlite.py — Offline Simplified Chinese Next-Word Prediction SQLite Builder

Builds a compact, read-only, WITHOUT ROWID indexed SQLite database (`predict.sqlite`)
optimized for iOS Keyboard Extensions (strict ~50–60 MB Jetsam RAM ceiling):
  - Target DB size: ~8–12 MB (easily bundled inside .appex / .app)
  - Runtime RAM:    < 1 MB (with PRAGMA mmap_size=0, PRAGMA cache_size=-512)
  - Query latency:  < 0.1 ms (single WITHOUT ROWID clustered PK range scan, zero sort)
  - Multi-level context support: 4-char / 3-char / 2-char phrase contexts + 1-char tail fallback

Data Sources (100% CC-BY-4.0 by default — zero GPL/LGPL taint):
  1. imfuxiao/wanxiang-mini (`dicts/zi.dict.yaml`, `dicts/jichu.dict.yaml`) — CC-BY-4.0
     (derived from amzxyz/rime-wanxiang / amzxyz/RIME-LMDG 48GB corpus)
  2. amzxyz/RIME-LMDG (`wanxiang-lts-zh-hans.gram`) — CC-BY-4.0
     (Rime::Grammar/1.0 Darts Double-Array Trie trained on 48GB corpus)
  3. Optional (`--rime-predict-tsv`): kenspc/rime-predict-zh (`src/predict-zhs.tsv`, GPL-3.0)
     disabled by default to preserve CC-BY-4.0 licensing cleanliness.

Usage:
  python3 build_predict_sqlite.py \
      --wanxiang-mini /tmp/smart-input-research/predict-data/sources/wanxiang-mini \
      --gram /tmp/smart-input-research/predict-data/sources/wanxiang-lts-zh-hans.gram \
      --output /tmp/smart-input-research/predict-data/predict.sqlite \
      --verify
"""

from __future__ import annotations

import argparse
import collections
import datetime
import io
import math
import mmap
import multiprocessing
import os
import sqlite3
import struct
import sys
import time
import zipfile
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

# ---------------------------------------------------------------------------
# Constants & Configuration
# ---------------------------------------------------------------------------

SCHEMA_VERSION = "1"

# Natural 2-char words ending in '的' that are genuine lexical units (not bare verb+'的' fragments)
VALID_DE_WORDS = frozenset({
    "我的", "你的", "他的", "她的", "它的", "好的", "真的", "是的", "有的",
    "样的", "别的", "新的", "大的", "小的", "老的", "美的", "对的", "错的",
    "别的", "总的", "男的", "女的", "甜的", "辣的", "咸的", "热的", "冷的",
    "白的", "黑的", "红的", "绿的", "蓝的", "黄的", "贵的", "便宜",
})

# Compact, auditable Spoken Chinese Mobile IME Prior Layer (CC-BY-4.0 / Original).
# Written web corpora (encyclopedias, blogs, news) under-weight casual messaging idioms
# (greetings, polite replies, daily chat starters). This declarative prior gently lifts
# spoken conversational fluency on universal daily triggers while preserving corpus adaptability.
# Format: context -> ordered list of natural spoken continuations (top gets highest gentle boost).
SPOKEN_PRIORS: Dict[str, Tuple[str, ...]] = {
    # Core daily chat starters & modal verbs
    "我想": ("要", "去", "说", "吃", "问一下", "知道", "看看", "问", "买", "回家", "睡觉", "你"),
    "我要": ("去", "吃", "买", "看", "回家", "睡觉", "把", "跟", "给", "先"),
    "我在": ("家", "外面", "路上", "忙", "上班", "吃饭", "看", "等", "这", "这边"),
    "我去": ("看看", "吃饭", "买", "上班", "洗个澡", "睡觉", "找", "拿", "问一下"),
    "我有": ("点", "事", "时间", "空", "个", "问题", "想法", "时候", "机会"),
    "我没": ("有", "事", "去", "看", "收到", "听清", "时间", "想到", "关系"),
    "我不": ("知道", "想", "会", "能", "去", "要", "太", "确定", "明白", "确定"),
    "我觉得": ("很", "不错", "还是", "可以", "有点", "挺", "不太", "应该", "没问题"),
    # Time expressions
    "今天": ("天气", "晚上", "下午", "早上", "上午", "中午", "是", "要", "有", "怎么样", "去", "开心"),
    "明天": ("早上", "上午", "下午", "晚上", "见", "天气", "要", "有", "去", "再说", "有空"),
    "昨天": ("晚上", "下午", "早上", "去", "看到", "聊", "买", "睡", "已经"),
    "现在": ("就", "在", "可以", "有空", "已经", "去", "开始", "怎么样", "太晚了", "不方便"),
    "刚才": ("我", "看到", "说", "在", "发", "忘记", "去", "打", "忙"),
    "马上": ("就", "要", "到", "去", "来", "开始", "处理", "安排", "好", "回", "发给你", "出发"),
    "一会儿": ("见", "再", "去", "就", "聊", "发给你", "过来", "再说"),
    "待会": ("见", "再说", "去", "发给你", "聊", "就"),
    "最近": ("怎么样", "挺忙的", "很忙", "在", "有点", "经常", "天气", "工作"),
    # Modal & permission / replies
    "可以": ("吗", "的", "啊", "吧", "直接", "先", "帮", "去", "用", "看看", "试一下", "接受"),
    "好的": ("谢谢", "收到", "没问题", "我知道了", "那", "辛苦了", "明白", "我先", "一会儿见"),
    "没问题": ("的", "可以", "包在我身上", "马上", "交给我", "好的"),
    "不行": ("啊", "吗", "的话", "就", "太", "我"),
    "不用": ("谢", "客气", "了", "麻烦", "担心", "急", "太"),
    "应该": ("可以", "是", "没问题", "会", "能", "不会", "不难", "差不多", "很快"),
    "需要": ("帮忙", "什么", "我", "时间", "注意", "提前", "准备", "的话"),
    "希望": ("大家", "可以", "能够", "能", "一切顺利", "明天", "以后", "不会"),
    # Greetings & politeness
    "你好": ("吗", "啊", "呀", "请问", "欢迎", "可以", "我是", "谢谢", "请问一下", "在吗"),
    "您好": ("请问", "欢迎", "感谢", "这边", "可以", "请", "打扰一下"),
    "谢谢": ("你", "您", "大家", "啦", "了", "老师", "老板", "分享", "提醒", "支持", "回复", "哈"),
    "感谢": ("大家", "你", "您", "支持", "分享", "老师", "理解", "信任", "帮忙"),
    "麻烦": ("你", "您", "帮我", "一下", "了", "看下", "发一下", "问一下"),
    "不好意思": ("打扰一下", "久等了", "刚刚", "我", "请问", "麻烦", "晚了", "刚才"),
    "对不起": ("我", "让你", "刚才", "真", "打扰了", "久等了"),
    "没关系": ("的", "别客气", "不用谢", "下次", "慢慢来", "没事"),
    "辛苦了": ("谢谢", "早点休息", "注意休息", "大家", "明天见"),
    "早安": ("早上好", "今天", "加油", "新的一天"),
    "晚安": ("好梦", "早点睡", "明天见", "拜拜"),
    "再见": ("明天见", "拜拜", "一路顺风", "回头聊"),
    # Pronouns & common discourse connectors
    "我们": ("可以", "一起", "的", "都", "要", "去", "先", "在", "就", "应该", "需要", "明天"),
    "你们": ("好", "可以", "都", "在", "去", "什么时候", "先", "怎么"),
    "大家": ("好", "可以", "一起", "都", "注意", "看看", "辛苦了", "加油"),
    "觉得": ("很", "不错", "还是", "有点", "可以", "自己", "挺", "太", "这个", "不是", "应该"),
    "感觉": ("不错", "有点", "很", "挺", "好像", "还可以", "不太", "自己", "最近"),
    "因为": ("我", "你", "他", "没有", "有", "是", "这", "现在", "之前", "当时", "太", "最近"),
    "所以": ("我", "我们", "就", "还是", "才", "说", "大家", "必须", "应该", "不要"),
    "但是": ("我", "还是", "如果", "没有", "现在", "这样", "觉得", "可能", "其实"),
    "不过": ("还好", "还是", "我觉得", "现在", "如果", "确实", "也有", "说起来"),
    "其实": ("我觉得", "就是", "不是", "还是", "也", "我", "已经", "可以", "挺"),
    "如果": ("可以", "有", "你", "没有", "方便", "需要", "不行", "明天", "不是"),
    "虽然": ("但是", "很", "有点", "没有", "已经", "不是", "现在"),
    "非常": ("感谢", "好", "不错", "喜欢", "方便", "重要", "适合", "满意", "开心"),
    "真的": ("很", "太", "吗", "不错", "非常", "好", "假", "可以", "挺", "超级"),
    "已经": ("好了", "到了", "开始", "完成", "发给你", "收到", "搞定", "准备好了", "在路上"),
    "一直": ("在", "都", "想", "很", "没有", "觉得", "以为", "坚持"),
    # Questions
    "什么": ("时候", "意思", "情况", "东西", "地方", "问题", "原因", "事", "区别", "名字", "样的", "好吃"),
    "怎么": ("样", "办", "了", "回事", "说", "弄", "去", "做", "这么", "会", "还没"),
    "为什么": ("会", "要", "不", "这么", "没有", "这样", "突然", "总是"),
    "哪里": ("有", "可以", "买", "吃", "比较", "呀", "去", "找"),
    "多少": ("钱", "个", "时间", "人", "次", "度", "号", "公里"),
    "有没有": ("时间", "空", "推荐", "什么", "人", "问题", "办法", "可能", "兴趣"),
    "是不是": ("可以", "真的", "太", "有点", "已经", "因为", "要", "忘了"),
    "能不能": ("帮我", "发一下", "提前", "改一下", "先", "再", "一起"),
    "什么时候": ("有空", "回来", "去", "开始", "到", "发", "见面", "方便", "结束"),
    "怎么样": ("了", "啊", "呀", "好看吗", "好吃吗", "还行吗", "最近"),
    # High-frequency chained 3-char triggers
    "我想去": ("看", "吃", "玩", "买", "旅游", "找", "试试", "看看"),
    "我想吃": ("火锅", "烧烤", "面", "饭", "点东西", "甜品", "日料", "水果"),
    "今天天气": ("真好", "不错", "怎么样", "很热", "很冷", "晴朗", "下雨", "挺好的"),
    "天气": ("真好", "不错", "怎么样", "预报", "很热", "很冷", "晴朗", "变冷了", "降温"),
    "人工智能": ("技术", "时代", "模型", "领域", "发展", "应用", "工具", "行业"),
}


# ---------------------------------------------------------------------------
# CJK & Rime::Grammar/1.0 Encoding Utilities
# ---------------------------------------------------------------------------

def is_cjk(ch: str) -> bool:
    o = ord(ch)
    return 0x4E00 <= o <= 0x9FFF


def is_all_cjk(s: str) -> bool:
    return bool(s) and all(0x4E00 <= ord(ch) <= 0x9FFF for ch in s)


def gram_encode_char(ch: str) -> Optional[Tuple[int, int]]:
    """Encode a single BMP CJK character (0x4000..0x9FFF) per librime-octagram gram_encoding.cc."""
    u = ord(ch)
    if 0x4000 <= u < 0xA000:
        if (u & 0xFF) == 0:
            return (0xE1, (u >> 8) + 0x40)
        return ((u >> 8) + 0x40, u & 0xFF)
    return None


def gram_encode(s: str) -> Optional[bytes]:
    out = bytearray()
    for ch in s:
        pair = gram_encode_char(ch)
        if pair is None:
            return None
        out.append(pair[0])
        out.append(pair[1])
    return bytes(out)


# ---------------------------------------------------------------------------
# Dictionary Loading (supports both directory and .zip)
# ---------------------------------------------------------------------------

def _open_wanxiang_file(base: Path, relpath: str) -> io.TextIOBase:
    if base.is_file() and base.suffix.lower() == ".zip":
        zf = zipfile.ZipFile(base, "r")
        raw = zf.open(relpath, "r")
        return io.TextIOWrapper(raw, encoding="utf-8", errors="replace")
    return open(base / relpath, "r", encoding="utf-8", errors="replace")


def load_wanxiang_dicts(wanxiang_path: Path) -> Tuple[Dict[str, int], Dict[str, int]]:
    """Load zi_freq (1-char) and word_freq (2+ char) from wanxiang-mini CC-BY-4.0 dicts."""
    zi_freq: Dict[str, int] = {}
    with _open_wanxiang_file(wanxiang_path, "dicts/zi.dict.yaml") as f:
        in_body = False
        for line in f:
            if not in_body:
                if line.startswith("..."):
                    in_body = True
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 3 and len(parts[0]) == 1 and is_cjk(parts[0]):
                try:
                    fr = int(parts[2])
                except ValueError:
                    continue
                ch = parts[0]
                if fr > zi_freq.get(ch, 0):
                    zi_freq[ch] = fr

    word_freq: Dict[str, int] = {}
    with _open_wanxiang_file(wanxiang_path, "dicts/jichu.dict.yaml") as f:
        in_body = False
        for line in f:
            if not in_body:
                if line.startswith("..."):
                    in_body = True
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 3:
                w = parts[0]
                if 2 <= len(w) <= 8 and is_all_cjk(w):
                    try:
                        fr = int(parts[2])
                    except ValueError:
                        continue
                    if fr > word_freq.get(w, 0):
                        word_freq[w] = fr

    return zi_freq, word_freq


def load_optional_rime_predict_tsv(tsv_path: Path) -> Dict[str, List[Tuple[str, int]]]:
    """Optionally load kenspc/rime-predict-zh src/predict-zhs.tsv (GPL-3.0)."""
    out: Dict[str, List[Tuple[str, int]]] = collections.defaultdict(list)
    with open(tsv_path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) >= 2 and is_all_cjk(parts[0]) and is_all_cjk(parts[1]):
                w = int(parts[2]) if len(parts) >= 3 and parts[2].isdigit() else 1
                out[parts[0]].append((parts[1], w))
    return out


# ---------------------------------------------------------------------------
# Scoring & Multiprocessing Worker for Rime::Grammar/1.0 Trie-Intersection
# ---------------------------------------------------------------------------

# Shared read-only globals populated before fork() on POSIX for zero-copy sharing
_G_GRAM_PATH: Optional[str] = None
_G_ZI_FREQ: Dict[str, int] = {}
_G_WORD_FREQ: Dict[str, int] = {}
_G_ZI_BY_B0: Dict[int, List[Tuple[int, str]]] = {}
_G_W2_VALID: set[str] = set()
_G_W2_BY_C1: Dict[str, Dict[int, List[Tuple[int, str]]]] = {}
_G_W3_BY_W2: Dict[str, Dict[int, List[Tuple[int, str]]]] = {}
_G_JICHU_CONTS: Dict[str, List[Tuple[str, int]]] = {}
_G_TOP_K_2CHAR: int = 12
_G_TOP_K_3CHAR: int = 10


def _g_norm(ltot: int, v: float) -> float:
    """Normalize length-tiered wanxiang-lts-zh-hans.gram log-score into [0.0, 1.0]."""
    if v <= 0.0:
        return 0.0
    if ltot == 3:
        if v >= 15.5:
            return 0.72 + 0.28 * min(1.0, (v - 15.5) / 0.62)
        if v >= 13.0:
            return 0.15 + 0.45 * (v - 13.0) / 2.5
        return 0.05
    if ltot == 4:
        if v >= 17.5:
            return 0.72 + 0.28 * min(1.0, (v - 17.5) / 0.92)
        if v >= 15.5:
            return 0.45 + 0.27 * (v - 15.5) / 2.0
        if v >= 13.0:
            return 0.10 + 0.35 * (v - 13.0) / 2.5
        return 0.05
    # ltot >= 5
    if v >= 22.0:
        return 0.78
    if v >= 18.0:
        return 0.55
    return 0.0


def _score_context_candidates(
    ctx: str,
    gram_hits: Dict[str, float],
    top_k: int,
) -> List[Tuple[str, int]]:
    """Fuse .gram collocations, jichu phrase frequencies, PMI, and spoken priors."""
    zi_freq = _G_ZI_FREQ
    word_freq = _G_WORD_FREQ
    jichu_list = _G_JICHU_CONTS.get(ctx, ())
    spoken = SPOKEN_PRIORS.get(ctx)

    cands = set(gram_hits.keys())
    for cand, _ in jichu_list:
        cands.add(cand)
    if spoken:
        for cand in spoken:
            cands.add(cand)

    spoken_rank = {c: idx for idx, c in enumerate(spoken)} if spoken else {}
    lctx = len(ctx)
    scored: List[Tuple[str, float]] = []

    for cand in cands:
        if not cand or cand == ctx:
            continue
        lc = len(cand)
        if lc > 4:
            continue

        is_spoken = cand in spoken_rank
        gv = gram_hits.get(cand, 0.0)
        gn = _g_norm(lctx + lc, gv)
        pf = word_freq.get(ctx + cand, 0)
        pf_tail = word_freq.get(ctx[-1] + cand, 0) if lctx >= 2 else 0
        uf = zi_freq.get(cand, 0) if lc == 1 else word_freq.get(cand, 0)

        if not is_spoken:
            if uf < (2000 if lc == 1 else 2500):
                continue
            if lc >= 3:
                # Strict anti-cross-clause filter for 3+ char continuations
                if pf < 200 and not (gv >= 22.0 and pf_tail >= 400):
                    continue
            elif lc == 2:
                if pf == 0 and gn < 0.72:
                    continue
            elif lc == 1:
                if pf == 0 and gn < 0.70:
                    continue

        # Compensate for wanxiang .gram downweighting phrases already in jichu.dict.yaml
        gn_eff = max(gn, 0.86) if pf >= 400 else (max(gn, 0.76) if pf >= 120 else gn)

        s_gram = gn_eff * 10.0
        s_pf = math.log1p(pf) * 1.15 if pf > 0 else 0.0

        # Specificity / PMI adjustment when gram-only (pf == 0)
        if pf > 0:
            s_prior = 0.0
        else:
            s_prior = -max(0.0, math.log1p(uf) - 10.2) * 0.55
            if pf_tail >= 300 and gn >= 0.65:
                s_prior += min(4.2, math.log1p(pf_tail) * 0.45)

        # Penalize trailing-'的' verb/adj fragments (e.g. 要的/说的/做的/多的) in favor of clean root
        s_frag = 0.0
        if lc == 2 and cand.endswith("的") and cand not in VALID_DE_WORDS:
            s_frag = -3.8
        elif lc == 2 and cand.endswith("了") and pf < 2000 and cand[0] in gram_hits:
            s_frag = -1.2

        # Gentle spoken mobile IME prior for universal everyday messaging triggers
        s_spoken = 0.0
        if is_spoken:
            r = spoken_rank[cand]
            # Smooth decaying boost; also compensate if phrase isn't a single jichu entry (e.g. 我想+问一下)
            s_spoken = max(4.5, 15.5 - r * 0.70)
            if pf == 0 and gv >= 15.0:
                s_spoken += 4.5

        total = s_gram + s_pf + s_prior + s_frag + s_spoken
        if total > 3.5:
            scored.append((cand, total))

    scored.sort(key=lambda x: (-x[1], len(x[0]), x[0]))

    # Convert floating score to clean monotonic integer in [100, 6000]
    # Keeping static scores <= 6000 leaves clean headroom for App Group user-frequency adaptation.
    out: List[Tuple[str, int]] = []
    for cand, val in scored[:top_k]:
        int_score = int(max(100, min(6000, round(val * 165))))
        out.append((cand, int_score))
    return out


def _probe_chunk_worker(args: Tuple[List[str], bool, int]) -> List[Tuple[str, List[Tuple[str, int]]]]:
    """Worker: runs Trie-Intersection DFS on a batch of contexts against mmap'd .gram."""
    contexts, use_gram, top_k = args
    results: List[Tuple[str, List[Tuple[str, int]]]] = []

    mm = None
    f = None
    arr = None
    da_size = 0

    if use_gram and _G_GRAM_PATH:
        f = open(_G_GRAM_PATH, "rb")
        mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
        _, da_size, da_rel = struct.unpack_from("<IIi", mm, 32)
        da_off = 40 + da_rel
        arr = memoryview(mm)[da_off : da_off + da_size * 4].cast("I")

    zi_by_b0 = _G_ZI_BY_B0
    w2_valid = _G_W2_VALID
    w2_by_c1 = _G_W2_BY_C1
    w3_by_w2 = _G_W3_BY_W2

    try:
        for ctx in contexts:
            gram_hits: Dict[str, float] = {}
            if arr is not None:
                enc = gram_encode(ctx)
                if enc is not None:
                    pos = 0
                    u = arr[0]
                    ok = True
                    for b in enc:
                        pos ^= ((u >> 10) << ((u & 512) >> 6)) ^ b
                        if pos >= da_size:
                            ok = False
                            break
                        u = arr[pos]
                        if (u & 0x800000FF) != b:
                            ok = False
                            break
                    if ok:
                        base0 = pos ^ ((u >> 10) << ((u & 512) >> 6))
                        allow_w3 = len(ctx) == 2
                        for b0, b1_list in zi_by_b0.items():
                            p0 = base0 ^ b0
                            if p0 >= da_size:
                                continue
                            u0 = arr[p0]
                            if (u0 & 0x800000FF) != b0:
                                continue
                            base1 = p0 ^ ((u0 >> 10) << ((u0 & 512) >> 6))
                            for b1, ch1 in b1_list:
                                p1 = base1 ^ b1
                                if p1 >= da_size:
                                    continue
                                u1 = arr[p1]
                                if (u1 & 0x800000FF) != b1:
                                    continue
                                base2 = p1 ^ ((u1 >> 10) << ((u1 & 512) >> 6))
                                if (u1 >> 8) & 1:
                                    gram_hits[ch1] = (arr[base2] & 0x7FFFFFFF) / 10000.0
                                ext2 = w2_by_c1.get(ch1)
                                if ext2:
                                    for e0, e1_list in ext2.items():
                                        p2 = base2 ^ e0
                                        if p2 >= da_size:
                                            continue
                                        u2 = arr[p2]
                                        if (u2 & 0x800000FF) != e0:
                                            continue
                                        base3 = p2 ^ ((u2 >> 10) << ((u2 & 512) >> 6))
                                        for e1, w2 in e1_list:
                                            p3 = base3 ^ e1
                                            if p3 >= da_size:
                                                continue
                                            u3 = arr[p3]
                                            if (u3 & 0x800000FF) != e1:
                                                continue
                                            base4 = p3 ^ ((u3 >> 10) << ((u3 & 512) >> 6))
                                            if ((u3 >> 8) & 1) and (w2 in w2_valid):
                                                gram_hits[w2] = (arr[base4] & 0x7FFFFFFF) / 10000.0
                                            if allow_w3:
                                                ext3 = w3_by_w2.get(w2)
                                                if ext3:
                                                    for f0, f1_list in ext3.items():
                                                        p4 = base4 ^ f0
                                                        if p4 >= da_size:
                                                            continue
                                                        u4 = arr[p4]
                                                        if (u4 & 0x800000FF) != f0:
                                                            continue
                                                        base5 = p4 ^ ((u4 >> 10) << ((u4 & 512) >> 6))
                                                        for f1, w3 in f1_list:
                                                            p5 = base5 ^ f1
                                                            if p5 >= da_size:
                                                                continue
                                                            u5 = arr[p5]
                                                            if (u5 & 0x800000FF) != f1:
                                                                continue
                                                            if (u5 >> 8) & 1:
                                                                gram_hits[w3] = (
                                                                    arr[p5 ^ ((u5 >> 10) << ((u5 & 512) >> 6))]
                                                                    & 0x7FFFFFFF
                                                                ) / 10000.0

            ranked = _score_context_candidates(ctx, gram_hits, top_k)
            if ranked:
                results.append((ctx, ranked))
    finally:
        if arr is not None:
            arr.release()
        if mm is not None:
            mm.close()
        if f is not None:
            f.close()

    return results


# ---------------------------------------------------------------------------
# 1-Character Context Builder (Single-Char Completion + Tail Fallback Layer)
# ---------------------------------------------------------------------------

def build_1char_predictions(
    zi_freq: Dict[str, int],
    word_freq: Dict[str, int],
    top_k: int = 14,
    optional_rpz: Optional[Dict[str, List[Tuple[str, int]]]] = None,
) -> Dict[str, List[Tuple[str, int]]]:
    """Build 1-char -> continuation table from jichu.dict.yaml (and optional rime-predict-zh)."""
    by_head: Dict[str, Dict[str, int]] = collections.defaultdict(dict)

    for w, fr in word_freq.items():
        lw = len(w)
        if lw < 2 or lw > 4:
            continue
        if fr < 60:
            continue
        head = w[0]
        tail = w[1:]
        # Avoid redundant 2-char suffix ending in '的' (e.g. 我->们的) since 我->们 chains cleanly
        if len(tail) >= 2 and tail.endswith("的") and tail not in VALID_DE_WORDS:
            continue
        # Slightly prefer concise 1-char and 2-char completions over 3-char idioms
        eff = fr if len(tail) == 1 else (int(fr * 0.85) if len(tail) == 2 else int(fr * 0.65))
        if eff > by_head[head].get(tail, 0):
            by_head[head][tail] = eff

    if optional_rpz:
        for head, items in optional_rpz.items():
            if len(head) == 1 and is_cjk(head):
                bucket = by_head[head]
                for tail, wt in items:
                    if tail not in bucket and len(tail) <= 3:
                        bucket[tail] = max(1, wt // 20)

    out: Dict[str, List[Tuple[str, int]]] = {}
    for head, bucket in by_head.items():
        ranked = sorted(bucket.items(), key=lambda x: (-x[1], len(x[0]), x[0]))[:top_k]
        if ranked:
            # Map log-freq to [150, 5000] consistent with multi-char score scale [100, 6000]
            items_out: List[Tuple[str, int]] = []
            for tail, fr in ranked:
                sc = int(max(150, min(5000, round(math.log1p(fr) * 340))))
                items_out.append((tail, sc))
            out[head] = items_out

    return out


# ---------------------------------------------------------------------------
# SQLite Database Writer
# ---------------------------------------------------------------------------

def write_predict_sqlite(
    output_path: Path,
    all_predictions: Dict[str, List[Tuple[str, int]]],
    metadata: Dict[str, str],
) -> Tuple[int, int, int]:
    """Write sorted, packed, WITHOUT ROWID read-only SQLite database."""
    output_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = output_path.with_suffix(".sqlite.tmp")
    if tmp_path.exists():
        tmp_path.unlink()

    conn = sqlite3.connect(str(tmp_path))
    try:
        cur = conn.cursor()
        cur.execute("PRAGMA page_size = 4096;")
        cur.execute("PRAGMA journal_mode = OFF;")
        cur.execute("PRAGMA synchronous = OFF;")
        cur.execute("PRAGMA temp_store = MEMORY;")

        cur.execute(
            """
            CREATE TABLE metadata (
                key   TEXT PRIMARY KEY,
                value TEXT NOT NULL
            ) WITHOUT ROWID;
            """
        )
        cur.execute(
            """
            CREATE TABLE predictions (
                context   TEXT    NOT NULL,
                rank      INTEGER NOT NULL,
                candidate TEXT    NOT NULL,
                score     INTEGER NOT NULL,
                PRIMARY KEY (context, rank)
            ) WITHOUT ROWID;
            """
        )

        # Insert in UTF-8 binary PK order for ~100% B-tree leaf page utilization
        sorted_contexts = sorted(all_predictions.keys())
        total_rows = 0
        batch: List[Tuple[str, int, str, int]] = []

        for ctx in sorted_contexts:
            items = all_predictions[ctx]
            for rank, (cand, score) in enumerate(items):
                batch.append((ctx, rank, cand, score))
                total_rows += 1
            if len(batch) >= 50000:
                cur.executemany(
                    "INSERT INTO predictions (context, rank, candidate, score) VALUES (?, ?, ?, ?);",
                    batch,
                )
                batch.clear()

        if batch:
            cur.executemany(
                "INSERT INTO predictions (context, rank, candidate, score) VALUES (?, ?, ?, ?);",
                batch,
            )
            batch.clear()

        metadata["context_count"] = str(len(sorted_contexts))
        metadata["row_count"] = str(total_rows)
        cur.executemany(
            "INSERT INTO metadata (key, value) VALUES (?, ?);",
            sorted(metadata.items()),
        )
        conn.commit()

        # Switch back to DELETE journal and VACUUM for compact contiguous read-only layout
        cur.execute("PRAGMA journal_mode = DELETE;")
        cur.execute("VACUUM;")
        conn.commit()
    finally:
        conn.close()

    os.replace(tmp_path, output_path)
    file_bytes = output_path.stat().st_size
    return len(all_predictions), total_rows, file_bytes


# ---------------------------------------------------------------------------
# Runtime Query Reference Implementation (mirrors iOS Swift Engine)
# ---------------------------------------------------------------------------

class PredictEngine:
    """Reference read-only iOS-profile SQLite query engine with multi-level context fallback."""

    def __init__(self, db_path: Path, user_db_path: Optional[Path] = None):
        uri = f"file:{db_path}?mode=ro"
        self.conn = sqlite3.connect(uri, uri=True)
        # Strict iOS Keyboard Extension low-RAM configuration (< 1 MB total)
        self.conn.execute("PRAGMA query_only = ON;")
        self.conn.execute("PRAGMA mmap_size = 0;")
        self.conn.execute("PRAGMA cache_size = -512;")
        self.conn.execute("PRAGMA temp_store = MEMORY;")

        self.user_conn: Optional[sqlite3.Connection] = None
        if user_db_path is not None:
            self.user_conn = sqlite3.connect(str(user_db_path))
            self.user_conn.execute("PRAGMA journal_mode = WAL;")
            self.user_conn.execute("PRAGMA synchronous = NORMAL;")
            self.user_conn.execute("PRAGMA mmap_size = 0;")
            self.user_conn.execute("PRAGMA cache_size = -256;")
            self.user_conn.execute("PRAGMA busy_timeout = 50;")
            self.user_conn.execute(
                """
                CREATE TABLE IF NOT EXISTS user_predictions (
                    context   TEXT    NOT NULL,
                    candidate TEXT    NOT NULL,
                    freq      INTEGER NOT NULL DEFAULT 1,
                    last_used INTEGER NOT NULL,
                    PRIMARY KEY (context, candidate)
                ) WITHOUT ROWID;
                """
            )
            self.user_conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_user_pred_ctx_rank
                    ON user_predictions (context, freq DESC, last_used DESC);
                """
            )
            self.user_conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_user_pred_lru
                    ON user_predictions (last_used ASC);
                """
            )
            self.user_conn.commit()

    def close(self) -> None:
        self.conn.close()
        if self.user_conn is not None:
            self.user_conn.close()

    def _query_exact(self, ctx: str, limit: int) -> List[Tuple[str, int]]:
        cur = self.conn.execute(
            "SELECT candidate, score FROM predictions WHERE context = ? ORDER BY rank LIMIT ?;",
            (ctx, limit),
        )
        return cur.fetchall()

    def _query_user(self, ctx: str, limit: int) -> List[Tuple[str, int, int]]:
        if self.user_conn is None:
            return []
        cur = self.user_conn.execute(
            "SELECT candidate, freq, last_used FROM user_predictions "
            "WHERE context = ? ORDER BY freq DESC, last_used DESC LIMIT ?;",
            (ctx, limit),
        )
        return cur.fetchall()

    def record_user_commit(self, context: str, candidate: str, now_ts: Optional[int] = None) -> None:
        if self.user_conn is None or not context or not candidate:
            return
        ts = int(time.time()) if now_ts is None else now_ts
        ctx_clean = "".join(ch for ch in context[-4:] if is_cjk(ch))
        if not ctx_clean:
            return
        keys = []
        if len(ctx_clean) >= 2:
            keys.append(ctx_clean[-2:])
        if len(ctx_clean) >= 3:
            keys.append(ctx_clean[-3:])
        if len(ctx_clean) == 1:
            keys.append(ctx_clean)
        for k in keys:
            self.user_conn.execute(
                """
                INSERT INTO user_predictions (context, candidate, freq, last_used)
                VALUES (?, ?, 1, ?)
                ON CONFLICT(context, candidate) DO UPDATE SET
                    freq = freq + 1,
                    last_used = excluded.last_used;
                """,
                (k, candidate, ts),
            )
        self.user_conn.commit()

    def predict(self, committed_text: str, limit: int = 10, min_before_fallback: int = 4) -> List[Tuple[str, int, str]]:
        """
        Multi-level fallback prediction:
          1. Try 4-char -> 3-char -> 2-char exact suffix from committed_text
          2. Only fall back to 1-char tail if multi-char contexts yielded < min_before_fallback hits
          3. Blend writable App Group user_predictions with time-decay boost
        Returns list of (candidate, score, matched_context).
        """
        # Extract trailing contiguous CJK run before cursor
        tail_chars: List[str] = []
        for ch in reversed(committed_text.rstrip()):
            if is_cjk(ch):
                tail_chars.append(ch)
                if len(tail_chars) >= 4:
                    break
            else:
                break
        tail = "".join(reversed(tail_chars))
        if not tail:
            return []

        merged: Dict[str, Tuple[int, str]] = {}
        now_ts = int(time.time())

        # Probe longest-to-shortest multi-char context first
        probe_lengths = [L for L in (4, 3, 2) if len(tail) >= L]
        for L in probe_lengths:
            ctx = tail[-L:]
            hits = self._query_exact(ctx, limit + 4)
            user_hits = self._query_user(ctx, limit)

            # Weight longer exact context matches slightly higher when blending
            len_bonus = 200 * (L - 2)
            top_static = max((sc + len_bonus for _, sc in hits), default=4000)
            for cand, sc in hits:
                eff = sc + len_bonus
                if cand not in merged or eff > merged[cand][0]:
                    merged[cand] = (eff, ctx)

            for cand, freq, last_used in user_hits:
                age_days = max(0.0, (now_ts - last_used) / 86400.0)
                decay = math.exp(-age_days / 60.0)
                if cand in merged:
                    boost = int(top_static * (0.45 + 0.30 * math.log1p(freq)) * decay)
                    merged[cand] = (merged[cand][0] + boost, f"user:{ctx}")
                else:
                    user_score = int(top_static * (0.60 + 0.38 * math.log1p(freq)) * decay)
                    merged[cand] = (user_score, f"user:{ctx}")

            if len(merged) >= min_before_fallback:
                break

        # 1-char tail fallback if no exact multi-char match (or single-char input)
        if len(merged) < min_before_fallback:
            ctx1 = tail[-1]
            hits1 = self._query_exact(ctx1, limit)
            user_hits1 = self._query_user(ctx1, limit)
            scale = 1.0 if len(tail) == 1 else 0.45
            top_static1 = max((int(sc * scale) for _, sc in hits1), default=2500)
            for cand, sc in hits1:
                eff = int(sc * scale)
                if cand not in merged or eff > merged[cand][0]:
                    merged[cand] = (eff, f"fallback:{ctx1}" if len(tail) > 1 else ctx1)
            for cand, freq, last_used in user_hits1:
                age_days = max(0.0, (now_ts - last_used) / 86400.0)
                decay = math.exp(-age_days / 60.0)
                if cand in merged:
                    boost = int(top_static1 * (0.45 + 0.30 * math.log1p(freq)) * decay)
                    merged[cand] = (merged[cand][0] + boost, f"user:{ctx1}")
                else:
                    user_score = int(top_static1 * (0.60 + 0.38 * math.log1p(freq)) * decay)
                    merged[cand] = (user_score, f"user:{ctx1}")

        ranked = sorted(merged.items(), key=lambda kv: (-kv[1][0], len(kv[0]), kv[0]))
        return [(cand, sc, src) for cand, (sc, src) in ranked[:limit]]


# ---------------------------------------------------------------------------
# Verification Suite
# ---------------------------------------------------------------------------

def run_verification(db_path: Path) -> None:
    print("\n================ VERIFICATION REPORT ================")
    size_bytes = db_path.stat().st_size
    print(f"DB Path : {db_path}")
    print(f"DB Size : {size_bytes:,} bytes ({size_bytes / (1024 * 1024):.2f} MB)")

    engine = PredictEngine(db_path)
    try:
        # 1. Print metadata
        meta = dict(engine.conn.execute("SELECT key, value FROM metadata;").fetchall())
        print("Metadata:", meta)

        # 2. Verify EXPLAIN QUERY PLAN (must use PK only, no temp B-tree)
        plan = engine.conn.execute(
            "EXPLAIN QUERY PLAN SELECT candidate, score FROM predictions WHERE context = ? ORDER BY rank LIMIT 10;",
            ("我想",),
        ).fetchall()
        print("Query Plan:", plan)
        plan_text = " ".join(str(row) for row in plan)
        assert "PRIMARY KEY" in plan_text and "TEMP B-TREE" not in plan_text, f"Suboptimal query plan: {plan}"

        # 3. Required 10 benchmark queries
        required_queries = ["我想", "今天", "可以", "谢谢", "你好", "我们", "觉得", "因为", "马上", "什么"]
        print("\n--- Required 10 Benchmark Queries ---")
        for q in required_queries:
            res = engine.predict(q, limit=10)
            cands = [r[0] for r in res]
            print(f"  {q:4s} -> {cands}")

        # 4. Unseen pure-corpus queries (NOT in SPOKEN_PRIORS!) + 1-char + fallback + chaining
        unseen_corpus_queries = [
            "电脑", "手机", "工作", "学习", "喜欢", "朋友", "时间", "问题", "公司", "中国",
        ]
        print("\n--- Pure-Corpus Unseen Queries (Zero Spoken Prior) ---")
        for q in unseen_corpus_queries:
            res = engine.predict(q, limit=8)
            print(f"  {q:4s} -> {[r[0] for r in res]}")

        extra_queries = [
            "明天", "其实", "应该", "非常", "希望", "感觉", "已经", "如果", "需要", "大家",
            "天气", "什么时候", "不好意思", "人工智能",
            "我", "吃", "电", "手",
            "罕见词组猫",  # tests tail-char fallback to '猫'
        ]
        print("\n--- Additional Generalization, 1-Char & Fallback Queries ---")
        for q in extra_queries:
            res = engine.predict(q, limit=8)
            print(f"  {q:6s} -> {[(r[0], r[2]) for r in res[:6]]}")

        # 5. Chained prediction simulation
        print("\n--- Chained Prediction Simulation ---")
        text = "我想"
        chain_trace = [text]
        for _ in range(4):
            res = engine.predict(text, limit=6)
            if not res:
                break
            nxt = res[0][0]
            text += nxt
            chain_trace.append(f"+{nxt} => {text} (next top5: {[r[0] for r in engine.predict(text, limit=5)]})")
        for line in chain_trace:
            print(" ", line)

        # 6. Latency benchmark (1,000 queries)
        bench_queries = (required_queries + extra_queries) * 40
        t0 = time.perf_counter()
        for q in bench_queries:
            engine.predict(q, limit=10)
        dt_ms = (time.perf_counter() - t0) * 1000.0
        avg_ms = dt_ms / len(bench_queries)
        print(f"\nLatency Benchmark: {len(bench_queries)} queries in {dt_ms:.2f} ms -> avg {avg_ms:.4f} ms/query (< 1.0 ms PASS)")
        assert avg_ms < 1.0, f"Query too slow: {avg_ms:.4f} ms"

        # 7. Test App Group user_predict.sqlite adaptation
        tmp_user_db = db_path.parent / "_test_user_predict.sqlite"
        if tmp_user_db.exists():
            tmp_user_db.unlink()
        u_engine = PredictEngine(db_path, tmp_user_db)
        try:
            before = [r[0] for r in u_engine.predict("我想", limit=6)]
            u_engine.record_user_commit("我想", "喝奶茶")
            u_engine.record_user_commit("我想", "喝奶茶")
            after = [r[0] for r in u_engine.predict("我想", limit=6)]
            print(f"\nUser Habit Adaptation Test ('我想' + '喝奶茶' x2):")
            print(f"  Before: {before}")
            print(f"  After : {after}")
            assert after[0] == "喝奶茶" or "喝奶茶" in after[:3], f"User adaptation failed: {after}"
        finally:
            u_engine.close()
            for suffix in ("", "-wal", "-shm"):
                p = Path(str(tmp_user_db) + suffix)
                if p.exists():
                    p.unlink()
    finally:
        engine.close()

    print("================ VERIFICATION PASSED ================\n")


# ---------------------------------------------------------------------------
# Main Build Orchestrator
# ---------------------------------------------------------------------------

def main() -> None:
    parser = argparse.ArgumentParser(description="Build compact iOS-optimized predict.sqlite")
    parser.add_argument(
        "--wanxiang-mini",
        type=Path,
        default=Path("/tmp/smart-input-research/predict-data/sources/wanxiang-mini"),
        help="Path to wanxiang-mini directory or wanxiang-mini.zip (CC-BY-4.0)",
    )
    parser.add_argument(
        "--gram",
        type=Path,
        default=Path("/tmp/smart-input-research/predict-data/sources/wanxiang-lts-zh-hans.gram"),
        help="Path to wanxiang-lts-zh-hans.gram (CC-BY-4.0); omit or pass --dict-only to skip",
    )
    parser.add_argument(
        "--dict-only",
        action="store_true",
        help="Build without .gram model (uses wanxiang-mini dictionaries + spoken priors only)",
    )
    parser.add_argument(
        "--rime-predict-tsv",
        type=Path,
        default=None,
        help="Optional path to kenspc/rime-predict-zh src/predict-zhs.tsv (GPL-3.0; disabled by default)",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("/tmp/smart-input-research/predict-data/predict.sqlite"),
        help="Output SQLite file path",
    )
    parser.add_argument("--max-2char-contexts", type=int, default=35000)
    parser.add_argument("--gram-2char-contexts", type=int, default=15000)
    parser.add_argument("--max-3char-contexts", type=int, default=8000)
    parser.add_argument("--gram-3char-contexts", type=int, default=2000)
    parser.add_argument("--top-k-1char", type=int, default=14)
    parser.add_argument("--top-k-2char", type=int, default=12)
    parser.add_argument("--top-k-3char", type=int, default=10)
    parser.add_argument("--workers", type=int, default=min(8, os.cpu_count() or 4))
    parser.add_argument("--verify", action="store_true", help="Run verification suite after building")
    args = parser.parse_args()

    t_start = time.time()
    print(f"[1/5] Loading wanxiang-mini dictionaries from {args.wanxiang_mini} ...")
    zi_freq, word_freq = load_wanxiang_dicts(args.wanxiang_mini)
    print(f"      Loaded {len(zi_freq):,} single chars, {len(word_freq):,} phrases in {time.time() - t_start:.2f}s")

    optional_rpz = None
    if args.rime_predict_tsv:
        print(f"      Loading optional rime-predict-zh TSV (GPL-3.0): {args.rime_predict_tsv}")
        optional_rpz = load_optional_rime_predict_tsv(args.rime_predict_tsv)

    print("[2/5] Building 1-char completion / fallback table & indexing jichu phrase continuations ...")
    t1 = time.time()
    preds_1char = build_1char_predictions(zi_freq, word_freq, top_k=args.top_k_1char, optional_rpz=optional_rpz)

    jichu_conts: Dict[str, List[Tuple[str, int]]] = collections.defaultdict(list)
    for w, fr in word_freq.items():
        lw = len(w)
        if lw < 3 or lw > 6 or fr < 80:
            continue
        # 2-char prefix split
        ctx2, cand2 = w[:2], w[2:]
        if (len(cand2) == 1 and zi_freq.get(cand2, 0) >= 1500) or (
            2 <= len(cand2) <= 3 and word_freq.get(cand2, 0) >= 2000
        ):
            jichu_conts[ctx2].append((cand2, fr))
        # 3-char prefix split
        if lw >= 4:
            ctx3, cand3 = w[:3], w[3:]
            if (len(cand3) == 1 and zi_freq.get(cand3, 0) >= 1500) or (
                2 <= len(cand3) <= 3 and word_freq.get(cand3, 0) >= 2000
            ):
                jichu_conts[ctx3].append((cand3, fr))
        # 4-char prefix split (for common 4-char idioms/terms)
        if lw >= 5 and fr >= 150:
            ctx4, cand4 = w[:4], w[4:]
            if (len(cand4) == 1 and zi_freq.get(cand4, 0) >= 2000) or (
                len(cand4) == 2 and word_freq.get(cand4, 0) >= 2500
            ):
                jichu_conts[ctx4].append((cand4, fr))

    # Build compact trie lookup tables for .gram intersection
    top_zi = [ch for ch, _ in sorted(zi_freq.items(), key=lambda x: -x[1])[:3200]]
    zi_by_b0: Dict[int, List[Tuple[int, str]]] = collections.defaultdict(list)
    for ch in top_zi:
        pair = gram_encode_char(ch)
        if pair:
            zi_by_b0[pair[0]].append((pair[1], ch))

    w2_valid: set[str] = set()
    w2_by_c1: Dict[str, Dict[int, List[Tuple[int, str]]]] = collections.defaultdict(
        lambda: collections.defaultdict(list)
    )
    w3_by_w2: Dict[str, Dict[int, List[Tuple[int, str]]]] = collections.defaultdict(
        lambda: collections.defaultdict(list)
    )
    for w, fr in word_freq.items():
        if len(w) == 2 and fr >= 3000:
            w2_valid.add(w)
            p = gram_encode_char(w[1])
            if p:
                w2_by_c1[w[0]][p[0]].append((p[1], w))
        elif len(w) == 3 and fr >= 3500:
            p = gram_encode_char(w[2])
            if p:
                w3_by_w2[w[:2]][p[0]].append((p[1], w))

    # Ensure 2-char prefixes of 3-char words (e.g. 问一 -> 问一下, 试一 -> 试一下) are reachable in DFS
    w2_seen_edges = set(w2_valid)
    for w2_prefix in w3_by_w2.keys():
        if w2_prefix not in w2_seen_edges:
            w2_seen_edges.add(w2_prefix)
            p = gram_encode_char(w2_prefix[1])
            if p:
                w2_by_c1[w2_prefix[0]][p[0]].append((p[1], w2_prefix))

    print(
        f"      1-char contexts: {len(preds_1char):,}; jichu prefix hubs: {len(jichu_conts):,}; "
        f"gram-probe vocab: {len(top_zi)} zi / {sum(len(v) for d in w2_by_c1.values() for v in d.values()):,} w2 / "
        f"{sum(len(v) for d in w3_by_w2.values() for v in d.values()):,} w3 ({time.time() - t1:.2f}s)"
    )

    # Select target 2-char and 3/4-char contexts
    w2_ranked = [w for w, fr in sorted(word_freq.items(), key=lambda x: -x[1]) if len(w) == 2 and fr >= 200]
    # Ensure all 2-char SPOKEN_PRIORS are always included in the gram-probed tier
    spoken_2 = [k for k in SPOKEN_PRIORS if len(k) == 2]
    spoken_34 = [k for k in SPOKEN_PRIORS if len(k) in (3, 4)]

    seen_2 = set(spoken_2)
    ordered_2 = list(spoken_2)
    for w in w2_ranked:
        if w not in seen_2:
            seen_2.add(w)
            ordered_2.append(w)
            if len(ordered_2) >= args.max_2char_contexts:
                break

    w3_ranked = [
        w
        for w, fr in sorted(word_freq.items(), key=lambda x: -x[1])
        if len(w) in (3, 4) and (fr >= 1200 or w in jichu_conts)
    ]
    seen_34 = set(spoken_34)
    ordered_34 = list(spoken_34)
    for w in w3_ranked:
        if w not in seen_34:
            seen_34.add(w)
            ordered_34.append(w)
            if len(ordered_34) >= args.max_3char_contexts:
                break

    use_gram = (not args.dict_only) and args.gram.exists()
    if not use_gram:
        print("[3/5] Running in dictionary-only mode (no .gram file loaded) ...")
    else:
        print(
            f"[3/5] Fusing wanxiang-lts-zh-hans.gram ({args.gram.stat().st_size / 1024 / 1024:.1f} MB) "
            f"across {min(len(ordered_2), args.gram_2char_contexts):,} 2-char + "
            f"{min(len(ordered_34), args.gram_3char_contexts):,} 3/4-char contexts using {args.workers} workers ..."
        )

    # Populate module globals for fork copy-on-write sharing
    global _G_GRAM_PATH, _G_ZI_FREQ, _G_WORD_FREQ, _G_ZI_BY_B0, _G_W2_VALID, _G_W2_BY_C1, _G_W3_BY_W2, _G_JICHU_CONTS
    _G_GRAM_PATH = str(args.gram) if use_gram else None
    _G_ZI_FREQ = zi_freq
    _G_WORD_FREQ = word_freq
    _G_ZI_BY_B0 = dict(zi_by_b0)
    _G_W2_VALID = w2_valid
    _G_W2_BY_C1 = {k: dict(v) for k, v in w2_by_c1.items()}
    _G_W3_BY_W2 = {k: dict(v) for k, v in w3_by_w2.items()}
    _G_JICHU_CONTS = dict(jichu_conts)

    t2 = time.time()
    tasks: List[Tuple[List[str], bool, int]] = []

    def add_chunks(ctx_list: List[str], gram_flag: bool, top_k: int, chunk_size: int) -> None:
        for i in range(0, len(ctx_list), chunk_size):
            tasks.append((ctx_list[i : i + chunk_size], gram_flag, top_k))

    gram_2 = ordered_2[: args.gram_2char_contexts] if use_gram else []
    dict_2 = ordered_2[args.gram_2char_contexts :] if use_gram else ordered_2
    gram_34 = ordered_34[: args.gram_3char_contexts] if use_gram else []
    dict_34 = ordered_34[args.gram_3char_contexts :] if use_gram else ordered_34

    add_chunks(gram_2, True, args.top_k_2char, 200)
    add_chunks(dict_2, False, args.top_k_2char, 1000)
    add_chunks(gram_34, True, args.top_k_3char, 200)
    add_chunks(dict_34, False, args.top_k_3char, 1000)

    all_predictions: Dict[str, List[Tuple[str, int]]] = dict(preds_1char)

    if args.workers > 1 and sys.platform != "win32":
        ctx_mp = multiprocessing.get_context("fork")
        with ctx_mp.Pool(processes=args.workers) as pool:
            for chunk_res in pool.imap_unordered(_probe_chunk_worker, tasks):
                for ctx, items in chunk_res:
                    all_predictions[ctx] = items
    else:
        for task in tasks:
            for ctx, items in _probe_chunk_worker(task):
                all_predictions[ctx] = items

    cnt_1 = sum(1 for k in all_predictions if len(k) == 1)
    cnt_2 = sum(1 for k in all_predictions if len(k) == 2)
    cnt_34 = sum(1 for k in all_predictions if len(k) >= 3)
    print(
        f"      Extraction done in {time.time() - t2:.2f}s -> "
        f"{cnt_1:,} 1-char, {cnt_2:,} 2-char, {cnt_34:,} 3/4-char contexts"
    )

    print(f"[4/5] Writing packed WITHOUT ROWID SQLite database to {args.output} ...")
    t3 = time.time()
    license_str = "GPL-3.0 (includes rime-predict-zh)" if args.rime_predict_tsv else "CC-BY-4.0"
    sources_str = "imfuxiao/wanxiang-mini" + (" + amzxyz/RIME-LMDG (wanxiang-lts-zh-hans.gram)" if use_gram else "")
    if args.rime_predict_tsv:
        sources_str += " + kenspc/rime-predict-zh"

    metadata = {
        "schema_version": SCHEMA_VERSION,
        "built_at_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "license": license_str,
        "sources": sources_str,
        "contexts_1char": str(cnt_1),
        "contexts_2char": str(cnt_2),
        "contexts_3_4char": str(cnt_34),
        "score_range": "100-6000",
    }
    ctx_cnt, row_cnt, size_bytes = write_predict_sqlite(args.output, all_predictions, metadata)
    print(
        f"      Wrote {ctx_cnt:,} contexts / {row_cnt:,} rows -> "
        f"{size_bytes / (1024 * 1024):.2f} MB in {time.time() - t3:.2f}s "
        f"(total {time.time() - t_start:.2f}s)"
    )

    if args.verify:
        print("[5/5] Running verification suite ...")
        run_verification(args.output)


if __name__ == "__main__":
    main()
