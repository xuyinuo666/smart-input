import Foundation
import Testing
@testable import HamsterPredictionCore

@Suite("NextWordPredictor Tests")
struct NextWordPredictorTests {

  /// Resolves `<repoRoot>/Resources/SmartInput/Prediction/predict.sqlite` reliably on macOS & CI.
  private func bundledPredictSQLiteURL() throws -> URL {
    let testFileURL = URL(fileURLWithPath: #filePath)
    let repoRoot = testFileURL
      .deletingLastPathComponent() // HamsterPredictionCoreTests
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // HamsterPrediction
      .deletingLastPathComponent() // Packages
      .deletingLastPathComponent() // smart-input repo root
    let dbURL = repoRoot
      .appendingPathComponent("Resources")
      .appendingPathComponent("SmartInput")
      .appendingPathComponent("Prediction")
      .appendingPathComponent("predict.sqlite")
    try #require(
      FileManager.default.fileExists(atPath: dbURL.path),
      "Expected predict.sqlite at \(dbURL.path)"
    )
    return dbURL
  }

  private func withTempDirectory(_ body: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("HamsterPredictionTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try body(dir)
  }

  @Test("Extract Chinese context before cursor across punctuation, spaces, and newlines")
  func extractContextFromDocumentBeforeInput() {
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: nil) == "")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "") == "")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "今天我想") == "今天我想")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "今天我想", maxChars: 2) == "我想")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "Hello 今天我想 ") == "今天我想")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "你好，我想") == "我想")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "今天我想，") == "")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "今天我想\n") == "")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "abc123") == "")
    #expect(NextWordPredictor.extractContext(fromDocumentBeforeInput: "我们一起去吃火锅") == "去吃火锅")
  }

  @Test("Bundled predict.sqlite metadata and all 10 core benchmark queries")
  func bundledDatabaseMetadataAndCoreQueries() throws {
    let predictor = try NextWordPredictor(bundledDatabaseURL: try bundledPredictSQLiteURL())
    defer { predictor.close() }

    let meta = try #require(predictor.metadata())
    #expect(meta.schemaVersion == "1")
    #expect(meta.license == "CC-BY-4.0")
    #expect(meta.contextCount > 30_000)
    #expect(meta.rowCount > 250_000)

    // Required benchmark query: "我想"
    let woXiang = predictor.predict(afterContext: "我想", limit: 10)
    let woXiangTexts = woXiang.map(\.text)
    #expect(woXiang.count >= 8)
    #expect(woXiangTexts.contains("要"))
    #expect(woXiangTexts.contains("去"))
    #expect(woXiangTexts.contains("说"))
    #expect(woXiangTexts.contains("吃"))
    #expect(woXiangTexts.contains("知道"))
    #expect(woXiangTexts.contains("问一下"))
    // Must NOT be polluted by 1-char '想' compound fragments
    #expect(!woXiangTexts.contains("法"))
    #expect(!woXiangTexts.contains("象"))
    #expect(woXiang.allSatisfy { $0.source == .corpus && $0.matchedContext == "我想" })

    // Verify all 10 core contexts return natural Simplified Chinese predictions
    let expectedContains: [(String, [String])] = [
      ("今天", ["天气", "晚上", "下午"]),
      ("可以", ["吗", "直接", "去"]),
      ("谢谢", ["大家", "你", "您"]),
      ("你好", ["吗", "请问", "啊"]),
      ("我们", ["可以", "一起", "的"]),
      ("觉得", ["很", "不错", "自己"]),
      ("因为", ["我", "你", "没有"]),
      ("马上", ["就", "要", "到"]),
      ("什么", ["时候", "意思", "东西"]),
    ]

    for (ctx, mustContain) in expectedContains {
      let results = predictor.predict(afterContext: ctx, limit: 10)
      let texts = results.map(\.text)
      #expect(results.count >= 6, "Too few hits for \(ctx): \(texts)")
      for expected in mustContain {
        #expect(texts.contains(expected), "Expected '\(expected)' for '\(ctx)', got \(texts)")
      }
    }
  }

  @Test("Chained prediction (我想 -> 要 -> 我想要) and 1-char tail fallback")
  func chainedPredictionAndTailFallback() throws {
    let predictor = try NextWordPredictor(bundledDatabaseURL: try bundledPredictSQLiteURL())
    defer { predictor.close() }

    // Chaining: 我想 -> tap 要 -> 我想要 -> predicts next natural words
    let step1 = predictor.predict(afterContext: "我想", limit: 8)
    #expect(step1.first?.text == "要")

    let step2Text = "我想" + (step1.first?.text ?? "要")
    let step2 = predictor.predict(afterContext: step2Text, limit: 8)
    #expect(!step2.isEmpty)
    #expect(step2.map(\.text).contains("了解") || step2.map(\.text).contains("什么"))

    // Direct 1-char input -> .corpus source
    let singleChar = predictor.predict(afterContext: "电", limit: 6)
    #expect(!singleChar.isEmpty)
    #expect(singleChar.map(\.text).contains("影"))
    #expect(singleChar.allSatisfy { $0.source == .corpus && $0.matchedContext == "电" })

    // Unseen multi-char phrase ending in "猫" -> falls back cleanly to 1-char tail "猫"
    let fallbackHits = predictor.predict(afterContext: "罕见词组猫", limit: 6)
    #expect(!fallbackHits.isEmpty)
    #expect(fallbackHits.map(\.text).contains("咪"))
    #expect(fallbackHits.allSatisfy { $0.source == .fallback && $0.matchedContext == "猫" })
  }

  @Test("Writable user_predict.sqlite adaptation, 60-day decay, and sensitive-field privacy")
  func userAdaptationDecayAndPrivacy() throws {
    let bundledURL = try bundledPredictSQLiteURL()
    try withTempDirectory { tmpDir in
      let userDBURL = tmpDir.appendingPathComponent("user_predict.sqlite")
      let predictor = try NextWordPredictor(
        bundledDatabaseURL: bundledURL,
        userDatabaseURL: userDBURL
      )
      defer { predictor.close() }

      let now = Date(timeIntervalSince1970: 1_750_000_000)

      let before = predictor.predict(afterContext: "我想", limit: 8, now: now).map(\.text)
      #expect(!before.contains("喝奶茶"))

      // Sensitive fields must NOT be recorded
      predictor.recordCommit(
        previousContext: "我想",
        committedWord: "秘密词",
        isSensitiveField: true,
        now: now
      )
      #expect(predictor.userHistoryCount() == 0)

      // Record user habit twice -> jumps straight to #1 as .userAdapted
      predictor.recordCommit(previousContext: "我想", committedWord: "喝奶茶", now: now)
      predictor.recordCommit(previousContext: "我想", committedWord: "喝奶茶", now: now)
      #expect(predictor.userHistoryCount() > 0)

      let after = predictor.predict(afterContext: "我想", limit: 8, now: now)
      #expect(after.first?.text == "喝奶茶", "Expected '喝奶茶' at #1, got \(after.map(\.text))")
      #expect(after.first?.source == .userAdapted)

      // After 240 days unused, 60-day exponential decay drops stale phrase below top static candidates
      let farFuture = now.addingTimeInterval(240 * 86_400)
      let decayed = predictor.predict(afterContext: "我想", limit: 8, now: farFuture)
      #expect(decayed.first?.text != "喝奶茶")

      // Clear user history restores original corpus ranking
      try predictor.clearUserHistory()
      #expect(predictor.userHistoryCount() == 0)
      let cleared = predictor.predict(afterContext: "我想", limit: 8, now: now).map(\.text)
      #expect(!cleared.contains("喝奶茶"))
    }
  }

  @Test("Query latency < 1ms and thread-safe concurrent access")
  func latencyAndConcurrentAccess() throws {
    let predictor = try NextWordPredictor(bundledDatabaseURL: try bundledPredictSQLiteURL())
    defer { predictor.close() }

    let queries = ["我想", "今天", "可以", "谢谢", "你好", "我们", "觉得", "因为", "马上", "什么"]
    let start = CFAbsoluteTimeGetCurrent()
    for _ in 0..<100 {
      for q in queries {
        #expect(!predictor.predict(afterContext: q, limit: 8).isEmpty)
      }
    }
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    let avgMs = elapsedMs / 1000.0
    #expect(avgMs < 1.0, "Average query latency \(avgMs) ms exceeded 1.0 ms")

    // Concurrent multi-thread queries must not crash or corrupt SQLite state
    let group = DispatchGroup()
    for worker in 0..<4 {
      group.enter()
      DispatchQueue.global(qos: .userInitiated).async {
        for i in 0..<50 {
          let q = queries[(worker + i) % queries.count]
          let hits = predictor.predict(afterContext: q, limit: 6)
          #expect(!hits.isEmpty)
        }
        group.leave()
      }
    }
    #expect(group.wait(timeout: .now() + 10) == .success)
  }

  @Test("Extreme limit values are safely clamped without integer overflow")
  func extremeLimitDoesNotOverflow() throws {
    let predictor = try NextWordPredictor(bundledDatabaseURL: try bundledPredictSQLiteURL())
    defer { predictor.close() }

    let hits = predictor.predict(afterContext: "我想", limit: Int.max)
    #expect(!hits.isEmpty)
    #expect(hits.count <= 1_000)
    #expect(predictor.predict(afterContext: "我想", limit: 0).isEmpty)
    #expect(predictor.predict(afterContext: "我想", limit: -5).isEmpty)
  }

  @Test("Missing database throws typed PredictionError.databaseNotFound")
  func missingDatabaseThrowsTypedError() {
    let missingURL = URL(fileURLWithPath: "/nonexistent/path/predict.sqlite")
    #expect(throws: PredictionError.databaseNotFound(missingURL.path)) {
      _ = try NextWordPredictor(bundledDatabaseURL: missingURL)
    }
  }
}
