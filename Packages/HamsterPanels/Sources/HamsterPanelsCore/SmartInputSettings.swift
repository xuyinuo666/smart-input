import Foundation

/// Actions available on the SmartInput enhanced keyboard toolbar.
public enum EnhancedToolbarAction: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case menu
  case clipboard
  case phrases
  case emoji
  case kaomoji
  case predictionToggle
  case skinSwitch
  case keyboardHeight
  case dismiss

  public static let defaultItems: [EnhancedToolbarAction] = [
    .clipboard,
    .phrases,
    .emoji,
    .kaomoji,
    .predictionToggle,
    .skinSwitch,
    .dismiss,
  ]

  /// Actions exposed in user-facing toolbar & quick-menu configuration UI (excludes retired `.keyboardHeight`).
  public static let userConfigurableActions: [EnhancedToolbarAction] = allCases.filter {
    $0 != .keyboardHeight
  }

  public var displayName: String {
    switch self {
    case .menu: return "工具菜单"
    case .clipboard: return "剪贴板"
    case .phrases: return "常用语"
    case .emoji: return "表情"
    case .kaomoji: return "颜文字"
    case .predictionToggle: return "联想开关"
    case .skinSwitch: return "切换皮肤"
    case .keyboardHeight: return "键盘高度"
    case .dismiss: return "收起键盘"
    }
  }

  public var systemImageName: String {
    switch self {
    case .menu: return "line.3.horizontal"
    case .clipboard: return "doc.on.clipboard"
    case .phrases: return "text.bubble"
    case .emoji: return "face.smiling"
    case .kaomoji: return "sparkles"
    case .predictionToggle: return "wand.and.stars"
    case .skinSwitch: return "paintbrush"
    case .keyboardHeight: return "arrow.up.and.down"
    case .dismiss: return "chevron.down"
    }
  }
}

/// Additive SmartInput user settings model.
///
/// Stored exclusively under `smartinput.*` keys in the shared App Group `UserDefaults`
/// so upstream Hamster configuration and behavior remain 100% untouched unless opted in.
public struct SmartInputSettings: Codable, Equatable, Sendable {
  // MARK: - CSkin Engine & Appearance

  /// Master switch for the `.cskin` (Schema v2) skin engine.
  /// Defaults to `true` so `iOS26-T9` is enabled out of the box on first install;
  /// toggle off anytime to return to the upstream Hamster keyboard.
  public var enableCSkinEngine: Bool
  /// Active `.cskin` skin identifier (e.g. `"iOS26-T9"`).
  public var selectedSkinName: String
  /// User-imported `.cskin` skin names available in the shared container.
  public var importedSkinNames: [String]
  /// Portrait keyboard height adjustment offset in points (`-60...120`).
  public var keyboardHeightPortraitOffset: Double
  /// Landscape keyboard height adjustment offset in points (`-40...80`).
  public var keyboardHeightLandscapeOffset: Double
  /// Preserves iOS 26 Liquid Glass transparent background pass-through when CSkin is active.
  public var enableLiquidGlassTransparentBackground: Bool

  // MARK: - Prediction & Inline Preedit

  /// Enables offline post-commit next-word prediction (上屏后联想).
  public var enableNextWordPrediction: Bool
  /// Maximum number of next-word prediction candidates shown in the candidate bar.
  public var predictionMaxCandidates: Int
  /// Enables sentence grammar prediction (librime-octagram).
  public var enableSentenceGrammarPrediction: Bool
  /// Shows the top candidate inline inside the marked/preedit text region.
  public var inlinePreeditShowFirstCandidate: Bool
  /// Hides the first candidate chip in the candidate bar (commonly paired with inline preedit).
  public var hideFirstCandidateInBar: Bool
  /// Minimum frequency count (`> 3`, default `4`) before auto-split whole-word habits promote to top priority.
  public var wholeWordPromotionThreshold: Int

  // MARK: - Clipboard, Paste Banner & OTP

  /// Enables local-only clipboard history capture when the keyboard appears.
  public var enableClipboardMonitor: Bool
  /// Shows a floating 1-tap paste banner when a new clipboard or OTP item is detected.
  public var enablePasteBanner: Bool
  /// Extracts Chinese/English SMS verification codes (OTP) from clipboard text.
  public var enableOTPExtraction: Bool
  /// Maximum unpinned clipboard history capacity retained in local SQLite storage.
  public var clipboardMaxHistory: Int

  // MARK: - Cloud Clipboard Sync (E2EE)

