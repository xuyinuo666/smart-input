# Offline Prediction Database & Rime Octagram / Completion Engineering Specification

> **Workspace**: `/tmp/smart-input-research/predict-data`
> **Deliverables**:
> - Build script: `/tmp/smart-input-research/predict-data/build_predict_sqlite.py`
> - Built read-only DB: `/tmp/smart-input-research/predict-data/predict.sqlite` (`6.45 MB`, CC-BY-4.0)
> - This spec: `/tmp/smart-input-research/predict-data/PREDICT_AND_GRAMMAR_SPEC.md`

---

## 1. Dual-Feature Architecture Overview

SmartInput requires two distinct, complementary prediction capabilities operating within the strict **iOS Keyboard Extension ~50–60 MB Jetsam RAM ceiling**:

| Capability | Trigger Timing | Engine & Data | Bundled in `.ipa`? | Runtime RAM |
| :--- | :--- | :--- | :--- | :--- |
| **A. 上屏后输入联想 (Post-Commit Next-Word Prediction)** | Immediately **after** committing Chinese text (while Rime `preedit` is empty); tapping a chip inserts it directly and **chains** the next prediction. | Native Swift `SQLite3` engine querying read-only `predict.sqlite` + writable App Group `user_predict.sqlite`. | **Yes (`6.45 MB`)**, CC-BY-4.0. Works 100% offline out-of-the-box across all schemas (T9, 全拼, 双拼). | **0.14 MB hot / 0.64 MB worst-case cap** (measured via `sqlite3_db_status`) + `< 0.3 MB` user DB. |
| **B. 打字中补全 / 整句预测 (Mid-Typing Completion & Sentence Grammar)** | **While** typing (uncommitted `preedit` active in Rime). | `librime` + built-in `librime-octagram` (BSD-3-Clause) + `wanxiang-mini` (`t9` / `wanxiang` / `double_pinyin*`) + optional `wanxiang-lts-zh-hans.gram`. | `wanxiang-mini.zip` (`22.75 MB`) **Yes**; `wanxiang-lts-zh-hans.gram` (`366.14 MB`) **No** (on-demand download to App Group Rime dir). | `wanxiang-mini` dicts in Rime; `.gram` uses read-only `MAP_SHARED` `mmap` (~0 dirty `phys_footprint`; clean evictable pages). |

> **Important UI State Boundary (Coordinated with `CSKIN_ENGINE_SPEC.md`)**:
> Post-commit prediction chips (Feature A) appear when Rime has **no active uncommitted composition**. They MUST **NOT** set `preediting = true` in the `.cskin` state resolver — otherwise keys like `Backspace` / `Enter` / `Space` switch into preedit-only states unexpectedly.

---

## 2. Upstream Research & License / Memory Audit

### 2.1 Audit of `kenspc/rime-predict-zh` (`predict.db` / `src/predict-zhs.tsv`)

Cloned at `/tmp/smart-input-research/predict-data/rime-predict-zh/` and inspected in full:

| Artifact | Size | Contents | Structure / Notes |
| :--- | ---: | :--- | :--- |
| `dist/predict-zhs.db` | `524 KB` (`535,360 B`) | 4,169 keys / 52,780 rows | Binary `Rime::Predict/1.0` (`MappedFile` + Darts-clone 4-byte units + marisa string table). Requires `rime/librime-predict` plugin. |
| `dist/predict-merged.db` | `924 KB` (`946,144 B`) | 6,061 keys / 94,810 rows | Simplified + Traditional merged. |
| `src/predict-zhs.tsv` | `750 KB` (`767,411 B`) | 4,169 unique keys / 52,780 rows | Plaintext `key\tcandidate\tweight`. **100% 1-character keys (`len(key) == 1`)**. |
| `raw/jtlx.txt` | `201 KB` (`205,533 B`) | 4,169 lines (GBK/GB18030) | Upstream `chinesecj.com` (倉頡之友 2022) single-char compound word completions. |

