import Foundation
import SQLite3

/// A locally stored clipboard history record.
public struct ClipboardItem: Identifiable, Codable, Equatable, Sendable {
  public let id: Int64
  public let text: String
  public let createdAt: Date
  public var isPinned: Bool
  public let isOTP: Bool
  public let otpCode: String?

  public init(
    id: Int64,
    text: String,
    createdAt: Date,
    isPinned: Bool,
    isOTP: Bool,
    otpCode: String?
  ) {
    self.id = id
    self.text = text
    self.createdAt = createdAt
    self.isPinned = isPinned
    self.isOTP = isOTP
    self.otpCode = otpCode
  }
}

/// Offline-only, SQLite-backed local clipboard history store designed for iOS Keyboard Extensions.
///
/// Key guarantees:
/// - Strict low-memory SQLite PRAGMAs (`cache_size = -512`, `mmap_size = 0`, `journal_mode = WAL`).
/// - Entry text is bounded to 8 KiB (`maxEntryUTF8Bytes`) at valid UTF-8 character boundaries.
/// - Deduplicates identical text by bumping `createdAt` while preserving `isPinned`.
/// - Caps unpinned items cleanly at `maxHistory` (default 100) without silently deleting pinned entries.
public final class ClipboardHistoryStore: @unchecked Sendable {
  /// Maximum UTF-8 byte length retained per clipboard entry (8 KiB) for keyboard extension RAM safety.
  public static let maxEntryUTF8Bytes = 8 * 1024
  public static let defaultMaxHistory = 100
  public static let defaultFilename = "clipboard_history.sqlite"

  private let connection: SQLiteConnection
  private let limitLock = NSLock()
  private var _maxHistory: Int

  public var maxHistory: Int {
    limitLock.lock()
    defer { limitLock.unlock() }
    return _maxHistory
  }

  public init(databaseURL: URL, maxHistory: Int = ClipboardHistoryStore.defaultMaxHistory) throws {
    self._maxHistory = max(1, maxHistory)
    self.connection = try SQLiteConnection(path: databaseURL.path)
    try createSchema()
  }

  public init(inMemory: Bool = true, maxHistory: Int = ClipboardHistoryStore.defaultMaxHistory) throws {
    self._maxHistory = max(1, maxHistory)
    let path = inMemory
      ? ":memory:"
      : AppGroupResolver.shared.databaseURL(filename: Self.defaultFilename).path
    self.connection = try SQLiteConnection(path: path)
    try createSchema()
  }

  /// Opens the shared App Group clipboard SQLite store (falling back safely if unprovisioned).
  public static func makeShared(maxHistory: Int = ClipboardHistoryStore.defaultMaxHistory) throws -> ClipboardHistoryStore {
    let url = AppGroupResolver.shared.databaseURL(filename: defaultFilename)
    return try ClipboardHistoryStore(databaseURL: url, maxHistory: maxHistory)
  }

  // MARK: - CRUD & Maintenance

  /// Inserts a clipboard entry or bumps the timestamp of an existing identical entry (dedup).
  /// Returns `nil` for empty or whitespace-only text.
  @discardableResult
  public func upsert(
    text rawText: String,
    createdAt: Date = Date(),
    isOTP: Bool = false,
    otpCode: String? = nil
  ) throws -> ClipboardItem? {
    guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }

    let boundedText = Self.truncateUTF8(rawText, maxBytes: Self.maxEntryUTF8Bytes)
    let timestamp = createdAt.timeIntervalSince1970
    let normalizedOTPCode = isOTP ? otpCode : nil
    let currentLimit = maxHistory

    return try connection.inTransaction { db in
      let upsertSQL = """
        INSERT INTO clipboard_items (text, created_at, is_pinned, is_otp, otp_code)
        VALUES (?, ?, 0, ?, ?)
        ON CONFLICT(text) DO UPDATE SET
          created_at = excluded.created_at,
          is_otp = CASE WHEN excluded.is_otp = 1 THEN 1 ELSE clipboard_items.is_otp END,
          otp_code = CASE WHEN excluded.otp_code IS NOT NULL THEN excluded.otp_code ELSE clipboard_items.otp_code END;
        """
      let stmt = try SQLiteConnection.prepareLocked(upsertSQL, on: db)
      defer { sqlite3_finalize(stmt) }

      SQLiteConnection.bindText(boundedText, at: 1, in: stmt)
      sqlite3_bind_double(stmt, 2, timestamp)
      sqlite3_bind_int(stmt, 3, isOTP ? 1 : 0)
      SQLiteConnection.bindOptionalText(normalizedOTPCode, at: 4, in: stmt)

      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
      }