  /// Enables multi-device E2EE cloud clipboard sync via a user-configured server URL.
  public var enableCloudClipboardSync: Bool
  /// Base HTTP/HTTPS server URL (never hardcoded; configured by user).
  public var cloudClipboardServerURL: String
  /// Bearer auth token for the clipboard sync server.
  public var cloudClipboardAuthToken: String
  /// End-to-end encryption passphrase used to derive the AES-256-GCM key.
  public var cloudClipboardSecretKey: String
  /// Friendly device name reported to other synced devices.
  public var cloudClipboardDeviceName: String
  /// Automatically pulls latest remote clipboard items when the keyboard opens.
  public var cloudClipboardAutoPull: Bool
  /// Automatically encrypts and pushes new local clipboard items when the keyboard opens.
  public var cloudClipboardAutoPush: Bool
  /// Allows connecting to HTTPS IP endpoints using self-signed TLS certificates.
  public var cloudClipboardTrustSelfSignedTLS: Bool

  // MARK: - Enhanced Toolbar

  /// Ordered actions shown in the SmartInput enhanced toolbar.
  public var enhancedToolbarItems: [EnhancedToolbarAction]
  /// Action displayed on the left slot of the CSkin idle toolbar (replaces the default `≡` menu button).
  public var toolbarLeftAction: EnhancedToolbarAction
  /// Action displayed on the right slot of the CSkin idle toolbar (replaces the default `⌄` dismiss button).
  public var toolbarRightAction: EnhancedToolbarAction
  /// Icon point size for the left and right CSkin idle toolbar buttons (`12...28`, default `16`).
  public var toolbarIconPointSize: Double
  /// Height offset in points for the T9 top strip (pinyin/spacer bar above candidates, `-32...30`, default `0`).
  public var toolbarTopStripHeightOffset: Double

  // MARK: - Bounds

  public static let portraitOffsetRange: ClosedRange<Double> = -60...120
  public static let landscapeOffsetRange: ClosedRange<Double> = -40...80
  public static let predictionMaxCandidatesRange: ClosedRange<Int> = 1...20
  public static let wholeWordPromotionThresholdRange: ClosedRange<Int> = 2...10
  public static let clipboardMaxHistoryRange: ClosedRange<Int> = 10...500
  public static let toolbarIconPointSizeRange: ClosedRange<Double> = 12...28
  public static let toolbarTopStripHeightOffsetRange: ClosedRange<Double> = -32...30

