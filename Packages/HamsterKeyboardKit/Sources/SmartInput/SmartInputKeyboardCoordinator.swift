import Combine
import Foundation
import HamsterKit
import HamsterPanelsCore
import HamsterPanelsUI
import HamsterPredictionCore
import HamsterSkinEngineCore
import HamsterSkinEngineUI
import OSLog
import RimeKit
import UIKit

/// Additive coordinator owned by `KeyboardInputViewController` that wires all SmartInput
/// enhancements (Items 1–7) while keeping upstream Hamster behavior 100% untouched when
/// `SmartInputSettings.enableCSkinEngine == false`.
@MainActor
public final class SmartInputKeyboardCoordinator: NSObject {
  public private(set) weak var controller: KeyboardInputViewController?
  public private(set) var settings: SmartInputSettings

  private let settingsStore: SmartInputSettingsStore
  private lazy var skinManager = CSkinManager(storageDirectoryURL: AppGroupResolver.shared.skinsDirectoryURL())
  private lazy var localFallbackSkinsDirectoryURL: URL = {
    let cacheRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    let dir = cacheRoot.appendingPathComponent("SmartInputSkins", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }()
  private static let localCSkinOverrideKey = "smartinput.local.enableCSkinEngine"
  private static let diagnosticLastSkinStatusKey = "smartinput.diagnostic.lastSkinLoadStatus"
  private static let ios26T9DefaultMigrationKey = "smartinput.migration.ios26T9DefaultV3"
  private var localEnableCSkinOverride: Bool? = {
    let ud = UserDefaults.standard
    guard ud.object(forKey: "smartinput.local.enableCSkinEngine") != nil else { return nil }
    return ud.bool(forKey: "smartinput.local.enableCSkinEngine")
  }()
  private var lastPersistedEnableCSkin: Bool = true
  private lazy var clipboardStore: ClipboardHistoryStore? = try? ClipboardHistoryStore.makeShared(
    maxHistory: settings.clipboardMaxHistory
  )
  private lazy var phraseStore: CommonPhraseStore? = try? CommonPhraseStore.makeShared()
  private lazy var clipboardMonitor = ClipboardMonitor(
    store: clipboardStore,
    settingsStore: settingsStore
  )
  private var nextWordPredictor: NextWordPredictor?
  private var didAttemptPredictorLoad = false

  // MARK: - Views & Layout State

  private var skinRootView: CSkinKeyboardRootView?
  private var activeSkinPackage: CSkinPackage?
  private var pasteBannerView: PasteBannerView?
  private var activeOverlayView: UIView?
  private var cskinHeightConstraint: NSLayoutConstraint?
  private var originalHeightConstraint: NSLayoutConstraint?
  private var lastLoadedSkinName: String?

  // Keyboard navigation & shift state for CSkin
  private var currentCSkinKeyboardType: String = "pinyin"
  private var keyboardTypeHistory: [String] = []
  private var isReturningToPreviousKeyboard = false
  private var shiftCase: CSkinKeyboardCase = .lowercased
  private var lastShiftTapTime: TimeInterval = 0
  private var currentPredictions: [PredictionCandidate] = []
  private var isShowingPredictions: Bool = false
  private var directTypedBuffer: String = ""
  private var lastAppliedInlineMarkedText: String = ""

  private var subscriptions = Set<AnyCancellable>()
  private let settingsObserverBox = SmartInputNotificationTokenBox()

  /// Callback invoked when post-commit predictions update in original Hamster mode (`enableCSkinEngine == false`).
  var onOriginalModePredictionsChanged: (([PredictionCandidate]) -> Void)?

  /// Effective CSkin master switch: respects App Group settings and falls back to the
  /// extension-local toggle when Full Access / App Group UserDefaults is read-only under sideloading.
  public var effectiveEnableCSkinEngine: Bool {
    localEnableCSkinOverride ?? settings.enableCSkinEngine
  }

  public var isCSkinActive: Bool {
    effectiveEnableCSkinEngine && skinRootView != nil
  }

  /// Read-only access to the active mounted `CSkinKeyboardRootView` (for verification and diagnostics).
  public var activeSkinRootView: CSkinKeyboardRootView? {
    skinRootView
  }

  /// Tracks optimistic `hasText` transitions during iOS `UITextDocumentProxy` async XPC lag
  /// without ever sticking stale `true` or `false` values.
  private var returnKeyHasTextTracker = ReturnKeyHasTextTracker()
  private var deferredRuntimeSyncWorkItems: [DispatchWorkItem] = []

  /// Last recorded skin load status (`"ok:..."` or `"error:..."`).
  public var lastSkinLoadDiagnostic: String? {
    UserDefaults.standard.string(forKey: Self.diagnosticLastSkinStatusKey)
  }

  public init(
    controller: KeyboardInputViewController,
    settingsStore: SmartInputSettingsStore = .shared
  ) {
    self.controller = controller
    self.settingsStore = settingsStore
    let initialSettings = settingsStore.load()
    self.settings = initialSettings
    self.lastPersistedEnableCSkin = initialSettings.enableCSkinEngine
    super.init()

    applyOneTimeIOS26T9DefaultMigrationIfNeeded()

    clipboardMonitor.onNewPayload = { [weak self] payload in
      self?.presentPasteBanner(payload)
    }

    let token = NotificationCenter.default.addObserver(
      forName: .smartInputSettingsDidChange,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.reloadSettings()
      }
    }
    settingsObserverBox.setToken(token)

    bindControllerPublishers()
  }

  deinit {
    settingsObserverBox.invalidate()
  }

  // MARK: - One-Time Upgrade Migration

  /// Upgrades existing installs from early builds (`v3.0.5`–`v3.0.7`) where `enableCSkinEngine = false`
  /// was persisted in App Group `UserDefaults` before `iOS26-T9` became the out-of-the-box default.
  /// Runs at most once so any subsequent explicit user toggle to OFF is preserved.
  private func applyOneTimeIOS26T9DefaultMigrationIfNeeded() {
    let localUD = UserDefaults.standard
    let sharedUD = AppGroupResolver.shared.sharedUserDefaults()
    guard !localUD.bool(forKey: Self.ios26T9DefaultMigrationKey) else { return }

    localUD.set(true, forKey: Self.ios26T9DefaultMigrationKey)
    sharedUD.set(true, forKey: Self.ios26T9DefaultMigrationKey)

    _ = settingsStore.update { s in
      s.enableCSkinEngine = true
      if s.selectedSkinName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        s.selectedSkinName = "iOS26-T9"
      }
      s.enableLiquidGlassTransparentBackground = true
      s.inlinePreeditShowFirstCandidate = true
      s.hideFirstCandidateInBar = true
      s.enableNextWordPrediction = true
    }

