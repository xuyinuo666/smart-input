import Foundation

/// Descriptor for an open-source `librime-octagram` `.gram` language model.
public struct OctagramModelDescriptor: Equatable, Hashable, Codable, Sendable {
  /// Value written to Rime's `grammar/language` key (no `.gram` suffix).
  public let modelName: String
  /// File name inside the Rime user directory (e.g. `"wanxiang-lts-zh-hans.gram"`).
  public let fileName: String
  /// Direct HTTPS download URL.
  public let downloadURL: URL
  /// Minimum valid file size in bytes (guards against truncated downloads / HTML error pages).
  public let expectedMinimumBytes: Int64
  /// Expected binary magic prefix in the first 32 bytes (`"Rime::Grammar/"`).
  public let expectedMagicHeader: String
  /// License identifier for attribution UI.
  public let license: String

  /// Official `amzxyz/RIME-LMDG` LTS Simplified Chinese grammar model (366.14 MB, CC-BY-4.0).
  /// Compatible with Hamster's built-in `librime-octagram` (NOTE: `.dlm` is NOT compatible).
  public static let wanxiangLTSZhHans = OctagramModelDescriptor(
    modelName: "wanxiang-lts-zh-hans",
    fileName: "wanxiang-lts-zh-hans.gram",
    downloadURL: URL(
      string: "https://github.com/amzxyz/RIME-LMDG/releases/download/LTS/wanxiang-lts-zh-hans.gram"
    )!,
    expectedMinimumBytes: 300_000_000,
    expectedMagicHeader: "Rime::Grammar/",
    license: "CC-BY-4.0"
  )

  public init(
    modelName: String,
    fileName: String,
    downloadURL: URL,
    expectedMinimumBytes: Int64,
    expectedMagicHeader: String = "Rime::Grammar/",
    license: String = "CC-BY-4.0"
  ) {
    self.modelName = modelName
    self.fileName = fileName
    self.downloadURL = downloadURL
    self.expectedMinimumBytes = expectedMinimumBytes
    self.expectedMagicHeader = expectedMagicHeader
    self.license = license
  }
}

/// Installation state of an octagram `.gram` file in the Rime user directory.
public enum OctagramModelStatus: Equatable, Sendable {
  case notInstalled
  case installed(fileURL: URL, fileSizeBytes: Int64)
  case corrupted(fileURL: URL, reason: String)

  public var isInstalled: Bool {
    if case .installed = self { return true }
    return false
  }
}

/// Download progress payload emitted during disk-streamed `.gram` downloads.
public struct OctagramDownloadProgress: Equatable, Sendable {
  public let bytesWritten: Int64
  public let totalBytesExpected: Int64
  public var fractionCompleted: Double {
    guard totalBytesExpected > 0 else { return 0.0 }
    return min(1.0, max(0.0, Double(bytesWritten) / Double(totalBytesExpected)))
  }

  public init(bytesWritten: Int64, totalBytesExpected: Int64) {
    self.bytesWritten = bytesWritten
    self.totalBytesExpected = totalBytesExpected
  }
}

/// Tunable `grammar:` and `translator:` configuration written to `<schema>.custom.yaml`.
public struct OctagramGrammarConfig: Equatable, Hashable, Codable, Sendable {
  public var language: String
  public var collocationMaxLength: Int
  public var collocationMinLength: Int
  public var collocationPenalty: Int
  public var nonCollocationPenalty: Int
  public var weakCollocationPenalty: Int
  public var rearPenalty: Int
  public var enableCompletion: Bool
  public var enableSentence: Bool
  public var enableUserDict: Bool
  public var coreWordLength: Int
  public var maxWordLength: Int
  public var contextualSuggestions: Bool
  public var maxHomophones: Int

  /// Recommended defaults matching `imfuxiao/wanxiang-mini` (`t9` / `wanxiang`) and `amzxyz/rime-wanxiang`.
  public static let wanxiangDefault = OctagramGrammarConfig(
    language: "wanxiang-lts-zh-hans",
    collocationMaxLength: 6,
    collocationMinLength: 2,
    collocationPenalty: -14,
    nonCollocationPenalty: -6,
    weakCollocationPenalty: -100,
    rearPenalty: -18,
    enableCompletion: true,
    enableSentence: true,
    enableUserDict: true,
    coreWordLength: 4,
    maxWordLength: 7,
    contextualSuggestions: false,
    maxHomophones: 8
  )

