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
  private let maxLexiconRows: Int
  private let pruneBatchSize: Int = 2_000
  private var writeCountSincePrune: Int = 0
  private var _wholeWordPromotionThreshold: Int = 4

  private var readDB: OpaquePointer?
  private var readQueryStmt: OpaquePointer?

  private var userDB: OpaquePointer?
  private var userQueryStmt: OpaquePointer?
  private var userLowerQueryStmt: OpaquePointer?
  private var userUpsertStmt: OpaquePointer?
  private var lexiconPrefixStmt: OpaquePointer?
  private var lexiconUpsertStmt: OpaquePointer?

  /// Minimum frequency count (`> 3`, default `4`) before whole-word auto-split completions promote to high priority.
  public var wholeWordPromotionThreshold: Int {
    get { queue.sync { _wholeWordPromotionThreshold } }
    set {
      let clamped = max(1, min(newValue, 20))
      queue.sync { _wholeWordPromotionThreshold = clamped }
    }
  }

  /// Initializes the predictor with a read-only bundled `predict.sqlite` and an optional writable user DB.
  /// - Parameters:
  ///   - bundledDatabaseURL: File URL to the bundled read-only `predict.sqlite`.
  ///   - userDatabaseURL: Optional file URL in the App Group container for writable `user_predict.sqlite`.
  ///   - maxUserRows: Maximum user rows retained before LRU pruning triggers (default `20_000`).
  ///   - maxLexiconRows: Maximum user lexicon phrases retained before LRU pruning triggers (default `10_000`).
  ///   - wholeWordPromotionThreshold: Minimum whole-word occurrences before prefix-split promotion (default `4`).
  public init(
    bundledDatabaseURL: URL,
    userDatabaseURL: URL? = nil,
    maxUserRows: Int = 20_000,
    maxLexiconRows: Int = 10_000,
    wholeWordPromotionThreshold: Int = 4
  ) throws {
    self.maxUserRows = max(1_000, maxUserRows)
    self.maxLexiconRows = max(500, maxLexiconRows)
    self._wholeWordPromotionThreshold = max(1, min(wholeWordPromotionThreshold, 20))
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

  /// Returns `true` when `scalar` belongs to CJK, ASCII letters, ASCII digits, or internal token connectors.
  @inline(__always)
  public static func isHabitTokenScalar(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
      return true
    }
    if (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39) {
      return true
    }
    return v == 0x5F || v == 0x2D || v == 0x40 || v == 0x2E // _ - @ .
  }

  @inline(__always)
  private static func isConnectorScalar(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    return v == 0x5F || v == 0x2D || v == 0x40 || v == 0x2E
  }

  @inline(__always)
  private static func isASCIIDigit(_ scalar: UnicodeScalar) -> Bool {
    scalar.value >= 0x30 && scalar.value <= 0x39
  }

  /// Validates whether a committed token/phrase is safe and useful to learn as a habit.
  /// Rejects pure OTP/phone/bank-card digits (`>= 4` digits), pure punctuation/connectors, and overly long strings.
  public static func isValidLearnedTerm(_ raw: String) -> Bool {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.count <= 32 else { return false }
    let scalars = Array(text.unicodeScalars)
    guard scalars.allSatisfy(isHabitTokenScalar) else { return false }
    if scalars.allSatisfy(isConnectorScalar) { return false }
    if let last = scalars.last, isConnectorScalar(last) { return false }
    if scalars.allSatisfy(isASCIIDigit) && scalars.count >= 4 {
      return false
    }
    return true
  }

  /// Extracts mixed-script (CJK + English + digits + connectors) tail context before the cursor.
  public static func extractMixedContext(
    fromDocumentBeforeInput documentBeforeInput: String?,
    maxChars: Int = 24
  ) -> MixedContextInfo {
    guard let raw = documentBeforeInput, !raw.isEmpty, maxChars > 0 else {
      return MixedContextInfo(contiguousTail: "", strippedSpaceTail: "", hadTrailingSpace: false)
    }

    let scalars = Array(raw.unicodeScalars)
    var end = scalars.count
    var spaceCount = 0
    while end > 0 {
      let v = scalars[end - 1].value
      if v == 0x20 || v == 0x09 || v == 0x00A0 || v == 0x200A || v == 0x200B || v == 0x3000 {
        end -= 1
        spaceCount += 1
      } else {
        break
      }
    }

    // Ignore trailing sentence period right before cursor (e.g. "Hello.")
    if spaceCount == 0 && end > 0 && scalars[end - 1].value == 0x2E {
      return MixedContextInfo(contiguousTail: "", strippedSpaceTail: "", hadTrailingSpace: false)
    }

    guard end > 0 else {
      return MixedContextInfo(contiguousTail: "", strippedSpaceTail: "", hadTrailingSpace: spaceCount > 0)
    }

    var collected: [UnicodeScalar] = []
    collected.reserveCapacity(maxChars)
    var idx = end - 1
    while idx >= 0 && collected.count < maxChars {
      let scalar = scalars[idx]
      if isHabitTokenScalar(scalar) {
        collected.append(scalar)
      } else {
        break
      }
      idx -= 1
    }

    guard !collected.isEmpty else {
      return MixedContextInfo(contiguousTail: "", strippedSpaceTail: "", hadTrailingSpace: spaceCount > 0)
    }
    collected.reverse()
    let token = String(String.UnicodeScalarView(collected))
    let hadTrailingSpace = spaceCount > 0
    return MixedContextInfo(
      contiguousTail: hadTrailingSpace ? "" : token,
      strippedSpaceTail: token,
      hadTrailingSpace: hadTrailingSpace
    )
  }

  /// Extracts ordered context keys (`4 -> 3 -> 2 -> 1` CJK slices and trailing ASCII/mixed tokens)
  /// from a `strippedSpaceTail`.
  public static func extractContextKeys(from tail: String) -> [String] {
    guard !tail.isEmpty else { return [] }
    let scalars = Array(tail.unicodeScalars)
    guard let last = scalars.last else { return [] }

    var keys: [String] = []
    func appendUnique(_ key: String) {
      if !key.isEmpty && !keys.contains(key) {
        keys.append(key)
      }
    }

    if isCJKUnifiedIdeograph(last) {
      // Collect trailing CJK run
      var cjkStart = scalars.count - 1
      while cjkStart > 0 && isCJKUnifiedIdeograph(scalars[cjkStart - 1]) {
        cjkStart -= 1
      }
      let cjkScalars = Array(scalars[cjkStart...])
      for len in [4, 3, 2, 1] where cjkScalars.count >= len {
        appendUnique(String(String.UnicodeScalarView(cjkScalars[(cjkScalars.count - len)...])))
      }
      // If an ASCII/digit token precedes the CJK run (e.g. "ChatGPT会员"), also capture the mixed tail
      if cjkStart > 0 && tail.count <= 16 {
        appendUnique(tail)
      }
    } else {
      // Trailing ASCII / digit / mixed token (e.g. "Spring", "aaa", "iOS26")
      var asciiStart = scalars.count - 1
      while asciiStart > 0 && !isCJKUnifiedIdeograph(scalars[asciiStart - 1]) {
        asciiStart -= 1
      }
      let asciiTail = String(String.UnicodeScalarView(scalars[asciiStart...]))
      appendUnique(asciiTail)
      if asciiStart > 0 && tail.count <= 16 {
        appendUnique(tail)
      }
    }
    return keys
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
    let cjkTail = Self.extractContext(fromDocumentBeforeInput: afterContext, maxChars: 4)
    let mixedInfo = Self.extractMixedContext(fromDocumentBeforeInput: afterContext)
    guard !cjkTail.isEmpty || !mixedInfo.strippedSpaceTail.isEmpty else { return [] }

    let nowTs = Int64(now.timeIntervalSince1970)
    return queue.sync {
      self.predictUnsafe(
        cjkTail: cjkTail,
        mixedInfo: mixedInfo,
        limit: clampedLimit,
        minBeforeFallback: max(1, min(minBeforeFallback, clampedLimit)),
        nowTs: nowTs
      )
    }
  }

  // MARK: - Personal Adaptation Recording

  /// Records a committed word following `previousContext` into the writable App Group `user_predict.sqlite`.
  ///
  /// Supports Chinese, English, digits, and mixed-script terms, records 1..4-unit contexts,
  /// and learns whole words into `user_lexicon` for auto-split prefix completion (`aaabbbb` -> `aaa` suggests `bbbb`).
  public func recordCommit(
    previousContext: String,
    committedWord: String,
    isSensitiveField: Bool = false,
    now: Date = Date()
  ) {
    guard !isSensitiveField else { return }
    let word = committedWord.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.isValidLearnedTerm(word) else { return }

    let prevMixed = Self.extractMixedContext(fromDocumentBeforeInput: previousContext)
    guard !prevMixed.strippedSpaceTail.isEmpty || word.count >= 3 else { return }

    let ts = Int64(now.timeIntervalSince1970)
    queue.sync {
      self.recordCommitUnsafe(prevMixed: prevMixed, committedWord: word, timestamp: ts)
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
    guard Self.isValidLearnedTerm(word) else { return }

    let prevMixed = Self.extractMixedContext(fromDocumentBeforeInput: previousContext)
    guard !prevMixed.strippedSpaceTail.isEmpty || word.count >= 3 else { return }

    let ts = Int64(now.timeIntervalSince1970)
    queue.async { [weak self] in
      self?.recordCommitUnsafe(prevMixed: prevMixed, committedWord: word, timestamp: ts)
    }
  }

  /// Records a standalone whole word or mixed-script phrase directly into `user_lexicon`
  /// (used when completing direct ASCII/numeric tokens such as `aaabbbb`).
  public func recordWholePhrase(
    _ phrase: String,
    isSensitiveField: Bool = false,
    now: Date = Date()
  ) {
    guard !isSensitiveField else { return }
    let word = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
    guard word.count >= 3, Self.isValidLearnedTerm(word) else { return }
    let ts = Int64(now.timeIntervalSince1970)
    queue.sync {
      self.recordLexiconTermsUnsafe([word], timestamp: ts)
    }
  }

  /// Asynchronous wrapper around `recordWholePhrase`.
  public func recordWholePhraseAsync(
    _ phrase: String,
    isSensitiveField: Bool = false,
    now: Date = Date()
  ) {
    guard !isSensitiveField else { return }
    let word = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
    guard word.count >= 3, Self.isValidLearnedTerm(word) else { return }
    let ts = Int64(now.timeIntervalSince1970)
    queue.async { [weak self] in
      self?.recordLexiconTermsUnsafe([word], timestamp: ts)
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
      self.userRowCountUnsafe() + self.userLexiconRowCountUnsafe()
    }
  }

  /// Deletes all learned entries from `user_predict.sqlite` (`user_predictions` and `user_lexicon`).
  public func clearUserHistory() throws {
    try queue.sync {
      guard let db = self.userDB else { return }
      try self.exec(db, sql: "DELETE FROM user_predictions;")
      try self.exec(db, sql: "DELETE FROM user_lexicon;")
      self.writeCountSincePrune = 0
    }
  }

  /// Forgets a single prediction chip (triggered from keyboard long-press delete) across matching
  /// `user_predictions` contexts and prefix-matched `user_lexicon` terms.
  public func deletePredictionCandidate(candidateText: String, afterContext: String?) throws {
    let cand = candidateText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cand.isEmpty else { return }
    let mixed = Self.extractMixedContext(fromDocumentBeforeInput: afterContext)

    try queue.sync {
      guard let db = self.userDB else { return }
      let ctxKeys = Self.extractContextKeys(from: mixed.strippedSpaceTail)
      if !ctxKeys.isEmpty {
        var delHabitStmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(
          db,
          "DELETE FROM user_predictions WHERE LOWER(context) = LOWER(?) AND candidate = ?;",
          -1,
          &delHabitStmt,
          nil
        )
        if rc == SQLITE_OK, let stmt = delHabitStmt {
          defer { sqlite3_finalize(stmt) }
          for ctx in ctxKeys {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            _ = ctx.withCString { sqlite3_bind_text(stmt, 1, $0, -1, sqliteTransientDestructor) }
            _ = cand.withCString { sqlite3_bind_text(stmt, 2, $0, -1, sqliteTransientDestructor) }
            _ = sqlite3_step(stmt)
          }
        }
      }

      var termsToForget: [String] = [cand]
      if !mixed.hadTrailingSpace && !mixed.contiguousTail.isEmpty {
        for prefix in Self.extractLexiconPrefixes(from: mixed.contiguousTail) {
          termsToForget.append(prefix + cand)
        }
      }
      var delLexStmt: OpaquePointer?
      let lRC = sqlite3_prepare_v2(
        db,
        "DELETE FROM user_lexicon WHERE lower_term = ?;",
        -1,
        &delLexStmt,
        nil
      )
      if lRC == SQLITE_OK, let stmt = delLexStmt {
        defer { sqlite3_finalize(stmt) }
        for term in termsToForget {
          sqlite3_reset(stmt)
          sqlite3_clear_bindings(stmt)
          let lower = term.lowercased()
          _ = lower.withCString { sqlite3_bind_text(stmt, 1, $0, -1, sqliteTransientDestructor) }
          _ = sqlite3_step(stmt)
        }
      }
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

  /// Returns prefix candidates from `contiguousTail` for `user_lexicon` auto-split lookup.
  public static func extractLexiconPrefixes(from contiguousTail: String) -> [String] {
    guard !contiguousTail.isEmpty else { return [] }
    let scalars = Array(contiguousTail.unicodeScalars)
    guard let last = scalars.last else { return [] }

    var prefixes: [String] = []
    func appendUnique(_ p: String) {
      if !p.isEmpty && !prefixes.contains(p) {
        prefixes.append(p)
      }
    }

    if isCJKUnifiedIdeograph(last) {
      var cjkStart = scalars.count - 1
      while cjkStart > 0 && isCJKUnifiedIdeograph(scalars[cjkStart - 1]) {
        cjkStart -= 1
      }
      let cjkScalars = Array(scalars[cjkStart...])
      for len in [4, 3, 2, 1] where cjkScalars.count >= len {
        appendUnique(String(String.UnicodeScalarView(cjkScalars[(cjkScalars.count - len)...])))
      }
      if cjkStart > 0 && contiguousTail.count <= 16 {
        appendUnique(contiguousTail)
      }
    } else {
      var asciiStart = scalars.count - 1
      while asciiStart > 0 && !isCJKUnifiedIdeograph(scalars[asciiStart - 1]) {
        asciiStart -= 1
      }
      let asciiTail = String(String.UnicodeScalarView(scalars[asciiStart...]))
      if asciiTail.count >= 2 {
        appendUnique(asciiTail)
      }
      if asciiStart > 0 && contiguousTail.count <= 16 {
        appendUnique(contiguousTail)
      }
    }
    return prefixes
  }

  private static func upperPrefixBound(_ lowerPrefix: String) -> String {
    var scalars = Array(lowerPrefix.unicodeScalars)
    while let last = scalars.popLast() {
      var nextVal = last.value + 1
      if nextVal >= 0xD800 && nextVal <= 0xDFFF {
        nextVal = 0xE000
      }
      if nextVal <= 0x10FFFF, let nextScalar = UnicodeScalar(nextVal) {
        scalars.append(nextScalar)
        return String(String.UnicodeScalarView(scalars))
      }
    }
    return lowerPrefix + "\u{10FFFF}"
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

    try UserHabitStore.configureAndEnsureSchema(on: opened)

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

    var lqStmt: OpaquePointer?
    let lqRC = sqlite3_prepare_v2(
      opened,
      """
      SELECT candidate, freq, last_used FROM user_predictions
      WHERE LOWER(context) = LOWER(?)
      ORDER BY freq DESC, last_used DESC
      LIMIT ?;
      """,
      -1,
      &lqStmt,
      nil
    )
    guard lqRC == SQLITE_OK, let preparedLQ = lqStmt else {
      throw PredictionError.sqliteExecutionFailed(
        code: lqRC,
        message: String(cString: sqlite3_errmsg(opened))
      )
    }
    self.userLowerQueryStmt = preparedLQ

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

    var lpStmt: OpaquePointer?
    let lpRC = sqlite3_prepare_v2(
      opened,
      """
      SELECT term, freq, last_used FROM user_lexicon
      WHERE lower_term >= ? AND lower_term < ?
      ORDER BY freq DESC, last_used DESC
      LIMIT ?;
      """,
      -1,
      &lpStmt,
      nil
    )
    guard lpRC == SQLITE_OK, let preparedLP = lpStmt else {
      throw PredictionError.sqliteExecutionFailed(
        code: lpRC,
        message: String(cString: sqlite3_errmsg(opened))
      )
    }
    self.lexiconPrefixStmt = preparedLP

    var luStmt: OpaquePointer?
    let luRC = sqlite3_prepare_v2(
      opened,
      """
      INSERT INTO user_lexicon (term, lower_term, freq, last_used)
      VALUES (?, ?, 1, ?)
      ON CONFLICT(term) DO UPDATE SET
          freq = freq + 1,
          last_used = excluded.last_used;
      """,
      -1,
      &luStmt,
      nil
    )
    guard luRC == SQLITE_OK, let preparedLU = luStmt else {
      throw PredictionError.sqliteExecutionFailed(
        code: luRC,
        message: String(cString: sqlite3_errmsg(opened))
      )
    }
    self.lexiconUpsertStmt = preparedLU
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
    if let stmt = userLowerQueryStmt {
      sqlite3_finalize(stmt)
      userLowerQueryStmt = nil
    }
    if let stmt = userUpsertStmt {
      sqlite3_finalize(stmt)
      userUpsertStmt = nil
    }
    if let stmt = lexiconPrefixStmt {
      sqlite3_finalize(stmt)
      lexiconPrefixStmt = nil
    }
    if let stmt = lexiconUpsertStmt {
      sqlite3_finalize(stmt)
      lexiconUpsertStmt = nil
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

  private func queryUserUnsafe(context: String, limit: Int, caseInsensitive: Bool = false) -> [(String, Int, Int64)] {
    guard let stmt = caseInsensitive ? userLowerQueryStmt : userQueryStmt else { return [] }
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

  private func queryLexiconPrefixUnsafe(lowerPrefix: String, limit: Int) -> [(String, Int, Int64)] {
    guard let stmt = lexiconPrefixStmt, !lowerPrefix.isEmpty else { return [] }
    let upper = Self.upperPrefixBound(lowerPrefix)
    sqlite3_reset(stmt)
    sqlite3_clear_bindings(stmt)
    _ = lowerPrefix.withCString { sqlite3_bind_text(stmt, 1, $0, -1, sqliteTransientDestructor) }
    _ = upper.withCString { sqlite3_bind_text(stmt, 2, $0, -1, sqliteTransientDestructor) }
    sqlite3_bind_int(stmt, 3, Int32(limit))

    var rows: [(String, Int, Int64)] = []
    rows.reserveCapacity(limit)
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let textPtr = sqlite3_column_text(stmt, 0) {
        let term = String(cString: textPtr)
        let freq = Int(sqlite3_column_int(stmt, 1))
        let lastUsed = sqlite3_column_int64(stmt, 2)
        rows.append((term, freq, lastUsed))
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
    cjkTail: String,
    mixedInfo: MixedContextInfo,
    limit: Int,
    minBeforeFallback: Int,
    nowTs: Int64
  ) -> [PredictionCandidate] {
    var merged: [String: MergedEntry] = [:]
    merged.reserveCapacity(limit + 8)
    var queriedUserContexts = Set<String>()
    var referenceTopStatic = 4_000

    let tailChars = Array(cjkTail)
    let tailCount = tailChars.count

    // 1. Multi-level exact CJK probe: 4-char -> 3-char -> 2-char
    if tailCount > 0 {
      for length in [4, 3, 2] where tailCount >= length {
        let ctx = String(tailChars[(tailCount - length)...])
        queriedUserContexts.insert(ctx)
        let corpusHits = queryCorpusUnsafe(context: ctx, limit: limit + 4)
        let userHits = queryUserUnsafe(context: ctx, limit: limit)

        let lenBonus = 200 * (length - 2)
        let topStatic = corpusHits.map { $0.1 + lenBonus }.max() ?? 4_000
        if length == min(tailCount, 4) || topStatic > referenceTopStatic {
          referenceTopStatic = max(referenceTopStatic, topStatic)
        }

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
        queriedUserContexts.insert(ctx1)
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
    }

    // 3. Mixed-script / ASCII / digit `user_predictions` next-word lookup
    let mixedKeys = Self.extractContextKeys(from: mixedInfo.strippedSpaceTail)
    for ctx in mixedKeys where !Self.isAllCJK(ctx) && !queriedUserContexts.contains(ctx) {
      queriedUserContexts.insert(ctx)
      let exactHits = queryUserUnsafe(context: ctx, limit: limit, caseInsensitive: false)
      let hits = exactHits.isEmpty && !Self.isAllCJK(ctx)
        ? queryUserUnsafe(context: ctx, limit: limit, caseInsensitive: true)
        : exactHits
      for (cand, freq, lastUsed) in hits {
        let ageDays = max(0.0, Double(nowTs - lastUsed) / 86_400.0)
        let decay = exp(-ageDays / 60.0)
        if let existing = merged[cand] {
          let boost = Int(Double(referenceTopStatic) * (0.45 + 0.30 * log(1.0 + Double(freq))) * decay)
          merged[cand] = MergedEntry(
            score: existing.score + boost,
            source: .userAdapted,
            matchedContext: ctx
          )
        } else {
          let userScore = Int(Double(referenceTopStatic) * (0.62 + 0.38 * log(1.0 + Double(freq))) * decay)
          merged[cand] = MergedEntry(
            score: userScore,
            source: .userAdapted,
            matchedContext: ctx
          )
        }
      }
    }

    // 4. Whole-word auto-split & prefix completion from `user_lexicon` (`aaabbbb` -> `aaa` suggests `bbbb`)
    if !mixedInfo.hadTrailingSpace && !mixedInfo.contiguousTail.isEmpty {
      let prefixes = Self.extractLexiconPrefixes(from: mixedInfo.contiguousTail)
      for prefix in prefixes {
        let pLower = prefix.lowercased()
        let lexHits = queryLexiconPrefixUnsafe(lowerPrefix: pLower, limit: limit + 6)
        for (term, freq, lastUsed) in lexHits {
          guard term.count > prefix.count, term.lowercased().hasPrefix(pLower) else { continue }
          let suffix = String(term.dropFirst(prefix.count))
          guard !suffix.isEmpty else { continue }

          let ageDays = max(0.0, Double(nowTs - lastUsed) / 86_400.0)
          let decay = exp(-ageDays / 60.0)

          let promoted = freq >= _wholeWordPromotionThreshold
          let score: Int
          let source: PredictionSource
          if promoted {
            score = Int(Double(referenceTopStatic) * (0.68 + 0.38 * log(1.0 + Double(freq))) * decay)
              + 120 * min(prefix.count, 6)
            source = .userAdapted
          } else {
            // Below threshold (1..3 times): gentle low-weight fallback strictly below top corpus hits
            score = Int((320.0 + 110.0 * log(1.0 + Double(freq))) * decay)
            source = .fallback
          }

          if let existing = merged[suffix] {
            if promoted {
              let nextScore = max(existing.score + 400, score)
              merged[suffix] = MergedEntry(score: nextScore, source: .userAdapted, matchedContext: prefix)
            } else if score > existing.score {
              merged[suffix] = MergedEntry(score: score, source: source, matchedContext: prefix)
            }
          } else {
            merged[suffix] = MergedEntry(score: score, source: source, matchedContext: prefix)
          }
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

  private func recordCommitUnsafe(prevMixed: MixedContextInfo, committedWord: String, timestamp: Int64) {
    guard let db = userDB, let stmt = userUpsertStmt else { return }
    let keys = Self.extractContextKeys(from: prevMixed.strippedSpaceTail)

    var lexiconTerms: [String] = []
    if committedWord.count >= 3 {
      lexiconTerms.append(committedWord)
    }
    if !prevMixed.hadTrailingSpace && !prevMixed.contiguousTail.isEmpty {
      let tail = prevMixed.contiguousTail
      let prefixSlice: String
      if let last = tail.unicodeScalars.last, Self.isCJKUnifiedIdeograph(last) {
        let cjk = Array(tail)
        prefixSlice = String(cjk.suffix(4))
      } else {
        prefixSlice = tail
      }
      let combined = prefixSlice + committedWord
      if combined.count >= 3 && combined.count <= 24 && Self.isValidLearnedTerm(combined) && !lexiconTerms.contains(combined) {
        lexiconTerms.append(combined)
      }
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

    if !hadError, let lexStmt = lexiconUpsertStmt {
      for term in lexiconTerms {
        let lower = term.lowercased()
        sqlite3_reset(lexStmt)
        sqlite3_clear_bindings(lexStmt)
        _ = term.withCString { sqlite3_bind_text(lexStmt, 1, $0, -1, sqliteTransientDestructor) }
        _ = lower.withCString { sqlite3_bind_text(lexStmt, 2, $0, -1, sqliteTransientDestructor) }
        sqlite3_bind_int64(lexStmt, 3, timestamp)
        if sqlite3_step(lexStmt) != SQLITE_DONE {
          hadError = true
          break
        }
      }
      sqlite3_reset(lexStmt)
    }

    if hadError || sqlite3_exec(db, "COMMIT;", nil, nil, nil) != SQLITE_OK {
      _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
      return
    }

    writeCountSincePrune += keys.count + lexiconTerms.count
    if writeCountSincePrune >= 128 {
      writeCountSincePrune = 0
      pruneUserDBIfNeededUnsafe()
    }
  }

  private func recordLexiconTermsUnsafe(_ terms: [String], timestamp: Int64) {
    guard let db = userDB, let lexStmt = lexiconUpsertStmt, !terms.isEmpty else { return }
    guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { return }

    var hadError = false
    for term in terms {
      let lower = term.lowercased()
      sqlite3_reset(lexStmt)
      sqlite3_clear_bindings(lexStmt)
      _ = term.withCString { sqlite3_bind_text(lexStmt, 1, $0, -1, sqliteTransientDestructor) }
      _ = lower.withCString { sqlite3_bind_text(lexStmt, 2, $0, -1, sqliteTransientDestructor) }
      sqlite3_bind_int64(lexStmt, 3, timestamp)
      if sqlite3_step(lexStmt) != SQLITE_DONE {
        hadError = true
        break
      }
    }
    sqlite3_reset(lexStmt)

    if hadError || sqlite3_exec(db, "COMMIT;", nil, nil, nil) != SQLITE_OK {
      _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
      return
    }

    writeCountSincePrune += terms.count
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

  private func userLexiconRowCountUnsafe() -> Int {
    guard let db = userDB else { return 0 }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM user_lexicon;", -1, &stmt, nil) == SQLITE_OK else {
      return 0
    }
    defer { sqlite3_finalize(stmt) }
    return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
  }

  private func pruneUserDBIfNeededUnsafe() {
    guard let db = userDB else { return }
    let count = userRowCountUnsafe()
    if count > maxUserRows {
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

    let lexCount = userLexiconRowCountUnsafe()
    if lexCount > maxLexiconRows {
      let toDelete = max(pruneBatchSize / 2, lexCount - maxLexiconRows)
      let sql = """
      DELETE FROM user_lexicon
      WHERE term IN (
          SELECT term FROM user_lexicon
          ORDER BY freq ASC, last_used ASC
          LIMIT \(toDelete)
      );
      """
      _ = sqlite3_exec(db, sql, nil, nil, nil)
    }
  }
}
