import Foundation
import SQLite3

/// Errors raised by local SQLite-backed stores in `HamsterPanelsCore`.
public enum PanelsStorageError: Error, LocalizedError, Equatable {
  case openFailed(message: String)
  case prepareFailed(message: String)
  case stepFailed(message: String)
  case executionFailed(message: String)

  public var errorDescription: String? {
    switch self {
    case .openFailed(let message): return "SQLite open failed: \(message)"
    case .prepareFailed(let message): return "SQLite prepare failed: \(message)"
    case .stepFailed(let message): return "SQLite step failed: \(message)"
    case .executionFailed(let message): return "SQLite execution failed: \(message)"
    }
  }
}

/// Low-memory, thread-safe internal SQLite3 connection wrapper tuned for iOS Keyboard Extensions.
///
/// Enforces strict RAM PRAGMAs on open:
/// - `PRAGMA cache_size = -512;` (max 512 KiB page cache)
/// - `PRAGMA mmap_size = 0;` (no virtual memory mapping bloat)
/// - `PRAGMA journal_mode = WAL;` (safe concurrent reads across app + keyboard extension)
final class SQLiteConnection {
  static let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

  private var db: OpaquePointer?
  private let lock = NSLock()

  init(path: String) throws {
    if path != ":memory:" {
      let parentURL = URL(fileURLWithPath: path).deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
    }

    var handle: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
    let rc = sqlite3_open_v2(path, &handle, flags, nil)
    guard rc == SQLITE_OK, let opened = handle else {
      let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
      if let handle { sqlite3_close_v2(handle) }
      throw PanelsStorageError.openFailed(message: message)
    }

    self.db = opened
    sqlite3_busy_timeout(opened, 2000)

    try configureLowMemoryPragmas()
  }

  deinit {
    lock.lock()
    if let handle = db {
      sqlite3_close_v2(handle)
      db = nil
    }
    lock.unlock()
  }

  /// Executes a closure holding the internal connection lock.
  func withLockedHandle<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
    lock.lock()
    defer { lock.unlock() }
    guard let handle = db else {
      throw PanelsStorageError.openFailed(message: "Database connection already closed")
    }
    return try body(handle)
  }

  /// Executes one or more semicolon-separated SQL statements without returning rows.
  func execute(_ sql: String) throws {
    try withLockedHandle { handle in
      try Self.executeLocked(sql, on: handle)
    }
  }

  /// Runs a block inside an explicit SQLite transaction (`BEGIN IMMEDIATE` ... `COMMIT` / `ROLLBACK`).
  func inTransaction<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
    try withLockedHandle { handle in
      try Self.executeLocked("BEGIN IMMEDIATE;", on: handle)
      do {
        let result = try body(handle)
        try Self.executeLocked("COMMIT;", on: handle)
        return result
      } catch {
        try? Self.executeLocked("ROLLBACK;", on: handle)
        throw error
      }
    }
  }

  /// Reads back configured PRAGMA values (used for memory-budget verification tests).
  func readPragmaDiagnostics() throws -> (cacheSize: Int, mmapSize: Int, journalMode: String) {
    try withLockedHandle { handle in
      let cacheSize = Int(try Self.scalarInt64Locked("PRAGMA cache_size;", on: handle) ?? 0)
      let mmapSize = Int(try Self.scalarInt64Locked("PRAGMA mmap_size;", on: handle) ?? 0)
      let journalMode = try Self.scalarStringLocked("PRAGMA journal_mode;", on: handle) ?? ""
      return (cacheSize, mmapSize, journalMode)
    }
  }

  // MARK: - Locked Helpers

  static func executeLocked(_ sql: String, on handle: OpaquePointer) throws {
    var errorPointer: UnsafeMutablePointer<CChar>?
    let rc = sqlite3_exec(handle, sql, nil, nil, &errorPointer)
    if rc != SQLITE_OK {
      let message: String
      if let err = errorPointer {
        message = String(cString: err)
        sqlite3_free(err)
      } else {
        message = String(cString: sqlite3_errmsg(handle))
      }
      throw PanelsStorageError.executionFailed(message: message)
    }
  }

  static func prepareLocked(_ sql: String, on handle: OpaquePointer) throws -> OpaquePointer {
    var statement: OpaquePointer?
    let rc = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
    guard rc == SQLITE_OK, let stmt = statement else {
      throw PanelsStorageError.prepareFailed(message: String(cString: sqlite3_errmsg(handle)))
    }
    return stmt
  }

  static func scalarInt64Locked(_ sql: String, on handle: OpaquePointer) throws -> Int64? {
    let stmt = try prepareLocked(sql, on: handle)
    defer { sqlite3_finalize(stmt) }
    let rc = sqlite3_step(stmt)
    if rc == SQLITE_ROW {
      return sqlite3_column_int64(stmt, 0)
    }
    if rc == SQLITE_DONE {
      return nil
    }
    throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(handle)))
  }

  static func scalarStringLocked(_ sql: String, on handle: OpaquePointer) throws -> String? {
    let stmt = try prepareLocked(sql, on: handle)
    defer { sqlite3_finalize(stmt) }
    let rc = sqlite3_step(stmt)
    if rc == SQLITE_ROW {
      guard let cStr = sqlite3_column_text(stmt, 0) else { return nil }
      return String(cString: cStr)
    }
    if rc == SQLITE_DONE {
      return nil
    }
    throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(handle)))
  }

  static func bindText(_ value: String, at index: Int32, in stmt: OpaquePointer) {
    _ = value.withCString { cStr in
      sqlite3_bind_text(stmt, index, cStr, -1, transientDestructor)
    }
  }

  static func bindOptionalText(_ value: String?, at index: Int32, in stmt: OpaquePointer) {
    if let value {
      bindText(value, at: index, in: stmt)
    } else {
      sqlite3_bind_null(stmt, index)
    }
  }

  static func columnString(_ stmt: OpaquePointer, index: Int32) -> String {
    guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
    return String(cString: cStr)
  }

  static func columnOptionalString(_ stmt: OpaquePointer, index: Int32) -> String? {
    guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
          let cStr = sqlite3_column_text(stmt, index) else {
      return nil
    }
    return String(cString: cStr)
  }

  /// Escapes SQLite LIKE wildcards (`\`, `%`, `_`) for use with `ESCAPE '\'`.
  static func escapeLikePattern(_ query: String) -> String {
    query
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "%", with: "\\%")
      .replacingOccurrences(of: "_", with: "\\_")
  }

  // MARK: - Private

  private func configureLowMemoryPragmas() throws {
    try execute(
      """
      PRAGMA cache_size = -512;
      PRAGMA mmap_size = 0;
      PRAGMA journal_mode = WAL;
      PRAGMA synchronous = NORMAL;
      PRAGMA temp_store = FILE;
      PRAGMA foreign_keys = ON;
      """
    )
  }
}
