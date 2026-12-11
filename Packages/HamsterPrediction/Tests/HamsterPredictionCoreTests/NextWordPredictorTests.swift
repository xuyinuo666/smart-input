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

  @Test("Whole-word auto-split threshold = 4 (1..3 low fallback vs 4 #1 promotion for aaabbbb -> aaa -> bbbb)")
  func wholeWordPromotionThresholdBehavior() throws {
    let bundledURL = try bundledPredictSQLiteURL()
    try withTempDirectory { tmpDir in
      let userDBURL = tmpDir.appendingPathComponent("user_predict.sqlite")
      let predictor = try NextWordPredictor(
        bundledDatabaseURL: bundledURL,
        userDatabaseURL: userDBURL,
        wholeWordPromotionThreshold: 4
      )
      defer { predictor.close() }

      let now = Date(timeIntervalSince1970: 1_750_000_000)

      // Seed a competing direct user_predictions hit for "aaa" so ranking promotion is clearly observable.
      predictor.recordCommit(previousContext: "aaa", committedWord: "competing", now: now)

      // 1..3 occurrences of "aaabbbb" stay as low-weight .fallback below higher-ranked candidates.
      for count in 1...3 {
        predictor.recordWholePhrase("aaabbbb", now: now)
        let hits = predictor.predict(afterContext: "aaa", limit: 8, now: now)
        let bbbb = try #require(hits.first(where: { $0.text == "bbbb" }), "Expected 'bbbb' fallback at count \(count)")
        #expect(bbbb.source == .fallback)
        #expect(bbbb.matchedContext == "aaa")
        #expect(hits.first?.text == "competing", "Expected 'bbbb' to stay below 'competing' at count \(count), got \(hits.map(\.text))")
      }

      // 4th occurrence crosses threshold = 4 -> promotes to #1 as .userAdapted.
      predictor.recordWholePhrase("aaabbbb", now: now)
      let promotedHits = predictor.predict(afterContext: "aaa", limit: 8, now: now)
      #expect(promotedHits.first?.text == "bbbb", "Expected 'bbbb' promoted to #1 at count 4, got \(promotedHits.map(\.text))")
      #expect(promotedHits.first?.source == .userAdapted)

      // Trailing space disables whole-word split matching ("aaa " must not suggest "bbbb" as prefix split).
      let afterSpace = predictor.predict(afterContext: "aaa ", limit: 8, now: now)
      #expect(!afterSpace.contains(where: { $0.text == "bbbb" }))

      // Lowering threshold dynamically to 2 promotes a 2-count phrase immediately.
      predictor.wholeWordPromotionThreshold = 2
      predictor.recordWholePhrase("xyz1234", now: now)
      predictor.recordWholePhrase("xyz1234", now: now)
      let loweredHits = predictor.predict(afterContext: "xyz", limit: 8, now: now)
      #expect(loweredHits.first?.text == "1234")
      #expect(loweredHits.first?.source == .userAdapted)
    }
  }

  @Test("Mixed CJK/English/digit contexts and 4-char CJK context recording")
  func mixedScriptAndFourCharCJKContexts() throws {
    let bundledURL = try bundledPredictSQLiteURL()
    try withTempDirectory { tmpDir in
      let userDBURL = tmpDir.appendingPathComponent("user_predict.sqlite")
      let predictor = try NextWordPredictor(
        bundledDatabaseURL: bundledURL,
        userDatabaseURL: userDBURL
      )
      defer { predictor.close() }

      let now = Date(timeIntervalSince1970: 1_750_000_000)

      // Mixed ASCII/digit -> CJK
      predictor.recordCommit(previousContext: "ChatGPT", committedWord: "会员", now: now)
      let gptHits = predictor.predict(afterContext: "ChatGPT", limit: 6, now: now)
      #expect(gptHits.first?.text == "会员")
      #expect(gptHits.first?.source == .userAdapted)

      // Case-insensitive ASCII fallback ("ios26" matches "iOS26")
      predictor.recordCommit(previousContext: "iOS26", committedWord: "系统", now: now)
      let iosHits = predictor.predict(afterContext: "ios26", limit: 6, now: now)
      #expect(iosHits.first?.text == "系统")
      #expect(iosHits.first?.source == .userAdapted)

      // ASCII word followed by space still predicts next English word
      predictor.recordCommit(previousContext: "Hello", committedWord: "world", now: now)
      let helloHits = predictor.predict(afterContext: "Hello ", limit: 6, now: now)
      #expect(helloHits.first?.text == "world")
      #expect(helloHits.first?.source == .userAdapted)

      // 4-char CJK context recording ("今天天气" -> "真好")
      predictor.recordCommit(previousContext: "今天天气", committedWord: "真好", now: now)
      let cjk4Hits = predictor.predict(afterContext: "今天天气", limit: 6, now: now)
      #expect(cjk4Hits.first?.text == "真好")
      #expect(cjk4Hits.first?.source == .userAdapted)
      #expect(cjk4Hits.first?.matchedContext == "今天天气")
    }
  }

  @Test("OTP and bank-card numeric sequences are filtered from habit learning")
  func otpAndCardDigitFiltering() throws {
    let bundledURL = try bundledPredictSQLiteURL()
    try withTempDirectory { tmpDir in
      let userDBURL = tmpDir.appendingPathComponent("user_predict.sqlite")
      let predictor = try NextWordPredictor(
        bundledDatabaseURL: bundledURL,
        userDatabaseURL: userDBURL
      )
      defer { predictor.close() }

      let now = Date(timeIntervalSince1970: 1_750_000_000)

      #expect(!NextWordPredictor.isValidLearnedTerm("1234"))
      #expect(!NextWordPredictor.isValidLearnedTerm("482910"))
      #expect(!NextWordPredictor.isValidLearnedTerm("6222021234567890"))
      #expect(!NextWordPredictor.isValidLearnedTerm("___"))
      #expect(!NextWordPredictor.isValidLearnedTerm("abc-"))
      #expect(NextWordPredictor.isValidLearnedTerm("iOS26"))
      #expect(NextWordPredictor.isValidLearnedTerm("123"))

      predictor.recordCommit(previousContext: "验证码", committedWord: "482910", now: now)
      predictor.recordCommit(previousContext: "卡号", committedWord: "6222021234567890", now: now)
      predictor.recordWholePhrase("123456", now: now)
      #expect(predictor.userHistoryCount() == 0)
    }
  }

  @Test("Single-candidate forget via deletePredictionCandidate removes both habit and lexicon entries")
  func deletePredictionCandidateForgetsEntries() throws {
    let bundledURL = try bundledPredictSQLiteURL()
    try withTempDirectory { tmpDir in
      let userDBURL = tmpDir.appendingPathComponent("user_predict.sqlite")
      let predictor = try NextWordPredictor(
        bundledDatabaseURL: bundledURL,
        userDatabaseURL: userDBURL,
        wholeWordPromotionThreshold: 4
      )
      defer { predictor.close() }

      let now = Date(timeIntervalSince1970: 1_750_000_000)

      // 1. Context habit: "我想" -> "喝奶茶" (recorded twice so it jumps to #1 over corpus hits)
      predictor.recordCommit(previousContext: "我想", committedWord: "喝奶茶", now: now)
      predictor.recordCommit(previousContext: "我想", committedWord: "喝奶茶", now: now)
      #expect(predictor.predict(afterContext: "我想", limit: 8, now: now).first?.text == "喝奶茶")

      try predictor.deletePredictionCandidate(candidateText: "喝奶茶", afterContext: "我想")
      let afterHabitDelete = predictor.predict(afterContext: "我想", limit: 8, now: now).map(\.text)
      #expect(!afterHabitDelete.contains("喝奶茶"))

      // 2. Whole-word lexicon completion: "aaabbbb" -> "aaa" -> "bbbb"
      for _ in 0..<4 {
        predictor.recordWholePhrase("aaabbbb", now: now)
      }
      #expect(predictor.predict(afterContext: "aaa", limit: 8, now: now).first?.text == "bbbb")

      try predictor.deletePredictionCandidate(candidateText: "bbbb", afterContext: "aaa")
      let afterLexDelete = predictor.predict(afterContext: "aaa", limit: 8, now: now).map(\.text)
      #expect(!afterLexDelete.contains("bbbb"))
    }
  }

  @Test("UserHabitStore CRUD, search, merge/replace import, and clearAll")
  func userHabitStoreCRUDAndImport() throws {
    try withTempDirectory { tmpDir in
      let dbURL = tmpDir.appendingPathComponent(UserHabitStore.defaultFilename)
      let store = try UserHabitStore(databaseURL: dbURL)
      defer { store.close() }

      let ts: Int64 = 1_750_000_000
      try store.upsertHabit(context: "我想", candidate: "喝奶茶", freq: 4, lastUsed: ts, merge: false)
      try store.upsertHabit(context: "你好", candidate: "世界", freq: 2, lastUsed: ts, merge: false)
      try store.upsertLexicon(term: "aaabbbb", freq: 4, lastUsed: ts, merge: false)
      try store.upsertLexicon(term: "SmartInput", freq: 5, lastUsed: ts, merge: false)

      let counts1 = try store.counts()
      #expect(counts1.habits == 2)
      #expect(counts1.lexicon == 2)

      let filteredHabits = try store.fetchHabits(searchQuery: "奶茶")
      #expect(filteredHabits.count == 1)
      #expect(filteredHabits.first?.context == "我想")

      let filteredLex = try store.fetchLexicon(searchQuery: "smart")
      #expect(filteredLex.count == 1)
      #expect(filteredLex.first?.term == "SmartInput")

      // Merge import accumulates frequencies
      try store.importRecords(
        habits: [UserHabitRecord(context: "我想", candidate: "喝奶茶", freq: 3, lastUsed: ts + 10)],
        lexicon: [UserLexiconRecord(term: "aaabbbb", freq: 2, lastUsed: ts + 10)],
        replaceExisting: false
      )
      let mergedHabit = try #require(try store.fetchHabits(searchQuery: "喝奶茶").first)
      #expect(mergedHabit.freq == 7)
      let mergedLex = try #require(try store.fetchLexicon(searchQuery: "aaabbbb").first)
      #expect(mergedLex.freq == 6)

      // Single deletes
      try store.deleteHabit(context: "你好", candidate: "世界")
      try store.deleteLexicon(term: "SmartInput")
      let counts2 = try store.counts()
      #expect(counts2.habits == 1)
      #expect(counts2.lexicon == 1)

      // Replace import clears old entries
      try store.importRecords(
        habits: [UserHabitRecord(context: "今天", candidate: "开心", freq: 4, lastUsed: ts + 20)],
        lexicon: [UserLexiconRecord(term: "Swift6", freq: 4, lastUsed: ts + 20)],
        replaceExisting: true
      )
      let counts3 = try store.counts()
      #expect(counts3.habits == 1)
      #expect(counts3.lexicon == 1)
      #expect(try store.fetchHabits().first?.candidate == "开心")
      #expect(try store.fetchLexicon().first?.term == "Swift6")

      try store.clearAll()
      let counts4 = try store.counts()
      #expect(counts4.habits == 0)
      #expect(counts4.lexicon == 0)
    }
  }
}