    let persisted = settingsStore.load()
    settings = persisted
    lastPersistedEnableCSkin = persisted.enableCSkinEngine
    if persisted.enableCSkinEngine {
      localEnableCSkinOverride = nil
      localUD.removeObject(forKey: Self.localCSkinOverrideKey)
    } else {
      // App Group UserDefaults is read-only (e.g. Full Access OFF) and holds stale `false`:
      // override locally so iOS26-T9 renders immediately out of the box.
      localEnableCSkinOverride = true
      localUD.set(true, forKey: Self.localCSkinOverrideKey)
    }
  }

  // MARK: - Lifecycle Hooks

  public func reloadSettings() {
    let previous = settings
    let persisted = settingsStore.load()
    settings = persisted
    if persisted.enableCSkinEngine != lastPersistedEnableCSkin {
      lastPersistedEnableCSkin = persisted.enableCSkinEngine
      localEnableCSkinOverride = nil
      UserDefaults.standard.removeObject(forKey: Self.localCSkinOverrideKey)
    }
    if let skinView = skinRootView {
      applySettingsToSkinView(skinView)
      if previous.selectedSkinName != settings.selectedSkinName {
        _ = loadConfiguredSkinIntoView(skinView)
      }
    }
    nextWordPredictor?.wholeWordPromotionThreshold = settings.wholeWordPromotionThreshold
    if !settings.enableNextWordPrediction {
      clearPredictions()
    }
  }

  /// Called from `KeyboardInputViewController.viewWillAppear(_:)`.
  public func handleViewWillAppear() {
    cancelDeferredRuntimeSyncs()
    returnKeyHasTextTracker.reset()
    directTypedBuffer = ""
    reloadSettings()
    let localPayload = settings.enableClipboardMonitor ? clipboardMonitor.checkClipboardOnAppear() : nil
    if settings.enableCloudClipboardSync {
      let syncCfg = ClipboardSyncConfig(settings: settings, fallbackDeviceName: UIDevice.current.name)
      if let localPayload,
         settings.cloudClipboardAutoPush,
         syncCfg.isConfigured,
         !ClipboardSyncClient.shared.shouldSkipAutoPush(for: localPayload.item.text, secretKey: syncCfg.secretKey)
      {
        Task {
          _ = try? await ClipboardSyncClient.shared.push(
            text: localPayload.item.text,
            config: syncCfg,
            skipIfEchoOrDuplicate: true
          )
        }
      }
      if settings.cloudClipboardAutoPull && syncCfg.isConfigured {
        let extractOTP = settings.enableOTPExtraction
        let maxHist = settings.clipboardMaxHistory
        Task { [weak self] in
          guard let remote = try? await ClipboardSyncClient.shared.pullLatest(config: syncCfg) else {
            return
          }
          await self?.handlePulledRemoteClipboardItem(
            remote,
            extractOTP: extractOTP,
            maxHistory: maxHist
          )
        }
      }
    }
    syncRuntimeContext()
  }

  /// Attempts to mount `CSkinKeyboardRootView` if `effectiveEnableCSkinEngine == true` and a valid skin loads.
  /// Returns `true` if CSkin mounted (caller should skip mounting legacy `KeyboardRootView`),
  /// or `false` to preserve 100% original Hamster keyboard rendering.
  public func setupKeyboardIfCSkinEnabled(in hostView: UIView) -> Bool {
    reloadSettings()
    dismissActiveOverlay()

    if settings.enableLiquidGlassTransparentBackground {
      hostView.isOpaque = false
      hostView.backgroundColor = .clear
      controller?.inputView?.isOpaque = false
      controller?.inputView?.backgroundColor = .clear
    }

    guard effectiveEnableCSkinEngine else {
      teardownCSkinView()
      return false
    }

    ensureBundledSkinInstalledIfNeeded()
    guard let pkg = loadConfiguredSkinPackage() else {
      Logger.statistics.warning("SmartInput: failed to load CSkin '\(self.settings.selectedSkinName)', falling back to Hamster keyboard.")
      teardownCSkinView()
      return false
    }

    activeSkinPackage = pkg
    lastLoadedSkinName = settings.selectedSkinName

    // Remove any previous keyboard subviews cleanly before mounting CSkin
    for sub in hostView.subviews where sub !== pasteBannerView {
      sub.removeFromSuperview()
    }
    teardownOriginalHeightConstraint()

    let root = CSkinKeyboardRootView(frame: .zero)
    root.translatesAutoresizingMaskIntoConstraints = false
    root.delegate = self
    applySettingsToSkinView(root)
    hostView.addSubview(root)

    NSLayoutConstraint.activate([
      root.topAnchor.constraint(equalTo: hostView.topAnchor),
      root.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
      root.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
      root.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
    ])

    skinRootView = root
    keyboardTypeHistory = []

    let initialPage = resolveInitialCSkinKeyboardType()
    let loaded = root.load(
      skin: pkg,
      keyboardType: initialPage,
      appearance: currentCSkinAppearance(),
      device: currentCSkinDevice(),
      orientation: currentCSkinOrientation()
    )
    if !loaded {
      _ = root.load(
        skin: pkg,
        keyboardType: "pinyin",
        appearance: currentCSkinAppearance(),
        device: currentCSkinDevice(),
        orientation: currentCSkinOrientation()
      )
    }

    currentCSkinKeyboardType = root.activeKeyboardType
    syncKeyboardContextType(forCSkinPage: root.activeKeyboardType)
    updateCSkinHeightConstraint(preferredHeight: root.preferredTotalHeight, in: hostView)
    syncRuntimeContext()

    if let banner = pasteBannerView {
      hostView.bringSubviewToFront(banner)
    }
    return true
  }

  /// Applies optional height offset to the original Hamster `KeyboardRootView` when CSkin is OFF.
  public func applyOriginalKeyboardHeightOffsetIfNeeded(in hostView: UIView) {
    guard !isCSkinActive else { return }
    let offset = currentOrientationHeightOffset()
    guard abs(offset) > 0.5 else {
      teardownOriginalHeightConstraint()
      return
    }
    guard let controller = controller else { return }
    let config = KeyboardLayoutConfiguration.standard(for: controller.keyboardContext)
    let toolbarH = controller.keyboardContext.enableToolbar ? controller.keyboardContext.heightOfToolbar : 0
    let baseTotal = config.rowHeight * 4 + toolbarH
    let targetHeight = max(180, min(460, baseTotal + CGFloat(offset)))

    if let existing = originalHeightConstraint {
      existing.constant = targetHeight
    } else {
      let c = hostView.heightAnchor.constraint(equalToConstant: targetHeight)
      c.priority = UILayoutPriority(999)
      c.isActive = true
      originalHeightConstraint = c
    }
  }

  /// Removes previous keyboard subviews while keeping `pasteBannerView` intact across rebuilds.
  public func removePreviousKeyboardSubviews(in hostView: UIView) {
    for sub in hostView.subviews where sub !== pasteBannerView {
      sub.removeFromSuperview()
    }
  }

  /// Brings `pasteBannerView` back to the front after mounting a new keyboard root view.
  public func bringPasteBannerToFront(in hostView: UIView) {
    if let banner = pasteBannerView, banner.superview === hostView {
      hostView.bringSubviewToFront(banner)
    }
  }

  /// Called when traits, orientation, or text proxy state changes.
  public func handleContextSync() {
    guard let skinView = skinRootView else {
      if let hostView = controller?.view {
        applyOriginalKeyboardHeightOffsetIfNeeded(in: hostView)
      }
      return
    }
    skinView.setAppearance(currentCSkinAppearance())
    skinView.setOrientation(currentCSkinOrientation(), device: currentCSkinDevice())
    if let hostView = controller?.view {
      updateCSkinHeightConstraint(preferredHeight: skinView.preferredTotalHeight, in: hostView)
    }
    syncRuntimeContext()
  }

  /// Called from `KeyboardInputViewController.textDidChange(_:)`.
  public func handleTextDidChange() {
    directTypedBuffer = ""
    if let proxy = controller?.textDocumentProxy {
      let confirmedEmpty = returnKeyHasTextTracker.noteHostTextDidChange(
        proxyHasText: proxy.hasText,
        now: CFAbsoluteTimeGetCurrent()
      )
      if confirmedEmpty {
        clearPredictions()
      }
    }
    syncRuntimeContext()
  }

  /// Called right after `KeyboardInputViewController` updates inline `markedText`.
  /// Ensures deleting preedit back to empty immediately refreshes `发送` instead of staying stuck bright.
  public func handleMarkedTextUpdated(isEmpty: Bool) {
    if isEmpty, let ctrl = controller, ctrl.rimeContext.userInputKey.isEmpty {
      let proxy = ctrl.textDocumentProxy
      let beforeEmpty = (proxy.documentContextBeforeInput ?? "").isEmpty
      let afterEmpty = (proxy.documentContextAfterInput ?? "").isEmpty
      let selectedEmpty = (proxy.selectedText ?? "").isEmpty
      let likelyEmpty = !proxy.hasText || (beforeEmpty && afterEmpty && selectedEmpty)
      noteOptimisticTextMayBeEmpty(likelyEmpty: likelyEmpty)
    } else {
      syncRuntimeContext()
    }
  }

  /// Item 7: Purges caches and transient views on `didReceiveMemoryWarning()`.
  public func handleMemoryWarning() {
    skinRootView?.purgeMemoryCaches()
    skinManager.clearMemoryCaches()
    activeSkinPackage?.clearCaches()
    EmojiCatalog.shared.trimMemoryCache()
    KaomojiCatalog.shared.trimMemoryCache()
    nextWordPredictor?.close()
    nextWordPredictor = nil
    didAttemptPredictorLoad = false
    if activeOverlayView?.isHidden == true {
      dismissActiveOverlay()
    }
  }

  // MARK: - Item 5: Inline Preedit & Candidate Bar Helpers

  public func makeInlinePreeditProcessor() -> InlinePreeditProcessor {
    let inlineMode = controller?.keyboardContext.enableEmbeddedInputMode ?? true
    return InlinePreeditProcessor(
      preeditDisplayMode: settings.inlinePreeditShowFirstCandidate ? .firstCandidate : .rawPreedit,
      hideFirstCandidateInBar: settings.hideFirstCandidateInBar && inlineMode && settings.inlinePreeditShowFirstCandidate,
      keepSingleCandidateVisible: true
    )
  }

  /// Resolves the string to display in `setMarkedText` when embedded inline mode is active.
  public func resolveInlinePreeditText(
    rawPreedit: String,
    candidates: [CandidateSuggestion]
  ) -> String {
    // Always replace RIME's raw punctuator placeholder `〔` (triggered by T9 key `1`) with candidate 0 (`，`).
    if rawPreedit == "〔" || rawPreedit.hasPrefix("〔") {
      if let firstText = candidates.first?.text, !firstText.isEmpty {
        return firstText
      }
      return "，"
    }
    guard settings.inlinePreeditShowFirstCandidate else {
      return rawPreedit
    }
    let processor = makeInlinePreeditProcessor()
    let state = processor.process(rawPreedit: rawPreedit, candidates: candidates) { $0.text }
    return state.inlinePreeditText
  }

  /// Computes displayed candidates and tap-index mapping for original Hamster `CandidateWordsCollectionView`.
  public func processCandidatesForOriginalBar(
    _ candidates: [CandidateSuggestion]
  ) -> ProcessedPreeditState<CandidateSuggestion> {
    let inlineMode = controller?.keyboardContext.enableEmbeddedInputMode ?? true
    let effectiveHide = settings.hideFirstCandidateInBar && inlineMode && settings.inlinePreeditShowFirstCandidate
    let processor = InlinePreeditProcessor(
      preeditDisplayMode: settings.inlinePreeditShowFirstCandidate ? .firstCandidate : .rawPreedit,
      hideFirstCandidateInBar: effectiveHide,
      keepSingleCandidateVisible: true
    )
    return processor.process(
      rawPreedit: controller?.rimeContext.userInputKey ?? "",
      candidates: candidates
    ) { $0.text }
  }

  // MARK: - Item 3: Offline Post-Commit Next-Word Prediction

  /// Called immediately after RIME commits text into `textDocumentProxy` (when RIME is idle).
  public func handlePostCommitPrediction(
    committedText: String,
    previousContextBeforeCommit: String?
  ) {
    if !committedText.isEmpty {
      noteOptimisticTextInserted()
    }
    guard settings.enableNextWordPrediction else {
      clearPredictions()
      return
    }
    guard !isSensitiveTextField() else {
      clearPredictions()
      return
    }
    guard let controller = controller, controller.rimeContext.userInputKey.isEmpty else {
      return
    }
    guard let predictor = loadPredictorIfNeeded() else { return }

    // Record user habit asynchronously (zero main-thread latency)
    predictor.recordCommitAsync(
      previousContext: previousContextBeforeCommit ?? "",
      committedWord: committedText,
      isSensitiveField: false
    )

    // Build post-commit context string (don't wait for async proxy flush)
    let baseBefore = previousContextBeforeCommit ?? (controller.textDocumentProxy.documentContextBeforeInput ?? "")
    let fullContext = baseBefore.hasSuffix(committedText) ? baseBefore : (baseBefore + committedText)
    refreshPredictions(forContext: fullContext)
  }

  /// Clears active post-commit prediction chips (must be called when starting new composition).
  public func clearPredictions() {
    guard isShowingPredictions || !currentPredictions.isEmpty else { return }
    currentPredictions = []
    isShowingPredictions = false
    if let skinView = skinRootView, controller?.rimeContext.userInputKey.isEmpty == true {
      skinView.updateCandidates([], t9PinyinSyllables: [], preeditText: "", isComposing: false)
    }
    onOriginalModePredictionsChanged?([])
  }

  /// Handles tapping a post-commit prediction chip (used by both CSkin and original Hamster bar).
  public func handleSelectPrediction(_ candidate: PredictionCandidate) {
    guard let controller = controller else { return }
    let before = controller.textDocumentProxy.documentContextBeforeInput ?? ""
    controller.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))

    let typedPrefix = directTypedBuffer
    directTypedBuffer = ""

    if let predictor = loadPredictorIfNeeded(), !isSensitiveTextField() {
      if !typedPrefix.isEmpty {
        predictor.recordWholePhraseAsync(typedPrefix + candidate.text, isSensitiveField: false)
      } else {
        predictor.recordCommitAsync(
          previousContext: before,
          committedWord: candidate.text,
          isSensitiveField: false
        )
      }
    }

    controller.textDocumentProxy.insertText(candidate.text)
    noteOptimisticTextInserted()

    // Immediately chain next prediction after the tapped phrase
    let nextContext = (!typedPrefix.isEmpty && !before.hasSuffix(typedPrefix))
      ? (before + typedPrefix + candidate.text)
      : (before + candidate.text)
    refreshPredictions(forContext: nextContext)
  }

  private func appendDirectTypedText(_ text: String) {
    guard !text.isEmpty, text.unicodeScalars.allSatisfy(NextWordPredictor.isHabitTokenScalar) else {
      flushDirectTypedBuffer()
      clearPredictions()
      return
    }
    for scalar in text.unicodeScalars where directTypedBuffer.unicodeScalars.count < 32 {
      directTypedBuffer.unicodeScalars.append(scalar)
    }
    if directTypedBuffer.count >= 2 {
      refreshPredictions(forContext: directTypedBuffer)
    } else {
      clearPredictions()
    }
  }

  private func flushDirectTypedBuffer() {
    let buffered = directTypedBuffer
    directTypedBuffer = ""
    guard buffered.count >= 3,
          settings.enableNextWordPrediction,
          !isSensitiveTextField(),
          let predictor = loadPredictorIfNeeded()
    else {
      return
    }
    predictor.recordWholePhraseAsync(buffered, isSensitiveField: false)
  }

  private func refreshPredictions(forContext contextText: String) {
    guard settings.enableNextWordPrediction, !isSensitiveTextField() else {
      clearPredictions()
      return
    }
    guard let predictor = loadPredictorIfNeeded() else { return }
    let hits = predictor.predict(afterContext: contextText, limit: settings.predictionMaxCandidates)
    currentPredictions = hits
    isShowingPredictions = !hits.isEmpty

    if let skinView = skinRootView {
      let items = hits.enumerated().map { idx, pred in
        CSkinCandidateItem(
          index: idx,
          text: pred.text,
          comment: nil,
          label: nil,
          isPreferred: idx == 0,
          isPrediction: true
        )
      }
      // Per Schema v2 spec: post-commit predictions MUST keep `isComposing = false` (`preediting = false`).
      skinView.updateCandidates(items, t9PinyinSyllables: [], preeditText: "", isComposing: false)
    } else {
      onOriginalModePredictionsChanged?(hits)
    }
  }

  private func loadPredictorIfNeeded() -> NextWordPredictor? {
    if let existing = nextWordPredictor {
      existing.wholeWordPromotionThreshold = settings.wholeWordPromotionThreshold
      return existing
    }
    guard !didAttemptPredictorLoad else { return nil }
    didAttemptPredictorLoad = true

    guard let bundledURL = FileManager.smartInputBundledResourceURL(subpath: "Prediction/predict.sqlite") else {
      Logger.statistics.warning("SmartInput: bundled predict.sqlite not found.")
      return nil
    }
    let userDBURL = AppGroupResolver.shared.databaseURL(filename: "user_predict.sqlite")
    do {
      let predictor = try NextWordPredictor(
        bundledDatabaseURL: bundledURL,
        userDatabaseURL: userDBURL,
        wholeWordPromotionThreshold: settings.wholeWordPromotionThreshold
      )
      nextWordPredictor = predictor
      return predictor
    } catch {
      Logger.statistics.error("SmartInput: failed to open NextWordPredictor: \(error.localizedDescription)")
      return nil
    }
  }

  private func isSensitiveTextField() -> Bool {
    guard let proxy = controller?.textDocumentProxy else { return false }
    if proxy.isSecureTextEntry == true { return true }
    if let contentType = proxy.textContentType {
      switch contentType {
      case .password, .newPassword, .oneTimeCode, .creditCardNumber:
        return true
      default:
        break
      }
    }
    return false
  }

  // MARK: - Item 2 & 6: Floating Paste Banner & Embedded Panels

  private func presentPasteBanner(_ payload: PasteBannerPayload) {
    guard settings.enablePasteBanner, let hostView = controller?.view else { return }
    let banner: PasteBannerView
    if let existing = pasteBannerView, existing.superview === hostView {
      banner = existing
    } else {
      pasteBannerView?.removeFromSuperview()
      let view = PasteBannerView(frame: .zero)
      view.translatesAutoresizingMaskIntoConstraints = false
      view.onInsertText = { [weak self] text in
        guard let self = self, let ctrl = self.controller else { return }
        self.directTypedBuffer = ""
        self.clearPredictions()
        ctrl.textDocumentProxy.insertText(text)
        self.noteOptimisticTextInserted()
      }
      hostView.addSubview(view)
      NSLayoutConstraint.activate([
        view.topAnchor.constraint(equalTo: hostView.topAnchor, constant: 2),
        view.leadingAnchor.constraint(equalTo: hostView.leadingAnchor, constant: 6),
        view.trailingAnchor.constraint(equalTo: hostView.trailingAnchor, constant: -6),
        view.heightAnchor.constraint(equalToConstant: 38),
      ])
      pasteBannerView = view
      banner = view
    }
    hostView.bringSubviewToFront(banner)
    banner.show(payload: payload, autoHideAfter: 8.0)
  }

  private func currentPanelTheme() -> PanelTheme {
    PanelTheme(isTransparentBackground: isCSkinActive && settings.enableLiquidGlassTransparentBackground)
  }

  public func presentEmojiPanel() {
    let panel = EmojiPanelView(catalog: .shared, theme: currentPanelTheme())
    panel.onInsertEmoji = { [weak self] emoji in
      guard let self = self, let ctrl = self.controller else { return }
      self.clearPredictions()
      ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
      ctrl.textDocumentProxy.insertText(emoji)
      self.noteOptimisticTextInserted()
    }
    panel.onBackspace = { [weak self] in
      guard let self = self else { return }
      let likelyEmpty = self.willDeleteBackwardEmptyProxy()
      self.controller?.deleteBackward()
      self.noteOptimisticTextMayBeEmpty(likelyEmpty: likelyEmpty)
    }
    panel.onDismiss = { [weak self] in
      self?.dismissActiveOverlay()
    }
    presentOverlayPanel(panel)
  }

  public func presentKaomojiPanel() {
    let panel = KaomojiPanelView(catalog: .shared, theme: currentPanelTheme())
    panel.onInsertKaomoji = { [weak self] kaomoji in
      guard let self = self, let ctrl = self.controller else { return }
      self.clearPredictions()
      ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
      ctrl.textDocumentProxy.insertText(kaomoji)
      self.noteOptimisticTextInserted()
    }
    panel.onBackspace = { [weak self] in
      guard let self = self else { return }
      let likelyEmpty = self.willDeleteBackwardEmptyProxy()
      self.controller?.deleteBackward()
      self.noteOptimisticTextMayBeEmpty(likelyEmpty: likelyEmpty)
    }
    panel.onDismiss = { [weak self] in
      self?.dismissActiveOverlay()
    }
    presentOverlayPanel(panel)
  }

  private func handlePulledRemoteClipboardItem(
    _ remote: DecryptedRemoteClipboardItem,
    extractOTP: Bool,
    maxHistory: Int,
    onSaved: (() -> Void)? = nil
  ) async {
    let otp = extractOTP ? OTPCodeExtractor.extract(from: remote.text) : nil
    let savedItem: ClipboardItem
    if let store = clipboardStore {
      try? store.updateMaxHistory(maxHistory)
      if let upserted = try? store.upsert(
        text: remote.text,
        createdAt: remote.createdAt,
        isOTP: otp != nil,
        otpCode: otp?.code
      ) {
        savedItem = upserted
      } else {
        savedItem = ClipboardItem(
          id: -1,
          text: ClipboardHistoryStore.truncateUTF8(remote.text, maxBytes: ClipboardHistoryStore.maxEntryUTF8Bytes),
          createdAt: remote.createdAt,
          isPinned: false,
          isOTP: otp != nil,
          otpCode: otp?.code
        )
      }
    } else {
      savedItem = ClipboardItem(
        id: -1,
        text: ClipboardHistoryStore.truncateUTF8(remote.text, maxBytes: ClipboardHistoryStore.maxEntryUTF8Bytes),
        createdAt: remote.createdAt,
        isPinned: false,
        isOTP: otp != nil,
        otpCode: otp?.code
      )
    }

    let payload = PasteBannerPayload.make(
      from: savedItem,
      otpResult: otp,
      sourceBadge: "云端 · \(remote.deviceName)"
    )
    await MainActor.run { [weak self] in
      onSaved?()
      self?.presentPasteBanner(payload)
    }
  }

  public func presentClipboardHistoryPanel() {
    let panel = ClipboardHistoryPanelView(store: clipboardStore, theme: currentPanelTheme())
    panel.onInsertText = { [weak self] text in
      guard let self = self, let ctrl = self.controller else { return }
      self.directTypedBuffer = ""
      self.clearPredictions()
      ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
      ctrl.textDocumentProxy.insertText(text)
      self.noteOptimisticTextInserted()
    }
    if settings.enableCloudClipboardSync {
      panel.onRequestCloudSync = { [weak self, weak panel] in
        guard let self else { return }
        let currentSettings = self.settingsStore.load()
        let syncCfg = ClipboardSyncConfig(settings: currentSettings, fallbackDeviceName: UIDevice.current.name)
        guard currentSettings.enableCloudClipboardSync, syncCfg.isConfigured else { return }

        let localText = UIPasteboard.general.string
        let extractOTP = currentSettings.enableOTPExtraction
        let maxHist = currentSettings.clipboardMaxHistory

        Task { [weak self, weak panel] in
          if let remote = try? await ClipboardSyncClient.shared.pullLatest(config: syncCfg) {
            await self?.handlePulledRemoteClipboardItem(
              remote,
              extractOTP: extractOTP,
              maxHistory: maxHist,
              onSaved: {
                panel?.reloadData()
              }
            )
          }
          if let localText,
             !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
             !ClipboardSyncClient.shared.shouldSkipAutoPush(for: localText, secretKey: syncCfg.secretKey)
          {
            _ = try? await ClipboardSyncClient.shared.push(
              text: localText,
              config: syncCfg,
              skipIfEchoOrDuplicate: true
            )
          }
        }
      }
    }
    panel.onDismiss = { [weak self] in
      self?.dismissActiveOverlay()
    }
    presentOverlayPanel(panel)
  }

  public func presentCommonPhrasesPanel() {
    let panel = CommonPhrasesPanelView(store: phraseStore, theme: currentPanelTheme())
    panel.onInsertText = { [weak self] text in
      guard let self = self, let ctrl = self.controller else { return }
      self.clearPredictions()
      ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
      ctrl.textDocumentProxy.insertText(text)
      self.noteOptimisticTextInserted()
    }
    panel.onOpenManager = { [weak self] in
      self?.controller?.openUrl(URL(string: "\(HamsterConstants.appURL)/smartInput"))
    }
    panel.onDismiss = { [weak self] in
      self?.dismissActiveOverlay()
    }
    presentOverlayPanel(panel)
  }

  func presentQuickMenu(mode: SmartInputQuickMenuView.Mode) {
    guard let ctrl = controller else { return }
    let availableSchemas = ctrl.rimeContext.selectSchemas.isEmpty
      ? ctrl.rimeContext.schemas
      : ctrl.rimeContext.selectSchemas
    let menu = SmartInputQuickMenuView(
      mode: mode,
      theme: currentPanelTheme(),
      toolbarItems: settings.enhancedToolbarItems,
      schemas: availableSchemas,
      currentSchemaId: ctrl.rimeContext.currentSchema?.schemaId,
      isPredictionEnabled: settings.enableNextWordPrediction,
      currentHeightOffset: currentOrientationHeightOffset(),
      currentTopStripOffset: settings.toolbarTopStripHeightOffset
    )
    menu.onSelectToolbarAction = { [weak self] action in
      self?.handleEnhancedToolbarAction(action)
    }
    menu.onSelectSchema = { [weak self] schema in
      self?.switchToRimeSchema(schema)
      self?.dismissActiveOverlay()
    }
    menu.onAdjustHeightDelta = { [weak self, weak menu] delta in
      guard let self = self else { return }
      let isLandscape = self.currentCSkinOrientation() == .landscape
      self.settings = self.settingsStore.update { s in
        if isLandscape {
          s.keyboardHeightLandscapeOffset += delta
        } else {
          s.keyboardHeightPortraitOffset += delta
        }
      }
      if let skinView = self.skinRootView {
        self.applySettingsToSkinView(skinView)
      } else if let host = self.controller?.view {
        self.applyOriginalKeyboardHeightOffsetIfNeeded(in: host)
      }
      menu?.updateHeightOffset(self.currentOrientationHeightOffset())
    }
    menu.onResetHeight = { [weak self, weak menu] in
      guard let self = self else { return }
      self.settings = self.settingsStore.update { s in
        s.keyboardHeightPortraitOffset = 0
        s.keyboardHeightLandscapeOffset = 0
      }
      if let skinView = self.skinRootView {
        self.applySettingsToSkinView(skinView)
      } else if let host = self.controller?.view {
        self.applyOriginalKeyboardHeightOffsetIfNeeded(in: host)
      }
      menu?.updateHeightOffset(0)
    }
    menu.onAdjustTopStripDelta = { [weak self, weak menu] delta in
      guard let self = self else { return }
      self.settings = self.settingsStore.update { s in
        s.toolbarTopStripHeightOffset += delta
      }
      if let skinView = self.skinRootView {
        self.applySettingsToSkinView(skinView)
      }
      menu?.updateTopStripOffset(self.settings.toolbarTopStripHeightOffset)
    }
    menu.onResetTopStrip = { [weak self, weak menu] in
      guard let self = self else { return }
      self.settings = self.settingsStore.update { s in
        s.toolbarTopStripHeightOffset = 0
      }
      if let skinView = self.skinRootView {
        self.applySettingsToSkinView(skinView)
      }
      menu?.updateTopStripOffset(0)
    }
    menu.onDismiss = { [weak self] in
      self?.dismissActiveOverlay()
    }
    presentOverlayPanel(menu)
  }

  public func handleEnhancedToolbarAction(_ action: EnhancedToolbarAction) {
    switch action {
    case .menu:
      presentQuickMenu(mode: .menu)
    case .clipboard:
      presentClipboardHistoryPanel()
    case .phrases:
      presentCommonPhrasesPanel()
    case .emoji:
      presentEmojiPanel()
    case .kaomoji:
      if let skinView = skinRootView,
         activeSkinPackage?.config.resolveFileName(
           keyboardType: "kaomoji",
           device: currentCSkinDevice(),
           orientation: currentCSkinOrientation()
         ) != nil
      {
        dismissActiveOverlay()
        pushKeyboardHistoryAndSwitch(skinView, to: "kaomoji")
      } else {
        presentKaomojiPanel()
      }
    case .predictionToggle:
      settings = settingsStore.update { $0.enableNextWordPrediction.toggle() }
      if !settings.enableNextWordPrediction {
        clearPredictions()
      }
      if let skinView = skinRootView {
        syncCustomToolbarButtons(on: skinView)
      }
      dismissActiveOverlay()
    case .skinSwitch:
      dismissActiveOverlay()
      let targetEnabled = !effectiveEnableCSkinEngine
      _ = settingsStore.update { s in
        s.enableCSkinEngine = targetEnabled
        if targetEnabled && s.selectedSkinName.isEmpty {
          s.selectedSkinName = "iOS26-T9"
        }
      }
      let persisted = settingsStore.load()
      settings = persisted
      lastPersistedEnableCSkin = persisted.enableCSkinEngine
      // If App Group UserDefaults is read-only (e.g. Full Access OFF or unshared ESign profile),
      // persist the user's keyboard-side toggle in extension-local defaults so the switch takes effect immediately.
      if persisted.enableCSkinEngine == targetEnabled {
        localEnableCSkinOverride = nil
        UserDefaults.standard.removeObject(forKey: Self.localCSkinOverrideKey)
      } else {
        localEnableCSkinOverride = targetEnabled
        UserDefaults.standard.set(targetEnabled, forKey: Self.localCSkinOverrideKey)
      }
      controller?.viewWillSetupKeyboard()
    case .keyboardHeight:
      presentQuickMenu(mode: .heightAdjuster)
    case .dismiss:
      dismissActiveOverlay()
      controller?.dismissKeyboard()
    }
  }

  private func presentOverlayPanel(_ panel: UIView) {
    dismissActiveOverlay()
    guard let hostView = controller?.view else { return }
    // Hide underlying keyboard views (CSkin or legacy KeyboardRootView) so keys never bleed through translucent overlays.
    skinRootView?.isHidden = true
    for sub in hostView.subviews where sub !== pasteBannerView && sub !== panel {
      sub.isHidden = true
    }
    panel.translatesAutoresizingMaskIntoConstraints = false
    hostView.addSubview(panel)
    NSLayoutConstraint.activate([
      panel.topAnchor.constraint(equalTo: hostView.topAnchor),
      panel.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
      panel.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
      panel.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
    ])
    activeOverlayView = panel
    if let banner = pasteBannerView {
      hostView.bringSubviewToFront(banner)
    }
  }

  public func dismissActiveOverlay() {
    let wasPresenting = activeOverlayView != nil
    activeOverlayView?.removeFromSuperview()
    activeOverlayView = nil
    guard wasPresenting else { return }
    skinRootView?.isHidden = false
    if let hostView = controller?.view {
      for sub in hostView.subviews where sub !== pasteBannerView {
        sub.isHidden = false
      }
    }
  }

  // MARK: - Combine Observation for CSkin Live Candidates & Preedit

  private func bindControllerPublishers() {
    guard let controller = controller else { return }

    controller.rimeContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] suggestions in
        self?.syncCSkinCandidatesAndPreedit(suggestions: suggestions)
      }
      .store(in: &subscriptions)

    controller.rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] inputKey in
        guard let self = self else { return }
        if !inputKey.isEmpty {
          self.directTypedBuffer = ""
          self.isShowingPredictions = false
          self.currentPredictions = []
          self.onOriginalModePredictionsChanged?([])
        }
        self.syncCSkinCandidatesAndPreedit(suggestions: self.controller?.rimeContext.suggestions ?? [])
        self.syncRuntimeContext()
      }
      .store(in: &subscriptions)

    // Observe async orientation, floating-mode, and trait changes from KeyboardContext
    controller.keyboardContext.$interfaceOrientation
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.handleContextSync()
      }
      .store(in: &subscriptions)

    controller.keyboardContext.$isKeyboardFloating
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.handleContextSync()
      }
      .store(in: &subscriptions)

    controller.keyboardContext.$traitCollection
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.handleContextSync()
      }
      .store(in: &subscriptions)
  }

  private func syncCSkinCandidatesAndPreedit(suggestions: [CandidateSuggestion]) {
    guard let skinView = skinRootView, let controller = controller else { return }
    let rime = controller.rimeContext
    let isComposing = !rime.userInputKey.isEmpty

    if !isComposing {
      lastAppliedInlineMarkedText = ""
      // Preserve post-commit predictions if currently displayed
      if !isShowingPredictions {
        skinView.updateCandidates([], t9PinyinSyllables: [], preeditText: "", isComposing: false)
      }
      return
    }

    let rawPreedit: String
    if controller.keyboardContext.keyboardType.isChineseNineGrid {
      let t9Text = rime.t9UserInputKey
      rawPreedit = t9Text.isEmpty ? rime.userInputKey : t9Text
    } else {
      rawPreedit = rime.userInputKey
    }
    let displayPreedit = resolveInlinePreeditText(rawPreedit: rawPreedit, candidates: suggestions)
    // Keep host input field's inline markedText synced whenever RIME suggestions arrive/update
    // (fixes race where pressing `1` showed raw RIME punctuator preedit `〔` before `，` arrived).
    if controller.keyboardContext.enableEmbeddedInputMode,
       settings.inlinePreeditShowFirstCandidate,
       !suggestions.isEmpty,
       !displayPreedit.isEmpty,
       displayPreedit != lastAppliedInlineMarkedText
    {
      lastAppliedInlineMarkedText = displayPreedit
      controller.textDocumentProxy.setMarkedText(
        displayPreedit,
        selectedRange: NSMakeRange(displayPreedit.utf16.count, 0)
      )
    }
    let syllables = controller.keyboardContext.keyboardType.isChineseNineGrid ? rime.getPinyinCandidates() : []

    let items = suggestions.map { sug in
      CSkinCandidateItem(
        index: sug.index,
        text: sug.text,
        comment: sug.subtitle,
        label: sug.label,
        isPreferred: sug.isAutocomplete,
        isPrediction: false
      )
    }
    skinView.updateCandidates(
      items,
      t9PinyinSyllables: syllables,
      preeditText: displayPreedit,
      isComposing: true
    )
  }

  // MARK: - CSkin Helpers

  private func ensureBundledSkinInstalledIfNeeded() {
    guard let bundledArchive = FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin") else {
      recordSkinDiagnostic("missing_bundled_archive bundle=\(Bundle.main.bundleURL.lastPathComponent)")
      return
    }
    _ = try? skinManager.loadOrInstallSkin(
      named: "iOS26-T9",
      bundledArchiveURL: bundledArchive,
      fallbackStorageDirectoryURL: localFallbackSkinsDirectoryURL
    )
  }

  private func loadBundledUnpackedIOS26T9() -> CSkinPackage? {
    let fm = FileManager.default
    var candidateDirs: [URL] = [
      Bundle.main.bundleURL.appendingPathComponent("BundledSkins/iOS原生九键", isDirectory: true),
      Bundle.main.bundleURL.appendingPathComponent("SmartInput/BundledSkins/iOS原生九键", isDirectory: true),
    ]
    if let resolved = FileManager.smartInputBundledResourceURL(subpath: "BundledSkins/iOS原生九键") {
      candidateDirs.append(resolved)
    }
    for dir in candidateDirs {
      let cfg = dir.appendingPathComponent("config.yaml")
      guard fm.fileExists(atPath: cfg.path) else { continue }
      if let pkg = try? CSkinLoader.loadDirectory(at: dir, isBundled: true, validateAllPairs: false) {
        recordSkinDiagnostic("ok:bundled-readonly:\(pkg.metadata.folderName)@\(dir.path)")
        return pkg
      }
    }
    return nil
  }

  private func loadConfiguredSkinPackage() -> CSkinPackage? {
    let selected = settings.selectedSkinName.trimmingCharacters(in: .whitespacesAndNewlines)
    let isDefaultIOS26T9 = selected.isEmpty || selected.lowercased() == "ios26-t9" || selected == "iOS原生九键"
    let bundledArchive = FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin")

    // 1. If a custom non-default skin is selected, try loading it directly first
    if !isDefaultIOS26T9 {
      if let customPkg = try? skinManager.loadSkin(named: selected) {
        recordSkinDiagnostic("ok:\(customPkg.metadata.folderName)@\(customPkg.rootURL.path)")
        return customPkg
      }
    }

    // 2. For built-in iOS26-T9: load unpacked read-only directory directly from .appex/.app bundle first.
    //    Zero ZIP extraction, zero temp files, zero App Group write permissions needed (100% ESign / iOS 26-27 safe).
    if isDefaultIOS26T9, let readonlyPkg = loadBundledUnpackedIOS26T9() {
      return readonlyPkg
    }

    // 3. Fallback: load or install bundled archive (with automatic App Group -> writable Caches fallback)
    do {
      let pkg = try skinManager.loadOrInstallSkin(
        named: selected.isEmpty ? "iOS26-T9" : selected,
        bundledArchiveURL: bundledArchive,
        fallbackStorageDirectoryURL: localFallbackSkinsDirectoryURL
      )
      recordSkinDiagnostic("ok:\(pkg.metadata.folderName)@\(pkg.rootURL.path)")
      return pkg
    } catch {
      if let readonlyPkg = loadBundledUnpackedIOS26T9() {
        return readonlyPkg
      }
      let status = "error:\(error.localizedDescription) selected=\(selected) archive=\(bundledArchive?.path ?? "nil")"
      recordSkinDiagnostic(status)
      Logger.statistics.error("SmartInput CSkin load failed: \(status)")
      return nil
    }
  }

  private func recordSkinDiagnostic(_ status: String) {
    UserDefaults.standard.set(status, forKey: Self.diagnosticLastSkinStatusKey)
    AppGroupResolver.shared.sharedUserDefaults().set(status, forKey: Self.diagnosticLastSkinStatusKey)
  }

  private func loadConfiguredSkinIntoView(_ root: CSkinKeyboardRootView) -> Bool {
    ensureBundledSkinInstalledIfNeeded()
    guard let pkg = loadConfiguredSkinPackage() else { return false }
    activeSkinPackage = pkg
    lastLoadedSkinName = settings.selectedSkinName
    return root.load(
      skin: pkg,
      keyboardType: root.activeKeyboardType,
      appearance: currentCSkinAppearance(),
      device: currentCSkinDevice(),
      orientation: currentCSkinOrientation()
    )
  }

  private func applySettingsToSkinView(_ root: CSkinKeyboardRootView) {
    root.heightConfig = KeyboardHeightConfig(
      portraitOffset: settings.keyboardHeightPortraitOffset,
      landscapeOffset: settings.keyboardHeightLandscapeOffset,
      topStripOffset: settings.toolbarTopStripHeightOffset
    )
    let inlineMode = controller?.keyboardContext.enableEmbeddedInputMode ?? true
    root.inlineInputMode = inlineMode
    root.hideFirstCandidate = settings.hideFirstCandidateInBar && inlineMode && settings.inlinePreeditShowFirstCandidate
    let toolbarConfig = controller?.keyboardContext.hamsterConfiguration?.toolbar
    root.showCandidateComments = toolbarConfig?.displayCommentOfCandidateWord ?? false
    if let candidateSize = toolbarConfig?.candidateWordFontSize, candidateSize > 0 {
      root.candidateFontSizeOverride = CGFloat(candidateSize)
    } else {
      root.candidateFontSizeOverride = nil
    }
    let configuredCodingSize = CGFloat(toolbarConfig?.codingAreaFontSize ?? 0)
    let scaledFromCandidate: CGFloat = {
      if let candidateSize = toolbarConfig?.candidateWordFontSize, candidateSize > 20 {
        return CGFloat(candidateSize) * 0.72
      }
      return 15
    }()
    root.preeditFontSizeOverride = max(15, configuredCodingSize, scaledFromCandidate)
    syncCustomToolbarButtons(on: root)
  }

  private func makeToolbarButtonDescriptor(for action: EnhancedToolbarAction) -> CSkinCustomToolbarButton {
    let tintHex: String? = (action == .predictionToggle && settings.enableNextWordPrediction) ? "#007AFF" : nil
    return CSkinCustomToolbarButton(
      systemImageName: action.systemImageName,
      tintColorHex: tintHex,
      accessibilityLabel: action.displayName,
      iconPointSize: settings.toolbarIconPointSize
    )
  }

  private func syncCustomToolbarButtons(on root: CSkinKeyboardRootView) {
    let leftAction = settings.toolbarLeftAction
    let rightAction = settings.toolbarRightAction
    root.setCustomToolbarButtons(
      left: makeToolbarButtonDescriptor(for: leftAction),
      right: makeToolbarButtonDescriptor(for: rightAction),
      onTapLeft: { [weak self] in
        guard let self = self else { return }
        self.controller?.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
        self.handleEnhancedToolbarAction(self.settings.toolbarLeftAction)
      },
      onTapRight: { [weak self] in
        guard let self = self else { return }
        self.controller?.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
        self.handleEnhancedToolbarAction(self.settings.toolbarRightAction)
      }
    )
  }

  private func teardownCSkinView() {
    skinRootView?.removeFromSuperview()
    skinRootView = nil
    cskinHeightConstraint?.isActive = false
    cskinHeightConstraint = nil
  }

  private func teardownOriginalHeightConstraint() {
    originalHeightConstraint?.isActive = false
    originalHeightConstraint = nil
  }

  private func updateCSkinHeightConstraint(preferredHeight: CGFloat, in hostView: UIView) {
    let clamped = max(180, min(520, preferredHeight))
    if let existing = cskinHeightConstraint {
      if abs(existing.constant - clamped) > 0.5 {
        existing.constant = clamped
      }
    } else {
      let c = hostView.heightAnchor.constraint(equalToConstant: clamped)
      c.priority = UILayoutPriority(999)
      c.isActive = true
      cskinHeightConstraint = c
    }
  }

  private func currentCSkinAppearance() -> CSkinAppearance {
    let style = controller?.traitCollection.userInterfaceStyle ?? .light
    return style == .dark ? .dark : .light
  }

  private func currentCSkinDevice() -> CSkinDeviceIdiom {
    UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
  }

  private func currentCSkinOrientation() -> CSkinOrientation {
    guard let ctx = controller?.keyboardContext else { return .portrait }
    if ctx.isKeyboardFloating { return .floating }
    return ctx.interfaceOrientation.isLandscape ? .landscape : .portrait
  }

  private func currentOrientationHeightOffset() -> Double {
    currentCSkinOrientation() == .landscape
      ? settings.keyboardHeightLandscapeOffset
      : settings.keyboardHeightPortraitOffset
  }

  private func resolveInitialCSkinKeyboardType() -> String {
    if let kbType = controller?.textDocumentProxy.keyboardType, kbType.isNumberType {
      return "numeric"
    }
    return "pinyin"
  }

  private func syncKeyboardContextType(forCSkinPage page: String) {
    guard let ctrl = controller else { return }
    switch page {
    case "pinyin":
      let schemaId = ctrl.rimeContext.currentSchema?.schemaId.lowercased() ?? ""
      if schemaId.contains("t9") || activeSkinPackage?.metadata.folderName.contains("九键") == true || settings.selectedSkinName.lowercased().contains("t9") {
        ctrl.keyboardContext.setKeyboardType(.chineseNineGrid)
      } else {
        ctrl.keyboardContext.setKeyboardType(.chinese(.lowercased))
      }
    case "alphabetic":
      let casing: KeyboardCase = shiftCase == .capsLocked ? .capsLocked : (shiftCase == .uppercased ? .uppercased : .lowercased)
      ctrl.keyboardContext.setKeyboardType(.alphabetic(casing))
    case "numeric", "abcNumeric":
      ctrl.keyboardContext.setKeyboardType(.numericNineGrid)
    case "symbolic", "abcSymbolic", "cnSymbolic":
      ctrl.keyboardContext.setKeyboardType(.classifySymbolic)
    default:
      break
    }
  }

  private func willDeleteBackwardEmptyProxy() -> Bool {
    guard let proxy = controller?.textDocumentProxy else { return false }
    if !proxy.hasText { return true }
    let before = proxy.documentContextBeforeInput ?? ""
    let after = proxy.documentContextAfterInput ?? ""
    let selected = proxy.selectedText ?? ""
    if !after.isEmpty { return false }
    if !selected.isEmpty {
      return before.isEmpty
    }
    return before.count <= 1
  }

  private func cancelDeferredRuntimeSyncs() {
    for item in deferredRuntimeSyncWorkItems {
      item.cancel()
    }
    deferredRuntimeSyncWorkItems.removeAll(keepingCapacity: true)
  }

  private func scheduleDeferredRuntimeSyncs(delays: [TimeInterval]) {
    cancelDeferredRuntimeSyncs()
    for delay in delays {
      let work = DispatchWorkItem { [weak self] in
        self?.syncRuntimeContext()
      }
      deferredRuntimeSyncWorkItems.append(work)
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
  }

  private func noteOptimisticTextInserted() {
    returnKeyHasTextTracker.noteTextInserted(now: CFAbsoluteTimeGetCurrent())
    syncRuntimeContext()
    scheduleDeferredRuntimeSyncs(delays: [0.08, 0.22, 0.40])
  }

  private func noteOptimisticTextMayBeEmpty(likelyEmpty: Bool = false) {
    returnKeyHasTextTracker.noteTextDeletedOrSubmitted(
      likelyEmpty: likelyEmpty,
      now: CFAbsoluteTimeGetCurrent()
    )
    syncRuntimeContext()
    scheduleDeferredRuntimeSyncs(delays: [0.06, 0.18, 0.40])
  }

  private func syncRuntimeContext() {
    guard let skinView = skinRootView, let ctrl = controller else { return }
    let rime = ctrl.rimeContext
    let proxy = ctrl.textDocumentProxy
    let isPreediting = !rime.userInputKey.isEmpty
    let schema = rime.currentSchema
    let rimeOptions: [String: Bool] = [
      "ascii_mode": rime.asciiMode,
    ]
    let firstCand = rime.suggestions.first
    let effectiveProxyHasText = returnKeyHasTextTracker.resolveHasText(
      proxyHasText: proxy.hasText,
      now: CFAbsoluteTimeGetCurrent()
    )
    let ctx = CSkinRuntimeContext(
      isPreediting: isPreediting,
      keyboardCase: shiftCase,
      isSplit: false,
      hasText: effectiveProxyHasText,
      enablesReturnKeyAutomatically: proxy.enablesReturnKeyAutomatically ?? false,
      returnKeyTypeRawValue: (proxy.returnKeyType ?? .default).rawValue,
      rimeSchemaId: schema?.schemaId ?? "",
      rimeSchemaName: schema?.schemaName ?? "拼音",
      rimeOptions: rimeOptions,
      rimePreedit: rime.userInputKey,
      rimeFirstCandidate: firstCand?.text ?? "",
      rimeFirstCandidateComment: firstCand?.subtitle ?? ""
    )
    skinView.updateRuntimeContext(ctx)
  }

  private func pushKeyboardHistoryAndSwitch(_ rootView: CSkinKeyboardRootView, to target: String) {
    rootView.switchKeyboardType(target)
  }

  /// Synchronously drains `rimeContext.commitText` into `textDocumentProxy` and resets it to `""`,
  /// preventing out-of-order late insertion from `setupCombineRIMEInput`'s async Combine/asyncAfter pipeline
  /// when executing multi-step `.combine([...])` actions (e.g. `[space, { symbol: "1" }]`).
  private func drainPendingRimeCommitSynchronously() {
    guard let ctrl = controller else { return }
    let rime = ctrl.rimeContext
    var committed = rime.commitText
    guard !committed.isEmpty else { return }
    rime.resetCommitText()

    if ctrl.keyboardContext.keyboardType.isChineseNineGrid {
      committed = committed.replaceT9pinyin
    }
    if ctrl.keyboardContext.enableEmbeddedInputMode {
      ctrl.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
    }
    let prev = ctrl.textDocumentProxy.documentContextBeforeInput
    ctrl.textDocumentProxy.insertText(committed)
    noteOptimisticTextInserted()
    if settings.enableNextWordPrediction && !isSensitiveTextField(),
       let predictor = loadPredictorIfNeeded()
    {
      predictor.recordCommitAsync(
        previousContext: prev ?? "",
        committedWord: committed,
        isSensitiveField: false
      )
    }
  }

  private func switchToRimeSchema(_ schema: RimeSchema) {
    guard let ctrl = controller else { return }
    let ok = Rime.shared.setSchema(schema.schemaId)
    if ok {
      ctrl.rimeContext.setCurrentSchema(schema)
      ctrl.rimeContext.reset()
      syncKeyboardContextType(forCSkinPage: skinRootView?.activeKeyboardType ?? "pinyin")
      syncRuntimeContext()
    }
  }

  /// Synchronously flushes any pending RIME composition into `textDocumentProxy`
  /// (critical before executing `.symbol` or subsequent actions inside `.combine([...])`).
  private func flushPendingRimeCompositionSynchronously() {
    guard let ctrl = controller else { return }
    let rime = ctrl.rimeContext
    guard !rime.userInputKey.isEmpty else { return }

    if ctrl.keyboardContext.enableEmbeddedInputMode {
      ctrl.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
    }

    var textToCommit = ""
    if let first = rime.suggestions.first {
      textToCommit = first.text
    } else if let preview = rime.rimeContext?.commitTextPreview, !preview.isEmpty {
      textToCommit = preview
    } else {
      textToCommit = rime.userInputKey
    }

    if ctrl.keyboardContext.keyboardType.isChineseNineGrid {
      textToCommit = textToCommit.replaceT9pinyin
    }

    rime.resetCommitText()
    rime.reset()

    if !textToCommit.isEmpty {
      let prev = ctrl.textDocumentProxy.documentContextBeforeInput
      ctrl.textDocumentProxy.insertText(textToCommit)
      noteOptimisticTextInserted()
      if settings.enableNextWordPrediction && !isSensitiveTextField(),
         let predictor = loadPredictorIfNeeded()
      {
        predictor.recordCommitAsync(
          previousContext: prev ?? "",
          committedWord: textToCommit,
          isSensitiveField: false
        )
      }
    }
  }
}