  public init(
    enableCSkinEngine: Bool = true,
    selectedSkinName: String = "iOS26-T9",
    importedSkinNames: [String] = [],
    keyboardHeightPortraitOffset: Double = 0,
    keyboardHeightLandscapeOffset: Double = 0,
    enableLiquidGlassTransparentBackground: Bool = true,
    enableNextWordPrediction: Bool = true,
    predictionMaxCandidates: Int = 8,
    enableSentenceGrammarPrediction: Bool = true,
    inlinePreeditShowFirstCandidate: Bool = true,
    hideFirstCandidateInBar: Bool = true,
    wholeWordPromotionThreshold: Int = 4,
    enableClipboardMonitor: Bool = true,
    enablePasteBanner: Bool = true,
    enableOTPExtraction: Bool = true,
    clipboardMaxHistory: Int = 100,
    enableCloudClipboardSync: Bool = false,
    cloudClipboardServerURL: String = "",
    cloudClipboardAuthToken: String = "",
    cloudClipboardSecretKey: String = "",
    cloudClipboardDeviceName: String = "",
    cloudClipboardAutoPull: Bool = true,
    cloudClipboardAutoPush: Bool = true,
    cloudClipboardTrustSelfSignedTLS: Bool = false,
    enhancedToolbarItems: [EnhancedToolbarAction] = EnhancedToolbarAction.defaultItems,
    toolbarLeftAction: EnhancedToolbarAction = .menu,
    toolbarRightAction: EnhancedToolbarAction = .dismiss,
    toolbarIconPointSize: Double = 16,
    toolbarTopStripHeightOffset: Double = 0
  ) {
    self.enableCSkinEngine = enableCSkinEngine
    self.selectedSkinName = selectedSkinName.isEmpty ? "iOS26-T9" : selectedSkinName
    self.importedSkinNames = importedSkinNames
    self.keyboardHeightPortraitOffset = Self.clamp(keyboardHeightPortraitOffset, to: Self.portraitOffsetRange)
    self.keyboardHeightLandscapeOffset = Self.clamp(keyboardHeightLandscapeOffset, to: Self.landscapeOffsetRange)
    self.enableLiquidGlassTransparentBackground = enableLiquidGlassTransparentBackground
    self.enableNextWordPrediction = enableNextWordPrediction
    self.predictionMaxCandidates = Self.clamp(predictionMaxCandidates, to: Self.predictionMaxCandidatesRange)
    self.enableSentenceGrammarPrediction = enableSentenceGrammarPrediction
    self.inlinePreeditShowFirstCandidate = inlinePreeditShowFirstCandidate
    self.hideFirstCandidateInBar = hideFirstCandidateInBar
    self.wholeWordPromotionThreshold = Self.clamp(wholeWordPromotionThreshold, to: Self.wholeWordPromotionThresholdRange)
    self.enableClipboardMonitor = enableClipboardMonitor
    self.enablePasteBanner = enablePasteBanner
    self.enableOTPExtraction = enableOTPExtraction
    self.clipboardMaxHistory = Self.clamp(clipboardMaxHistory, to: Self.clipboardMaxHistoryRange)
    self.enableCloudClipboardSync = enableCloudClipboardSync
    self.cloudClipboardServerURL = cloudClipboardServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
    self.cloudClipboardAuthToken = cloudClipboardAuthToken.trimmingCharacters(in: .whitespacesAndNewlines)
    self.cloudClipboardSecretKey = cloudClipboardSecretKey.trimmingCharacters(in: .whitespacesAndNewlines)
    self.cloudClipboardDeviceName = cloudClipboardDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.cloudClipboardAutoPull = cloudClipboardAutoPull
    self.cloudClipboardAutoPush = cloudClipboardAutoPush
    self.cloudClipboardTrustSelfSignedTLS = cloudClipboardTrustSelfSignedTLS
    self.enhancedToolbarItems = enhancedToolbarItems
    self.toolbarLeftAction = toolbarLeftAction
    self.toolbarRightAction = toolbarRightAction
    self.toolbarIconPointSize = Self.clamp(toolbarIconPointSize, to: Self.toolbarIconPointSizeRange)
    self.toolbarTopStripHeightOffset = Self.clamp(toolbarTopStripHeightOffset, to: Self.toolbarTopStripHeightOffsetRange)
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let defaults = SmartInputSettings()
    self.init(
      enableCSkinEngine: try c.decodeIfPresent(Bool.self, forKey: .enableCSkinEngine) ?? defaults.enableCSkinEngine,
      selectedSkinName: try c.decodeIfPresent(String.self, forKey: .selectedSkinName) ?? defaults.selectedSkinName,
      importedSkinNames: try c.decodeIfPresent([String].self, forKey: .importedSkinNames) ?? defaults.importedSkinNames,
      keyboardHeightPortraitOffset: try c.decodeIfPresent(Double.self, forKey: .keyboardHeightPortraitOffset) ?? defaults.keyboardHeightPortraitOffset,
      keyboardHeightLandscapeOffset: try c.decodeIfPresent(Double.self, forKey: .keyboardHeightLandscapeOffset) ?? defaults.keyboardHeightLandscapeOffset,
      enableLiquidGlassTransparentBackground: try c.decodeIfPresent(Bool.self, forKey: .enableLiquidGlassTransparentBackground) ?? defaults.enableLiquidGlassTransparentBackground,
      enableNextWordPrediction: try c.decodeIfPresent(Bool.self, forKey: .enableNextWordPrediction) ?? defaults.enableNextWordPrediction,
      predictionMaxCandidates: try c.decodeIfPresent(Int.self, forKey: .predictionMaxCandidates) ?? defaults.predictionMaxCandidates,
      enableSentenceGrammarPrediction: try c.decodeIfPresent(Bool.self, forKey: .enableSentenceGrammarPrediction) ?? defaults.enableSentenceGrammarPrediction,
      inlinePreeditShowFirstCandidate: try c.decodeIfPresent(Bool.self, forKey: .inlinePreeditShowFirstCandidate) ?? defaults.inlinePreeditShowFirstCandidate,
      hideFirstCandidateInBar: try c.decodeIfPresent(Bool.self, forKey: .hideFirstCandidateInBar) ?? defaults.hideFirstCandidateInBar,
      wholeWordPromotionThreshold: try c.decodeIfPresent(Int.self, forKey: .wholeWordPromotionThreshold) ?? defaults.wholeWordPromotionThreshold,
      enableClipboardMonitor: try c.decodeIfPresent(Bool.self, forKey: .enableClipboardMonitor) ?? defaults.enableClipboardMonitor,
      enablePasteBanner: try c.decodeIfPresent(Bool.self, forKey: .enablePasteBanner) ?? defaults.enablePasteBanner,
      enableOTPExtraction: try c.decodeIfPresent(Bool.self, forKey: .enableOTPExtraction) ?? defaults.enableOTPExtraction,
      clipboardMaxHistory: try c.decodeIfPresent(Int.self, forKey: .clipboardMaxHistory) ?? defaults.clipboardMaxHistory,
      enableCloudClipboardSync: try c.decodeIfPresent(Bool.self, forKey: .enableCloudClipboardSync) ?? defaults.enableCloudClipboardSync,
      cloudClipboardServerURL: try c.decodeIfPresent(String.self, forKey: .cloudClipboardServerURL) ?? defaults.cloudClipboardServerURL,
      cloudClipboardAuthToken: try c.decodeIfPresent(String.self, forKey: .cloudClipboardAuthToken) ?? defaults.cloudClipboardAuthToken,
      cloudClipboardSecretKey: try c.decodeIfPresent(String.self, forKey: .cloudClipboardSecretKey) ?? defaults.cloudClipboardSecretKey,
      cloudClipboardDeviceName: try c.decodeIfPresent(String.self, forKey: .cloudClipboardDeviceName) ?? defaults.cloudClipboardDeviceName,
      cloudClipboardAutoPull: try c.decodeIfPresent(Bool.self, forKey: .cloudClipboardAutoPull) ?? defaults.cloudClipboardAutoPull,
      cloudClipboardAutoPush: try c.decodeIfPresent(Bool.self, forKey: .cloudClipboardAutoPush) ?? defaults.cloudClipboardAutoPush,
      cloudClipboardTrustSelfSignedTLS: try c.decodeIfPresent(Bool.self, forKey: .cloudClipboardTrustSelfSignedTLS) ?? defaults.cloudClipboardTrustSelfSignedTLS,
      enhancedToolbarItems: try c.decodeIfPresent([EnhancedToolbarAction].self, forKey: .enhancedToolbarItems) ?? defaults.enhancedToolbarItems,
      toolbarLeftAction: try c.decodeIfPresent(EnhancedToolbarAction.self, forKey: .toolbarLeftAction) ?? defaults.toolbarLeftAction,
      toolbarRightAction: try c.decodeIfPresent(EnhancedToolbarAction.self, forKey: .toolbarRightAction) ?? defaults.toolbarRightAction,
      toolbarIconPointSize: try c.decodeIfPresent(Double.self, forKey: .toolbarIconPointSize) ?? defaults.toolbarIconPointSize,
      toolbarTopStripHeightOffset: try c.decodeIfPresent(Double.self, forKey: .toolbarTopStripHeightOffset) ?? defaults.toolbarTopStripHeightOffset
    )
  }

