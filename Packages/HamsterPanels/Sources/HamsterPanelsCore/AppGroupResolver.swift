import Foundation

/// Describes how the active container directory for SmartInput data was resolved.
public enum AppGroupResolutionSource: String, Codable, Equatable, Sendable {
  /// Parsed from `Entitlements -> com.apple.security.application-groups` in `embedded.mobileprovision`.
  case embeddedMobileProvision
  /// Read from `Info.plist` (`SmartInputAppGroupID`, `HamsterAppGroupID`, or `AppGroupIdentifier`).
  case infoPlist
  /// Derived dynamically as `group.<mainAppBundleID>`.
  case derivedBundleIdentifier
  /// Matched the legacy upstream Hamster App Group (`group.dev.fuxiao.app.Hamster`) or caller fallback.
  case legacyDefault
  /// No App Group container was accessible; safely fell back to the process sandbox directory.
  case localFallback
}

/// Resolved storage container metadata for main-app and keyboard-extension sharing.
public struct AppGroupResolution: Equatable, Sendable {
  /// The active App Group identifier when `isSharedAppGroup == true`, otherwise `nil`.
  public let groupIdentifier: String?
  /// The resolved root container URL (guaranteed non-optional and writable).
  public let containerURL: URL
  /// Whether the container is a real shared App Group container.
  public let isSharedAppGroup: Bool
  /// The strategy that succeeded in resolving the container.
  public let source: AppGroupResolutionSource

  public init(
    groupIdentifier: String?,
    containerURL: URL,
    isSharedAppGroup: Bool,
    source: AppGroupResolutionSource
  ) {
    self.groupIdentifier = groupIdentifier
    self.containerURL = containerURL
    self.isSharedAppGroup = isSharedAppGroup
    self.source = source
  }
}

/// Safe App Group container resolver engineered for both App Store builds and
/// on-device sideloading / resigning (e.g. 全能签 / ESign).
///
/// Resolution priority:
/// 1. `Entitlements -> com.apple.security.application-groups` parsed from `embedded.mobileprovision`
///    (checks current bundle first, and parent host `.app` bundle when running inside an `.appex`).
/// 2. `Info.plist` explicit override keys (`SmartInputAppGroupID`, `HamsterAppGroupID`, `AppGroupIdentifier`).
/// 3. Derived `group.<mainBundleID>` (stripping extension suffix when running inside `.appex`).
/// 4. Caller-supplied fallback group IDs and legacy `group.dev.fuxiao.app.Hamster`.
/// 5. Graceful fallback to local Application Support / temporary sandbox directory (never crashes!).
public final class AppGroupResolver: @unchecked Sendable {
  public static let legacyHamsterGroupID = "group.dev.fuxiao.app.Hamster"
  public static let infoPlistKeys: [String] = [
    "SmartInputAppGroupID",
    "HamsterAppGroupID",
    "AppGroupIdentifier",
  ]

  public static let shared = AppGroupResolver()

  private let lock = NSLock()
  private var cachedResolution: AppGroupResolution?
  private var cachedVerifiedDefaults: UserDefaults?
  private var cachedUsingFallbackDefaults: Bool = false
  private let bundle: Bundle
  private let extraFallbacks: [String]
  private let fileManager: FileManager

