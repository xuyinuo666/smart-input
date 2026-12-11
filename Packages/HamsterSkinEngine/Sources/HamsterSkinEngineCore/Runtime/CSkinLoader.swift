import Foundation
import ZIPFoundation

// MARK: - Skin Package & Errors

public enum CSkinLoaderError: Error, LocalizedError, Equatable, Sendable {
  case archiveNotFound(String)
  case invalidArchive(String)
  case unsafeArchivePath(String)
  case missingConfigYaml(String)
  case missingKeyboardFile(String)
  case missingAppearancePair(fileName: String, missingAppearance: CSkinAppearance)
  case ioFailure(String)

  public var errorDescription: String? {
    switch self {
    case .archiveNotFound(let p): return "Skin archive or directory not found: \(p)"
    case .invalidArchive(let p): return "Invalid .cskin ZIP archive: \(p)"
    case .unsafeArchivePath(let p): return "Unsafe zip-slip entry path rejected: \(p)"
    case .missingConfigYaml(let p): return "Skin directory is missing config.yaml: \(p)"
    case .missingKeyboardFile(let p): return "Missing keyboard YAML file: \(p)"
    case .missingAppearancePair(let file, let mode):
      return "Skin is missing \(mode.rawValue)/\(file).yaml pair"
    case .ioFailure(let msg): return "Skin I/O error: \(msg)"
    }
  }
}

public struct CSkinMetadata: Equatable, Hashable, Identifiable, Sendable {
  /// Directory basename (unique skin identifier, e.g. `"iOS原生九键"`).
  public var id: String { folderName }
  public var folderName: String
  public var displayName: String
  public var author: String?
  public var schemaVersion: Int
  public var directoryURL: URL
  public var demoImageURL: URL?
  public var readmeURL: URL?
  public var isBundled: Bool

  public init(
    folderName: String,
    displayName: String,
    author: String? = nil,
    schemaVersion: Int = 2,
    directoryURL: URL,
    demoImageURL: URL? = nil,
    readmeURL: URL? = nil,
    isBundled: Bool = false
  ) {
    self.folderName = folderName
    self.displayName = displayName
    self.author = author
    self.schemaVersion = schemaVersion
    self.directoryURL = directoryURL
    self.demoImageURL = demoImageURL
    self.readmeURL = readmeURL
    self.isBundled = isBundled
  }
}

/// A validated, loaded `.cskin` (Schema v2) package on disk with lazy per-keyboard YAML & atlas loading.
public final class CSkinPackage: @unchecked Sendable {
  public let metadata: CSkinMetadata
  public let config: CSkinConfig
  public let rootURL: URL

  private let lock = NSLock()
  private var layoutCache: [String: CSkinKeyboardLayout] = [:]
  private var atlasCache: [String: CSkinSpriteAtlas] = [:]

  public init(metadata: CSkinMetadata, config: CSkinConfig, rootURL: URL) {
    self.metadata = metadata
    self.config = config
    self.rootURL = rootURL
  }

  /// Loads and caches the keyboard layout YAML for `(keyboardType, device, orientation, appearance)`.
  /// Returns `nil` if `keyboardType` is not declared in `config.yaml` (e.g., `emojis` -> built-in Emoji panel).
  public func loadKeyboardLayout(
    keyboardType: String,
    device: CSkinDeviceIdiom,
    orientation: CSkinOrientation,
    appearance: CSkinAppearance
  ) throws -> CSkinKeyboardLayout? {
    guard let fileName = config.resolveFileName(
      keyboardType: keyboardType,
      device: device,
      orientation: orientation
    ) else {
      return nil
    }
    return try loadKeyboardLayout(fileName: fileName, appearance: appearance)
  }

  /// Loads and caches `<appearance>/<fileName>.yaml`.
  public func loadKeyboardLayout(
    fileName: String,
    appearance: CSkinAppearance
  ) throws -> CSkinKeyboardLayout {
    let cacheKey = "\(appearance.rawValue)/\(fileName)"
    lock.lock()
    if let cached = layoutCache[cacheKey] {
      lock.unlock()
      return cached
    }
    lock.unlock()

    let fileURL = rootURL
      .appendingPathComponent(appearance.rawValue, isDirectory: true)
      .appendingPathComponent("\(fileName).yaml")
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      throw CSkinLoaderError.missingKeyboardFile(cacheKey + ".yaml")
    }