**Three Critical Findings Why `rime-predict-zh` Alone Cannot Satisfy Feature A**:
1. **1-Character Keys Only (Compound Completion, NOT Next-Word Prediction)**:
   - Verified empirically: `Key length dist: Counter({1: 4169})` — zero 2-char/multi-char phrase keys.
   - Querying `我想`, `今天`, `可以`, `谢谢`, `你好`, `我们`, `觉得`, `因为`, `马上`, `什么` yields **0 exact hits**.
   - Falling back to the last char produces unnatural compound fragments instead of next words:
     - `我想` → `想` → `['法', '象', '不到', '象力']` ("我想法" / "我想象" instead of `要 / 去 / 说 / 吃 / 问一下 / 知道`)
     - `今天` → `天` → `['津', '下', '然', '使']` ("今天津" instead of `天气 / 晚上 / 下午 / 早上`)
     - `可以` → `以` → `['及', '上', '后', '前']` ("可以及" instead of `吗 / 的 / 直接 / 吧 / 啊`)
     - `我` → only 3 entries: `['们', '见', '行我素']`; `你` → `['们', '死我活', '来我往', ...]`!
2. **`librime-predict` Is NOT Compiled into Hamster's `librime.xcframework`**:
   - Hamster's `Frameworks/librime.xcframework` ships `librime` + `librime-octagram` + `librime-lua` (all BSD-3-Clause), **without** `librime-predict`. Even if `predict.db` were copied to Rime's user dir, `librime` silently logs `error creating processor: 'predictor'` and shows no predictions.
3. **GPL-3.0 Copyleft License**:
   - `kenspc/rime-predict-zh` is licensed under **GPL-3.0** (inherited from `iDvel/rime-ice` word frequency weights).
   - Hamster (`imfuxiao/Hamster`, `LICENSING.md` & `InputSchemaBuild.sh`) explicitly purged all GPL/LGPL bundled data in favor of **MIT + Apache-2.0 + CC-BY-4.0** for App Store & MIT compatibility.

> **Decision**: `build_predict_sqlite.py` builds `predict.sqlite` from **100% CC-BY-4.0** sources (`imfuxiao/wanxiang-mini` + `amzxyz/RIME-LMDG`), achieving dramatically superior single-char (`5,680` heads vs `4,169`), 2-char (`30,383` heads vs `0`), and 3/4-char (`4,114` heads vs `0`) coverage with zero GPL taint. An opt-in `--rime-predict-tsv` CLI flag is still provided for custom non-App-Store builds.

---

### 2.2 Octagram `.gram` Language Model Audit & iOS Memory Assessment

Verified directly from GitHub Releases API, `lotem/librime-octagram` (`src/gram_db.h`, `src/gram_db.cc`, `src/octagram.cc`, `src/gram_encoding.cc`), and `rime/librime` (`src/rime/dict/mapped_file.cc`):

| Model File | Upstream Repo / Release | File Size | Binary Format | License | Compatible with Hamster `librime.xcframework`? | iOS / App Store Verdict |
| :--- | :--- | ---: | :--- | :--- | :--- | :--- |
| **`wanxiang-lts-zh-hans.gram`** | `amzxyz/RIME-LMDG` (`LTS`) | **366.14 MB** (`383,928,364 B`) | `Rime::Grammar/1.0` (`95,982,080` Darts-clone `uint32` units) | **CC-BY-4.0** | **Yes** (`librime-octagram`, explicitly tested with iOS 仓输入法) | **Recommended as optional on-demand user download** into App Group Rime dir. Do **NOT** bundle in `.ipa`. |
| `wanxiang-lts-zh-hans.dlm` | `amzxyz/RIME-LMDG` (`LTS`) | `287.63 MB` | `librime-evo-octagram` custom format | CC-BY-4.0 | **NO — Incompatible** with stock `librime-octagram`! | **Do NOT use.** |
| `wanxiang-lts-zh-hant.gram` | `amzxyz/RIME-LMDG` (`LTS`) | `367.06 MB` | `Rime::Grammar/1.0` | CC-BY-4.0 | Yes | Optional download for Traditional Chinese users. |
| `zh-hans-t-essay-bgw.gram` | `lotem/rime-octagram-data` (`hans`) | `39.03 MB` | `Rime::Grammar/1.0` (word bigram) | **LGPL-3.0** | Yes | Smaller footprint, **but LGPL-3.0** (conflicts with zero-GPL/LGPL bundling) and tuned for `rime-essay`, not `wanxiang`. |
| `zh-hans-t-essay-bgc.gram` | `lotem/rime-octagram-data` (`hans`) | `9.92 MB` | `Rime::Grammar/1.0` (char bigram) | **LGPL-3.0** | Yes | Weakest accuracy; LGPL-3.0. |

#### Exact iOS Jetsam Memory Assessment for `wanxiang-lts-zh-hans.gram` (366.14 MB)