  /// Applies the one-tap iOS 26 T9 recommended preset while preserving user-imported skins.
  public mutating func applyIOS26T9RecommendedPreset() {
    enableCSkinEngine = true
    selectedSkinName = "iOS26-T9"
    enableLiquidGlassTransparentBackground = true
    keyboardHeightPortraitOffset = 0
    keyboardHeightLandscapeOffset = 0
    enableNextWordPrediction = true
    predictionMaxCandidates = 8
    enableSentenceGrammarPrediction = true
    inlinePreeditShowFirstCandidate = true
    hideFirstCandidateInBar = true
    enableClipboardMonitor = true
    enablePasteBanner = true
    enableOTPExtraction = true
    clipboardMaxHistory = max(clipboardMaxHistory, 100)
    if enhancedToolbarItems.isEmpty {
      enhancedToolbarItems = EnhancedToolbarAction.defaultItems
    }
  }

  /// Returns a fresh preset configured for the recommended iOS 26 T9 experience.
  public static var ios26T9RecommendedPreset: SmartInputSettings {
    var preset = SmartInputSettings()
    preset.applyIOS26T9RecommendedPreset()
    return preset
  }

  /// Returns a sanitized copy with all numeric bounds clamped cleanly.
  public func clamped() -> SmartInputSettings {
    SmartInputSettings(
      enableCSkinEngine: enableCSkinEngine,
      selectedSkinName: selectedSkinName,
      importedSkinNames: importedSkinNames,
      keyboardHeightPortraitOffset: keyboardHeightPortraitOffset,
      keyboardHeightLandscapeOffset: keyboardHeightLandscapeOffset,
      enableLiquidGlassTransparentBackground: enableLiquidGlassTransparentBackground,
      enableNextWordPrediction: enableNextWordPrediction,
      predictionMaxCandidates: predictionMaxCandidates,
      enableSentenceGrammarPrediction: enableSentenceGrammarPrediction,
      inlinePreeditShowFirstCandidate: inlinePreeditShowFirstCandidate,
      hideFirstCandidateInBar: hideFirstCandidateInBar,
      wholeWordPromotionThreshold: wholeWordPromotionThreshold,
      enableClipboardMonitor: enableClipboardMonitor,
      enablePasteBanner: enablePasteBanner,
      enableOTPExtraction: enableOTPExtraction,
      clipboardMaxHistory: clipboardMaxHistory,
      enableCloudClipboardSync: enableCloudClipboardSync,
      cloudClipboardServerURL: cloudClipboardServerURL,
      cloudClipboardAuthToken: cloudClipboardAuthToken,
      cloudClipboardSecretKey: cloudClipboardSecretKey,
      cloudClipboardDeviceName: cloudClipboardDeviceName,
      cloudClipboardAutoPull: cloudClipboardAutoPull,
      cloudClipboardAutoPush: cloudClipboardAutoPush,
      cloudClipboardTrustSelfSignedTLS: cloudClipboardTrustSelfSignedTLS,
      enhancedToolbarItems: enhancedToolbarItems,
      toolbarLeftAction: toolbarLeftAction,
      toolbarRightAction: toolbarRightAction,
      toolbarIconPointSize: toolbarIconPointSize,
      toolbarTopStripHeightOffset: toolbarTopStripHeightOffset
    )
  }