    let yaml: String
    do {
      yaml = try String(contentsOf: fileURL, encoding: .utf8)
    } catch {
      throw CSkinLoaderError.ioFailure(error.localizedDescription)
    }

    let parsed = try CSkinYAMLParser.parseKeyboardLayout(yaml: yaml, fileName: "\(cacheKey).yaml")
    lock.lock()
    // Keep cache bounded for iOS keyboard extension RAM limit (~50MB)
    if layoutCache.count >= 24 {
      layoutCache.removeAll(keepingCapacity: true)
    }
    layoutCache[cacheKey] = parsed
    lock.unlock()
    return parsed
  }

  /// Loads and caches `<appearance>/resources/<file>.yaml`.
  public func loadSpriteAtlas(file: String, appearance: CSkinAppearance) -> CSkinSpriteAtlas? {
    let cacheKey = "\(appearance.rawValue)/\(file)"
    lock.lock()
    if let cached = atlasCache[cacheKey] {
      lock.unlock()
      return cached
    }
    lock.unlock()

    let yamlURL = resourcesDirectoryURL(for: appearance).appendingPathComponent("\(file).yaml")
    guard FileManager.default.fileExists(atPath: yamlURL.path),
          let yaml = try? String(contentsOf: yamlURL, encoding: .utf8),
          let atlas = try? CSkinYAMLParser.parseSpriteAtlas(yaml: yaml, fileName: "\(file).yaml")
    else { return nil }

    lock.lock()
    if atlasCache.count >= 16 {
      atlasCache.removeAll(keepingCapacity: true)
    }
    atlasCache[cacheKey] = atlas
    lock.unlock()
    return atlas
  }

  public func resourcesDirectoryURL(for appearance: CSkinAppearance) -> URL {
    rootURL
      .appendingPathComponent(appearance.rawValue, isDirectory: true)
      .appendingPathComponent("resources", isDirectory: true)
  }

  public func spriteImageURL(file: String, appearance: CSkinAppearance) -> URL {
    resourcesDirectoryURL(for: appearance).appendingPathComponent("\(file).png")
  }

  public func animationImageURL(imageName: String, appearance: CSkinAppearance) -> URL {
    resourcesDirectoryURL(for: appearance).appendingPathComponent(imageName)
  }

  public func fontURL(fileName: String) -> URL {
    rootURL.appendingPathComponent("fonts", isDirectory: true).appendingPathComponent(fileName)
  }

  public func soundURL(fileName: String) -> URL {
    rootURL.appendingPathComponent("sound", isDirectory: true).appendingPathComponent(fileName)
  }

  public func clearCaches() {
    lock.lock()
    layoutCache.removeAll(keepingCapacity: false)
    atlasCache.removeAll(keepingCapacity: false)
    lock.unlock()
  }
}

// MARK: - CSkinLoader (Directory & .cskin ZIP Archive Loader)

public enum CSkinLoader {
  public static func isArchiveJunk(_ name: String) -> Bool {
    name == "__MACOSX" || name == ".DS_Store" || name.hasPrefix("._")
  }

  /// Pure path containment check protecting against zip-slip path traversal.
  public static func isContained(_ destination: URL, in base: URL) -> Bool {
    let basePath = base.standardizedFileURL.path
    let dstPath = destination.standardizedFileURL.path
    if dstPath == basePath { return true }
    let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
    return dstPath.hasPrefix(prefix)
  }