1. **How `librime-octagram` Loads `.gram` (Verified in Source)**:
   - `GramDb::Load()` (`gram_db.cc:21`) calls `MappedFile::OpenReadOnly()`.
   - `MappedFile::OpenReadOnly()` (`mapped_file.cc:77`) creates `boost::interprocess::file_mapping(path, read_only)` + `mapped_region(*file_, read_only)` → Darwin `mmap(NULL, 383928364, PROT_READ, MAP_SHARED, fd, 0)`.
   - `GramDb` does **NOT** copy the trie into heap (`trie_->set_array(array, array_size)` points directly into the `mmap` region).
2. **Jetsam `phys_footprint` Impact vs. Real-World Risk**:
   - **Clean read-only `MAP_SHARED` file-backed pages are evictable by XNU VM** and are **NOT** billed to iOS Jetsam's `phys_footprint` (dirty anonymous + compressed + wired RAM). This is why `wanxiang-lts-zh-hans.gram` can run inside iOS Hamster without instant OOM death.
   - **Real-world caveats to engineer around**:
     - **IPA Bloat**: Bundling 366 MB inside `SmartInput-unsigned.ipa` would inflate the IPA from ~45 MB to >410 MB (painful to download and slow to re-sign with 全能签/ESign!). **Therefore, NEVER bundle `.gram` in the `.ipa`**.
     - **Page-Cache Churn & Cold Latency**: Darts XOR transitions (`pos ^= offset ^ byte`) jump randomly across the 384 MB virtual range. Under system memory pressure, XNU evicts clean `.gram` pages; subsequent keystrokes incur synchronous flash page faults. Keeping total dirty RAM low (especially our SQLite prediction engine at `< 0.7 MB` and trimmed `wanxiang-mini` Lua set!) prevents XNU thrashing and Jetsam kills.
     - **Graceful Absence**: If `wanxiang-lts-zh-hans.gram` is not present in the Rime user directory, `OctagramComponent::GetDb()` simply logs an error and returns `nullptr`; `script_translator` continues functioning normally using `wanxiang-mini`'s 1.56M-entry `jichu.dict.yaml` (no crash!).
   - **Recommended Distribution Strategy**:
     - Ship **`predict.sqlite` (6.45 MB)** + **`wanxiang-mini.zip` (22.75 MB)** inside the app bundle (total IPA stays compact ~45 MB, 100% MIT / Apache-2.0 / CC-BY-4.0).
     - Provide a one-tap **"下载万象整句语法模型 (366 MB)"** action in Settings that downloads `https://github.com/amzxyz/RIME-LMDG/releases/download/LTS/wanxiang-lts-zh-hans.gram` directly into `<AppGroup>/Rime/wanxiang-lts-zh-hans.gram` and triggers Rime redeploy (plus a Settings toggle to enable/disable grammar patching in `*.custom.yaml` and delete the downloaded file to reclaim storage).
     - Accuracy uplift measured by upstream `rime-schema-compare` (223,535 benchmark sentences): Wanxiang sentence accuracy jumps from **62.34% → 76.86%** (+14.52 pp), character accuracy **93.50% → 96.32%**.

---

## 3. Offline Prediction Database (`predict.sqlite`) Design & Build Tooling

### 3.1 Build Pipeline (`build_predict_sqlite.py`)

`/tmp/smart-input-research/predict-data/build_predict_sqlite.py` uses **100% Python 3 standard library** (zero third-party pip packages) and reproduces `predict.sqlite` deterministically in **~40 seconds** on Apple Silicon:

