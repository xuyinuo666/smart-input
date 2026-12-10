import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("ClipboardHistoryStore Tests")
struct ClipboardHistoryStoreTests {
  @Test("Enforces low-memory SQLite PRAGMAs on disk database")
  func lowMemorySQLitePragmasOnDiskDatabase() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ClipboardPragmaTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbURL = tempDir.appendingPathComponent("clipboard.sqlite")
    let store = try ClipboardHistoryStore(databaseURL: dbURL)

    let pragmas = try store.debugPragmaValues()
    #expect(pragmas.cacheSize == -512)
    #expect(pragmas.mmapSize == 0)
    #expect(pragmas.journalMode.lowercased() == "wal")
  }

  @Test("Upsert deduplicates, bumps timestamp, and preserves pin status")
  func upsertDedupTimestampBumpAndPinPreservation() throws {
    let store = try ClipboardHistoryStore(inMemory: true, maxHistory: 50)

    #expect(try store.upsert(text: "   \n\t  ") == nil)

    let t1 = Date(timeIntervalSince1970: 1000)
    let t2 = Date(timeIntervalSince1970: 2000)
    let t3 = Date(timeIntervalSince1970: 3000)

    let first = try #require(try store.upsert(text: "Hello", createdAt: t1))
    _ = try #require(try store.upsert(text: "World", createdAt: t2))
    try store.setPinned(true, id: first.id)

    let bumped = try #require(try store.upsert(text: "Hello", createdAt: t3))
    #expect(try store.count() == 2)
    #expect(bumped.id == first.id)
    #expect(bumped.isPinned == true)
    #expect(abs(bumped.createdAt.timeIntervalSince1970 - t3.timeIntervalSince1970) < 0.001)

    let fetched = try store.fetchItems()
    #expect(fetched.map(\.text) == ["Hello", "World"])
  }

  @Test("Caps history at maxHistory while protecting pinned items")
  func capAtMaxHistoryProtectsPinnedItems() throws {
    let store = try ClipboardHistoryStore(inMemory: true, maxHistory: 5)

    let pinned = try #require(
      try store.upsert(text: "Pinned Secret", createdAt: Date(timeIntervalSince1970: 1))
    )
    try store.setPinned(true, id: pinned.id)

    for i in 1...10 {
      _ = try store.upsert(
        text: "Entry \(i)",
        createdAt: Date(timeIntervalSince1970: Double(100 + i))
      )
    }

    let items = try store.fetchItems()
    #expect(items.count == 5)
    #expect(items.first?.text == "Pinned Secret")
    #expect(items.first?.isPinned == true)
    #expect(Array(items.dropFirst()).map(\.text) == ["Entry 10", "Entry 9", "Entry 8", "Entry 7"])

    try store.updateMaxHistory(3)
    let afterShrink = try store.fetchItems()
    #expect(afterShrink.map(\.text) == ["Pinned Secret", "Entry 10", "Entry 9"])
  }

  @Test("Search escaping, OTP auto-detection, delete, and clearUnpinned")
  func clearUnpinnedDeleteAndSearchEscaping() throws {
    let store = try ClipboardHistoryStore(inMemory: true, maxHistory: 100)

    let pinnedItem = try #require(
      try store.upsert(text: "100% 保留项_test", createdAt: Date(timeIntervalSince1970: 10))
    )
    try store.setPinned(true, id: pinnedItem.id)

    let otpItem = try #require(
      try store.upsertAutoDetectingOTP(
        text: "【支付宝】您的验证码是654321，5分钟内有效。",
        createdAt: Date(timeIntervalSince1970: 20)
      )
    )
    #expect(otpItem.isOTP == true)
    #expect(otpItem.otpCode == "654321")

    let normal = try #require(
      try store.upsert(text: "普通剪贴板文本", createdAt: Date(timeIntervalSince1970: 30))
    )

    #expect(try store.fetchItems(searchQuery: "6543").map(\.id) == [otpItem.id])
    #expect(try store.fetchItems(searchQuery: "100%").map(\.id) == [pinnedItem.id])
    #expect(try store.fetchItems(onlyOTP: true).map(\.id) == [otpItem.id])
    #expect(try store.fetchItems(onlyPinned: true).map(\.id) == [pinnedItem.id])

    try store.delete(id: normal.id)
    #expect(try store.count() == 2)

    let deletedCount = try store.clearUnpinned()
    #expect(deletedCount == 1)
    #expect(try store.fetchItems().map(\.id) == [pinnedItem.id])
  }

  @Test("Truncates oversized entries safely at 8 KiB UTF-8 character boundary")
  func truncatesOversizedEntriesAt8KiBUTF8Boundary() throws {
    let store = try ClipboardHistoryStore(inMemory: true)
    let hugeText = String(repeating: "仓", count: 4000)
    let saved = try #require(try store.upsert(text: hugeText))

    #expect(saved.text.utf8.count <= ClipboardHistoryStore.maxEntryUTF8Bytes)
    #expect(saved.text.utf8.count == 8190)
    #expect(saved.text.allSatisfy { $0 == "仓" })
  }

  @Test("Persists clipboard items across disk DB reopen")
  func diskPersistenceAcrossReopen() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ClipboardPersistTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let dbURL = tempDir.appendingPathComponent("history.sqlite")

    do {
      let store = try ClipboardHistoryStore(databaseURL: dbURL)
      let item = try #require(try store.upsert(text: "Persistent Entry"))
      try store.setPinned(true, id: item.id)
    }

    do {
      let reopened = try ClipboardHistoryStore(databaseURL: dbURL)
      let items = try reopened.fetchItems()
      #expect(items.count == 1)
      #expect(items.first?.text == "Persistent Entry")
      #expect(items.first?.isPinned == true)
    }
  }
}