  private static func clamp<T: Comparable>(_ value: T, to range: ClosedRange<T>) -> T {
    min(max(value, range.lowerBound), range.upperBound)
  }
}

public extension Notification.Name {
  /// Posted on the main/current notification center whenever `SmartInputSettingsStore` saves changes.
  static let smartInputSettingsDidChange = Notification.Name("smartinput.settings.didChange")
}

/// Persistence store for `SmartInputSettings` using separate `smartinput.*` keys in App Group `UserDefaults`
/// paired with an atomic JSON mirror file inside the resolved shared container so `cfprefsd` never drops settings.
public final class SmartInputSettingsStore: @unchecked Sendable {
  public enum Keys {
    public static let prefix = "smartinput."
    public static let enableCSkinEngine = "smartinput.enableCSkinEngine"
    public static let selectedSkinName = "smartinput.selectedSkinName"
    public static let importedSkinNames = "smartinput.importedSkinNames"
    public static let keyboardHeightPortraitOffset = "smartinput.keyboardHeightPortraitOffset"
    public static let keyboardHeightLandscapeOffset = "smartinput.keyboardHeightLandscapeOffset"
    public static let enableLiquidGlassTransparentBackground = "smartinput.enableLiquidGlassTransparentBackground"
    public static let enableNextWordPrediction = "smartinput.enableNextWordPrediction"
    public static let predictionMaxCandidates = "smartinput.predictionMaxCandidates"
    public static let enableSentenceGrammarPrediction = "smartinput.enableSentenceGrammarPrediction"
    public static let inlinePreeditShowFirstCandidate = "smartinput.inlinePreeditShowFirstCandidate"
    public static let hideFirstCandidateInBar = "smartinput.hideFirstCandidateInBar"
    public static let wholeWordPromotionThreshold = "smartinput.wholeWordPromotionThreshold"
    public static let enableClipboardMonitor = "smartinput.enableClipboardMonitor"
    public static let enablePasteBanner = "smartinput.enablePasteBanner"
    public static let enableOTPExtraction = "smartinput.enableOTPExtraction"
    public static let clipboardMaxHistory = "smartinput.clipboardMaxHistory"
    public static let enableCloudClipboardSync = "smartinput.enableCloudClipboardSync"
    public static let cloudClipboardServerURL = "smartinput.cloudClipboardServerURL"
    public static let cloudClipboardAuthToken = "smartinput.cloudClipboardAuthToken"
    public static let cloudClipboardSecretKey = "smartinput.cloudClipboardSecretKey"
    public static let cloudClipboardDeviceName = "smartinput.cloudClipboardDeviceName"
    public static let cloudClipboardAutoPull = "smartinput.cloudClipboardAutoPull"
    public static let cloudClipboardAutoPush = "smartinput.cloudClipboardAutoPush"
    public static let cloudClipboardTrustSelfSignedTLS = "smartinput.cloudClipboardTrustSelfSignedTLS"
    public static let enhancedToolbarItems = "smartinput.enhancedToolbarItems"
    public static let toolbarLeftAction = "smartinput.toolbarLeftAction"
    public static let toolbarRightAction = "smartinput.toolbarRightAction"
    public static let toolbarIconPointSize = "smartinput.toolbarIconPointSize"
    public static let toolbarTopStripHeightOffset = "smartinput.toolbarTopStripHeightOffset"