1. **Vocabulary Ingestion**: Parses `wanxiang-mini`'s `dicts/zi.dict.yaml` (20,912 CJK chars) and `dicts/jichu.dict.yaml` (1,557,612 phrases with 48GB-corpus frequencies).
2. **1-Char Completion & Fallback Layer**: Extracts top-14 continuations per starting character across **5,680 unique CJK characters**, filtering redundant trailing-`的` multi-char fragments (`我→们的`) so chaining stays crisp (`我→们→的`).
3. **Trie-Intersection DFS on `wanxiang-lts-zh-hans.gram`**: Directly memory-maps the `Rime::Grammar/1.0` Darts Double-Array Trie (`95.98M` units) and intersects outgoing byte transitions against valid lexical 1/2/3-char vocabulary from `jichu.dict.yaml` across the top **15,000** 2-char contexts and **2,000** 3/4-char contexts (including intermediate prefixes so 3-char complements like `问一下`, `试一下`, `看一下` are cleanly traversed), plus `jichu.dict.yaml` phrase splits across **30,383** 2-char and **4,114** 3/4-char contexts.
4. **Principled Multi-Signal Scoring**:
   - Length-normalized `.gram` collocation score (`_g_norm` for total lengths 3, 4, 5) with compensation for dictionary-present 4-char phrases (`我想知道`).
   - Direct `jichu.dict.yaml` corpus phrase frequency (`log1p(pf)`).
   - PMI specificity adjustment (`-0.55 * max(0, log1p(uf) - 10.2)`) for `.gram`-only hits to suppress cross-clause stopword artifacts (`如果/作为/对于/关于`) and elevate semantic collocations (`今天→天气`, `你好→请问`, `谢谢→老师/提醒`).
   - Strict anti-cross-clause filter for 3-char continuations (must appear in `jichu` or have verified tail-phrase cohesion like `想+问一下`).
   - Small, auditable `SPOKEN_PRIORS` layer (~75 universal daily messaging triggers: greetings, replies, time phrases, chat starters) to align written-web corpus statistics with mobile chat habits.
   - Scores are scaled monotonically to **`[100, 6000]`**, leaving generous headroom for App Group user habit adaptation.
5. **Packed `WITHOUT ROWID` SQLite Emission**: Inserts rows in primary-key sorted order (`(context, rank)`), `page_size = 4096`, `journal_mode = DELETE`, followed by `VACUUM` for near-100% leaf fill density.

#### Reproducible Command
```bash
python3 /tmp/smart-input-research/predict-data/build_predict_sqlite.py \
  --wanxiang-mini /tmp/smart-input-research/predict-data/sources/wanxiang-mini \
  --gram /tmp/smart-input-research/predict-data/sources/wanxiang-lts-zh-hans.gram \
  --output /tmp/smart-input-research/predict-data/predict.sqlite \
  --verify
```
*(Supports `--wanxiang-mini path/to/wanxiang-mini.zip` directly without unzipping, `--dict-only` if `.gram` is unavailable, and optional `--rime-predict-tsv`.)*

---

### 3.2 Read-Only Bundled Schema (`predict.sqlite`)

```sql
CREATE TABLE metadata (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
) WITHOUT ROWID;

CREATE TABLE predictions (
    context   TEXT    NOT NULL,
    rank      INTEGER NOT NULL,
    candidate TEXT    NOT NULL,
    score     INTEGER NOT NULL,  -- monotonic [100, 6000]
    PRIMARY KEY (context, rank)
) WITHOUT ROWID;
```

**Why `WITHOUT ROWID` with `PRIMARY KEY (context, rank)`**:
- All candidates for a given `context` are stored **contiguously on the same 4 KB leaf page**, already sorted by `rank`.
- Eliminates secondary index duplication (~50% smaller DB file) and rowid indirection.
- `EXPLAIN QUERY PLAN` verified:
  ```text
  SEARCH predictions USING PRIMARY KEY (context=?)
  ```
  (Zero `USE TEMP B-TREE FOR ORDER BY`, single B-tree probe!)

#### Mandatory iOS Keyboard Extension SQLite Connection Settings (Swift `import SQLite3`)

```swift
var db: OpaquePointer?
let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
sqlite3_open_v2(bundledPath, &db, flags, nil)

sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)
sqlite3_exec(db, "PRAGMA mmap_size = 0;", nil, nil, nil)     // Prevent mmap page bloat
sqlite3_exec(db, "PRAGMA cache_size = -512;", nil, nil, nil) // Strict 512 KiB page cache cap
sqlite3_exec(db, "PRAGMA temp_store = MEMORY;", nil, nil, nil)
```

- Always access `db` from a single dedicated serial queue / Swift `actor` (safe with `SQLITE_OPEN_NOMUTEX`).
- Prepare and reuse a single `sqlite3_stmt` (`SELECT candidate, score FROM predictions WHERE context = ? ORDER BY rank LIMIT ?;`).

#### Verified Benchmarks (Measured Directly on Built `predict.sqlite`)

