import Foundation
import SQLite3

/// A user-managed local common phrase (常用语).
public struct CommonPhrase: Identifiable, Codable, Equatable, Sendable {
  public let id: Int64
  public var title: String
  public var content: String
  public var category: String
  public var sortOrder: Int
  public let createdAt: Date

  public init(
    id: Int64,
    title: String,
    content: String,
    category: String,
    sortOrder: Int,
    createdAt: Date
  ) {
    self.id = id
    self.title = title
    self.content = content
    self.category = category
    self.sortOrder = sortOrder
    self.createdAt = createdAt
  }
}

/// Offline-only, SQLite-backed store for common phrases (常用语).
public final class CommonPhraseStore: @unchecked Sendable {
  public static let defaultFilename = "common_phrases.sqlite"
  public static let defaultCategory = "常用"
  public static let maxContentUTF8Bytes = 8 * 1024

  public struct StarterPhrase: Equatable, Sendable {
    public let title: String
    public let content: String
    public let category: String

    public init(title: String, content: String, category: String) {
      self.title = title
      self.content = content
      self.category = category
    }
  }

  public static let starterExamples: [StarterPhrase] = [
    StarterPhrase(title: "收到谢谢", content: "收到，谢谢！", category: "回复"),
    StarterPhrase(title: "稍后回复", content: "我现在有点忙，稍后回复您。", category: "回复"),
    StarterPhrase(title: "马上到", content: "好的，我马上到！", category: "常用"),
    StarterPhrase(title: "麻烦发一下", content: "麻烦方便的时候发我一下，谢谢～", category: "常用"),
    StarterPhrase(title: "快递放驿站", content: "您好，快递请直接放驿站或快递柜，谢谢！", category: "地址与联系"),
    StarterPhrase(title: "会议中", content: "我正在开会，稍后联系您。", category: "工作"),
    StarterPhrase(title: "已查收", content: "已查收，我会尽快处理。", category: "工作"),
    StarterPhrase(title: "周末愉快", content: "辛苦了，祝周末愉快！", category: "回复"),
  ]

  private let connection: SQLiteConnection

  public init(databaseURL: URL, seedStarterExamples: Bool = true) throws {
    self.connection = try SQLiteConnection(path: databaseURL.path)
    try createSchema()
    if seedStarterExamples {
      try seedDefaultsIfNeeded()
    }
  }

  public init(inMemory: Bool = true, seedStarterExamples: Bool = true) throws {
    let path = inMemory
      ? ":memory:"
      : AppGroupResolver.shared.databaseURL(filename: Self.defaultFilename).path
    self.connection = try SQLiteConnection(path: path)
    try createSchema()
    if seedStarterExamples {
      try seedDefaultsIfNeeded()
    }
  }

  /// Opens the shared App Group common phrases SQLite store.
  public static func makeShared(seedStarterExamples: Bool = true) throws -> CommonPhraseStore {
    let url = AppGroupResolver.shared.databaseURL(filename: defaultFilename)
    return try CommonPhraseStore(databaseURL: url, seedStarterExamples: seedStarterExamples)
  }

  // MARK: - CRUD & Reordering

  private struct PhraseDedupKey: Hashable {
    let category: String
    let title: String
    let content: String
  }

