import Foundation
import Testing
@testable import HamsterPredictionCore

@Suite("OctagramModelManager Tests")
struct OctagramModelManagerTests {

  private func withTempDirectory(_ body: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("OctagramManagerTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try body(dir)
  }

  private func withTempDirectoryAsync(_ body: (URL) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("OctagramManagerTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try await body(dir)
  }

  private func makeMockGramData(payloadSize: Int = 256) -> Data {
    var data = Data("Rime::Grammar/1.0".utf8)
    data.append(Data(repeating: 0, count: max(0, 32 - data.count)))
    data.append(Data(repeating: 0xAB, count: payloadSize))
    return data
  }

  @Test("Status inspection, header/size validation, atomic install, overwrite, and delete")
  func statusAtomicInstallOverwriteAndDelete() throws {
    try withTempDirectory { root in
      let rimeDir = root.appendingPathComponent("Rime", isDirectory: true)
      let stagingDir = root.appendingPathComponent("Staging", isDirectory: true)
      try FileManager.default.createDirectory(at: rimeDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

      let descriptor = OctagramModelDescriptor(
        modelName: "wanxiang-lts-zh-hans",
        fileName: "wanxiang-lts-zh-hans.gram",
        downloadURL: URL(string: "https://example.invalid/wanxiang-lts-zh-hans.gram")!,
        expectedMinimumBytes: 64
      )
      let manager = OctagramModelManager(descriptor: descriptor)

      // Initially absent
      #expect(manager.status(in: rimeDir) == .notInstalled)
      #expect(!manager.isInstalled(in: rimeDir))

      // Rejects wrong header (e.g. HTML 404 or incompatible .dlm)
      let badHeaderFile = stagingDir.appendingPathComponent("bad.gram")
      try (Data("<html>404 Not Found</html>".utf8) + Data(repeating: 0x20, count: 128)).write(to: badHeaderFile)
      #expect(throws: OctagramModelError.self) {
        _ = try manager.installDownloadedFile(from: badHeaderFile, into: rimeDir)
      }
      #expect(manager.status(in: rimeDir) == .notInstalled)

      // Rejects truncated file below expectedMinimumBytes
      let tinyFile = stagingDir.appendingPathComponent("tiny.gram")
      try Data("Rime::Grammar/1.0".utf8).write(to: tinyFile)
      #expect(throws: OctagramModelError.self) {
        _ = try manager.installDownloadedFile(from: tinyFile, into: rimeDir)
      }

      // Valid atomic install
      let validV1 = stagingDir.appendingPathComponent("v1.gram")
      let dataV1 = makeMockGramData(payloadSize: 256)
      try dataV1.write(to: validV1)

      let installedURL = try manager.installDownloadedFile(from: validV1, into: rimeDir)
      #expect(installedURL == manager.modelFileURL(in: rimeDir))
      #expect(manager.status(in: rimeDir) == .installed(fileURL: installedURL, fileSizeBytes: Int64(dataV1.count)))
      #expect(manager.isInstalled(in: rimeDir))

      // Atomic replacement with v2 leaves no staging remnants
      let validV2 = stagingDir.appendingPathComponent("v2.gram")
      let dataV2 = makeMockGramData(payloadSize: 512)
      try dataV2.write(to: validV2)
      let replacedURL = try manager.installDownloadedFile(from: validV2, into: rimeDir)
      #expect(manager.status(in: rimeDir) == .installed(fileURL: replacedURL, fileSizeBytes: Int64(dataV2.count)))
      let dirEntries = try FileManager.default.contentsOfDirectory(atPath: rimeDir.path)
      #expect(dirEntries == ["wanxiang-lts-zh-hans.gram"])

      // Delete cleans up completely
      try manager.deleteModel(in: rimeDir)
      #expect(manager.status(in: rimeDir) == .notInstalled)
    }
  }

  @Test("Corrupted or truncated .gram on disk reports .corrupted")
  func corruptedFileOnDiskIsReportedAsCorrupted() throws {
    try withTempDirectory { rimeDir in
      let manager = OctagramModelManager() // default wanxiangLTSZhHans (300 MB min)
      let dest = manager.modelFileURL(in: rimeDir)
      try Data("not-a-gram-file".utf8).write(to: dest)

      let st = manager.status(in: rimeDir)
      if case .corrupted(let url, let reason) = st {
        #expect(url == dest)
        #expect(!reason.isEmpty)
      } else {
        Issue.record("Expected .corrupted status, got \(st)")
      }
    }
  }

  @Test("Streamed disk download via mock URLProtocol reports progress and installs atomically")
  func streamedDiskDownloadWithMockProtocol() async throws {
    try await withTempDirectoryAsync { rimeDir in
      let mockPayload = makeMockGramData(payloadSize: 4096)
      let mockURL = URL(string: "https://mock.local/wanxiang-lts-zh-hans.gram")!

      MockGramURLProtocol.responseData = mockPayload
      MockGramURLProtocol.statusCode = 200
      defer { MockGramURLProtocol.responseData = nil }

      let cfg = URLSessionConfiguration.ephemeral
      cfg.protocolClasses = [MockGramURLProtocol.self]

      let descriptor = OctagramModelDescriptor(
        modelName: "wanxiang-lts-zh-hans",
        fileName: "wanxiang-lts-zh-hans.gram",
        downloadURL: mockURL,
        expectedMinimumBytes: 1024
      )
      let manager = OctagramModelManager(descriptor: descriptor)

      let progressRecorder = ProgressRecorder()
      let installed = try await manager.download(into: rimeDir, configuration: cfg) { prog in
        progressRecorder.record(prog)
      }

      #expect(installed == manager.modelFileURL(in: rimeDir))
      #expect(
        manager.status(in: rimeDir) == .installed(fileURL: installed, fileSizeBytes: Int64(mockPayload.count))
      )
      #expect(!progressRecorder.snapshot().isEmpty)
    }
  }