| Metric | Measured Value | Target | Status |
| :--- | :--- | :--- | :--- |
| File Size | **6.45 MB** (`6,762,496 B`, `1,651` 4KB pages) | `<= 5–15 MB` | **PASS** |
| Coverage | **40,177 contexts** (`5,680` 1-char, `30,383` 2-char, `4,114` 3/4-char) / **318,722 rows** | High Simplified Chinese coverage | **PASS** |
| Query Plan | `SEARCH predictions USING PRIMARY KEY (context=?)` | Indexed, zero temp sort | **PASS** |
| Latency (C / Apple `libsqlite3`, 10k queries) | **0.0152 ms/query** (`15.2 µs`) | `< 1.0 ms` | **PASS (65x faster)** |
| Latency (Python `PredictEngine` w/ fallback) | **0.0510 ms/query** (`51.0 µs`) | `< 1.0 ms` | **PASS (19x faster)** |
| Runtime RAM — Hot Working Set (`sqlite3_db_status`) | **144.4 KiB** (`0.14 MB`) (`CACHE=137.2 KiB, SCHEMA=1.7 KiB, STMT=5.5 KiB`) | `< 2.0 MB` | **PASS** |
| Runtime RAM — Full 40,177-Context Stress Scan | **650.3 KiB** (`0.64 MB`) (`CACHE=643.0 KiB`) | `< 2.0 MB` | **PASS (3x headroom)** |
| License | **CC-BY-4.0** | Zero GPL/LGPL taint | **PASS** |

---

### 3.3 Writable App Group User-Frequency Schema (`user_predict.sqlite`)

Stored in the dynamically resolved App Group container (e.g. `<AppGroup>/SmartInput/Predict/user_predict.sqlite`, using `AppGroupResolver` from `HamsterPanelsCore` so 全能签/ESign resigning works seamlessly):

```sql
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA mmap_size = 0;
PRAGMA cache_size = -256;   -- Strict 256 KiB cache cap
PRAGMA busy_timeout = 50;   -- Never stall keyboard UI thread

CREATE TABLE IF NOT EXISTS user_predictions (
    context    TEXT    NOT NULL,
    candidate  TEXT    NOT NULL,
    freq       INTEGER NOT NULL DEFAULT 1,
    last_used  INTEGER NOT NULL, -- Unix epoch seconds
    PRIMARY KEY (context, candidate)
) WITHOUT ROWID;

CREATE INDEX IF NOT EXISTS idx_user_pred_ctx_rank
    ON user_predictions (context, freq DESC, last_used DESC);

CREATE INDEX IF NOT EXISTS idx_user_pred_lru
    ON user_predictions (last_used ASC);
```

#### Multi-Level Fallback & Blending Algorithm (Swift Contract)

1. **Extract Context Tail**: Given `committedText` (or `documentContextBeforeInput`), strip trailing spaces and take up to the last **4 contiguous CJK characters** (`U+4E00...U+9FFF`). If empty (e.g. after punctuation/newline/ASCII), return `[]`.
2. **Multi-Level Probe (`4 → 3 → 2`, then optional `1`)**:
   - Probe lengths `[4, 3, 2]` (where `len(tail) >= L`) in descending order.
   - For each `ctx = tail.suffix(L)`:
     - Fetch up to `limit + 4` rows from `predict.sqlite` (`lenBonus = 200 * (L - 2)`).
     - Fetch up to `limit` rows from `user_predict.sqlite`.
     - Compute `topStatic = max(hits.score + lenBonus)` (default `4000`).
     - Blend each user row with **60-day exponential time decay**:
       ```swift
       let ageDays = max(0.0, Double(nowTs - lastUsed) / 86400.0)
       let decay = exp(-ageDays / 60.0)
       let effectiveScore: Int
       if let existing = merged[cand] {
           let boost = Int(Double(topStatic) * (0.45 + 0.30 * log(1.0 + Double(freq))) * decay)
           effectiveScore = existing + boost
       } else {
           effectiveScore = Int(Double(topStatic) * (0.60 + 0.38 * log(1.0 + Double(freq))) * decay)
       }
       ```
     - **Stop probing shorter lengths as soon as `merged.count >= 4`** (`minBeforeFallback = 4`). This guarantees exact 2-char contexts like `我想` are **never** polluted by 1-char compound fragments like `想 → 法 / 象`.
   - **1-Char Fallback**: Only if `merged.count < 4` (either the user committed a single char like `电`/`我`, or committed a rare multi-char word absent from the 34k multi-char table), query `ctx1 = tail.suffix(1)` with `scale = (tail.count == 1 ? 1.0 : 0.45)`.