  /// Validates and loads an extracted Schema v2 skin directory.
  /// Verifies `config.yaml`, `schemaVersion >= 2`, and `light/` + `dark/` file pairing for every referenced keyboard.
  public static func loadDirectory(
    at directoryURL: URL,
    isBundled: Bool = false,
    validateAllPairs: Bool = true
  ) throws -> CSkinPackage {
    let fm = FileManager.default
    let configURL = directoryURL.appendingPathComponent("config.yaml")
    guard fm.fileExists(atPath: configURL.path) else {
      throw CSkinLoaderError.missingConfigYaml(directoryURL.path)
    }

    let configYaml: String
    do {
      configYaml = try String(contentsOf: configURL, encoding: .utf8)
    } catch {
      throw CSkinLoaderError.ioFailure(error.localizedDescription)
    }

    let config = try CSkinYAMLParser.parseConfig(yaml: configYaml, fileName: "config.yaml")

    if validateAllPairs {
      for fileName in config.allReferencedFileNames.sorted() {
        for mode in CSkinAppearance.allCases {
          let path = directoryURL
            .appendingPathComponent(mode.rawValue, isDirectory: true)
            .appendingPathComponent("\(fileName).yaml")
          if !fm.fileExists(atPath: path.path) {
            throw CSkinLoaderError.missingAppearancePair(fileName: fileName, missingAppearance: mode)
          }
        }
      }
    }

    let folderName = directoryURL.lastPathComponent
    let demoURL = directoryURL.appendingPathComponent("demo.png")
    let readmeURL = directoryURL.appendingPathComponent("README.md")

    let metadata = CSkinMetadata(
      folderName: folderName,
      displayName: config.name?.isEmpty == false ? config.name! : folderName,
      author: config.author,
      schemaVersion: config.schemaVersion,
      directoryURL: directoryURL,
      demoImageURL: fm.fileExists(atPath: demoURL.path) ? demoURL : nil,
      readmeURL: fm.fileExists(atPath: readmeURL.path) ? readmeURL : nil,
      isBundled: isBundled
    )

    return CSkinPackage(metadata: metadata, config: config, rootURL: directoryURL)
  }

  /// Extracts a `.cskin` ZIP archive safely into `destinationRoot` and returns the loaded & validated `CSkinPackage`.
  /// Supports both standard single-root-folder `.cskin` packages (e.g. `iOS原生九键/config.yaml`) and flat archives.
  public static func extractArchive(
    at archiveURL: URL,
    into destinationRoot: URL,
    isBundled: Bool = false,
    overwrite: Bool = true
  ) throws -> CSkinPackage {
    let fm = FileManager.default
    guard fm.fileExists(atPath: archiveURL.path) else {
      throw CSkinLoaderError.archiveNotFound(archiveURL.path)
    }

    let archive: Archive
    do {
      archive = try Archive(url: archiveURL, accessMode: .read, pathEncoding: .utf8)
    } catch {
      throw CSkinLoaderError.invalidArchive(archiveURL.path)
    }

    let stagingURL = fm.temporaryDirectory.appendingPathComponent("cskin-stage-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: stagingURL, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: stagingURL) }

    for entry in archive {
      let components = entry.path.split(separator: "/").map(String.init)
      if components.isEmpty || components.contains(where: isArchiveJunk) {
        continue
      }
      if components.contains("..") {
        throw CSkinLoaderError.unsafeArchivePath(entry.path)
      }

      let dest = stagingURL.appendingPathComponent(entry.path)
      guard isContained(dest, in: stagingURL) else {
        throw CSkinLoaderError.unsafeArchivePath(entry.path)
      }

      if entry.type == .directory {
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
      } else if entry.type == .file {
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try archive.extract(entry, to: dest)
      }
    }

    // Locate the skin root folder inside stagingURL
    let topItems = try fm.contentsOfDirectory(
      at: stagingURL,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles]
    ).filter { !isArchiveJunk($0.lastPathComponent) }

    let stagedSkinDir: URL
    let targetFolderName: String

    if fm.fileExists(atPath: stagingURL.appendingPathComponent("config.yaml").path) {
      stagedSkinDir = stagingURL
      targetFolderName = archiveURL.deletingPathExtension().lastPathComponent
    } else if topItems.count == 1,
              let only = topItems.first,
              (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              fm.fileExists(atPath: only.appendingPathComponent("config.yaml").path)
    {
      stagedSkinDir = only
      targetFolderName = only.lastPathComponent
    } else {
      throw CSkinLoaderError.missingConfigYaml(archiveURL.lastPathComponent)
    }

    // Validate BEFORE installing into destinationRoot
    _ = try loadDirectory(at: stagedSkinDir, isBundled: isBundled, validateAllPairs: true)

    try fm.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
    let finalDir = destinationRoot.appendingPathComponent(targetFolderName, isDirectory: true)
    guard isContained(finalDir, in: destinationRoot) else {
      throw CSkinLoaderError.unsafeArchivePath(targetFolderName)
    }

    if fm.fileExists(atPath: finalDir.path) {
      if !overwrite, let existing = try? loadDirectory(at: finalDir, isBundled: isBundled, validateAllPairs: true) {
        return existing
      }
      // Overwrite requested OR existing directory is corrupted/incomplete -> self-heal cleanly
      try fm.removeItem(at: finalDir)
    }

    try fm.copyItem(at: stagedSkinDir, to: finalDir)
    return try loadDirectory(at: finalDir, isBundled: isBundled, validateAllPairs: true)
  }
}

// MARK: - CSkinManager (Bundled & User-Imported Skin Registry)

/// Manages installed `.cskin` packages inside a shared storage directory (e.g. App Group `Skins/`).
public final class CSkinManager: @unchecked Sendable {
  public let storageDirectoryURL: URL
  private let lock = NSLock()
  private var loadedPackages: [String: CSkinPackage] = [:]

