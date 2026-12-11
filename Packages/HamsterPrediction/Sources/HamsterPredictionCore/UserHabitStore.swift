import Foundation
import SQLite3

private let habitSqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Standalone low-memory SQLite manager for `user_predict.sqlite` (`user_predictions` & `user_lexicon`).
///
/// Designed for the main app's habit management UI and import/export workflows without loading
/// the bundled 6.5 MB read-only `predict.sqlite`. Uses identical PRAGMAs (`cache_size = -256`,
/// `mmap_size = 0`, `WAL`, `busy_timeout = 50`) for safe concurrent access with the keyboard extension.
public final class UserHabitStore: @unchecked Sendable {
  public static let defaultFilename = "user_predict.sqlite"

  private let queue = DispatchQueue(label: "com.smartinput.prediction.userhabits", qos: .userInitiated)
  private var db: OpaquePointer?

  public init(databaseURL: URL) throws {
    let dir = databaseURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    var opened: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
    let rc = sqlite3_open_v2(databaseURL.path, &opened, flags, nil)
    guard rc == SQLITE_OK, let handle = opened else {
      let msg = opened.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
      if let opened { sqlite3_close(opened) }
      throw PredictionError.sqliteOpenFailed(path: databaseURL.path, code: rc, message: msg)
    }
    self.db = handle

    do {
      try Self.configureAndEnsureSchema(on: handle)
    } catch {
      sqlite3_close(handle)
      self.db = nil
      throw error
    }
  }

  deinit {
    if let db {
      sqlite3_close(db)
      self.db = nil
    }
  }

  public func close() {
    queue.sync {
      if let db = self.db {
        sqlite3_close(db)
        self.db = nil
      }
    }
  }