      try Self.pruneExcessLocked(maxHistory: currentLimit, on: db)
      return try Self.fetchByExactTextLocked(boundedText, on: db)
    }
  }

  /// Convenience upsert that optionally runs `OTPCodeExtractor` on `rawText`.
  @discardableResult
  public func upsertAutoDetectingOTP(
    text rawText: String,
    extractOTP: Bool = true,
    createdAt: Date = Date()
  ) throws -> ClipboardItem? {
    let otp = extractOTP ? OTPCodeExtractor.extract(from: rawText) : nil
    return try upsert(
      text: rawText,
      createdAt: createdAt,
      isOTP: otp != nil,
      otpCode: otp?.code
    )
  }

  /// Fetches items ordered by `isPinned DESC, createdAt DESC, id DESC`, with optional substring search.
  public func fetchItems(
    searchQuery: String? = nil,
    onlyPinned: Bool = false,
    onlyOTP: Bool = false,
    limit: Int? = nil,
    offset: Int = 0
  ) throws -> [ClipboardItem] {
    try connection.withLockedHandle { db in
      var clauses: [String] = []
      var searchPattern: String?

      if let rawQuery = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !rawQuery.isEmpty {
        clauses.append("(text LIKE ? ESCAPE '\\' OR COALESCE(otp_code, '') LIKE ? ESCAPE '\\')")
        searchPattern = "%\(SQLiteConnection.escapeLikePattern(rawQuery))%"
      }
      if onlyPinned {
        clauses.append("is_pinned = 1")
      }
      if onlyOTP {
        clauses.append("is_otp = 1")
      }

      var sql = "SELECT id, text, created_at, is_pinned, is_otp, otp_code FROM clipboard_items"
      if !clauses.isEmpty {
        sql += " WHERE " + clauses.joined(separator: " AND ")
      }
      sql += " ORDER BY is_pinned DESC, created_at DESC, id DESC"
      if let limit {
        sql += " LIMIT \(max(0, limit)) OFFSET \(max(0, offset))"
      }
      sql += ";"

      let stmt = try SQLiteConnection.prepareLocked(sql, on: db)
      defer { sqlite3_finalize(stmt) }

      if let pattern = searchPattern {
        SQLiteConnection.bindText(pattern, at: 1, in: stmt)
        SQLiteConnection.bindText(pattern, at: 2, in: stmt)
      }

      var items: [ClipboardItem] = []
      while true {
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
          items.append(Self.decodeRow(stmt))
        } else if rc == SQLITE_DONE {
          break
        } else {
          throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
        }
      }
      return items
    }
  }

  /// Fetches a single item by primary key.
  public func item(id: Int64) throws -> ClipboardItem? {
    try connection.withLockedHandle { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "SELECT id, text, created_at, is_pinned, is_otp, otp_code FROM clipboard_items WHERE id = ? LIMIT 1;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }
      sqlite3_bind_int64(stmt, 1, id)
      let rc = sqlite3_step(stmt)
      if rc == SQLITE_ROW {
        return Self.decodeRow(stmt)
      }
      if rc == SQLITE_DONE {
        return nil
      }
      throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
    }
  }

  /// Sets the pinned status for the item matching `id`.
  public func setPinned(_ pinned: Bool, id: Int64) throws {
    let currentLimit = maxHistory
    try connection.inTransaction { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "UPDATE clipboard_items SET is_pinned = ? WHERE id = ?;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }
      sqlite3_bind_int(stmt, 1, pinned ? 1 : 0)
      sqlite3_bind_int64(stmt, 2, id)
      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
      }
      if !pinned {
        try Self.pruneExcessLocked(maxHistory: currentLimit, on: db)
      }
    }
  }

  /// Toggles the pinned status of the item matching `id` and returns its new pinned state.
  @discardableResult
  public func togglePin(id: Int64) throws -> Bool {
    guard let existing = try item(id: id) else { return false }
    let next = !existing.isPinned
    try setPinned(next, id: id)
    return next
  }

  /// Deletes a single clipboard item by ID.
  public func delete(id: Int64) throws {
    try connection.withLockedHandle { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "DELETE FROM clipboard_items WHERE id = ?;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }
      sqlite3_bind_int64(stmt, 1, id)
      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  /// Deletes all unpinned clipboard entries, preserving pinned items. Returns the count deleted.
  @discardableResult
  public func clearUnpinned() throws -> Int {
    try connection.withLockedHandle { db in
      try SQLiteConnection.executeLocked("DELETE FROM clipboard_items WHERE is_pinned = 0;", on: db)
      return Int(sqlite3_changes(db))
    }
  }

  /// Deletes every entry (including pinned entries).
  public func clearAll() throws {
    try connection.execute("DELETE FROM clipboard_items;")
  }

  /// Returns the total number of stored clipboard entries.
  public func count() throws -> Int {
    try connection.withLockedHandle { db in
      Int(try SQLiteConnection.scalarInt64Locked("SELECT COUNT(*) FROM clipboard_items;", on: db) ?? 0)
    }
  }

  /// Updates the history retention limit and prunes excess unpinned rows immediately.
  public func updateMaxHistory(_ newLimit: Int) throws {
    let clamped = max(1, newLimit)
    limitLock.lock()
    _maxHistory = clamped
    limitLock.unlock()

    try connection.inTransaction { db in
      try Self.pruneExcessLocked(maxHistory: clamped, on: db)
    }
  }

  /// Truncates a string to at most `maxBytes` UTF-8 bytes without splitting multi-byte scalars/clusters.
  public static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
    guard text.utf8.count > maxBytes else { return text }
    var byteCount = 0
    var endIndex = text.startIndex
    for idx in text.indices {
      let charBytes = text[idx].utf8.count
      if byteCount + charBytes > maxBytes {
        break
      }
      byteCount += charBytes
      endIndex = text.index(after: idx)
    }
    return String(text[..<endIndex])
  }

  // MARK: - Internal Diagnostics (for unit tests)

  internal func debugPragmaValues() throws -> (cacheSize: Int, mmapSize: Int, journalMode: String) {
    try connection.readPragmaDiagnostics()
  }

  // MARK: - Private Helpers

  private func createSchema() throws {
    try connection.execute(
      """
      CREATE TABLE IF NOT EXISTS clipboard_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        text TEXT NOT NULL UNIQUE,
        created_at REAL NOT NULL,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        is_otp INTEGER NOT NULL DEFAULT 0,
        otp_code TEXT
      );
      CREATE INDEX IF NOT EXISTS idx_clipboard_pinned_created
        ON clipboard_items (is_pinned DESC, created_at DESC, id DESC);
      """
    )
  }

  private static func fetchByExactTextLocked(_ text: String, on db: OpaquePointer) throws -> ClipboardItem? {
    let stmt = try SQLiteConnection.prepareLocked(
      "SELECT id, text, created_at, is_pinned, is_otp, otp_code FROM clipboard_items WHERE text = ? LIMIT 1;",
      on: db
    )
    defer { sqlite3_finalize(stmt) }
    SQLiteConnection.bindText(text, at: 1, in: stmt)
    let rc = sqlite3_step(stmt)
    if rc == SQLITE_ROW {
      return decodeRow(stmt)
    }
    if rc == SQLITE_DONE {
      return nil
    }
    throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
  }

  /// Prunes oldest unpinned items so total count stays `<= maxHistory` whenever possible,
  /// while NEVER deleting pinned items.
  private static func pruneExcessLocked(maxHistory: Int, on db: OpaquePointer) throws {
    let totalCount = Int(try SQLiteConnection.scalarInt64Locked("SELECT COUNT(*) FROM clipboard_items;", on: db) ?? 0)
    let excess = totalCount - maxHistory
    guard excess > 0 else { return }

    let sql = """
      DELETE FROM clipboard_items
      WHERE id IN (
        SELECT id FROM clipboard_items
        WHERE is_pinned = 0
        ORDER BY created_at ASC, id ASC
        LIMIT ?
      );
      """
    let stmt = try SQLiteConnection.prepareLocked(sql, on: db)
    defer { sqlite3_finalize(stmt) }
    sqlite3_bind_int(stmt, 1, Int32(excess))
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
    }
  }

  private static func decodeRow(_ stmt: OpaquePointer) -> ClipboardItem {
    let id = sqlite3_column_int64(stmt, 0)
    let text = SQLiteConnection.columnString(stmt, index: 1)
    let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
    let isPinned = sqlite3_column_int(stmt, 3) != 0
    let isOTP = sqlite3_column_int(stmt, 4) != 0
    let otpCode = SQLiteConnection.columnOptionalString(stmt, index: 5)
    return ClipboardItem(
      id: id,
      text: text,
      createdAt: createdAt,
      isPinned: isPinned,
      isOTP: isOTP,
      otpCode: otpCode
    )
  }
}