  public init(storageDirectoryURL: URL) {
    self.storageDirectoryURL = storageDirectoryURL
  }

  /// Ensures storage directory exists and installs any bundled `.cskin` archives if not yet extracted.
  /// When `overwrite == false`, skips re-extracting if a valid skin matching the archive name is already installed.
  @discardableResult
  public func installBundledSkinIfNeeded(archiveURL: URL, overwrite: Bool = false) throws -> CSkinPackage {
    if !overwrite {
      let baseName = archiveURL.deletingPathExtension().lastPathComponent
      if let existing = try? loadSkin(named: baseName) {
        return existing
      }
    }

    let pkg = try CSkinLoader.extractArchive(
      at: archiveURL,
      into: storageDirectoryURL,
      isBundled: true,
      overwrite: overwrite
    )
    lock.lock()
    loadedPackages[pkg.metadata.folderName] = pkg
    loadedPackages[pkg.metadata.displayName] = pkg
    lock.unlock()
    return pkg
  }

  /// Loads `identifier` from `storageDirectoryURL`; if missing and `bundledArchiveURL` is provided,
  /// installs it into `storageDirectoryURL`, automatically falling back to a writable local directory
  /// (`fallbackStorageDirectoryURL`, defaulting to `Caches/SmartInputSkins/` or `tmp/SmartInputSkins/`)
  /// when running inside a read-only iOS `.appex` sandbox.
  @discardableResult
  public func loadOrInstallSkin(
    named identifier: String,
    bundledArchiveURL: URL?,
    fallbackStorageDirectoryURL: URL? = nil
  ) throws -> CSkinPackage {
    if let existing = try? loadSkin(named: identifier) {
      return existing
    }

    guard let archiveURL = bundledArchiveURL,
          FileManager.default.fileExists(atPath: archiveURL.path)
    else {
      throw CSkinLoaderError.archiveNotFound(identifier)
    }

    if let installed = try? installBundledSkinIfNeeded(archiveURL: archiveURL, overwrite: false) {
      return installed
    }

    let fallbackDir = fallbackStorageDirectoryURL ?? Self.defaultWritableFallbackDirectory()
    let fallbackManager = CSkinManager(storageDirectoryURL: fallbackDir)
    if let existingFallback = try? fallbackManager.loadSkin(named: identifier) {
      lock.lock()
      loadedPackages[identifier] = existingFallback
      loadedPackages[existingFallback.metadata.folderName] = existingFallback
      lock.unlock()
      return existingFallback
    }

    let extracted = try fallbackManager.installBundledSkinIfNeeded(archiveURL: archiveURL, overwrite: true)
    lock.lock()
    loadedPackages[identifier] = extracted
    loadedPackages[extracted.metadata.folderName] = extracted
    lock.unlock()
    return extracted
  }