3. **Chained Prediction**:
   - User commits `"我想"` → bar shows `["要", "说", "去", "吃", "知道", "问", "问一下", "看看", ...]`.
   - User taps `"要"` → insert `"要"` via `textDocumentProxy.insertText("要")`, asynchronously record `("我想", "要")` to `user_predict.sqlite`, update context tail to `"我想要"` → immediately query `predict("我想要")` → bar updates to `["了解", "什么", "的", "一个", "获得", ...]`.
   - Any non-prediction input (starting Rime typing, tapping punctuation/enter/backspace, or cursor movement) immediately clears prediction chips.
4. **Recording & Privacy Rules**:
   - On any Chinese commit (`candidate`, 1–6 CJK chars) following previous committed context `prevTail`:
     - **Skip recording** if `textDocumentProxy.isSecureTextEntry == true` or `textContentType` is `.password`, `.newPassword`, `.oneTimeCode`, or `.creditCardNumber`.
     - Upsert `(prevTail.suffix(2), candidate)` (and `suffix(3)` if `>= 3`, or `suffix(1)` if single char) asynchronously on a background serial queue.
     - Periodically prune if `COUNT(*) > 20_000`: delete the oldest 2,000 rows (`ORDER BY freq ASC, last_used ASC LIMIT 2000`) using `idx_user_pred_lru`.

---

### 3.4 Verified Sample Query Outputs

#### Required 10 Benchmark Queries
| Input Context | Top 10 Predictions (`predict.sqlite`) |
| :--- | :--- |
| **`我想`** | `要`, `说`, `去`, `吃`, `知道`, `问`, `问一下`, `看看`, `你`, `买` |
| **`今天`** | `晚上`, `下午`, `早上`, `天气`, `是`, `上午`, `中午`, `有`, `去`, `要` |
| **`可以`** | `直接`, `吗`, `去`, `用`, `的`, `先`, `啊`, `看看`, `吧`, `接受` |
| **`谢谢`** | `大家`, `你`, `您`, `啦`, `了`, `老师`, `分享`, `支持`, `老板`, `提醒` |
| **`你好`** | `吗`, `啊`, `呀`, `请问`, `可以`, `欢迎`, `谢谢`, `我是`, `好`, `你` |
| **`我们`** | `的`, `可以`, `一起`, `要`, `都`, `在`, `先`, `就`, `去`, `应该` |
| **`觉得`** | `自己`, `很`, `不错`, `有点`, `还是`, `太`, `应该`, `可以`, `不是`, `挺` |
| **`因为`** | `你`, `我`, `他`, `没有`, `是`, `有`, `现在`, `这`, `当时`, `最近` |
| **`马上`** | `就`, `要`, `去`, `到`, `开始`, `来`, `好`, `处理`, `安排`, `出发` |
| **`什么`** | `时候`, `意思`, `东西`, `情况`, `地方`, `问题`, `原因`, `事`, `样的`, `区别` |

#### Pure-Corpus Unseen Generalization (Zero Spoken Prior)
- `电脑` → `上`, `里`, `屏幕`, `配置`, `游戏`, `开机`, `网`, `就`
- `手机` → `里`, `号`, `上`, `屏幕`, `厂商`, `游戏`, `壳`, `号码`
- `工作` → `人员`, `经验`, `内容`, `经历`, `时间`, `了`, `环境`, `量`
- `学习` → `方法`, `能力`, `了`, `资料`, `英语`, `方式`, `计划`, `者`
- `朋友` → `圈`, `们`, `一起`, `说`, `家人`, `推荐`, `介绍`, `是`
- `时间` → `里`, `内`, `线`, `上`, `久了`, `成本`, `安排`, `点`
- `中国` → `人`, `市场`, `大陆`, `学生`, `队`, `电影`, `企业`, `经济`

#### 1-Char Completion, Tail Fallback, Chaining & User Adaptation
- **1-char**: `我` → `们, 的, 觉得, 是, 就, 也`; `吃` → `饭, 的, 了, 药, 到, 完`; `电` → `影, 脑, 子, 商, 话, 视`; `手` → `机, 段, 术, 里, 法, 指`
- **Tail fallback**: `罕见词组猫` (miss at 4/3/2-char) → `fallback:猫` → `咪, 的, 猫, 头鹰, 眼, 腻`
- **Chaining**: `我想` → `+要` → `我想要` → `+了解` (`['了解', '什么', '的', '一个', '获得']`) → `我想要了解` → `+到` (`['到', '了', '一下', '自己', '的']`) → `我想要了解到` → `+的` → `我想要了解到的` (`['时候', '话', '了', ...]`)
- **User habit adaptation**: Recording `("我想", "喝奶茶")` twice promotes `"喝奶茶"` from absent to **#1** (`['喝奶茶', '要', '说', '去', '吃', '知道']`).