    public static let allKeys: [String] = [
      enableCSkinEngine,
      selectedSkinName,
      importedSkinNames,
      keyboardHeightPortraitOffset,
      keyboardHeightLandscapeOffset,
      enableLiquidGlassTransparentBackground,
      enableNextWordPrediction,
      predictionMaxCandidates,
      enableSentenceGrammarPrediction,
      inlinePreeditShowFirstCandidate,
      hideFirstCandidateInBar,
      wholeWordPromotionThreshold,
      enableClipboardMonitor,
      enablePasteBanner,
      enableOTPExtraction,
      clipboardMaxHistory,
      enableCloudClipboardSync,
      cloudClipboardServerURL,
      cloudClipboardAuthToken,
      cloudClipboardSecretKey,
      cloudClipboardDeviceName,
      cloudClipboardAutoPull,
      cloudClipboardAutoPush,
      cloudClipboardTrustSelfSignedTLS,
      enhancedToolbarItems,
      toolbarLeftAction,
      toolbarRightAction,
      toolbarIconPointSize,
      toolbarTopStripHeightOffset,
    ]
  }

  public static let shared = SmartInputSettingsStore(
    userDefaults: AppGroupResolver.shared.sharedUserDefaults(),
    mirrorFileURL: AppGroupResolver.shared.smartInputDirectoryURL().appendingPathComponent("settings.json", isDirectory: false)
  )

  private let lock = NSLock()
  private let userDefaults: UserDefaults
  private let mirrorFileURL: URL?

  public init(
    userDefaults: UserDefaults = AppGroupResolver.shared.sharedUserDefaults(),
    mirrorFileURL: URL? = nil
  ) {
    self.userDefaults = userDefaults
    self.mirrorFileURL = mirrorFileURL
  }

