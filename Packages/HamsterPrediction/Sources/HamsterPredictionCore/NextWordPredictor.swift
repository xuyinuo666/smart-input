import Foundation
import SQLite3

private let sqliteTransientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-safe, ultra-low-memory offline next-word prediction engine optimized for iOS Keyboard Extensions.
///
/// Opens the bundled read-only `predict.sqlite` (`WITHOUT ROWID`) with:
/// - `SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX`
/// - `PRAGMA query_only = ON;`
/// - `PRAGMA mmap_size = 0;`
/// - `PRAGMA cache_size = -512;` (strict 512 KiB page cache ceiling; total runtime RAM < 0.7 MB)
///
/// Optionally opens a separate writable App Group `user_predict.sqlite` (`WAL`, `cache_size = -256`,
/// `busy_timeout = 50`) to adapt to user habits with 60-day exponential time decay and automatic LRU pruning.
public final class NextWordPredictor: @unchecked Sendable {
  private let queue = DispatchQueue(label: "com.smartinput.prediction.sqlite", qos: .userInitiated)
  private let maxUserRows: Int
  private let pruneBatchSize: Int = 2_000
  private var writeCountSincePrune: Int = 0

  private var readDB: OpaquePointer?
  private var readQueryStmt: OpaquePointer?

  private var userDB: OpaquePointer?
  private var userQueryStmt: OpaquePointer?
  private var userUpsertStmt: OpaquePointer?

  /// Initializes the predictor with a read-only bundled `predict.sqlite` and an optional writable user DB.
  /// - Parameters:
  ///   - bundledDatabaseURL: File URL to the bundled read-only `predict.sqlite`.
  ///   - userDatabaseURL: Optional file URL in the App Group container for writable `user_predict.sqlite`.
  ///   - maxUserRows: Maximum user rows retained before LRU pruning triggers (default `20_000`).
  public init(
    bundledDatabaseURL: URL,
    userDatabaseURL: URL? = nil,
    maxUserRows: Int = 20_000
  ) throws {
    self.maxUserRows = max(1_000, maxUserRows)
    let readPath = bundledDatabaseURL.path
    guard FileManager.default.fileExists(atPath: readPath) else {
      throw PredictionError.databaseNotFound(readPath)
    }

    do {
      try openReadDatabase(atPath: readPath)
      if let userURL = userDatabaseURL {
        try openUserDatabase(at: userURL)
      }
    } catch {
      closeUnsafe()
      throw error
    }
  }

  /// Convenience initializer accepting filesystem paths.
  public convenience init(
    bundledDatabasePath: String,
    userDatabasePath: String? = nil,
    maxUserRows: Int = 20_000
  ) throws {
    try self.init(
      bundledDatabaseURL: URL(fileURLWithPath: bundledDatabasePath),
      userDatabaseURL: userDatabasePath.map { URL(fileURLWithPath: $0) },
      maxUserRows: maxUserRows
    )
  }

  deinit {
    closeUnsafe()
  }

  /// Explicitly closes SQLite statements and database connections.
  public func close() {
    queue.sync {
      self.closeUnsafe()
    }
  }

  // MARK: - Context Extraction

  /// Returns `true` when `scalar` is a BMP CJK Unified Ideograph (`U+4E00...U+9FFF`).
  @inline(__always)
  public static func isCJKUnifiedIdeograph(_ scalar: UnicodeScalar) -> Bool {
    scalar.value >= 0x4E00 && scalar.value <= 0x9FFF
  }

  /// Returns `true` when `text` is non-empty and every Unicode scalar is a CJK Unified Ideograph.
  public static func isAllCJK(_ text: String) -> Bool {
    guard !text.isEmpty else { return false }
    return text.unicodeScalars.allSatisfy(isCJKUnifiedIdeograph)
  }

