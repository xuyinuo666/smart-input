import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("CommonPhraseStore Tests")
struct CommonPhraseStoreTests {
  @Test("Seeds starter examples once and respects user clearing all entries")
  func starterExamplesSeededOnceAndNotReseededAfterUserDeletesAll() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("CommonPhraseTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let dbURL = tempDir.appendingPathComponent("phrases.sqlite")

    do {
      let store = try CommonPhraseStore(databaseURL: dbURL, seedStarterExamples: true)
      let initial = try store.fetchAll()
      #expect(initial.count == CommonPhraseStore.starterExamples.count)
      #expect(try !store.categories().isEmpty)

      for phrase in initial {
        try store.delete(id: phrase.id)
      }
      #expect(try store.count() == 0)
    }

    do {
      let reopened = try CommonPhraseStore(databaseURL: dbURL, seedStarterExamples: true)
      #expect(try reopened.count() == 0)
    }
  }

  @Test("Supports CRUD, category filtering, and atomic reorder")
  func crudCategoryFilteringAndReorder() throws {
    let store = try CommonPhraseStore(inMemory: true, seedStarterExamples: false)

    let p1 = try store.add(title: "公司地址", content: "上海市浦东新区XX路88号", category: "地址")
    let p2 = try store.add(title: "邮箱", content: "hello@example.com", category: "联系")
    let p3 = try store.add(title: "", content: "自动生成短标题测试内容", category: "")

    #expect(p3.title == "自动生成短标题测试内容")
    #expect(p3.category == CommonPhraseStore.defaultCategory)
    #expect(try store.count() == 3)
    #expect(try store.categories() == ["地址", "联系", "常用"])

    let addressOnly = try store.fetchAll(category: "地址")
    #expect(addressOnly.map(\.id) == [p1.id])

    try store.update(id: p2.id, title: "工作邮箱", content: "work@example.com", category: "工作")
    let workOnly = try store.fetchAll(category: "工作")
    #expect(workOnly.count == 1)
    #expect(workOnly.first?.title == "工作邮箱")
    #expect(workOnly.first?.content == "work@example.com")

    try store.reorder(orderedIDs: [p3.id, p1.id, p2.id])
    let reordered = try store.fetchAll()
    #expect(reordered.map(\.id) == [p3.id, p1.id, p2.id])
    #expect(reordered.map(\.sortOrder) == [0, 1, 2])

    try store.delete(id: p1.id)
    #expect(try store.fetchAll().map(\.id) == [p3.id, p2.id])
  }
}