  /// Loads current settings from the shared JSON mirror (when available) or `UserDefaults`, applying safe defaults.
  public func load() -> SmartInputSettings {
    lock.lock()
    defer { lock.unlock() }

    if let mirrorFileURL,
       FileManager.default.fileExists(atPath: mirrorFileURL.path),
       let data = try? Data(contentsOf: mirrorFileURL),
       let decoded = try? JSONDecoder().decode(SmartInputSettings.self, from: data)
    {
      return decoded.clamped()
    }

    let defaults = SmartInputSettings()

    let enableCSkinEngine = bool(forKey: Keys.enableCSkinEngine, default: defaults.enableCSkinEngine)
    let selectedSkinName = userDefaults.string(forKey: Keys.selectedSkinName) ?? defaults.selectedSkinName
    let importedSkinNames = userDefaults.stringArray(forKey: Keys.importedSkinNames) ?? defaults.importedSkinNames
    let portraitOffset = double(forKey: Keys.keyboardHeightPortraitOffset, default: defaults.keyboardHeightPortraitOffset)
    let landscapeOffset = double(forKey: Keys.keyboardHeightLandscapeOffset, default: defaults.keyboardHeightLandscapeOffset)
    let liquidGlass = bool(
      forKey: Keys.enableLiquidGlassTransparentBackground,
      default: defaults.enableLiquidGlassTransparentBackground
    )
    let nextWordPrediction = bool(forKey: Keys.enableNextWordPrediction, default: defaults.enableNextWordPrediction)
    let predictionMax = int(forKey: Keys.predictionMaxCandidates, default: defaults.predictionMaxCandidates)
    let sentenceGrammar = bool(
      forKey: Keys.enableSentenceGrammarPrediction,
      default: defaults.enableSentenceGrammarPrediction
    )
    let inlineFirst = bool(
      forKey: Keys.inlinePreeditShowFirstCandidate,
      default: defaults.inlinePreeditShowFirstCandidate
    )
    let hideFirst = bool(forKey: Keys.hideFirstCandidateInBar, default: defaults.hideFirstCandidateInBar)
    let wholeWordThreshold = int(
      forKey: Keys.wholeWordPromotionThreshold,
      default: defaults.wholeWordPromotionThreshold
    )
    let clipboardMonitor = bool(forKey: Keys.enableClipboardMonitor, default: defaults.enableClipboardMonitor)
    let pasteBanner = bool(forKey: Keys.enablePasteBanner, default: defaults.enablePasteBanner)
    let otpExtraction = bool(forKey: Keys.enableOTPExtraction, default: defaults.enableOTPExtraction)
    let clipboardMax = int(forKey: Keys.clipboardMaxHistory, default: defaults.clipboardMaxHistory)
    let cloudSync = bool(forKey: Keys.enableCloudClipboardSync, default: defaults.enableCloudClipboardSync)
    let cloudServerURL = userDefaults.string(forKey: Keys.cloudClipboardServerURL) ?? defaults.cloudClipboardServerURL
    let cloudAuthToken = userDefaults.string(forKey: Keys.cloudClipboardAuthToken) ?? defaults.cloudClipboardAuthToken
    let cloudSecretKey = userDefaults.string(forKey: Keys.cloudClipboardSecretKey) ?? defaults.cloudClipboardSecretKey
    let cloudDeviceName = userDefaults.string(forKey: Keys.cloudClipboardDeviceName) ?? defaults.cloudClipboardDeviceName
    let cloudAutoPull = bool(forKey: Keys.cloudClipboardAutoPull, default: defaults.cloudClipboardAutoPull)
    let cloudAutoPush = bool(forKey: Keys.cloudClipboardAutoPush, default: defaults.cloudClipboardAutoPush)
    let cloudTrustSelfSigned = bool(
      forKey: Keys.cloudClipboardTrustSelfSignedTLS,
      default: defaults.cloudClipboardTrustSelfSignedTLS
    )

    let toolbarItems: [EnhancedToolbarAction]
    if let rawItems = userDefaults.stringArray(forKey: Keys.enhancedToolbarItems) {
      toolbarItems = rawItems.compactMap { EnhancedToolbarAction(rawValue: $0) }
    } else {
      toolbarItems = defaults.enhancedToolbarItems
    }

    let toolbarLeftAction = userDefaults.string(forKey: Keys.toolbarLeftAction)
      .flatMap(EnhancedToolbarAction.init(rawValue:)) ?? defaults.toolbarLeftAction
    let toolbarRightAction = userDefaults.string(forKey: Keys.toolbarRightAction)
      .flatMap(EnhancedToolbarAction.init(rawValue:)) ?? defaults.toolbarRightAction
    let toolbarIconPointSize = double(forKey: Keys.toolbarIconPointSize, default: defaults.toolbarIconPointSize)
    let toolbarTopStripHeightOffset = double(
      forKey: Keys.toolbarTopStripHeightOffset,
      default: defaults.toolbarTopStripHeightOffset
    )

    return SmartInputSettings(
      enableCSkinEngine: enableCSkinEngine,
      selectedSkinName: selectedSkinName,
      importedSkinNames: importedSkinNames,
      keyboardHeightPortraitOffset: portraitOffset,
      keyboardHeightLandscapeOffset: landscapeOffset,
      enableLiquidGlassTransparentBackground: liquidGlass,
      enableNextWordPrediction: nextWordPrediction,
      predictionMaxCandidates: predictionMax,
      enableSentenceGrammarPrediction: sentenceGrammar,
      inlinePreeditShowFirstCandidate: inlineFirst,
      hideFirstCandidateInBar: hideFirst,
      wholeWordPromotionThreshold: wholeWordThreshold,
      enableClipboardMonitor: clipboardMonitor,
      enablePasteBanner: pasteBanner,
      enableOTPExtraction: otpExtraction,
      clipboardMaxHistory: clipboardMax,
      enableCloudClipboardSync: cloudSync,
      cloudClipboardServerURL: cloudServerURL,
      cloudClipboardAuthToken: cloudAuthToken,
      cloudClipboardSecretKey: cloudSecretKey,
      cloudClipboardDeviceName: cloudDeviceName,
      cloudClipboardAutoPull: cloudAutoPull,
      cloudClipboardAutoPush: cloudAutoPush,
      cloudClipboardTrustSelfSignedTLS: cloudTrustSelfSigned,
      enhancedToolbarItems: toolbarItems,
      toolbarLeftAction: toolbarLeftAction,
      toolbarRightAction: toolbarRightAction,
      toolbarIconPointSize: toolbarIconPointSize,
      toolbarTopStripHeightOffset: toolbarTopStripHeightOffset
    )
  }