---

## 4. Rime Configuration for `librime-octagram` Sentence Prediction & T9/Pinyin Mid-Typing Completion

### 4.1 Model File Placement

Place the downloaded `.gram` file in the **root of the Rime user directory** (same level as `default.yaml`, NOT inside `dicts/` or `build/`):

```text
<AppGroup>/Rime/
├── default.yaml
├── t9.schema.yaml                # from wanxiang-mini.zip (schema_id: t9)
├── t9.custom.yaml                # user/app patch (below)
├── wanxiang.schema.yaml          # from wanxiang-mini.zip (schema_id: wanxiang)
├── wanxiang.custom.yaml          # user/app patch (below)
├── wanxiang-lts-zh-hans.gram     # 366.14 MB CC-BY-4.0 (downloaded on-demand)
├── dicts/
│   ├── zi.dict.yaml
│   └── jichu.dict.yaml
└── lua/
    └── ios_t9_punct.lua          # from iOS26-T9 skin bundle (if enabled)
```

> **Note**: `librime-octagram` resolves `grammar/language: wanxiang-lts-zh-hans` to `<user_dir>/wanxiang-lts-zh-hans.gram` (and falls back to `<shared_dir>/wanxiang-lts-zh-hans.gram`). **Do NOT include the `.gram` extension in `grammar/language`.**

---

### 4.2 `grammar:` Block Parameter Reference (`wanxiang-lts-zh-hans`)

```yaml
grammar:
  language: wanxiang-lts-zh-hans  # resolves to wanxiang-lts-zh-hans.gram
  collocation_max_length: 6       # max collocation span (2..8 chars; 6 matches LTS training)
  collocation_min_length: 2       # min collocation span to score
  collocation_penalty: -14        # penalty applied when matched in .gram (tuned for Wanxiang weights)
  non_collocation_penalty: -6     # fallback penalty when pair is absent from .gram
  weak_collocation_penalty: -100  # heavy penalty for weak partial matches (< min_length)
  rear_penalty: -18               # sentence-end ($) penalty
```

**Important `translator:` Settings**:
- `enable_completion: true` — **Required for mid-typing completion** (shows longer words/phrases whose pinyin/T9 digits start with the partial input typed so far).
- `enable_sentence: true` — Default `true` in `script_translator` (do NOT set `false`; required for multi-word sentence composition powered by `grammar:`).
- `enable_user_dict: true` — Learns user's chosen words & phrases via Rime `userdb`.
- `core_word_length: 4` & `max_word_length: 7` — Bounds learned phrase length so userdb stays small and clean on iOS.
- `contextual_suggestions: false` *(recommended default)* — Upstream `amzxyz` explicitly recommends `false`: when `true`, `librime-octagram` feeds the *previously committed* word into the *next* pinyin decoding pass, which can unexpectedly warp homophone ordering (e.g. committing `现在` then typing `zhineng` outputs `智能` instead of `只能`). Because SmartInput already handles post-commit prediction via `predict.sqlite`, keeping `contextual_suggestions: false` gives the cleanest, most predictable decoding; advanced users can optionally flip it to `true` via Settings.

---

### 4.3 Exact Patch Snippets

#### A. Hamster Bundled `wanxiang-mini` T9 (`t9.custom.yaml`, `schema_id: t9`)

> Note: `wanxiang-mini`'s `t9.schema.yaml` **already** defines `t9_processor`, `grammar: language: wanxiang-lts-zh-hans`, and `translator/enable_completion: true`. This patch guarantees grammar + mid-typing completion stay enabled, merges cleanly with `iOS26-T9`'s `ios_t9_punct.lua` and `Shift+Delete` candidate-delete action, and shows how to toggle grammar off cleanly when the user disables sentence grammar in Settings.