  public init(
    language: String = "wanxiang-lts-zh-hans",
    collocationMaxLength: Int = 6,
    collocationMinLength: Int = 2,
    collocationPenalty: Int = -14,
    nonCollocationPenalty: Int = -6,
    weakCollocationPenalty: Int = -100,
    rearPenalty: Int = -18,
    enableCompletion: Bool = true,
    enableSentence: Bool = true,
    enableUserDict: Bool = true,
    coreWordLength: Int = 4,
    maxWordLength: Int = 7,
    contextualSuggestions: Bool = false,
    maxHomophones: Int = 8
  ) {
    self.language = language
    self.collocationMaxLength = collocationMaxLength
    self.collocationMinLength = collocationMinLength
    self.collocationPenalty = collocationPenalty
    self.nonCollocationPenalty = nonCollocationPenalty
    self.weakCollocationPenalty = weakCollocationPenalty
    self.rearPenalty = rearPenalty
    self.enableCompletion = enableCompletion
    self.enableSentence = enableSentence
    self.enableUserDict = enableUserDict
    self.coreWordLength = coreWordLength
    self.maxWordLength = maxWordLength
    self.contextualSuggestions = contextualSuggestions
    self.maxHomophones = maxHomophones
  }
}

/// Errors thrown by `OctagramModelManager`.
public enum OctagramModelError: Error, LocalizedError, Equatable, Sendable {
  case invalidModelFile(reason: String)
  case httpStatusFailure(statusCode: Int)
  case downloadCancelled
  case downloadFailed(reason: String)

  public var errorDescription: String? {
    switch self {
    case .invalidModelFile(let reason):
      return "Invalid octagram .gram file: \(reason)"
    case .httpStatusFailure(let statusCode):
      return "Octagram model download failed with HTTP status \(statusCode)."
    case .downloadCancelled:
      return "Octagram model download was cancelled."
    case .downloadFailed(let reason):
      return "Octagram model download failed: \(reason)"
    }
  }
}

/// Cancellable handle returned when starting a streamed `.gram` download.
public final class OctagramDownloadHandle: @unchecked Sendable {
  private let lock = NSLock()
  private var task: URLSessionDownloadTask?
  private var session: URLSession?
  private var onCancelAction: (() -> Void)?
  private var isCancelled = false

  fileprivate init() {}

  /// Attaches an active download task/session; returns `false` if already cancelled before attach.
  @discardableResult
  fileprivate func attach(
    task: URLSessionDownloadTask,
    session: URLSession,
    onCancel: @escaping () -> Void
  ) -> Bool {
    lock.lock()
    if isCancelled {
      lock.unlock()
      task.cancel()
      session.invalidateAndCancel()
      onCancel()
      return false
    }
    self.task = task
    self.session = session
    self.onCancelAction = onCancel
    lock.unlock()
    return true
  }

  /// Cancels the in-flight download, invalidates its session, and guarantees prompt cancellation delivery.
  public func cancel() {
    lock.lock()
    isCancelled = true
    let t = task
    let s = session
    let cancelAction = onCancelAction
    task = nil
    session = nil
    onCancelAction = nil
    lock.unlock()
    t?.cancel()
    s?.invalidateAndCancel()
    cancelAction?()
  }
}

/// Manages the optional on-demand `wanxiang-lts-zh-hans.gram` model and Rime `*.custom.yaml` patches.
///
/// Downloads stream directly to disk via `URLSessionDownloadTask` (zero 366 MB heap buffering) and
/// install atomically after validating both file size and the `"Rime::Grammar/"` binary header.
public final class OctagramModelManager: Sendable {
  public static let managedBlockBegin = "# BEGIN SMARTINPUT_GRAMMAR_MANAGED"
  public static let managedBlockEnd = "# END SMARTINPUT_GRAMMAR_MANAGED"

  public let descriptor: OctagramModelDescriptor

  public init(descriptor: OctagramModelDescriptor = .wanxiangLTSZhHans) {
    self.descriptor = descriptor
  }

  // MARK: - Status & File Management

  /// Resolves `<rimeUserDirectory>/<descriptor.fileName>`.
  public func modelFileURL(in rimeUserDirectory: URL) -> URL {
    rimeUserDirectory.appendingPathComponent(descriptor.fileName, isDirectory: false)
  }