  /// Extracts the trailing contiguous Simplified Chinese context immediately before the text cursor.
  ///
  /// Trailing horizontal spaces (`" "`, `"\t"`, hair/zero-width spaces) are ignored, while punctuation,
  /// newlines, digits, and ASCII characters act as hard boundaries.
  /// - Examples:
  ///   - `"今天我想"` (`maxChars: 4`) → `"今天我想"`
  ///   - `"今天我想"` (`maxChars: 2`) → `"我想"`
  ///   - `"Hello，今天我想 "` (`maxChars: 4`) → `"今天我想"`
  ///   - `"今天我想，"` → `""`
  ///   - `"今天我想\n"` → `""`
  public static func extractContext(
    fromDocumentBeforeInput documentBeforeInput: String?,
    maxChars: Int = 4
  ) -> String {
    guard let raw = documentBeforeInput, !raw.isEmpty, maxChars > 0 else {
      return ""
    }

    // Strip only trailing horizontal spaces / zero-width spacers (newlines & punctuation remain hard stops).
    let scalars = Array(raw.unicodeScalars)
    var end = scalars.count
    while end > 0 {
      let v = scalars[end - 1].value
      if v == 0x20 || v == 0x09 || v == 0x00A0 || v == 0x200A || v == 0x200B || v == 0x3000 {
        end -= 1
      } else {
        break
      }
    }

    guard end > 0 else { return "" }

    var collected: [UnicodeScalar] = []
    collected.reserveCapacity(maxChars)
    var idx = end - 1
    while idx >= 0 && collected.count < maxChars {
      let scalar = scalars[idx]
      if isCJKUnifiedIdeograph(scalar) {
        collected.append(scalar)
      } else {
        break
      }
      idx -= 1
    }

    guard !collected.isEmpty else { return "" }
    collected.reverse()
    return String(String.UnicodeScalarView(collected))
  }

  // MARK: - Prediction Query

  /// Queries post-commit next-word predictions for the given context string.
  ///
  /// Uses a multi-level `4 → 3 → 2`-char probe against both `predict.sqlite` and `user_predict.sqlite`,
  /// stopping once `minBeforeFallback` hits are gathered (so exact multi-char matches like `"我想"` are
  /// never polluted by 1-char tail fallbacks like `"想" → "法"`). Falls back to 1-char tail only when
  /// multi-char lookups yield fewer than `minBeforeFallback` results (or when the input is 1 char).
  ///
  /// - Parameters:
  ///   - afterContext: Recent committed text or `UITextDocumentProxy.documentContextBeforeInput`.
  ///   - limit: Maximum number of ranked candidates to return (default `8`).
  ///   - minBeforeFallback: Minimum multi-char hits required before skipping shorter/1-char fallback (default `4`).
  ///   - now: Reference timestamp for 60-day user-frequency decay (injectable for deterministic tests).
  public func predict(
    afterContext: String,
    limit: Int = 8,
    minBeforeFallback: Int = 4,
    now: Date = Date()
  ) -> [PredictionCandidate] {
    guard limit > 0 else { return [] }
    let clampedLimit = min(limit, 1_000)
    let tail = Self.extractContext(fromDocumentBeforeInput: afterContext, maxChars: 4)
    guard !tail.isEmpty else { return [] }

    let nowTs = Int64(now.timeIntervalSince1970)
    return queue.sync {
      self.predictUnsafe(
        tail: tail,
        limit: clampedLimit,
        minBeforeFallback: max(1, min(minBeforeFallback, clampedLimit)),
        nowTs: nowTs
      )
    }
  }

  // MARK: - Personal Adaptation Recording

  /// Records a committed word following `previousContext` into the writable App Group `user_predict.sqlite`.
  ///
  /// No-ops silently when `userDatabaseURL` was not configured, when `isSensitiveField` is `true`
  /// (password/OTP/credit card inputs), or when either string contains no valid Chinese context/word.
  public func recordCommit(
    previousContext: String,
    committedWord: String,
    isSensitiveField: Bool = false,
    now: Date = Date()
  ) {
    guard !isSensitiveField else { return }
    let word = committedWord.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !word.isEmpty, word.count <= 6, Self.isAllCJK(word) else { return }

    let prevTail = Self.extractContext(fromDocumentBeforeInput: previousContext, maxChars: 4)
    guard !prevTail.isEmpty else { return }

    let ts = Int64(now.timeIntervalSince1970)
    queue.sync {
      self.recordCommitUnsafe(prevTail: prevTail, committedWord: word, timestamp: ts)
    }
  }