  private static func defaultWritableFallbackDirectory() -> URL {
    let fm = FileManager.default
    let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
    return base.appendingPathComponent("SmartInputSkins", isDirectory: true)
  }

  /// Imports a user-selected `.cskin` archive (e.g. from `UIDocumentPickerViewController` or AirDrop).
  @discardableResult
  public func importSkinArchive(at archiveURL: URL, overwrite: Bool = true) throws -> CSkinPackage {
    let pkg = try CSkinLoader.extractArchive(
      at: archiveURL,
      into: storageDirectoryURL,
      isBundled: false,
      overwrite: overwrite
    )
    lock.lock()
    loadedPackages[pkg.metadata.folderName] = pkg
    lock.unlock()
    return pkg
  }

  /// Lists all valid Schema v2 skins currently present in `storageDirectoryURL`.
  public func listInstalledSkins() -> [CSkinMetadata] {
    let fm = FileManager.default
    guard let children = try? fm.contentsOfDirectory(
      at: storageDirectoryURL,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles]
    ) else {
      return []
    }

    var results: [CSkinMetadata] = []
    for dir in children {
      let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
      guard isDir, !CSkinLoader.isArchiveJunk(dir.lastPathComponent) else { continue }
      if let pkg = try? CSkinLoader.loadDirectory(at: dir, validateAllPairs: false) {
        results.append(pkg.metadata)
      }
    }
    return results.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
  }

  /// Loads a skin by folder name or display name (also matches `"iOS26-T9"` alias to `"iOS原生九键"`).
  public func loadSkin(named identifier: String) throws -> CSkinPackage {
    lock.lock()
    if let cached = loadedPackages[identifier] {
      lock.unlock()
      return cached
    }
    lock.unlock()

    let directURL = storageDirectoryURL.appendingPathComponent(identifier, isDirectory: true)
    if FileManager.default.fileExists(atPath: directURL.appendingPathComponent("config.yaml").path) {
      let pkg = try CSkinLoader.loadDirectory(at: directURL, validateAllPairs: true)
      lock.lock()
      loadedPackages[identifier] = pkg
      loadedPackages[pkg.metadata.folderName] = pkg
      lock.unlock()
      return pkg
    }

    // Fallback: scan installed skins for display name match or well-known alias
    let lowerId = identifier.lowercased()
    let isIOS26T9Alias = (lowerId == "ios26-t9" || identifier == "iOS原生九键")
    let installed = listInstalledSkins()
    if let match = installed.first(where: {
      $0.folderName == identifier
        || $0.displayName == identifier
        || (isIOS26T9Alias && ($0.folderName == "iOS原生九键" || $0.displayName == "iOS原生九键" || $0.folderName.lowercased() == "ios26-t9"))
    }) {
      let pkg = try CSkinLoader.loadDirectory(at: match.directoryURL, validateAllPairs: true)
      lock.lock()
      loadedPackages[identifier] = pkg
      loadedPackages[pkg.metadata.folderName] = pkg
      lock.unlock()
      return pkg
    }

    throw CSkinLoaderError.archiveNotFound(identifier)
  }

  /// Removes a user-imported skin directory.
  public func removeSkin(folderName: String) throws {
    let target = storageDirectoryURL.appendingPathComponent(folderName, isDirectory: true)
    guard CSkinLoader.isContained(target, in: storageDirectoryURL) else {
      throw CSkinLoaderError.unsafeArchivePath(folderName)
    }
    lock.lock()
    loadedPackages.removeValue(forKey: folderName)
    lock.unlock()
    if FileManager.default.fileExists(atPath: target.path) {
      try FileManager.default.removeItem(at: target)
    }
  }

  public func clearMemoryCaches() {
    lock.lock()
    for pkg in loadedPackages.values {
      pkg.clearCaches()
    }
    loadedPackages.removeAll(keepingCapacity: false)
    lock.unlock()
  }
}