  /// Ensures both `user_predictions` and `user_lexicon` schemas and indexes exist on `db`.
  public static func configureAndEnsureSchema(on db: OpaquePointer) throws {
    try execStatic(db, sql: "PRAGMA journal_mode = WAL;")
    try execStatic(db, sql: "PRAGMA synchronous = NORMAL;")
    try execStatic(db, sql: "PRAGMA mmap_size = 0;")
    try execStatic(db, sql: "PRAGMA cache_size = -256;")
    try execStatic(db, sql: "PRAGMA busy_timeout = 50;")
    try execStatic(db, sql: "PRAGMA temp_store = MEMORY;")

    try execStatic(
      db,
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
    try execStatic(
      db,
      sql: """
      CREATE INDEX IF NOT EXISTS idx_user_pred_ctx_rank
          ON user_predictions (context, freq DESC, last_used DESC);
      """
    )
    try execStatic(
      db,
      sql: """
      CREATE INDEX IF NOT EXISTS idx_user_pred_lru
          ON user_predictions (last_used ASC);
      """
    )
    try execStatic(
      db,
      sql: """
      CREATE TABLE IF NOT EXISTS user_lexicon (
          term       TEXT    NOT NULL PRIMARY KEY,
          lower_term TEXT    NOT NULL,
          freq       INTEGER NOT NULL DEFAULT 1,
          last_used  INTEGER NOT NULL
      ) WITHOUT ROWID;
      """
    )
    try execStatic(
      db,
      sql: """
      CREATE INDEX IF NOT EXISTS idx_user_lexicon_lower
          ON user_lexicon (lower_term, freq DESC, last_used DESC);
      """
    )
    try execStatic(
      db,
      sql: """
      CREATE INDEX IF NOT EXISTS idx_user_lexicon_lru
          ON user_lexicon (last_used ASC);
      """
    )
  }

  public func counts() throws -> (habits: Int, lexicon: Int) {
    try queue.sync {
      guard let db else { return (0, 0) }
      let h = try scalarInt(db, sql: "SELECT COUNT(*) FROM user_predictions;")
      let l = try scalarInt(db, sql: "SELECT COUNT(*) FROM user_lexicon;")
      return (h, l)
    }
  }

  public func fetchHabits(searchQuery: String? = nil, limit: Int = 500) throws -> [UserHabitRecord] {
    try queue.sync {
      guard let db else { return [] }
      let q = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let hasQuery = !q.isEmpty
      let sql = hasQuery
        ? """
          SELECT context, candidate, freq, last_used FROM user_predictions
          WHERE context LIKE ? ESCAPE '\\' OR candidate LIKE ? ESCAPE '\\'
          ORDER BY freq DESC, last_used DESC
          LIMIT ?;
          """
        : """
          SELECT context, candidate, freq, last_used FROM user_predictions
          ORDER BY freq DESC, last_used DESC
          LIMIT ?;
          """
      var stmt: OpaquePointer?
      let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
      guard rc == SQLITE_OK, let stmt else {
        throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(stmt) }

      if hasQuery {
        let pat = "%\(escapeLike(q))%"
        _ = pat.withCString { sqlite3_bind_text(stmt, 1, $0, -1, habitSqliteTransient) }
        _ = pat.withCString { sqlite3_bind_text(stmt, 2, $0, -1, habitSqliteTransient) }
        sqlite3_bind_int(stmt, 3, Int32(max(1, min(limit, 20_000))))
      } else {
        sqlite3_bind_int(stmt, 1, Int32(max(1, min(limit, 20_000))))
      }

      var rows: [UserHabitRecord] = []
      while true {
        let stepRC = sqlite3_step(stmt)
        if stepRC == SQLITE_ROW {
          let ctx = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
          let cand = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
          let freq = Int(sqlite3_column_int(stmt, 2))
          let lastUsed = sqlite3_column_int64(stmt, 3)
          rows.append(UserHabitRecord(context: ctx, candidate: cand, freq: freq, lastUsed: lastUsed))
        } else if stepRC == SQLITE_DONE {
          break
        } else {
          throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
      }
      return rows
    }
  }

  public func fetchLexicon(searchQuery: String? = nil, limit: Int = 500) throws -> [UserLexiconRecord] {
    try queue.sync {
      guard let db else { return [] }
      let q = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let hasQuery = !q.isEmpty
      let sql = hasQuery
        ? """
          SELECT term, freq, last_used FROM user_lexicon
          WHERE term LIKE ? ESCAPE '\\' OR lower_term LIKE ? ESCAPE '\\'
          ORDER BY freq DESC, last_used DESC
          LIMIT ?;
          """
        : """
          SELECT term, freq, last_used FROM user_lexicon
          ORDER BY freq DESC, last_used DESC
          LIMIT ?;
          """
      var stmt: OpaquePointer?
      let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
      guard rc == SQLITE_OK, let stmt else {
        throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(stmt) }

      if hasQuery {
        let pat = "%\(escapeLike(q))%"
        let patLower = "%\(escapeLike(q.lowercased()))%"
        _ = pat.withCString { sqlite3_bind_text(stmt, 1, $0, -1, habitSqliteTransient) }
        _ = patLower.withCString { sqlite3_bind_text(stmt, 2, $0, -1, habitSqliteTransient) }
        sqlite3_bind_int(stmt, 3, Int32(max(1, min(limit, 20_000))))
      } else {
        sqlite3_bind_int(stmt, 1, Int32(max(1, min(limit, 20_000))))
      }

      var rows: [UserLexiconRecord] = []
      while true {
        let stepRC = sqlite3_step(stmt)
        if stepRC == SQLITE_ROW {
          let term = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
          let freq = Int(sqlite3_column_int(stmt, 1))
          let lastUsed = sqlite3_column_int64(stmt, 2)
          rows.append(UserLexiconRecord(term: term, freq: freq, lastUsed: lastUsed))
        } else if stepRC == SQLITE_DONE {
          break
        } else {
          throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
      }
      return rows
    }
  }

  public func upsertHabit(
    context: String,
    candidate: String,
    freq: Int = 4,
    lastUsed: Int64 = Int64(Date().timeIntervalSince1970),
    merge: Bool = true
  ) throws {
    let ctx = context.trimmingCharacters(in: .whitespacesAndNewlines)
    let cand = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ctx.isEmpty, !cand.isEmpty else { return }

    try queue.sync {
      guard let db else { return }
      let sql = merge
        ? """
          INSERT INTO user_predictions (context, candidate, freq, last_used)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(context, candidate) DO UPDATE SET
              freq = freq + excluded.freq,
              last_used = MAX(last_used, excluded.last_used);
          """
        : """
          INSERT INTO user_predictions (context, candidate, freq, last_used)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(context, candidate) DO UPDATE SET
              freq = excluded.freq,
              last_used = excluded.last_used;
          """
      var stmt: OpaquePointer?
      let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
      guard rc == SQLITE_OK, let stmt else {
        throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(stmt) }
      _ = ctx.withCString { sqlite3_bind_text(stmt, 1, $0, -1, habitSqliteTransient) }
      _ = cand.withCString { sqlite3_bind_text(stmt, 2, $0, -1, habitSqliteTransient) }
      sqlite3_bind_int(stmt, 3, Int32(max(1, freq)))
      sqlite3_bind_int64(stmt, 4, lastUsed)
      let stepRC = sqlite3_step(stmt)
      guard stepRC == SQLITE_DONE else {
        throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  public func upsertLexicon(
    term rawTerm: String,
    freq: Int = 4,
    lastUsed: Int64 = Int64(Date().timeIntervalSince1970),
    merge: Bool = true
  ) throws {
    let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return }

    try queue.sync {
      guard let db else { return }
      let sql = merge
        ? """
          INSERT INTO user_lexicon (term, lower_term, freq, last_used)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(term) DO UPDATE SET
              freq = freq + excluded.freq,
              last_used = MAX(last_used, excluded.last_used);
          """
        : """
          INSERT INTO user_lexicon (term, lower_term, freq, last_used)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(term) DO UPDATE SET
              freq = excluded.freq,
              last_used = excluded.last_used;
          """
      var stmt: OpaquePointer?
      let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
      guard rc == SQLITE_OK, let stmt else {
        throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(stmt) }
      let lower = term.lowercased()
      _ = term.withCString { sqlite3_bind_text(stmt, 1, $0, -1, habitSqliteTransient) }
      _ = lower.withCString { sqlite3_bind_text(stmt, 2, $0, -1, habitSqliteTransient) }
      sqlite3_bind_int(stmt, 3, Int32(max(1, freq)))
      sqlite3_bind_int64(stmt, 4, lastUsed)
      let stepRC = sqlite3_step(stmt)
      guard stepRC == SQLITE_DONE else {
        throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  public func deleteHabit(context: String, candidate: String) throws {
    try queue.sync {
      guard let db else { return }
      var stmt: OpaquePointer?
      let rc = sqlite3_prepare_v2(
        db,
        "DELETE FROM user_predictions WHERE context = ? AND candidate = ?;",
        -1,
        &stmt,
        nil
      )
      guard rc == SQLITE_OK, let stmt else {
        throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(stmt) }
      _ = context.withCString { sqlite3_bind_text(stmt, 1, $0, -1, habitSqliteTransient) }
      _ = candidate.withCString { sqlite3_bind_text(stmt, 2, $0, -1, habitSqliteTransient) }
      let stepRC = sqlite3_step(stmt)
      guard stepRC == SQLITE_DONE else {
        throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  public func deleteLexicon(term: String) throws {
    try queue.sync {
      guard let db else { return }
      var stmt: OpaquePointer?
      let rc = sqlite3_prepare_v2(
        db,
        "DELETE FROM user_lexicon WHERE term = ?;",
        -1,
        &stmt,
        nil
      )
      guard rc == SQLITE_OK, let stmt else {
        throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(stmt) }
      _ = term.withCString { sqlite3_bind_text(stmt, 1, $0, -1, habitSqliteTransient) }
      let stepRC = sqlite3_step(stmt)
      guard stepRC == SQLITE_DONE else {
        throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  /// Imports habits and lexicon entries in a single atomic transaction (`merge: true` accumulates freqs;
  /// `replace: true` replaces existing records cleanly).
  public func importRecords(
    habits: [UserHabitRecord],
    lexicon: [UserLexiconRecord],
    replaceExisting: Bool
  ) throws {
    try queue.sync {
      guard let db else { return }
      try Self.execStatic(db, sql: "BEGIN IMMEDIATE;")
      do {
        if replaceExisting {
          try Self.execStatic(db, sql: "DELETE FROM user_predictions;")
          try Self.execStatic(db, sql: "DELETE FROM user_lexicon;")
        }

        let habitSQL = """
          INSERT INTO user_predictions (context, candidate, freq, last_used)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(context, candidate) DO UPDATE SET
              freq = freq + excluded.freq,
              last_used = MAX(last_used, excluded.last_used);
          """
        var hStmt: OpaquePointer?
        let hRC = sqlite3_prepare_v2(db, habitSQL, -1, &hStmt, nil)
        guard hRC == SQLITE_OK, let hStmt else {
          throw PredictionError.sqliteExecutionFailed(code: hRC, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(hStmt) }

        for item in habits {
          let ctx = item.context.trimmingCharacters(in: .whitespacesAndNewlines)
          let cand = item.candidate.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !ctx.isEmpty, !cand.isEmpty else { continue }
          sqlite3_reset(hStmt)
          sqlite3_clear_bindings(hStmt)
          _ = ctx.withCString { sqlite3_bind_text(hStmt, 1, $0, -1, habitSqliteTransient) }
          _ = cand.withCString { sqlite3_bind_text(hStmt, 2, $0, -1, habitSqliteTransient) }
          sqlite3_bind_int(hStmt, 3, Int32(max(1, item.freq)))
          sqlite3_bind_int64(hStmt, 4, item.lastUsed)
          let stepRC = sqlite3_step(hStmt)
          guard stepRC == SQLITE_DONE else {
            throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
          }
        }

        let lexSQL = """
          INSERT INTO user_lexicon (term, lower_term, freq, last_used)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(term) DO UPDATE SET
              freq = freq + excluded.freq,
              last_used = MAX(last_used, excluded.last_used);
          """
        var lStmt: OpaquePointer?
        let lRC = sqlite3_prepare_v2(db, lexSQL, -1, &lStmt, nil)
        guard lRC == SQLITE_OK, let lStmt else {
          throw PredictionError.sqliteExecutionFailed(code: lRC, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(lStmt) }

        for entry in lexicon {
          let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !term.isEmpty else { continue }
          let lower = term.lowercased()
          sqlite3_reset(lStmt)
          sqlite3_clear_bindings(lStmt)
          _ = term.withCString { sqlite3_bind_text(lStmt, 1, $0, -1, habitSqliteTransient) }
          _ = lower.withCString { sqlite3_bind_text(lStmt, 2, $0, -1, habitSqliteTransient) }
          sqlite3_bind_int(lStmt, 3, Int32(max(1, entry.freq)))
          sqlite3_bind_int64(lStmt, 4, entry.lastUsed)
          let stepRC = sqlite3_step(lStmt)
          guard stepRC == SQLITE_DONE else {
            throw PredictionError.sqliteExecutionFailed(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
          }
        }

        try Self.execStatic(db, sql: "COMMIT;")
      } catch {
        _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        throw error
      }
    }
  }

  public func clearAll() throws {
    try queue.sync {
      guard let db else { return }
      try Self.execStatic(db, sql: "DELETE FROM user_predictions;")
      try Self.execStatic(db, sql: "DELETE FROM user_lexicon;")
    }
  }

  // MARK: - Private Helpers

  private static func execStatic(_ db: OpaquePointer, sql: String) throws {
    var errMsg: UnsafeMutablePointer<CChar>?
    let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
    if rc != SQLITE_OK {
      let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
      sqlite3_free(errMsg)
      throw PredictionError.sqliteExecutionFailed(code: rc, message: msg)
    }
  }

  private func scalarInt(_ db: OpaquePointer, sql: String) throws -> Int {
    var stmt: OpaquePointer?
    let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard rc == SQLITE_OK, let stmt else {
      throw PredictionError.sqliteExecutionFailed(code: rc, message: String(cString: sqlite3_errmsg(db)))
    }
    defer { sqlite3_finalize(stmt) }
    return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
  }

  private func escapeLike(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "%", with: "\\%")
      .replacingOccurrences(of: "_", with: "\\_")
  }
}