  @Test("Non-destructive YAML patch merge preserves existing t9.custom.yaml entries and toggles cleanly")
  func yamlGenerationAndNonDestructiveMerge() throws {
    try withTempDirectory { rimeDir in
      let manager = OctagramModelManager()

      // Existing t9.custom.yaml containing iOS26-T9 Lua & keybinding patches
      let existingT9Custom = """
      # User & iOS26-T9 patches
      patch:
        "engine/filters/@after 0": lua_filter@*ios_t9_punct
        editor/bindings/Shift+Delete: delete_candidate
      """
      let t9CustomURL = rimeDir.appendingPathComponent("t9.custom.yaml")
      try existingT9Custom.write(to: t9CustomURL, atomically: true, encoding: .utf8)

      // 1. Enable grammar -> merges cleanly under single `patch:` preserving existing keys
      try manager.applyPatch(to: t9CustomURL, enabled: true, schemaID: "t9")
      let enabledYAML = try String(contentsOf: t9CustomURL, encoding: .utf8)

      #expect(enabledYAML.components(separatedBy: "\npatch:").count - 1 == 1)
      #expect(enabledYAML.contains("lua_filter@*ios_t9_punct"))
      #expect(enabledYAML.contains("editor/bindings/Shift+Delete: delete_candidate"))
      #expect(enabledYAML.contains("language: wanxiang-lts-zh-hans"))
      #expect(enabledYAML.contains("translator/enable_completion: true"))
      #expect(enabledYAML.contains("translator/contextual_suggestions: false"))

      // 2. Disable grammar -> replaces ONLY managed block in place (idempotent)
      try manager.applyPatch(to: t9CustomURL, enabled: false, schemaID: "t9")
      let disabledYAML = try String(contentsOf: t9CustomURL, encoding: .utf8)

      #expect(disabledYAML.contains("lua_filter@*ios_t9_punct"))
      #expect(disabledYAML.contains("editor/bindings/Shift+Delete: delete_candidate"))
      #expect(disabledYAML.contains("grammar/language: \"\""))
      #expect(!disabledYAML.contains("language: wanxiang-lts-zh-hans"))
      #expect(disabledYAML.components(separatedBy: OctagramModelManager.managedBlockBegin).count - 1 == 1)

      // 3. Apply across multiple schemas creates new wanxiang.custom.yaml cleanly
      try manager.applyPatchToSchemas(in: rimeDir, schemaIDs: ["t9", "wanxiang"], enabled: true)
      let wanxiangCustom = try String(
        contentsOf: rimeDir.appendingPathComponent("wanxiang.custom.yaml"),
        encoding: .utf8
      )
      #expect(wanxiangCustom.contains("patch:\n"))
      #expect(wanxiangCustom.contains("language: wanxiang-lts-zh-hans"))
      #expect(wanxiangCustom.contains("translator/enable_completion: true"))
    }
  }