// MARK: - CSkinKeyboardDelegate

extension SmartInputKeyboardCoordinator: CSkinKeyboardDelegate {
  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didPressKeyWithAction action: CSkinAction?
  ) {
    controller?.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didTriggerAction action: CSkinAction,
    sourceKey: String?
  ) {
    executeCSkinAction(action, on: rootView, sourceKey: sourceKey)
    syncRuntimeContext()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didTriggerRepeatAction action: CSkinAction,
    sourceKey: String?
  ) {
    controller?.keyboardFeedbackHandler.triggerFeedback(for: .repeatPress, on: .backspace)
    executeCSkinAction(action, on: rootView, sourceKey: sourceKey)
    syncRuntimeContext()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectCandidate item: CSkinCandidateItem
  ) {
    guard let ctrl = controller else { return }
    if item.isPrediction {
      let pred = PredictionCandidate(text: item.text, source: .corpus, score: 0)
      handleSelectPrediction(pred)
      return
    }
    ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
    ctrl.rimeContext.selectCandidate(index: item.index)
    syncRuntimeContext()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didInvokeCandidateContextAction action: CSkinAction,
    candidate: CSkinCandidateItem
  ) {
    switch action {
    case .shortcut(.copy):
      UIPasteboard.general.string = candidate.text
    case .sendKeys(let keys):
      guard let ctrl = controller else { return }
      if candidate.isPrediction, keys.lowercased().contains("delete") {
        let proxyContext = ctrl.textDocumentProxy.documentContextBeforeInput
        let effectiveContext = !directTypedBuffer.isEmpty ? directTypedBuffer : (proxyContext ?? "")
        try? loadPredictorIfNeeded()?.deletePredictionCandidate(
          candidateText: candidate.text,
          afterContext: effectiveContext
        )
        refreshPredictions(forContext: effectiveContext)
        return
      }
      // `iOS26-T9` sends `Shift+Delete` to forget a candidate; `t9.schema.yaml` binds `Control+Delete`
      // (and our bundled `t9.custom.yaml` also binds `Shift+Delete`), so try `keys` then fallback to `Control+Delete`.
      let prevCount = ctrl.rimeContext.suggestions.count
      ctrl.sendKeys(keys)
      if keys.lowercased() == "shift+delete" && ctrl.rimeContext.suggestions.count == prevCount {
        ctrl.sendKeys("Control+Delete")
      }
      syncRuntimeContext()
    default:
      executeCSkinAction(action, on: rootView, sourceKey: nil)
      syncRuntimeContext()
    }
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectT9PinyinSyllable syllable: String
  ) {
    guard let ctrl = controller else { return }
    ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .symbol(.init(char: syllable)))

    let rime = ctrl.rimeContext
    // Numeric candidate inserts directly
    if Int(syllable) != nil {
      ctrl.textDocumentProxy.insertText(syllable)
      rime.reset()
      noteOptimisticTextInserted()
      return
    }

    // Exact same syllable replacement logic as `ChineseNineGridKeyboard.swift`
    var startPos = 0
    var inputKeys = rime.getInputKeys()
    let inputKeysCount = inputKeys.utf8.count
    if let symbolT9Pinyin = pinyinToT9Mapping[syllable] {
      while !inputKeys.isEmpty {
        if inputKeys.hasPrefix(symbolT9Pinyin) {
          break
        }
        startPos += inputKeys.first?.utf8.count ?? 0
        inputKeys = String(inputKeys.dropFirst())
      }
    }
    if inputKeys.isEmpty, startPos == inputKeysCount, let selected = rime.selectCandidatePinyin {
      startPos = selected.1
    }
    _ = rime.tryHandleReplaceInputTexts(syllable, startPos: startPos, count: syllable.utf8.count)
    syncRuntimeContext()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectSymbol item: CSkinDataSourceItem
  ) {
    guard let ctrl = controller else { return }
    ctrl.keyboardFeedbackHandler.triggerFeedback(for: .press, on: .character(""))
    switch item {
    case .text(_, let value, _):
      flushDirectTypedBuffer()
      flushPendingRimeCompositionSynchronously()
      clearPredictions()
      ctrl.textDocumentProxy.insertText(value)
      noteOptimisticTextInserted()
    case .action(_, let action, _):
      executeCSkinAction(action, on: rootView, sourceKey: nil)
    }
    syncRuntimeContext()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didDragSpaceByCharacterOffset offset: Int
  ) {
    guard offset != 0, let ctrl = controller else { return }
    // Never call `adjustTextPosition` while active markedText / RIME composition is open;
    // doing so corrupts UITextDocumentProxy's caret on iOS 26/27 and freezes editing.
    if !ctrl.rimeContext.userInputKey.isEmpty {
      flushPendingRimeCompositionSynchronously()
      return
    }
    let proxy = ctrl.textDocumentProxy
    if offset < 0 {
      guard let before = proxy.documentContextBeforeInput, !before.isEmpty,
            let lastChar = before.last
      else { return }
      let utf16Step = max(1, lastChar.utf16.count)
      proxy.adjustTextPosition(byCharacterOffset: -utf16Step)
    } else {
      guard let after = proxy.documentContextAfterInput, !after.isEmpty,
            let firstChar = after.first
      else { return }
      let utf16Step = max(1, firstChar.utf16.count)
      proxy.adjustTextPosition(byCharacterOffset: utf16Step)
    }
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSwitchKeyboardType keyboardType: String
  ) {
    if keyboardType != currentCSkinKeyboardType {
      flushDirectTypedBuffer()
    }
    if !isReturningToPreviousKeyboard && keyboardType != currentCSkinKeyboardType {
      keyboardTypeHistory.append(currentCSkinKeyboardType)
      if keyboardTypeHistory.count > 12 {
        keyboardTypeHistory.removeFirst()
      }
    }
    currentCSkinKeyboardType = keyboardType
    if keyboardType != "alphabetic" {
      shiftCase = .lowercased
    }
    syncKeyboardContextType(forCSkinPage: keyboardType)
    syncRuntimeContext()
  }

  public func skinKeyboardDidRequestBuiltInEmojiPanel(_ rootView: CSkinKeyboardRootView) {
    presentEmojiPanel()
  }

  public func skinKeyboardDidRequestReturnPrimaryKeyboard(_ rootView: CSkinKeyboardRootView) {
    flushDirectTypedBuffer()
    keyboardTypeHistory.removeAll()
    currentCSkinKeyboardType = rootView.activeKeyboardType
    shiftCase = .lowercased
    syncKeyboardContextType(forCSkinPage: rootView.activeKeyboardType)
    syncRuntimeContext()
  }

  public func skinKeyboardDidRequestReturnLastKeyboard(_ rootView: CSkinKeyboardRootView) {
    flushDirectTypedBuffer()
    let target = keyboardTypeHistory.popLast() ?? "pinyin"
    isReturningToPreviousKeyboard = true
    rootView.switchKeyboardType(target)
    isReturningToPreviousKeyboard = false
    currentCSkinKeyboardType = rootView.activeKeyboardType
    syncKeyboardContextType(forCSkinPage: rootView.activeKeyboardType)
    syncRuntimeContext()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didRequestShortcut command: CSkinShortcutCommand
  ) {
    executeCSkinShortcut(command, on: rootView)
    syncRuntimeContext()
  }

  public func skinKeyboardDidDismissPredictions(_ rootView: CSkinKeyboardRootView) {
    clearPredictions()
  }

  public func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didChangePreferredHeight height: CGFloat
  ) {
    guard let hostView = controller?.view else { return }
    updateCSkinHeightConstraint(preferredHeight: height, in: hostView)
  }

  // MARK: - Private Action Executor

  private func executeCSkinAction(
    _ action: CSkinAction,
    on rootView: CSkinKeyboardRootView,
    sourceKey: String?
  ) {
    guard let ctrl = controller else { return }

    switch action {
    case .character(let ch):
      if rootView.activeKeyboardType == "alphabetic" || ctrl.rimeContext.asciiMode {
        let out = shiftCase.isUppercasedOrCapsLocked ? ch.uppercased() : ch
        ctrl.textDocumentProxy.insertText(out)
        noteOptimisticTextInserted()
        if shiftCase == .uppercased {
          shiftCase = .lowercased
        }
        appendDirectTypedText(out)
      } else {
        flushDirectTypedBuffer()
        clearPredictions()
        ctrl.insertText(ch)
      }

    case .symbol(let sym):
      flushDirectTypedBuffer()
      flushPendingRimeCompositionSynchronously()
      clearPredictions()
      let prev = ctrl.textDocumentProxy.documentContextBeforeInput
      ctrl.textDocumentProxy.insertText(sym)
      noteOptimisticTextInserted()
      if NextWordPredictor.isAllCJK(sym) {
        handlePostCommitPrediction(committedText: sym, previousContextBeforeCommit: prev)
      }

    case .combine(let steps):
      for step in steps {
        switch step {
        case .symbol, .phrase, .snippet, .enter, .tab, .keyboardType, .returnPrimaryKeyboard, .returnLastKeyboard:
          flushPendingRimeCompositionSynchronously()
        default:
          break
        }
        executeCSkinAction(step, on: rootView, sourceKey: sourceKey)
        // Drain any commit text produced by this step synchronously before executing subsequent steps
        // (prevents out-of-order insertion like "1." instead of ".1" on [space, { symbol: "1" }]).
        drainPendingRimeCommitSynchronously()
      }

    case .backspace:
      let wasIdle = ctrl.rimeContext.userInputKey.isEmpty
      let likelyEmpty = wasIdle && willDeleteBackwardEmptyProxy()
      if wasIdle {
        if !directTypedBuffer.isEmpty {
          directTypedBuffer.removeLast()
          if directTypedBuffer.count >= 2 {
            refreshPredictions(forContext: directTypedBuffer)
          } else {
            clearPredictions()
          }
        } else {
          clearPredictions()
        }
      }
      ctrl.deleteBackward()
      if wasIdle {
        noteOptimisticTextMayBeEmpty(likelyEmpty: likelyEmpty)
      } else if ctrl.rimeContext.userInputKey.isEmpty {
        // Preedit was just emptied by backspace; ensure markedText clear syncs promptly.
        noteOptimisticTextMayBeEmpty(likelyEmpty: false)
      }

    case .deleteForward:
      let likelyEmpty = willDeleteBackwardEmptyProxy()
      ctrl.adjustTextPosition(byCharacterOffset: 1)
      ctrl.textDocumentProxy.deleteBackward()
      noteOptimisticTextMayBeEmpty(likelyEmpty: likelyEmpty)

    case .space:
      if !ctrl.rimeContext.userInputKey.isEmpty {
        ctrl.rimeContext.selectCandidate(index: 0)
      } else {
        flushDirectTypedBuffer()
        clearPredictions()
        ctrl.textDocumentProxy.insertText(" ")
        noteOptimisticTextInserted()
      }

    case .enter:
      if !ctrl.rimeContext.userInputKey.isEmpty {
        let raw = ctrl.rimeContext.userInputKey
        if ctrl.keyboardContext.enableEmbeddedInputMode {
          ctrl.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        }
        ctrl.rimeContext.reset()
        ctrl.textDocumentProxy.insertText(raw)
        noteOptimisticTextInserted()
      } else {
        flushDirectTypedBuffer()
        clearPredictions()
        ctrl.textDocumentProxy.insertText("\n")
        noteOptimisticTextMayBeEmpty(likelyEmpty: false)
      }

    case .shift:
      let now = CFAbsoluteTimeGetCurrent()
      switch shiftCase {
      case .lowercased:
        shiftCase = .uppercased
      case .uppercased:
        shiftCase = (now - lastShiftTapTime < 0.35) ? .capsLocked : .lowercased
      case .capsLocked:
        shiftCase = .lowercased
      }
      lastShiftTapTime = now
      syncKeyboardContextType(forCSkinPage: rootView.activeKeyboardType)

    case .tab:
      flushDirectTypedBuffer()
      flushPendingRimeCompositionSynchronously()
      clearPredictions()
      ctrl.textDocumentProxy.insertText("\t")
      noteOptimisticTextInserted()

    case .nextKeyboard:
      ctrl.advanceToNextInputMode()

    case .dismissKeyboard:
      dismissActiveOverlay()
      ctrl.dismissKeyboard()

    case .moveCursorBackward:
      ctrl.adjustTextPosition(byCharacterOffset: -1)

    case .moveCursorForward:
      ctrl.adjustTextPosition(byCharacterOffset: 1)

    case .keyboardType(let targetType):
      pushKeyboardHistoryAndSwitch(rootView, to: targetType)

    case .returnPrimaryKeyboard:
      if rootView.activeKeyboardType != "pinyin" {
        rootView.switchKeyboardType("pinyin")
      }
      skinKeyboardDidRequestReturnPrimaryKeyboard(rootView)

    case .returnLastKeyboard:
      skinKeyboardDidRequestReturnLastKeyboard(rootView)

    case .shortcut(let cmd):
      executeCSkinShortcut(cmd, on: rootView)

    case .sendKeys(let keys):
      ctrl.sendKeys(keys)

    case .sendKeyEvent(let keys):
      ctrl.sendKeys(keys)

    case .rimeOption(let option):
      let current = Rime.shared.simplifiedChineseMode(key: option)
      Rime.shared.setSimplifiedChineseMode(key: option, value: !current)

    case .switchRimeSchema(let schemaId):
      if let target = ctrl.rimeContext.schemas.first(where: { $0.schemaId == schemaId }) {
        switchToRimeSchema(target)
      } else {
        _ = Rime.shared.setSchema(schemaId)
        ctrl.rimeContext.reset()
      }

    case .openURL(let urlString):
      ctrl.openUrl(URL(string: urlString))

    case .settings:
      ctrl.openUrl(URL(string: "\(HamsterConstants.appURL)/smartInput"))

    case .systemSettings:
      ctrl.openUrl(URL(string: HamsterConstants.addKeyboardPath))

    case .phrase(let text), .snippet(let text):
      flushDirectTypedBuffer()
      flushPendingRimeCompositionSynchronously()
      clearPredictions()
      ctrl.textDocumentProxy.insertText(text)
      noteOptimisticTextInserted()

    case .escape:
      directTypedBuffer = ""
      ctrl.rimeContext.reset()
      clearPredictions()

    case .none, .command, .control, .dictation, .function, .option,
         .symbolicKeyboardLockStateToggle, .emojiKeyboardLockStateToggle,
         .setSkinState, .toggleSkinState, .unknownShortcut, .floatKeyboardType,
         .adjacentKeyCorrection, .delay, .runScript, .runScriptSilently,
         .openScript, .ai, .userNotification, .switchInputMethod:
      break
    }
  }

  private func executeCSkinShortcut(
    _ command: CSkinShortcutCommand,
    on rootView: CSkinKeyboardRootView
  ) {
    guard let ctrl = controller else { return }
    switch command {
    case .simplifiedTraditionalSwitch:
      ctrl.switchTraditionalSimplifiedChinese()
    case .chineseEnglishSwitch:
      ctrl.switchEnglishChinese()
    case .rimeSwitcher:
      ctrl.rimeSwitcher()
    case .selectSecondary:
      ctrl.selectSecondaryCandidate()
    case .selectTertiary:
      ctrl.selectTertiaryCandidate()
    case .switchSchema:
      presentQuickMenu(mode: .schemaSwitcher)
    case .beginOfLine:
      ctrl.moveBeginOfSentence()
    case .endOfLine:
      ctrl.moveEndOfSentence()
    case .newLine, .enter:
      flushDirectTypedBuffer()
      flushPendingRimeCompositionSynchronously()
      clearPredictions()
      ctrl.textDocumentProxy.insertText("\n")
      noteOptimisticTextMayBeEmpty(likelyEmpty: false)
    case .clearPreedit:
      directTypedBuffer = ""
      ctrl.rimeContext.reset()
      clearPredictions()
    case .cut:
      ctrl.cutCommand()
    case .copy:
      ctrl.copyCommand()
    case .paste:
      clearPredictions()
      ctrl.pasteCommand()
    case .deleteText, .deleteTextBeforeCursor:
      if let before = ctrl.textDocumentProxy.documentContextBeforeInput, !before.isEmpty {
        ctrl.deleteBackward(times: before.count)
      }
    case .deleteTextAfterCursor:
      if let after = ctrl.textDocumentProxy.documentContextAfterInput, !after.isEmpty {
        ctrl.adjustTextPosition(byCharacterOffset: after.count)
        ctrl.deleteBackward(times: after.count)
      }
    case .undo:
      ctrl.undoManager?.undo()
    case .redo:
      ctrl.undoManager?.redo()
    case .showPhraseView, .showPhraseSearchView:
      presentCommonPhrasesPanel()
    case .showPasteboardView, .showPasteboardSearchView:
      presentClipboardHistoryPanel()
    case .showEmojiSearchView:
      presentEmojiPanel()
    case .candidateFilterPanelToggle, .candidatesBarStateToggle:
      rootView.toggleCandidateFilterPanel()
    case .rimeNextPage:
      ctrl.rimeContext.nextPage()
    case .toggleInlineMode, .toggleEmbeddedInputMode:
      rootView.inlineInputMode.toggle()
    case .keyboardMenu:
      presentQuickMenu(mode: .menu)
    case .clearSystemPasteboard:
      UIPasteboard.general.string = ""
    case .readSystemPasteboard:
      _ = clipboardMonitor.checkClipboardOnAppear()
    case .rimeDeploy:
      ctrl.openUrl(URL(string: "\(HamsterConstants.appURL)/rime"))
    case .rimeSync:
      ctrl.openUrl(URL(string: "\(HamsterConstants.appURL)/rime"))
    case .oneHandLeft, .oneHandRight, .selectText, .subCollectionPageUp,
         .subCollectionPageDown, .verticalCandidatesPageUp, .verticalCandidatesPageDown,
         .showAIChatView, .toggleScriptView, .toggleCommandView, .toggleSymbolBar,
         .rimePreviousPage, .keyboardPerformance, .toggleSplitState:
      break
    }
  }
}

private final class SmartInputNotificationTokenBox: @unchecked Sendable {
  private let lock = NSLock()
  private var token: NSObjectProtocol?

  func setToken(_ token: NSObjectProtocol) {
    lock.lock()
    self.token = token
    lock.unlock()
  }

  func invalidate() {
    lock.lock()
    let current = token
    token = nil
    lock.unlock()
    if let current {
      NotificationCenter.default.removeObserver(current)
    }
  }
}