  /// Persists all settings under `smartinput.*` keys and atomic JSON mirror, then posts `.smartInputSettingsDidChange`.
  public func save(_ settings: SmartInputSettings) {
    let clean = settings.clamped()

    lock.lock()
    userDefaults.set(clean.enableCSkinEngine, forKey: Keys.enableCSkinEngine)
    userDefaults.set(clean.selectedSkinName, forKey: Keys.selectedSkinName)
    userDefaults.set(clean.importedSkinNames, forKey: Keys.importedSkinNames)
    userDefaults.set(clean.keyboardHeightPortraitOffset, forKey: Keys.keyboardHeightPortraitOffset)
    userDefaults.set(clean.keyboardHeightLandscapeOffset, forKey: Keys.keyboardHeightLandscapeOffset)
    userDefaults.set(clean.enableLiquidGlassTransparentBackground, forKey: Keys.enableLiquidGlassTransparentBackground)
    userDefaults.set(clean.enableNextWordPrediction, forKey: Keys.enableNextWordPrediction)
    userDefaults.set(clean.predictionMaxCandidates, forKey: Keys.predictionMaxCandidates)
    userDefaults.set(clean.enableSentenceGrammarPrediction, forKey: Keys.enableSentenceGrammarPrediction)
    userDefaults.set(clean.inlinePreeditShowFirstCandidate, forKey: Keys.inlinePreeditShowFirstCandidate)
    userDefaults.set(clean.hideFirstCandidateInBar, forKey: Keys.hideFirstCandidateInBar)
    userDefaults.set(clean.wholeWordPromotionThreshold, forKey: Keys.wholeWordPromotionThreshold)
    userDefaults.set(clean.enableClipboardMonitor, forKey: Keys.enableClipboardMonitor)
    userDefaults.set(clean.enablePasteBanner, forKey: Keys.enablePasteBanner)
    userDefaults.set(clean.enableOTPExtraction, forKey: Keys.enableOTPExtraction)
    userDefaults.set(clean.clipboardMaxHistory, forKey: Keys.clipboardMaxHistory)
    userDefaults.set(clean.enableCloudClipboardSync, forKey: Keys.enableCloudClipboardSync)
    userDefaults.set(clean.cloudClipboardServerURL, forKey: Keys.cloudClipboardServerURL)
    userDefaults.set(clean.cloudClipboardAuthToken, forKey: Keys.cloudClipboardAuthToken)
    userDefaults.set(clean.cloudClipboardSecretKey, forKey: Keys.cloudClipboardSecretKey)
    userDefaults.set(clean.cloudClipboardDeviceName, forKey: Keys.cloudClipboardDeviceName)
    userDefaults.set(clean.cloudClipboardAutoPull, forKey: Keys.cloudClipboardAutoPull)
    userDefaults.set(clean.cloudClipboardAutoPush, forKey: Keys.cloudClipboardAutoPush)
    userDefaults.set(clean.cloudClipboardTrustSelfSignedTLS, forKey: Keys.cloudClipboardTrustSelfSignedTLS)
    userDefaults.set(clean.enhancedToolbarItems.map(\.rawValue), forKey: Keys.enhancedToolbarItems)
    userDefaults.set(clean.toolbarLeftAction.rawValue, forKey: Keys.toolbarLeftAction)
    userDefaults.set(clean.toolbarRightAction.rawValue, forKey: Keys.toolbarRightAction)
    userDefaults.set(clean.toolbarIconPointSize, forKey: Keys.toolbarIconPointSize)
    userDefaults.set(clean.toolbarTopStripHeightOffset, forKey: Keys.toolbarTopStripHeightOffset)

    if let mirrorFileURL {
      let parent = mirrorFileURL.deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
      if let data = try? JSONEncoder().encode(clean) {
        try? data.write(to: mirrorFileURL, options: .atomic)
      }
    }
    lock.unlock()

    NotificationCenter.default.post(name: .smartInputSettingsDidChange, object: self)
  }

  /// Atomically loads, mutates, and saves settings.
  @discardableResult
  public func update(_ mutate: (inout SmartInputSettings) -> Void) -> SmartInputSettings {
    var current = load()
    mutate(&current)
    let clean = current.clamped()
    save(clean)
    return clean
  }

  /// Removes all `smartinput.*` keys and mirror file, returning to default values without touching any non-`smartinput.*` keys.
  public func resetToDefaults() {
    lock.lock()
    for key in Keys.allKeys {
      userDefaults.removeObject(forKey: key)
    }
    if let mirrorFileURL {
      try? FileManager.default.removeItem(at: mirrorFileURL)
    }
    lock.unlock()

    NotificationCenter.default.post(name: .smartInputSettingsDidChange, object: self)
  }

  // MARK: - Private Typed Readers

  private func bool(forKey key: String, default defaultValue: Bool) -> Bool {
    guard userDefaults.object(forKey: key) != nil else { return defaultValue }
    return userDefaults.bool(forKey: key)
  }

  private func int(forKey key: String, default defaultValue: Int) -> Int {
    guard userDefaults.object(forKey: key) != nil else { return defaultValue }
    return userDefaults.integer(forKey: key)
  }

  private func double(forKey key: String, default defaultValue: Double) -> Double {
    guard userDefaults.object(forKey: key) != nil else { return defaultValue }
    return userDefaults.double(forKey: key)
  }
}