  /// Inspects whether the `.gram` model is installed and passes magic-header + size verification.
  public func status(in rimeUserDirectory: URL) -> OctagramModelStatus {
    let url = modelFileURL(in: rimeUserDirectory)
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) else {
      return .notInstalled
    }

    do {
      let attrs = try fm.attributesOfItem(atPath: url.path)
      let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
      if let reason = validateFile(at: url, fileSize: fileSize) {
        return .corrupted(fileURL: url, reason: reason)
      }
      return .installed(fileURL: url, fileSizeBytes: fileSize)
    } catch {
      return .corrupted(fileURL: url, reason: error.localizedDescription)
    }
  }

  /// Convenience check returning `true` only when the model is installed and valid.
  public func isInstalled(in rimeUserDirectory: URL) -> Bool {
    status(in: rimeUserDirectory).isInstalled
  }

  /// Atomically validates and installs a downloaded `.gram` file into `rimeUserDirectory`.
  ///
  /// Uses a same-directory temporary staging file + `replaceItemAt` so `librime-octagram` never
  /// observes a partially written `.gram` file.
  @discardableResult
  public func installDownloadedFile(
    from temporaryFileURL: URL,
    into rimeUserDirectory: URL
  ) throws -> URL {
    let fm = FileManager.default
    try fm.createDirectory(at: rimeUserDirectory, withIntermediateDirectories: true)

    let attrs = try fm.attributesOfItem(atPath: temporaryFileURL.path)
    let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
    if let reason = validateFile(at: temporaryFileURL, fileSize: fileSize) {
      throw OctagramModelError.invalidModelFile(reason: reason)
    }

    let destinationURL = modelFileURL(in: rimeUserDirectory)
    let stagingURL = rimeUserDirectory.appendingPathComponent(
      ".\(descriptor.fileName).staging-\(UUID().uuidString)"
    )

    if fm.fileExists(atPath: stagingURL.path) {
      try? fm.removeItem(at: stagingURL)
    }

    // Move (or copy if across volumes) into the destination directory first so replacement is atomic.
    do {
      try fm.moveItem(at: temporaryFileURL, to: stagingURL)
    } catch {
      try fm.copyItem(at: temporaryFileURL, to: stagingURL)
      try? fm.removeItem(at: temporaryFileURL)
    }

    do {
      if fm.fileExists(atPath: destinationURL.path) {
        _ = try fm.replaceItemAt(destinationURL, withItemAt: stagingURL)
      } else {
        try fm.moveItem(at: stagingURL, to: destinationURL)
      }
    } catch {
      try? fm.removeItem(at: stagingURL)
      throw error
    }

    return destinationURL
  }

  /// Removes the installed `.gram` file (and any leftover staging files) to reclaim disk space.
  public func deleteModel(in rimeUserDirectory: URL) throws {
    let fm = FileManager.default
    let url = modelFileURL(in: rimeUserDirectory)
    if fm.fileExists(atPath: url.path) {
      try fm.removeItem(at: url)
    }
    if let entries = try? fm.contentsOfDirectory(at: rimeUserDirectory, includingPropertiesForKeys: nil) {
      let prefix = ".\(descriptor.fileName).staging-"
      for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
        try? fm.removeItem(at: entry)
      }
    }
  }

  // MARK: - Streamed Disk Download

  /// Starts a disk-streamed `URLSessionDownloadTask` (never buffers the 366 MB file in memory).
  ///
  /// - Parameters:
  ///   - rimeUserDirectory: Target Rime user directory where `<fileName>` will be installed atomically.
  ///   - configuration: Optional `URLSessionConfiguration` (defaults to `.default` with no memory cache).
  ///   - onProgress: Called periodically with written/expected byte counts.
  ///   - completion: Called once with the installed file URL or an error.
  @discardableResult
  public func startDownload(
    into rimeUserDirectory: URL,
    configuration: URLSessionConfiguration? = nil,
    onProgress: @escaping @Sendable (OctagramDownloadProgress) -> Void,
    completion: @escaping @Sendable (Result<URL, Error>) -> Void
  ) -> OctagramDownloadHandle {
    let handle = OctagramDownloadHandle()
    startDownload(
      into: rimeUserDirectory,
      configuration: configuration,
      handle: handle,
      onProgress: onProgress,
      completion: completion
    )
    return handle
  }

  private func startDownload(
    into rimeUserDirectory: URL,
    configuration: URLSessionConfiguration?,
    handle: OctagramDownloadHandle,
    onProgress: @escaping @Sendable (OctagramDownloadProgress) -> Void,
    completion: @escaping @Sendable (Result<URL, Error>) -> Void
  ) {
    let sessionConfig = configuration ?? {
      let cfg = URLSessionConfiguration.default
      cfg.urlCache = nil
      cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
      cfg.timeoutIntervalForResource = 3_600
      return cfg
    }()

    let delegate = StreamedDownloadDelegate(
      manager: self,
      rimeUserDirectory: rimeUserDirectory,
      onProgress: onProgress,
      completion: completion
    )
    let session = URLSession(configuration: sessionConfig, delegate: delegate, delegateQueue: nil)
    let task = session.downloadTask(with: descriptor.downloadURL)
    let attached = handle.attach(task: task, session: session) {
      delegate.cancelImmediately(session: session)
    }
    if attached {
      task.resume()
    }
  }

  /// Async/await wrapper around `startDownload` with full Swift `Task` cancellation propagation.
  public func download(
    into rimeUserDirectory: URL,
    configuration: URLSessionConfiguration? = nil,
    onProgress: @escaping @Sendable (OctagramDownloadProgress) -> Void = { _ in }
  ) async throws -> URL {
    let handle = OctagramDownloadHandle()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        self.startDownload(
          into: rimeUserDirectory,
          configuration: configuration,
          handle: handle,
          onProgress: onProgress
        ) { result in
          continuation.resume(with: result)
        }
      }
    } onCancel: {
      handle.cancel()
    }
  }

  // MARK: - Rime Custom YAML Patch Generation & Non-Destructive Merging

  /// Generates the managed indented patch body (without top-level `patch:`) for `<schema>.custom.yaml`.
  public func generateManagedPatchBlock(
    enabled: Bool,
    config: OctagramGrammarConfig = .wanxiangDefault
  ) -> String {
    var lines: [String] = []
    lines.append("  \(Self.managedBlockBegin)")
    if enabled {
      let lang = config.language.isEmpty ? descriptor.modelName : config.language
      lines.append("  grammar:")
      lines.append("    language: \(lang)")
      lines.append("    collocation_max_length: \(config.collocationMaxLength)")
      lines.append("    collocation_min_length: \(config.collocationMinLength)")
      lines.append("    collocation_penalty: \(config.collocationPenalty)")
      lines.append("    non_collocation_penalty: \(config.nonCollocationPenalty)")
      lines.append("    weak_collocation_penalty: \(config.weakCollocationPenalty)")
      lines.append("    rear_penalty: \(config.rearPenalty)")
      lines.append("  translator/enable_completion: \(config.enableCompletion ? "true" : "false")")
      lines.append("  translator/enable_sentence: \(config.enableSentence ? "true" : "false")")
      lines.append("  translator/enable_user_dict: \(config.enableUserDict ? "true" : "false")")
      lines.append("  translator/core_word_length: \(config.coreWordLength)")
      lines.append("  translator/max_word_length: \(config.maxWordLength)")
      lines.append("  translator/contextual_suggestions: \(config.contextualSuggestions ? "true" : "false")")
      lines.append("  translator/max_homophones: \(config.maxHomophones)")
    } else {
      lines.append("  grammar/language: \"\"")
      lines.append("  translator/enable_completion: \(config.enableCompletion ? "true" : "false")")
      lines.append("  translator/enable_sentence: \(config.enableSentence ? "true" : "false")")
      lines.append("  translator/contextual_suggestions: false")
    }
    lines.append("  \(Self.managedBlockEnd)")
    return lines.joined(separator: "\n")
  }

  /// Generates a standalone `<schemaID>.custom.yaml` file content.
  public func generateCustomPatchYAML(
    enabled: Bool,
    schemaID: String = "t9",
    config: OctagramGrammarConfig = .wanxiangDefault
  ) -> String {
    let header = "# \(schemaID).custom.yaml — managed by SmartInput OctagramModelManager\npatch:\n"
    return header + generateManagedPatchBlock(enabled: enabled, config: config) + "\n"
  }

  /// Non-destructively merges the grammar/completion patch into an existing or new `<schema>.custom.yaml`.
  ///
  /// Preserves all existing user/skin patches (such as `ios_t9_punct.lua` and `Shift+Delete` bindings)
  /// outside the `# BEGIN SMARTINPUT_GRAMMAR_MANAGED` ... `# END SMARTINPUT_GRAMMAR_MANAGED` markers.
  public func mergePatch(
    intoExistingYAML existingYAML: String?,
    enabled: Bool,
    schemaID: String = "t9",
    config: OctagramGrammarConfig = .wanxiangDefault
  ) -> String {
    guard let existing = existingYAML, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return generateCustomPatchYAML(enabled: enabled, schemaID: schemaID, config: config)
    }

    let managedBlock = generateManagedPatchBlock(enabled: enabled, config: config)
    let normalized = existing.replacingOccurrences(of: "\r\n", with: "\n")
    var lines = normalized.components(separatedBy: "\n")
    // Avoid trailing empty element duplication when joining later
    if lines.last == "" {
      lines.removeLast()
    }

    // Case 1: Replace existing managed block in place (idempotent).
    if let beginIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == Self.managedBlockBegin }),
       let endIdx = lines[beginIdx...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == Self.managedBlockEnd }) {
      lines.replaceSubrange(beginIdx...endIdx, with: managedBlock.components(separatedBy: "\n"))
      return lines.joined(separator: "\n") + "\n"
    }

    // Case 2: Append cleanly inside an existing root-level (column-0) `patch:` block without duplicating `patch:`.
    // Also normalizes inline empty map `patch: {}` (with optional trailing comment) to `patch:` so nested keys are valid YAML.
    if let patchIdx = lines.firstIndex(where: { Self.parseRootPatchLine($0) != nil }),
       let parsed = Self.parseRootPatchLine(lines[patchIdx]) {
      if parsed.isEmptyInlineMap {
        lines[patchIdx] = parsed.trailingComment.isEmpty ? "patch:" : "patch: \(parsed.trailingComment)"
      }
      // Find the end of the `patch:` section (next non-empty, non-comment root-level key at column 0).
      var insertIdx = lines.count
      if patchIdx + 1 < lines.count {
        for i in (patchIdx + 1)..<lines.count {
          let line = lines[i]
          if line.isEmpty { continue }
          if line.hasPrefix(" ") || line.hasPrefix("\t") { continue }
          let trimmed = line.trimmingCharacters(in: .whitespaces)
          if trimmed.hasPrefix("#") { continue }
          insertIdx = i
          break
        }
      }
      lines.insert(contentsOf: managedBlock.components(separatedBy: "\n"), at: insertIdx)
      return lines.joined(separator: "\n") + "\n"
    }

    // Case 3: Existing file has comments/metadata only without `patch:`.
    lines.append("patch:")
    lines.append(contentsOf: managedBlock.components(separatedBy: "\n"))
    return lines.joined(separator: "\n") + "\n"
  }

  /// Reads, merges, and atomically writes `<customYAMLURL>`.
  public func applyPatch(
    to customYAMLURL: URL,
    enabled: Bool,
    schemaID: String,
    config: OctagramGrammarConfig = .wanxiangDefault
  ) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: customYAMLURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let existing = try? String(contentsOf: customYAMLURL, encoding: .utf8)
    let merged = mergePatch(
      intoExistingYAML: existing,
      enabled: enabled,
      schemaID: schemaID,
      config: config
    )
    try merged.write(to: customYAMLURL, atomically: true, encoding: .utf8)
  }

  /// Applies the grammar/completion patch across multiple Rime schemas (default `["t9", "wanxiang"]`).
  public func applyPatchToSchemas(
    in rimeUserDirectory: URL,
    schemaIDs: [String] = ["t9", "wanxiang"],
    enabled: Bool,
    config: OctagramGrammarConfig = .wanxiangDefault
  ) throws {
    for schemaID in schemaIDs {
      let url = rimeUserDirectory.appendingPathComponent("\(schemaID).custom.yaml")
      try applyPatch(to: url, enabled: enabled, schemaID: schemaID, config: config)
    }
  }

  // MARK: - Private Validation & YAML Helpers

  private struct RootPatchLine {
    let isEmptyInlineMap: Bool
    let trailingComment: String
  }

  /// Matches only column-0 `patch:` (optionally followed by `{}` and/or a `#` comment).
  private static func parseRootPatchLine(_ line: String) -> RootPatchLine? {
    // Must begin at column 0 (no leading indentation)
    guard line.hasPrefix("patch:") else { return nil }
    let rest = String(line.dropFirst("patch:".count))

    // Split optional trailing comment
    let valuePart: String
    let commentPart: String
    if let hashIdx = rest.firstIndex(of: "#") {
      valuePart = String(rest[..<hashIdx]).trimmingCharacters(in: .whitespaces)
      commentPart = String(rest[hashIdx...]).trimmingCharacters(in: .whitespaces)
    } else {
      valuePart = rest.trimmingCharacters(in: .whitespaces)
      commentPart = ""
    }

    if valuePart.isEmpty {
      return RootPatchLine(isEmptyInlineMap: false, trailingComment: commentPart)
    }
    let compactValue = valuePart.replacingOccurrences(of: " ", with: "")
      .replacingOccurrences(of: "\t", with: "")
    if compactValue == "{}" {
      return RootPatchLine(isEmptyInlineMap: true, trailingComment: commentPart)
    }
    return nil
  }

  private func validateFile(at url: URL, fileSize: Int64) -> String? {
    if descriptor.expectedMinimumBytes > 0 && fileSize < descriptor.expectedMinimumBytes {
      return "File size \(fileSize) bytes is smaller than expected minimum \(descriptor.expectedMinimumBytes) bytes."
    }
    guard !descriptor.expectedMagicHeader.isEmpty else { return nil }
    guard let fh = try? FileHandle(forReadingFrom: url) else {
      return "Unable to open file for header verification."
    }
    defer { try? fh.close() }
    guard let headerData = try? fh.read(upToCount: 32) else {
      return "Unable to read file header."
    }
    guard let expectedBytes = descriptor.expectedMagicHeader.data(using: .ascii) else {
      return nil
    }
    guard headerData.count >= expectedBytes.count,
          headerData.prefix(expectedBytes.count) == expectedBytes else {
      let preview = String(data: headerData.prefix(24), encoding: .utf8) ?? "<binary>"
      return "Header mismatch: expected '\(descriptor.expectedMagicHeader)', found '\(preview)'."
    }
    return nil
  }
}