  /// Asynchronous fire-and-forget wrapper around `recordCommit` for zero main-thread latency on commit.
  public func recordCommitAsync(
    previousContext: String,
    committedWord: String,
    isSensitiveField: Bool = false,
    now: Date = Date()
  ) {
    guard !isSensitiveField else { return }
    let word = committedWord.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !word.isEmpty, word.count <= 6, Self.isAllCJK(word) else { return }

    let prevTail = Self.extractContext(fromDocumentBeforeInput: previousContext, maxChars: 4)
    guard !prevTail.isEmpty else { return }

    let ts = Int64(now.timeIntervalSince1970)
    queue.async { [weak self] in
      self?.recordCommitUnsafe(prevTail: prevTail, committedWord: word, timestamp: ts)
    }
  }

  // MARK: - Metadata & User History Management

  /// Reads metadata from the bundled `predict.sqlite` database.
  public func metadata() -> PredictionDatabaseMetadata? {
    queue.sync {
      guard let db = self.readDB else { return nil }
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, "SELECT key, value FROM metadata;", -1, &stmt, nil) == SQLITE_OK else {
        return nil
      }
      defer { sqlite3_finalize(stmt) }

      var dict: [String: String] = [:]
      while sqlite3_step(stmt) == SQLITE_ROW {
        if let kPtr = sqlite3_column_text(stmt, 0), let vPtr = sqlite3_column_text(stmt, 1) {
          dict[String(cString: kPtr)] = String(cString: vPtr)
        }
      }
      guard !dict.isEmpty else { return nil }
      return PredictionDatabaseMetadata(
        schemaVersion: dict["schema_version"] ?? "1",
        builtAtUTC: dict["built_at_utc"] ?? "",
        license: dict["license"] ?? "",
        sources: dict["sources"] ?? "",
        contextCount: Int(dict["context_count"] ?? "0") ?? 0,
        rowCount: Int(dict["row_count"] ?? "0") ?? 0
      )
    }
  }

  /// Returns the number of learned rows currently stored in `user_predict.sqlite` (`0` if disabled).
  public func userHistoryCount() -> Int {
    queue.sync {
      self.userRowCountUnsafe()
    }
  }

  /// Deletes all learned entries from `user_predict.sqlite`.
  public func clearUserHistory() throws {
    try queue.sync {
      guard let db = self.userDB else { return }
      try self.exec(db, sql: "DELETE FROM user_predictions;")
      self.writeCountSincePrune = 0
    }
  }

  // MARK: - Private SQLite Implementation (must run on `queue` or in `init`/`deinit`)

  private func openReadDatabase(atPath path: String) throws {
    var db: OpaquePointer?
    let rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
    guard rc == SQLITE_OK, let opened = db else {
      let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
      if let opened = db { sqlite3_close(opened) }
      throw PredictionError.sqliteOpenFailed(path: path, code: rc, message: msg)
    }
    self.readDB = opened

    try exec(opened, sql: "PRAGMA query_only = ON;")
    try exec(opened, sql: "PRAGMA mmap_size = 0;")
    try exec(opened, sql: "PRAGMA cache_size = -512;")
    try exec(opened, sql: "PRAGMA temp_store = MEMORY;")

    var stmt: OpaquePointer?
    let prepRC = sqlite3_prepare_v2(
      opened,
      "SELECT candidate, score FROM predictions WHERE context = ? ORDER BY rank LIMIT ?;",
      -1,
      &stmt,
      nil
    )
    guard prepRC == SQLITE_OK, let prepared = stmt else {
      throw PredictionError.sqliteExecutionFailed(
        code: prepRC,
        message: String(cString: sqlite3_errmsg(opened))
      )
    }
    self.readQueryStmt = prepared
  }

  private func openUserDatabase(at url: URL) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    var db: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
    let rc = sqlite3_open_v2(url.path, &db, flags, nil)
    guard rc == SQLITE_OK, let opened = db else {
      let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
      if let opened = db { sqlite3_close(opened) }
      throw PredictionError.sqliteOpenFailed(path: url.path, code: rc, message: msg)
    }
    self.userDB = opened

    try exec(opened, sql: "PRAGMA journal_mode = WAL;")
    try exec(opened, sql: "PRAGMA synchronous = NORMAL;")
    try exec(opened, sql: "PRAGMA mmap_size = 0;")
    try exec(opened, sql: "PRAGMA cache_size = -256;")
    try exec(opened, sql: "PRAGMA busy_timeout = 50;")
    try exec(opened, sql: "PRAGMA temp_store = MEMORY;")

    try exec(
      opened,
      sql: """
      CREATE TABLE IF NOT EXISTS user_predictions (
          context    TEXT    NOT NULL,
          candidate  TEXT    NOT NULL,
          freq       INTEGER NOT NULL DEFAULT 1,
          last_used  INTEGER NOT NULL,
          PRIMARY KEY (context, candidate)
      ) WITHOUT ROWID;
      """
    )
    try exec(
      opened,
      sql: """
      CREATE INDEX IF NOT EXISTS idx_user_pred_ctx_rank
          ON user_predictions (context, freq DESC, last_used DESC);
      """
    )
    try exec(
      opened,
      sql: """
      CREATE INDEX IF NOT EXISTS idx_user_pred_lru
          ON user_predictions (last_used ASC);
      """
    )

    var qStmt: OpaquePointer?
    let qRC = sqlite3_prepare_v2(
      opened,
      """
      SELECT candidate, freq, last_used FROM user_predictions
      WHERE context = ?
      ORDER BY freq DESC, last_used DESC
      LIMIT ?;
      """,
      -1,
      &qStmt,
      nil
    )
    guard qRC == SQLITE_OK, let preparedQ = qStmt else {
      throw PredictionError.sqliteExecutionFailed(
        code: qRC,
        message: String(cString: sqlite3_errmsg(opened))
      )
    }
    self.userQueryStmt = preparedQ

    var uStmt: OpaquePointer?
    let uRC = sqlite3_prepare_v2(
      opened,
      """
      INSERT INTO user_predictions (context, candidate, freq, last_used)
      VALUES (?, ?, 1, ?)
      ON CONFLICT(context, candidate) DO UPDATE SET
          freq = freq + 1,
          last_used = excluded.last_used;
      """,
      -1,
      &uStmt,
      nil
    )
    guard uRC == SQLITE_OK, let preparedU = uStmt else {
      throw PredictionError.sqliteExecutionFailed(
        code: uRC,
        message: String(cString: sqlite3_errmsg(opened))
      )
    }
    self.userUpsertStmt = preparedU
  }

  private func closeUnsafe() {
    if let stmt = readQueryStmt {
      sqlite3_finalize(stmt)
      readQueryStmt = nil
    }
    if let db = readDB {
      sqlite3_close(db)
      readDB = nil
    }
    if let stmt = userQueryStmt {
      sqlite3_finalize(stmt)
      userQueryStmt = nil
    }
    if let stmt = userUpsertStmt {
      sqlite3_finalize(stmt)
      userUpsertStmt = nil
    }
    if let db = userDB {
      sqlite3_close(db)
      userDB = nil
    }
  }

  private func exec(_ db: OpaquePointer, sql: String) throws {
    var errMsg: UnsafeMutablePointer<CChar>?
    let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
    if rc != SQLITE_OK {
      let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
      sqlite3_free(errMsg)
      throw PredictionError.sqliteExecutionFailed(code: rc, message: msg)
    }
  }

  private func queryCorpusUnsafe(context: String, limit: Int) -> [(String, Int)] {
    guard let stmt = readQueryStmt else { return [] }
    sqlite3_reset(stmt)
    sqlite3_clear_bindings(stmt)
    _ = context.withCString { cStr in
      sqlite3_bind_text(stmt, 1, cStr, -1, sqliteTransientDestructor)
    }
    sqlite3_bind_int(stmt, 2, Int32(limit))

    var rows: [(String, Int)] = []
    rows.reserveCapacity(limit)
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let textPtr = sqlite3_column_text(stmt, 0) {
        let candidate = String(cString: textPtr)
        let score = Int(sqlite3_column_int(stmt, 1))
        rows.append((candidate, score))
      }
    }
    sqlite3_reset(stmt)
    return rows
  }

  private func queryUserUnsafe(context: String, limit: Int) -> [(String, Int, Int64)] {
    guard let stmt = userQueryStmt else { return [] }
    sqlite3_reset(stmt)
    sqlite3_clear_bindings(stmt)
    _ = context.withCString { cStr in
      sqlite3_bind_text(stmt, 1, cStr, -1, sqliteTransientDestructor)
    }
    sqlite3_bind_int(stmt, 2, Int32(limit))

    var rows: [(String, Int, Int64)] = []
    rows.reserveCapacity(limit)
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let textPtr = sqlite3_column_text(stmt, 0) {
        let candidate = String(cString: textPtr)
        let freq = Int(sqlite3_column_int(stmt, 1))
        let lastUsed = sqlite3_column_int64(stmt, 2)
        rows.append((candidate, freq, lastUsed))
      }
    }
    sqlite3_reset(stmt)
    return rows
  }

  private struct MergedEntry {
    var score: Int
    var source: PredictionSource
    var matchedContext: String
  }

  private func predictUnsafe(
    tail: String,
    limit: Int,
    minBeforeFallback: Int,
    nowTs: Int64
  ) -> [PredictionCandidate] {
    var merged: [String: MergedEntry] = [:]
    merged.reserveCapacity(limit + 8)

    let tailChars = Array(tail)
    let tailCount = tailChars.count

    // 1. Multi-level exact probe: 4-char -> 3-char -> 2-char
    for length in [4, 3, 2] where tailCount >= length {
      let ctx = String(tailChars[(tailCount - length)...])
      let corpusHits = queryCorpusUnsafe(context: ctx, limit: limit + 4)
      let userHits = queryUserUnsafe(context: ctx, limit: limit)

      let lenBonus = 200 * (length - 2)
      let topStatic = corpusHits.map { $0.1 + lenBonus }.max() ?? 4_000

      for (cand, rawScore) in corpusHits {
        let eff = rawScore + lenBonus
        if let existing = merged[cand] {
          if eff > existing.score {
            merged[cand] = MergedEntry(score: eff, source: .corpus, matchedContext: ctx)
          }
        } else {
          merged[cand] = MergedEntry(score: eff, source: .corpus, matchedContext: ctx)
        }
      }

      for (cand, freq, lastUsed) in userHits {
        let ageDays = max(0.0, Double(nowTs - lastUsed) / 86_400.0)
        let decay = exp(-ageDays / 60.0)
        if let existing = merged[cand] {
          let boost = Int(Double(topStatic) * (0.45 + 0.30 * log(1.0 + Double(freq))) * decay)
          merged[cand] = MergedEntry(
            score: existing.score + boost,
            source: .userAdapted,
            matchedContext: ctx
          )
        } else {
          let userScore = Int(Double(topStatic) * (0.60 + 0.38 * log(1.0 + Double(freq))) * decay)
          merged[cand] = MergedEntry(
            score: userScore,
            source: .userAdapted,
            matchedContext: ctx
          )
        }
      }

      if merged.count >= minBeforeFallback {
        break
      }
    }

    // 2. Single-char direct lookup OR tail fallback when multi-char yielded < minBeforeFallback hits
    if merged.count < minBeforeFallback {
      let ctx1 = String(tailChars[tailCount - 1])
      let isFallback = tailCount > 1
      let scale = isFallback ? 0.45 : 1.0
      let corpusHits1 = queryCorpusUnsafe(context: ctx1, limit: limit)
      let userHits1 = queryUserUnsafe(context: ctx1, limit: limit)
      let topStatic1 = corpusHits1.map { Int(Double($0.1) * scale) }.max() ?? 2_500

      for (cand, rawScore) in corpusHits1 {
        let eff = Int(Double(rawScore) * scale)
        if let existing = merged[cand] {
          if eff > existing.score {
            merged[cand] = MergedEntry(
              score: eff,
              source: isFallback ? .fallback : .corpus,
              matchedContext: ctx1
            )
          }
        } else {
          merged[cand] = MergedEntry(
            score: eff,
            source: isFallback ? .fallback : .corpus,
            matchedContext: ctx1
          )
        }
      }

      for (cand, freq, lastUsed) in userHits1 {
        let ageDays = max(0.0, Double(nowTs - lastUsed) / 86_400.0)
        let decay = exp(-ageDays / 60.0)
        if let existing = merged[cand] {
          let boost = Int(Double(topStatic1) * (0.45 + 0.30 * log(1.0 + Double(freq))) * decay)
          merged[cand] = MergedEntry(
            score: existing.score + boost,
            source: .userAdapted,
            matchedContext: ctx1
          )
        } else {
          let userScore = Int(Double(topStatic1) * (0.60 + 0.38 * log(1.0 + Double(freq))) * decay)
          merged[cand] = MergedEntry(
            score: userScore,
            source: .userAdapted,
            matchedContext: ctx1
          )
        }
      }
    }

    let sorted = merged.sorted { lhs, rhs in
      if lhs.value.score != rhs.value.score {
        return lhs.value.score > rhs.value.score
      }
      if lhs.key.count != rhs.key.count {
        return lhs.key.count < rhs.key.count
      }
      return lhs.key < rhs.key
    }

    return sorted.prefix(limit).map { key, value in
      PredictionCandidate(
        text: key,
        source: value.source,
        score: value.score,
        matchedContext: value.matchedContext
      )
    }
  }

  private func recordCommitUnsafe(prevTail: String, committedWord: String, timestamp: Int64) {
    guard let db = userDB, let stmt = userUpsertStmt else { return }
    let chars = Array(prevTail)
    var keys: [String] = []
    if chars.count >= 2 {
      keys.append(String(chars[(chars.count - 2)...]))
    }
    if chars.count >= 3 {
      keys.append(String(chars[(chars.count - 3)...]))
    }
    if chars.count == 1 {
      keys.append(prevTail)
    }

    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else {
      return
    }
    var hadError = false
    for key in keys {
      sqlite3_reset(stmt)
      sqlite3_clear_bindings(stmt)
      _ = key.withCString { sqlite3_bind_text(stmt, 1, $0, -1, sqliteTransientDestructor) }
      _ = committedWord.withCString { sqlite3_bind_text(stmt, 2, $0, -1, sqliteTransientDestructor) }
      sqlite3_bind_int64(stmt, 3, timestamp)
      if sqlite3_step(stmt) != SQLITE_DONE {
        hadError = true
        break
      }
    }
    sqlite3_reset(stmt)
    if hadError || sqlite3_exec(db, "COMMIT;", nil, nil, nil) != SQLITE_OK {
      _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
      return
    }

    writeCountSincePrune += keys.count
    if writeCountSincePrune >= 128 {
      writeCountSincePrune = 0
      pruneUserDBIfNeededUnsafe()
    }
  }

  private func userRowCountUnsafe() -> Int {
    guard let db = userDB else { return 0 }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM user_predictions;", -1, &stmt, nil) == SQLITE_OK else {
      return 0
    }
    defer { sqlite3_finalize(stmt) }
    return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
  }

  private func pruneUserDBIfNeededUnsafe() {
    guard let db = userDB else { return }
    let count = userRowCountUnsafe()
    guard count > maxUserRows else { return }
    let toDelete = max(pruneBatchSize, count - maxUserRows)
    let sql = """
    DELETE FROM user_predictions
    WHERE (context, candidate) IN (
        SELECT context, candidate FROM user_predictions
        ORDER BY freq ASC, last_used ASC
        LIMIT \(toDelete)
    );
    """
    _ = sqlite3_exec(db, sql, nil, nil, nil)
  }
}