```yaml
# Rime/t9.custom.yaml (for Hamster bundled wanxiang-mini `schema_id: t9`)
patch:
  # 1. Enable librime-octagram sentence prediction (gracefully no-ops if .gram not downloaded)
  grammar:
    language: wanxiang-lts-zh-hans
    collocation_max_length: 6
    collocation_min_length: 2
    collocation_penalty: -14
    non_collocation_penalty: -6
    weak_collocation_penalty: -100
    rear_penalty: -18

  # 2. Mid-typing completion & sentence decoding (script_translator)
  translator/enable_completion: true
  translator/enable_sentence: true
  translator/enable_user_dict: true
  translator/core_word_length: 4
  translator/max_word_length: 7
  translator/contextual_suggestions: false
  translator/max_homophones: 8

  # 3. Compatibility with iOS26-T9 candidate context menu ("删除词条" sends Shift+Delete)
  editor/bindings/Shift+Delete: delete_candidate
```

*(If the user disables "整句语法模型" in SmartInput Settings without deleting the `.gram` file, write `grammar/language: ""` in the custom patch and redeploy — `Octagram` will skip `mmap`'ing the 366 MB file completely!)*

#### B. Hamster Bundled `wanxiang-mini` Full Pinyin (`wanxiang.custom.yaml`) & Shuangpin (`double_pinyin_*.custom.yaml`)

```yaml
# Rime/wanxiang.custom.yaml (also applicable to double_pinyin_flypy.custom.yaml, etc.)
patch:
  grammar:
    language: wanxiang-lts-zh-hans
    collocation_max_length: 6
    collocation_min_length: 2
    collocation_penalty: -14
    non_collocation_penalty: -6
    weak_collocation_penalty: -100
    rear_penalty: -18

  translator/enable_completion: true
  translator/enable_sentence: true
  translator/enable_user_dict: true
  translator/core_word_length: 4
  translator/max_word_length: 7
  translator/contextual_suggestions: false
  translator/max_homophones: 8
```

#### C. Full `amzxyz/rime-wanxiang` T9 Schemas (`wanxiang_t9i.custom.yaml` / `wanxiang_t9.custom.yaml`)

For users who import the full `amzxyz/rime-wanxiang` schema pack (`wanxiang_t9i` for iOS `t9_processor`, or `wanxiang_t9` for generic T9):

```yaml
# Rime/wanxiang_t9i.custom.yaml  (or Rime/wanxiang_t9.custom.yaml)
patch:
  grammar:
    language: wanxiang-lts-zh-hans
    collocation_max_length: 6
    collocation_min_length: 2
    collocation_penalty: -14
    non_collocation_penalty: -6
    weak_collocation_penalty: -100
    rear_penalty: -18

  translator/enable_completion: true
  translator/enable_sentence: true
  translator/enable_user_dict: true
  translator/core_word_length: 4
  translator/max_word_length: 7
  translator/contextual_suggestions: false
  translator/max_homophones: 8
```

#### D. Enabling Octagram Grammar on Other Pinyin Schemas (e.g. `rime_ice` / `luna_pinyin`)

If a user installs a non-Wanxiang schema and wants `wanxiang-lts-zh-hans.gram`, the official `amzxyz/RIME-LMDG` patch is:

```yaml
# Example: <schema_id>.custom.yaml
patch:
  grammar:
    language: wanxiang-lts-zh-hans
    collocation_max_length: 5
    collocation_min_length: 2
    collocation_penalty: -12
    non_collocation_penalty: -9
    weak_collocation_penalty: -24
    rear_penalty: -18
  translator/contextual_suggestions: true
  translator/max_homophones: 7
  translator/max_homographs: 7
```

---

## 5. Attribution & Licensing Summary

When bundling `predict.sqlite` in SmartInput, include the following attribution alongside `wanxiang-mini` in **关于 → 使用开源库列表**:

- **Offline Prediction Dictionary (`predict.sqlite`)**: Derived from [imfuxiao/wanxiang-mini](https://github.com/imfuxiao/wanxiang-mini) and [amzxyz/RIME-LMDG](https://github.com/amzxyz/RIME-LMDG) (`wanxiang-lts-zh-hans.gram`), licensed under **CC BY 4.0** (Creative Commons Attribution 4.0 International).
- **Rime Octagram Engine (`librime-octagram`)**: [lotem/librime-octagram](https://github.com/lotem/librime-octagram), licensed under **BSD-3-Clause**.
- **Not bundled (GPL/LGPL avoided)**: `kenspc/rime-predict-zh` (GPL-3.0) and `lotem/rime-octagram-data` (LGPL-3.0) are excluded from the default build to keep the app bundle strictly MIT / Apache-2.0 / BSD-3-Clause / CC-BY-4.0.