// MARK: - URLSessionDownloadDelegate

private final class StreamedDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  private let manager: OctagramModelManager
  private let rimeUserDirectory: URL
  private let onProgress: @Sendable (OctagramDownloadProgress) -> Void
  private let completion: @Sendable (Result<URL, Error>) -> Void
  private let lock = NSLock()
  private var finished = false

  init(
    manager: OctagramModelManager,
    rimeUserDirectory: URL,
    onProgress: @escaping @Sendable (OctagramDownloadProgress) -> Void,
    completion: @escaping @Sendable (Result<URL, Error>) -> Void
  ) {
    self.manager = manager
    self.rimeUserDirectory = rimeUserDirectory
    self.onProgress = onProgress
    self.completion = completion
  }

  private func finish(_ result: Result<URL, Error>, session: URLSession) {
    lock.lock()
    let shouldEmit = !finished
    finished = true
    lock.unlock()
    session.finishTasksAndInvalidate()
    if shouldEmit {
      completion(result)
    }
  }

  func cancelImmediately(session: URLSession) {
    finish(.failure(OctagramModelError.downloadCancelled), session: session)
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    onProgress(
      OctagramDownloadProgress(
        bytesWritten: totalBytesWritten,
        totalBytesExpected: totalBytesExpectedToWrite
      )
    )
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    if let http = downloadTask.response as? HTTPURLResponse,
       !(200...299).contains(http.statusCode) {
      finish(.failure(OctagramModelError.httpStatusFailure(statusCode: http.statusCode)), session: session)
      return
    }
    do {
      let installedURL = try manager.installDownloadedFile(
        from: location,
        into: rimeUserDirectory
      )
      finish(.success(installedURL), session: session)
    } catch {
      finish(.failure(error), session: session)
    }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    guard let error = error else { return }
    let nsErr = error as NSError
    if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
      finish(.failure(OctagramModelError.downloadCancelled), session: session)
    } else {
      finish(.failure(OctagramModelError.downloadFailed(reason: error.localizedDescription)), session: session)
    }
  }
}