  /// Inserts a new common phrase at the end of the sort order.
  @discardableResult
  public func add(
    title rawTitle: String,
    content rawContent: String,
    category rawCategory: String = CommonPhraseStore.defaultCategory,
    createdAt: Date = Date()
  ) throws -> CommonPhrase {
    let normalized = Self.normalizeFields(title: rawTitle, content: rawContent, category: rawCategory)

    return try connection.inTransaction { db in
      let nextOrder = Int(
        (try SQLiteConnection.scalarInt64Locked(
          "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM common_phrases;",
          on: db
        )) ?? 0
      )

      let stmt = try SQLiteConnection.prepareLocked(
        """
        INSERT INTO common_phrases (title, content, category, sort_order, created_at)
        VALUES (?, ?, ?, ?, ?);
        """,
        on: db
      )
      defer { sqlite3_finalize(stmt) }

      SQLiteConnection.bindText(normalized.title, at: 1, in: stmt)
      SQLiteConnection.bindText(normalized.content, at: 2, in: stmt)
      SQLiteConnection.bindText(normalized.category, at: 3, in: stmt)
      sqlite3_bind_int(stmt, 4, Int32(nextOrder))
      sqlite3_bind_double(stmt, 5, createdAt.timeIntervalSince1970)

      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
      }

      let insertedID = sqlite3_last_insert_rowid(db)
      return CommonPhrase(
        id: insertedID,
        title: normalized.title,
        content: normalized.content,
        category: normalized.category,
        sortOrder: nextOrder,
        createdAt: createdAt
      )
    }
  }

  /// Imports transfer phrase entries using `.merge` (skips exact `(category, title, content)` duplicates)
  /// or `.replace` (clears existing phrases first), returning the number of inserted rows.
  @discardableResult
  public func importPhrases(
    _ entries: [TransferPhraseEntry],
    mode: SmartInputImportMode
  ) throws -> Int {
    let now = Date().timeIntervalSince1970

    return try connection.inTransaction { db in
      var existingKeys = Set<PhraseDedupKey>()

      if mode == .replace {
        try SQLiteConnection.executeLocked("DELETE FROM common_phrases;", on: db)
        try SQLiteConnection.executeLocked(
          "INSERT OR REPLACE INTO store_meta (key, value) VALUES ('seeded_v1', '1');",
          on: db
        )
      } else {
        let existingStmt = try SQLiteConnection.prepareLocked(
          "SELECT category, title, content FROM common_phrases;",
          on: db
        )
        defer { sqlite3_finalize(existingStmt) }
        while true {
          let rc = sqlite3_step(existingStmt)
          if rc == SQLITE_ROW {
            existingKeys.insert(
              PhraseDedupKey(
                category: SQLiteConnection.columnString(existingStmt, index: 0),
                title: SQLiteConnection.columnString(existingStmt, index: 1),
                content: SQLiteConnection.columnString(existingStmt, index: 2)
              )
            )
          } else if rc == SQLITE_DONE {
            break
          } else {
            throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
          }
        }
      }

      var nextOrder = Int(
        (try SQLiteConnection.scalarInt64Locked(
          "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM common_phrases;",
          on: db
        )) ?? 0
      )

      let insertStmt = try SQLiteConnection.prepareLocked(
        """
        INSERT INTO common_phrases (title, content, category, sort_order, created_at)
        VALUES (?, ?, ?, ?, ?);
        """,
        on: db
      )
      defer { sqlite3_finalize(insertStmt) }

      var insertedCount = 0
      for entry in entries {
        let normalized = Self.normalizeFields(
          title: entry.title,
          content: entry.content,
          category: entry.category
        )
        guard !normalized.content.isEmpty else { continue }

        let dedupKey = PhraseDedupKey(
          category: normalized.category,
          title: normalized.title,
          content: normalized.content
        )
        if mode == .merge, !existingKeys.insert(dedupKey).inserted {
          continue
        }

        sqlite3_reset(insertStmt)
        sqlite3_clear_bindings(insertStmt)
        SQLiteConnection.bindText(normalized.title, at: 1, in: insertStmt)
        SQLiteConnection.bindText(normalized.content, at: 2, in: insertStmt)
        SQLiteConnection.bindText(normalized.category, at: 3, in: insertStmt)
        sqlite3_bind_int(insertStmt, 4, Int32(nextOrder))
        sqlite3_bind_double(insertStmt, 5, now)

        guard sqlite3_step(insertStmt) == SQLITE_DONE else {
          throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
        }
        nextOrder += 1
        insertedCount += 1
      }

      return insertedCount
    }
  }

  /// Updates an existing phrase's title, content, and category.
  public func update(
    id: Int64,
    title rawTitle: String,
    content rawContent: String,
    category rawCategory: String
  ) throws {
    let normalized = Self.normalizeFields(title: rawTitle, content: rawContent, category: rawCategory)

    try connection.withLockedHandle { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "UPDATE common_phrases SET title = ?, content = ?, category = ? WHERE id = ?;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }
      SQLiteConnection.bindText(normalized.title, at: 1, in: stmt)
      SQLiteConnection.bindText(normalized.content, at: 2, in: stmt)
      SQLiteConnection.bindText(normalized.category, at: 3, in: stmt)
      sqlite3_bind_int64(stmt, 4, id)
      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  /// Deletes a common phrase by ID.
  public func delete(id: Int64) throws {
    try connection.withLockedHandle { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "DELETE FROM common_phrases WHERE id = ?;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }
      sqlite3_bind_int64(stmt, 1, id)
      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  /// Atomically updates `sortOrder` according to the caller-provided sequence of IDs.
  public func reorder(orderedIDs: [Int64]) throws {
    try connection.inTransaction { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "UPDATE common_phrases SET sort_order = ? WHERE id = ?;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }

      for (index, id) in orderedIDs.enumerated() {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
        sqlite3_bind_int(stmt, 1, Int32(index))
        sqlite3_bind_int64(stmt, 2, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
          throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
        }
      }
    }
  }

  /// Fetches phrases ordered by `sortOrder ASC, id ASC`, optionally filtered by category.
  public func fetchAll(category: String? = nil) throws -> [CommonPhrase] {
    try connection.withLockedHandle { db in
      let filtered = category?.trimmingCharacters(in: .whitespacesAndNewlines)
      let hasCategory = filtered != nil && !filtered!.isEmpty
      let sql = hasCategory
        ? "SELECT id, title, content, category, sort_order, created_at FROM common_phrases WHERE category = ? ORDER BY sort_order ASC, id ASC;"
        : "SELECT id, title, content, category, sort_order, created_at FROM common_phrases ORDER BY sort_order ASC, id ASC;"

      let stmt = try SQLiteConnection.prepareLocked(sql, on: db)
      defer { sqlite3_finalize(stmt) }

      if let categoryName = filtered, !categoryName.isEmpty {
        SQLiteConnection.bindText(categoryName, at: 1, in: stmt)
      }

      var phrases: [CommonPhrase] = []
      while true {
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
          phrases.append(Self.decodeRow(stmt))
        } else if rc == SQLITE_DONE {
          break
        } else {
          throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
        }
      }
      return phrases
    }
  }

  /// Returns distinct category names ordered by first appearance in `sort_order`.
  public func categories() throws -> [String] {
    try connection.withLockedHandle { db in
      let stmt = try SQLiteConnection.prepareLocked(
        "SELECT category FROM common_phrases GROUP BY category ORDER BY MIN(sort_order) ASC, MIN(id) ASC;",
        on: db
      )
      defer { sqlite3_finalize(stmt) }

      var names: [String] = []
      while true {
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW {
          names.append(SQLiteConnection.columnString(stmt, index: 0))
        } else if rc == SQLITE_DONE {
          break
        } else {
          throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
        }
      }
      return names
    }
  }

  /// Returns the total number of stored common phrases.
  public func count() throws -> Int {
    try connection.withLockedHandle { db in
      Int(try SQLiteConnection.scalarInt64Locked("SELECT COUNT(*) FROM common_phrases;", on: db) ?? 0)
    }
  }

  /// Seeds starter examples exactly once (tracked via `store_meta` so user deletion is respected).
  public func seedDefaultsIfNeeded() throws {
    try connection.inTransaction { db in
      let seededStmt = try SQLiteConnection.prepareLocked(
        "SELECT value FROM store_meta WHERE key = 'seeded_v1' LIMIT 1;",
        on: db
      )
      defer { sqlite3_finalize(seededStmt) }
      let rc = sqlite3_step(seededStmt)
      if rc == SQLITE_ROW {
        return
      }

      let existingCount = Int(try SQLiteConnection.scalarInt64Locked("SELECT COUNT(*) FROM common_phrases;", on: db) ?? 0)
      if existingCount == 0 {
        let now = Date().timeIntervalSince1970
        let insertStmt = try SQLiteConnection.prepareLocked(
          "INSERT INTO common_phrases (title, content, category, sort_order, created_at) VALUES (?, ?, ?, ?, ?);",
          on: db
        )
        defer { sqlite3_finalize(insertStmt) }

        for (index, starter) in Self.starterExamples.enumerated() {
          sqlite3_reset(insertStmt)
          sqlite3_clear_bindings(insertStmt)
          SQLiteConnection.bindText(starter.title, at: 1, in: insertStmt)
          SQLiteConnection.bindText(starter.content, at: 2, in: insertStmt)
          SQLiteConnection.bindText(starter.category, at: 3, in: insertStmt)
          sqlite3_bind_int(insertStmt, 4, Int32(index))
          sqlite3_bind_double(insertStmt, 5, now)
          guard sqlite3_step(insertStmt) == SQLITE_DONE else {
            throw PanelsStorageError.stepFailed(message: String(cString: sqlite3_errmsg(db)))
          }
        }
      }

      try SQLiteConnection.executeLocked(
        "INSERT OR REPLACE INTO store_meta (key, value) VALUES ('seeded_v1', '1');",
        on: db
      )
    }
  }

  // MARK: - Private Helpers

  private func createSchema() throws {
    try connection.execute(
      """
      CREATE TABLE IF NOT EXISTS common_phrases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT '常用',
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at REAL NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_phrases_category_order
        ON common_phrases (category, sort_order ASC, id ASC);
      CREATE TABLE IF NOT EXISTS store_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      """
    )
  }

  private static func normalizeFields(
    title rawTitle: String,
    content rawContent: String,
    category rawCategory: String
  ) -> (title: String, content: String, category: String) {
    let content = ClipboardHistoryStore.truncateUTF8(
      rawContent.trimmingCharacters(in: .whitespacesAndNewlines),
      maxBytes: Self.maxContentUTF8Bytes
    )
    let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = trimmedTitle.isEmpty ? String(content.prefix(16)) : trimmedTitle
    let trimmedCategory = rawCategory.trimmingCharacters(in: .whitespacesAndNewlines)
    let category = trimmedCategory.isEmpty ? Self.defaultCategory : trimmedCategory
    return (title: title, content: content, category: category)
  }

  private static func decodeRow(_ stmt: OpaquePointer) -> CommonPhrase {
    CommonPhrase(
      id: sqlite3_column_int64(stmt, 0),
      title: SQLiteConnection.columnString(stmt, index: 1),
      content: SQLiteConnection.columnString(stmt, index: 2),
      category: SQLiteConnection.columnString(stmt, index: 3),
      sortOrder: Int(sqlite3_column_int(stmt, 4)),
      createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
    )
  }
}