  public var isUsingFallbackUserDefaults: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cachedUsingFallbackDefaults
  }

  public init(
    bundle: Bundle = .main,
    extraFallbacks: [String] = [],
    fileManager: FileManager = .default
  ) {
    self.bundle = bundle
    self.extraFallbacks = extraFallbacks
    self.fileManager = fileManager
  }

  /// Resolves (and caches) the active container for this resolver instance.
  public func resolveContainer() -> AppGroupResolution {
    lock.lock()
    if let cached = cachedResolution {
      lock.unlock()
      return cached
    }
    lock.unlock()

    let resolved = Self.resolve(
      bundle: bundle,
      extraFallbacks: extraFallbacks,
      fileManager: fileManager
    )

    lock.lock()
    cachedResolution = resolved
    lock.unlock()
    return resolved
  }

  /// Clears any cached container resolution.
  public func invalidateCache() {
    lock.lock()
    cachedResolution = nil
    cachedVerifiedDefaults = nil
    cachedUsingFallbackDefaults = false
    lock.unlock()
  }

  /// Returns the App Group `UserDefaults` when available and verified writable via `cfprefsd` probe,
  /// or `.standard` on local fallback (never force-unwraps or silently drops writes).
  public func sharedUserDefaults() -> UserDefaults {
    lock.lock()
    if let verified = cachedVerifiedDefaults {
      lock.unlock()
      return verified
    }
    lock.unlock()

    let resolution = resolveContainer()
    var resolvedDefaults: UserDefaults = .standard
    var usingFallback = true

    if resolution.isSharedAppGroup,
       let groupID = resolution.groupIdentifier,
       let suiteDefaults = UserDefaults(suiteName: groupID),
       Self.verifyUserDefaultsWritable(suiteDefaults)
    {
      resolvedDefaults = suiteDefaults
      usingFallback = false
    }

    lock.lock()
    if let verified = cachedVerifiedDefaults {
      lock.unlock()
      return verified
    }
    cachedVerifiedDefaults = resolvedDefaults
    cachedUsingFallbackDefaults = usingFallback
    lock.unlock()
    return resolvedDefaults
  }

  /// Performs a roundtrip write-read probe to detect when `cfprefsd` silently rejects App Group suite writes.
  public static func verifyUserDefaultsWritable(_ userDefaults: UserDefaults) -> Bool {
    let probeKey = "smartinput.cfprefsd.writeProbe.\(UUID().uuidString)"
    let token = UUID().uuidString
    userDefaults.set(token, forKey: probeKey)
    let echoed = userDefaults.string(forKey: probeKey)
    userDefaults.removeObject(forKey: probeKey)
    return echoed == token
  }

  /// Returns `<container>/SmartInput/` and ensures the directory exists.
  public func smartInputDirectoryURL() -> URL {
    let dir = resolveContainer().containerURL.appendingPathComponent("SmartInput", isDirectory: true)
    try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// Returns `<container>/SmartInput/Databases/<filename>` and ensures parent directory exists.
  public func databaseURL(filename: String) -> URL {
    let dbDir = smartInputDirectoryURL().appendingPathComponent("Databases", isDirectory: true)
    try? fileManager.createDirectory(at: dbDir, withIntermediateDirectories: true)
    return dbDir.appendingPathComponent(filename, isDirectory: false)
  }

  /// Returns `<container>/SmartInput/Skins/` and ensures the directory exists.
  public func skinsDirectoryURL() -> URL {
    let skinsDir = smartInputDirectoryURL().appendingPathComponent("Skins", isDirectory: true)
    try? fileManager.createDirectory(at: skinsDir, withIntermediateDirectories: true)
    return skinsDir
  }

  // MARK: - Stateless Resolution Helpers (Testable)

  /// Resolves the active container using injectable providers for deterministic unit testing.
  public static func resolve(
    bundle: Bundle = .main,
    extraFallbacks: [String] = [],
    fileManager: FileManager = .default,
    mobileProvisionData: Data? = nil,
    containerURLProvider: ((String) -> URL?)? = nil,
    fallbackDirectory: URL? = nil
  ) -> AppGroupResolution {
    let candidates = candidateGroupIdentifiers(
      bundle: bundle,
      extraFallbacks: extraFallbacks,
      mobileProvisionData: mobileProvisionData
    )

    let lookup: (String) -> URL? = containerURLProvider ?? { groupID in
      fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    for candidate in candidates {
      guard let url = lookup(candidate.identifier) else { continue }
      if ensureWritableDirectory(url, fileManager: fileManager) {
        return AppGroupResolution(
          groupIdentifier: candidate.identifier,
          containerURL: url,
          isSharedAppGroup: true,
          source: candidate.source
        )
      }
    }

    let localURL = makeFallbackDirectory(fallbackDirectory: fallbackDirectory, fileManager: fileManager)
    return AppGroupResolution(
      groupIdentifier: nil,
      containerURL: localURL,
      isSharedAppGroup: false,
      source: .localFallback
    )
  }

  /// Builds the deduplicated priority-ordered list of candidate App Group identifiers.
  public static func candidateGroupIdentifiers(
    bundle: Bundle = .main,
    extraFallbacks: [String] = [],
    mobileProvisionData: Data? = nil
  ) -> [(identifier: String, source: AppGroupResolutionSource)] {
    var result: [(identifier: String, source: AppGroupResolutionSource)] = []
    var seen = Set<String>()

    func append(_ rawID: String?, source: AppGroupResolutionSource) {
      guard let trimmed = rawID?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty,
            seen.insert(trimmed).inserted else {
        return
      }
      result.append((trimmed, source))
    }

    // 1. Parse `embedded.mobileprovision` (direct bytes if injected, else bundle, else host `.app` for `.appex`)
    if let injectedData = mobileProvisionData {
      for groupID in parseApplicationGroups(fromMobileProvisionData: injectedData) {
        append(groupID, source: .embeddedMobileProvision)
      }
    } else {
      for provisionURL in mobileProvisionURLs(for: bundle) {
        if let data = try? Data(contentsOf: provisionURL) {
          for groupID in parseApplicationGroups(fromMobileProvisionData: data) {
            append(groupID, source: .embeddedMobileProvision)
          }
        }
      }
    }

    // 2. Check Info.plist keys (current bundle, plus host `.app` bundle when running inside `.appex`)
    var infoBundles: [Bundle] = [bundle]
    if bundle.bundleURL.pathExtension.lowercased() == "appex" {
      let hostAppURL = bundle.bundleURL
        .deletingLastPathComponent()
        .deletingLastPathComponent()
      if let hostBundle = Bundle(url: hostAppURL) {
        infoBundles.append(hostBundle)
      }
    }
    for infoBundle in infoBundles {
      for key in infoPlistKeys {
        if let value = infoBundle.object(forInfoDictionaryKey: key) as? String {
          append(value, source: .infoPlist)
        } else if let values = infoBundle.object(forInfoDictionaryKey: key) as? [String] {
          for value in values {
            append(value, source: .infoPlist)
          }
        }
      }
    }

    // 3. Derive `group.<mainBundleID>`
    if let mainID = deriveMainBundleIdentifier(from: bundle.bundleIdentifier, bundleURL: bundle.bundleURL) {
      append("group.\(mainID)", source: .derivedBundleIdentifier)
    }
    if let rawBundleID = bundle.bundleIdentifier {
      append("group.\(rawBundleID)", source: .derivedBundleIdentifier)
    }

    // 4. Extra fallbacks & legacy default
    for fallback in extraFallbacks {
      append(fallback, source: .legacyDefault)
    }
    append(legacyHamsterGroupID, source: .legacyDefault)

    return result
  }

  /// Extracts `Entitlements -> com.apple.security.application-groups` from raw
  /// `embedded.mobileprovision` CMS/PKCS#7 binary data.
  public static func parseApplicationGroups(fromMobileProvisionData data: Data) -> [String] {
    guard !data.isEmpty else { return [] }

    let startMarker = Data("<plist".utf8)
    let endMarker = Data("</plist>".utf8)

    guard let startRange = data.range(of: startMarker),
          let endRange = data.range(of: endMarker, in: startRange.lowerBound..<data.endIndex) else {
      return []
    }

    let plistSlice = data.subdata(in: startRange.lowerBound..<endRange.upperBound)
    guard let plistObject = try? PropertyListSerialization.propertyList(
      from: plistSlice,
      options: [],
      format: nil
    ) as? [String: Any],
      let entitlements = plistObject["Entitlements"] as? [String: Any] else {
      return []
    }

    if let groups = entitlements["com.apple.security.application-groups"] as? [String] {
      return groups
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }
    return []
  }

  /// Derives the host app's bundle identifier from either the main app or an `.appex` extension bundle.
  public static func deriveMainBundleIdentifier(
    from bundleIdentifier: String?,
    bundleURL: URL?
  ) -> String? {
    guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
          !raw.isEmpty else {
      return nil
    }

    let isExtension = bundleURL?.pathExtension.lowercased() == "appex"
      || raw.hasSuffix(".HamsterKeyboard")
      || raw.hasSuffix(".Keyboard")

    if isExtension {
      // First attempt to inspect the host `.app` bundle's Info.plist (`../../Info.plist`)
      if let url = bundleURL, url.pathExtension.lowercased() == "appex" {
        let hostAppURL = url.deletingLastPathComponent().deletingLastPathComponent()
        if let hostBundle = Bundle(url: hostAppURL),
           let hostID = hostBundle.bundleIdentifier,
           !hostID.isEmpty {
          return hostID
        }
      }
      // Fallback: strip last dotted segment (e.g. `com.user.Hamster.HamsterKeyboard` -> `com.user.Hamster`)
      let parts = raw.split(separator: ".")
      if parts.count >= 3 {
        return parts.dropLast().joined(separator: ".")
      }
    }

    return raw
  }

  // MARK: - Private Helpers

  private static func mobileProvisionURLs(for bundle: Bundle) -> [URL] {
    var urls: [URL] = []
    if let direct = bundle.url(forResource: "embedded", withExtension: "mobileprovision") {
      urls.append(direct)
    }
    if bundle.bundleURL.pathExtension.lowercased() == "appex" {
      let hostAppURL = bundle.bundleURL
        .deletingLastPathComponent()
        .deletingLastPathComponent()
      let hostProvision = hostAppURL.appendingPathComponent("embedded.mobileprovision")
      if FileManager.default.fileExists(atPath: hostProvision.path) {
        urls.append(hostProvision)
      }
    }
    return urls
  }

  private static func ensureWritableDirectory(_ url: URL, fileManager: FileManager) -> Bool {
    do {
      try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
      let probeURL = url.appendingPathComponent(".smartinput_probe_\(UUID().uuidString)", isDirectory: false)
      try Data("1".utf8).write(to: probeURL, options: .atomic)
      try? fileManager.removeItem(at: probeURL)
      return true
    } catch {
      return false
    }
  }

  private static func makeFallbackDirectory(
    fallbackDirectory: URL?,
    fileManager: FileManager
  ) -> URL {
    if let explicit = fallbackDirectory {
      try? fileManager.createDirectory(at: explicit, withIntermediateDirectories: true)
      return explicit
    }

    if let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
      let dir = appSupport.appendingPathComponent("SmartInputFallback", isDirectory: true)
      if ensureWritableDirectory(dir, fileManager: fileManager) {
        return dir
      }
    }

    let tempDir = fileManager.temporaryDirectory.appendingPathComponent("SmartInputFallback", isDirectory: true)
    try? fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
    return tempDir
  }
}