  @Test("mergePatch normalizes root patch: {} and ignores indented patch: keys")
  func mergePatchHandlesInlineEmptyMapAndIndentedPatch() {
    let manager = OctagramModelManager()

    // Case A: inline empty map `patch: {}`
    let mergedEmptyMap = manager.mergePatch(intoExistingYAML: "patch: {}\n", enabled: true, schemaID: "t9")
    #expect(!mergedEmptyMap.contains("patch: {}"))
    #expect(mergedEmptyMap.hasPrefix("patch:\n  # BEGIN SMARTINPUT_GRAMMAR_MANAGED\n"))
    #expect(mergedEmptyMap.contains("language: wanxiang-lts-zh-hans"))

    // Case B: inline empty map with trailing comment
    let mergedCommented = manager.mergePatch(
      intoExistingYAML: "# header\npatch: { } # placeholder\n",
      enabled: true,
      schemaID: "t9"
    )
    #expect(!mergedCommented.contains("{ }"))
    #expect(mergedCommented.contains("patch: # placeholder\n  # BEGIN SMARTINPUT_GRAMMAR_MANAGED\n"))

    // Case C: indented `  patch:` under another root key is NOT mistaken for root `patch:`
    let indentedYAML = """
    metadata:
      patch: custom_value
    """
    let mergedIndented = manager.mergePatch(intoExistingYAML: indentedYAML, enabled: true, schemaID: "t9")
    #expect(mergedIndented.contains("metadata:\n  patch: custom_value\npatch:\n  # BEGIN SMARTINPUT_GRAMMAR_MANAGED\n"))
  }

  @Test("Async download propagates Swift Task cancellation promptly (in-flight and pre-cancelled)")
  func asyncDownloadTaskCancellation() async throws {
    try await withTempDirectoryAsync { rimeDir in
      let descriptor = OctagramModelDescriptor(
        modelName: "wanxiang-lts-zh-hans",
        fileName: "wanxiang-lts-zh-hans.gram",
        downloadURL: URL(string: "https://mock.local/hang.gram")!,
        expectedMinimumBytes: 64
      )
      let manager = OctagramModelManager(descriptor: descriptor)

      // 1. In-flight download cancelled via Swift Task.cancel()
      let cfg = URLSessionConfiguration.ephemeral
      cfg.protocolClasses = [HangingMockURLProtocol.self]
      HangingMockURLProtocol.reset()

      let task = Task<URL, Error> {
        try await manager.download(into: rimeDir, configuration: cfg)
      }

      // Wait briefly until URLProtocol receives the request, then cancel the Swift Task
      try await Task.sleep(nanoseconds: 50_000_000)
      task.cancel()

      do {
        _ = try await task.value
        Issue.record("Expected downloadCancelled error, but download succeeded")
      } catch let err as OctagramModelError {
        #expect(err == .downloadCancelled)
      } catch {
        Issue.record("Expected OctagramModelError.downloadCancelled, got \(error)")
      }

      // 2. Already-cancelled Task returns downloadCancelled immediately without hanging
      let preCancelled = Task<URL, Error> {
        try await manager.download(into: rimeDir, configuration: cfg)
      }
      preCancelled.cancel()
      do {
        _ = try await preCancelled.value
        Issue.record("Expected downloadCancelled on pre-cancelled task")
      } catch let err as OctagramModelError {
        #expect(err == .downloadCancelled)
      } catch {
        Issue.record("Expected OctagramModelError.downloadCancelled, got \(error)")
      }
    }
  }
}

// MARK: - Test Helpers

private final class ProgressRecorder: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [OctagramDownloadProgress] = []

  func record(_ p: OctagramDownloadProgress) {
    lock.lock()
    items.append(p)
    lock.unlock()
  }

  func snapshot() -> [OctagramDownloadProgress] {
    lock.lock()
    defer { lock.unlock() }
    return items
  }
}

private final class MockGramURLProtocol: URLProtocol {
  static var responseData: Data?
  static var statusCode: Int = 200

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url else { return }
    let data = Self.responseData ?? Data()
    let resp = HTTPURLResponse(
      url: url,
      statusCode: Self.statusCode,
      httpVersion: "HTTP/1.1",
      headerFields: ["Content-Length": "\(data.count)"]
    )!
    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

/// Mock URLProtocol that holds the request open until cancelled, verifying Task cancellation propagation.
private final class HangingMockURLProtocol: URLProtocol {
  private static let lock = NSLock()
  private static var _stopped = false

  static func reset() {
    lock.lock()
    _stopped = false
    lock.unlock()
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url else { return }
    let resp = HTTPURLResponse(
      url: url,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: ["Content-Length": "1048576"]
    )!
    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
    // Intentionally do not call didFinishLoading; waits for cancellation.
  }

  override func stopLoading() {
    Self.lock.lock()
    Self._stopped = true
    Self.lock.unlock()
  }
}
