import Foundation
import HamsterKit
import HamsterPanelsCore
import HamsterPredictionCore
import HamsterSkinEngineCore
import HamsterSkinEngineUI
import UIKit
import XCTest
@testable import HamsterKeyboardKit

@MainActor
final class SmartInputSnapshotTests: XCTestCase {
  private static let iPhoneProMaxWidth: CGFloat = 440

  private var hostWindow: UIWindow!
  private var screenshotDirURL: URL!

  override func setUp() async throws {
    try await super.setUp()

    let fm = FileManager.default
    if let envDir = ProcessInfo.processInfo.environment["SMARTINPUT_SCREENSHOT_DIR"], !envDir.isEmpty {
      screenshotDirURL = URL(fileURLWithPath: envDir, isDirectory: true)
    } else {
      screenshotDirURL = fm.temporaryDirectory.appendingPathComponent("smart-input-screenshots", isDirectory: true)
    }
    try? fm.createDirectory(at: screenshotDirURL, withIntermediateDirectories: true)

    if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
      let win = UIWindow(windowScene: scene)
      win.frame = CGRect(x: 0, y: 0, width: Self.iPhoneProMaxWidth, height: 956)
      let vc = UIViewController()
      vc.view.backgroundColor = .clear
      win.rootViewController = vc
      win.makeKeyAndVisible()
      hostWindow = win
    } else {
      let win = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.iPhoneProMaxWidth, height: 956))
      let vc = UIViewController()
      vc.view.backgroundColor = .clear
      win.rootViewController = vc
      win.makeKeyAndVisible()
      hostWindow = win
    }
  }

  override func tearDown() async throws {
    hostWindow?.rootViewController?.view.subviews.forEach { $0.removeFromSuperview() }
    hostWindow = nil
    try await super.tearDown()
  }

  // MARK: - Test 1: Upgrade Migration + .appex Bundle Resource + Light Idle iOS26-T9

  func test01_IOS26T9UpgradeMigrationAppexBundleAndLightIdle() throws {
    // 1. Verify bundled archive exists in BOTH Hamster.app/SmartInput/Skins/ and HamsterKeyboard.appex/
    let hostArchive = FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin")
    XCTAssertNotNil(hostArchive, "iOS26-T9.cskin must exist in Hamster.app/SmartInput/Skins/")

    let appexSkinURL = Bundle.main.bundleURL
      .appendingPathComponent("PlugIns/HamsterKeyboard.appex/iOS26-T9.cskin")
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: appexSkinURL.path),
      "iOS26-T9.cskin must also be bundled directly inside HamsterKeyboard.appex for zero-Full-Access reliability"
    )

    let appexUnpackedConfigURL = Bundle.main.bundleURL
      .appendingPathComponent("PlugIns/HamsterKeyboard.appex/BundledSkins/iOS原生九键/config.yaml")
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: appexUnpackedConfigURL.path),
      "Unpacked BundledSkins/iOS原生九键/config.yaml must exist inside HamsterKeyboard.appex for zero-IO read-only loading"
    )

    // 2. Verify CSkinManager.loadOrInstallSkin recovers when primary storage is read-only
    let tempBase = FileManager.default.temporaryDirectory
      .appendingPathComponent("cskin-readonly-test-\(UUID().uuidString)", isDirectory: true)
    let readOnlyPrimary = tempBase.appendingPathComponent("readonly_primary", isDirectory: true)
    let writableFallback = tempBase.appendingPathComponent("writable_fallback", isDirectory: true)
    try FileManager.default.createDirectory(at: readOnlyPrimary, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyPrimary.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyPrimary.path)
      try? FileManager.default.removeItem(at: tempBase)
    }

    let manager = CSkinManager(storageDirectoryURL: readOnlyPrimary)
    let fallbackPkg = try manager.loadOrInstallSkin(
      named: "iOS26-T9",
      bundledArchiveURL: appexSkinURL,
      fallbackStorageDirectoryURL: writableFallback
    )
    XCTAssertEqual(fallbackPkg.metadata.folderName, "iOS原生九键")

    // 3. Simulate upgrade from v3.0.5/v3.0.6 where `smartinput.enableCSkinEngine = false` was persisted
    let suiteName = "smartinput.snapshot.upgrade.\(UUID().uuidString)"
    let testUD = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { testUD.removePersistentDomain(forName: suiteName) }

    let store = SmartInputSettingsStore(userDefaults: testUD)
    store.save(SmartInputSettings(enableCSkinEngine: false, selectedSkinName: "iOS26-T9"))
    XCTAssertFalse(store.load().enableCSkinEngine, "Precondition: simulated legacy persisted false")

    UserDefaults.standard.removeObject(forKey: "smartinput.migration.ios26T9DefaultV3")
    UserDefaults.standard.removeObject(forKey: "smartinput.local.enableCSkinEngine")

    let controller = KeyboardInputViewController()
    let coordinator = SmartInputKeyboardCoordinator(controller: controller, settingsStore: store)
    XCTAssertTrue(coordinator.effectiveEnableCSkinEngine, "One-time upgrade migration must enable iOS26-T9 by default")
    XCTAssertEqual(coordinator.settings.selectedSkinName, "iOS26-T9")

    let hostView = UIView(frame: CGRect(x: 0, y: 0, width: Self.iPhoneProMaxWidth, height: 320))
    let mounted = coordinator.setupKeyboardIfCSkinEnabled(in: hostView)
    XCTAssertTrue(mounted, "CSkinKeyboardRootView must mount via SmartInputKeyboardCoordinator")

    let skinView = try XCTUnwrap(coordinator.activeSkinRootView)
    XCTAssertFalse(skinView.isHidden)
    XCTAssertTrue(skinView.superview === hostView)
    XCTAssertTrue(coordinator.lastSkinLoadDiagnostic?.hasPrefix("ok:") == true, "Expected ok diagnostic, got \(coordinator.lastSkinLoadDiagnostic ?? "nil")")

    let renderedSize = layoutAndPump(view: hostView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)
    XCTAssertGreaterThan(skinView.frame.height, 250, "iOS26-T9 keyboard height should exceed 250pt, got \(skinView.frame.height)")
    XCTAssertGreaterThan(renderedSize.height, 250)

    // 4. Verify key 1 shows iOS26-T9 punctuation (NOT legacy `@/.`) and left column shows 123 / #@¥ / ABC
    let t9Key1 = try XCTUnwrap(skinView.buttonView(named: "t9Key1"))
    let key1Joined = t9Key1.visibleTexts.joined(separator: " ")
    XCTAssertTrue(key1Joined.contains("，") || key1Joined.contains("。"), "t9Key1 must show iOS26 punctuation, got: \(t9Key1.visibleTexts)")
    XCTAssertFalse(key1Joined.contains("@/."), "t9Key1 must NOT be legacy @/.")

    let key123 = try XCTUnwrap(skinView.buttonView(named: "key123"))
    let keySym = try XCTUnwrap(skinView.buttonView(named: "keySymbolic"))
    let keyABC = try XCTUnwrap(skinView.buttonView(named: "keyABC"))
    XCTAssertTrue(key123.visibleTexts.joined().contains("123"), "Left column top key must be 123, got \(key123.visibleTexts)")
    XCTAssertTrue(keySym.visibleTexts.joined().contains("#"), "Left column mid key must be #@¥, got \(keySym.visibleTexts)")
    XCTAssertTrue(keyABC.visibleTexts.joined().contains("ABC"), "Left column bottom key must be ABC, got \(keyABC.visibleTexts)")

    renderLiquidGlassSnapshot(
      keyboardView: hostView,
      keyboardHeight: skinView.preferredTotalHeight,
      dark: false,
      caption: "iOS26-T9 Light Idle (440pt)",
      fileName: "01_ios26_t9_light_idle.png"
    )
  }

  // MARK: - Test 2: Dark Mode Idle iOS26-T9

  func test02_IOS26T9DarkModeIdle() throws {
    let pkg = try loadBundledIOS26T9Package()
    let skinView = CSkinKeyboardRootView(frame: .zero)
    XCTAssertTrue(skinView.load(skin: pkg, keyboardType: "pinyin", appearance: .dark, device: .phone, orientation: .portrait))
    skinView.inlineInputMode = true

    _ = layoutAndPump(view: skinView, dark: true, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)
    XCTAssertEqual(skinView.appearance, .dark)
    XCTAssertGreaterThan(skinView.frame.height, 250)
    XCTAssertFalse((skinView.buttonView(named: "t9Key1")?.visibleTexts ?? []).isEmpty)

    renderLiquidGlassSnapshot(
      keyboardView: skinView,
      keyboardHeight: skinView.preferredTotalHeight,
      dark: true,
      caption: "iOS26-T9 Dark Idle (440pt)",
      fileName: "02_ios26_t9_dark_idle.png"
    )
  }

  // MARK: - Test 3: Typing `z` + Horizontal `w x y z` Strip + Preedit Padding + Candidate Font Scaling

  func test03_IOS26T9TypingZPreeditPaddingAndCandidateFontScaling() throws {
    let pkg = try loadBundledIOS26T9Package()
    let skinView = CSkinKeyboardRootView(frame: .zero)
    skinView.inlineInputMode = false
    skinView.hideFirstCandidate = false
    XCTAssertTrue(skinView.load(skin: pkg, keyboardType: "pinyin", appearance: .light, device: .phone, orientation: .portrait))

    let candidates = Self.sampleZCandidates()
    skinView.updateCandidates(candidates, t9PinyinSyllables: ["w", "x", "y", "z"], preeditText: "z", isComposing: true)
    skinView.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: true, returnKeyTypeRawValue: UIReturnKeyType.send.rawValue))

    _ = layoutAndPump(view: skinView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)

    let candBar = try XCTUnwrap(skinView.activeCandidateBarView)
    let baseFontSize = candBar.effectiveCandidateFontPointSize

    // Enlarge candidate font & preedit font as user does in settings
    skinView.candidateFontSizeOverride = 28
    skinView.preeditFontSizeOverride = 18
    _ = layoutAndPump(view: skinView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)

    let enlargedFontSize = candBar.effectiveCandidateFontPointSize
    XCTAssertGreaterThan(enlargedFontSize, baseFontSize + 4.0, "Enlarging candidateFontSizeOverride must scale rendered candidate font (\(baseFontSize) -> \(enlargedFontSize))")

    let preeditView = skinView.preeditBarView
    XCTAssertGreaterThanOrEqual(preeditView.currentFontPointSize, 15.0, "Preedit font size must be >= 15pt, got \(preeditView.currentFontPointSize)")
    XCTAssertGreaterThanOrEqual(preeditView.preeditLabelFrame.minX, 12.0, "Preedit 'z' must have >= 12pt left padding, got \(preeditView.preeditLabelFrame.minX)")

    let t9Strip = try XCTUnwrap(skinView.activeT9PinyinStripView)
    XCTAssertFalse(t9Strip.isHidden)
    XCTAssertGreaterThan(t9Strip.frame.height, 20)

    renderLiquidGlassSnapshot(
      keyboardView: skinView,
      keyboardHeight: skinView.preferredTotalHeight,
      dark: false,
      caption: "iOS26-T9 Typing 'z' (Font 28pt, Preedit 18pt)",
      fileName: "03_ios26_t9_typing_z_candidates.png"
    )
  }

  // MARK: - Test 4: Height Offsets (+0, +16, +24, +32pt) Alignment in iOS26-T9

  func test04_IOS26T9HeightScalingAlignment() throws {
    let pkg = try loadBundledIOS26T9Package()
    let skinView = CSkinKeyboardRootView(frame: .zero)
    skinView.inlineInputMode = true
    XCTAssertTrue(skinView.load(skin: pkg, keyboardType: "pinyin", appearance: .light, device: .phone, orientation: .portrait))

    for offset in [0.0, 16.0, 24.0, 32.0] {
      skinView.heightConfig = KeyboardHeightConfig(portraitOffset: offset, landscapeOffset: 0)
      _ = layoutAndPump(view: skinView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)

      let k1 = try XCTUnwrap(skinView.buttonView(named: "t9Key1"))
      let k2 = try XCTUnwrap(skinView.buttonView(named: "t9Key2"))
      let k3 = try XCTUnwrap(skinView.buttonView(named: "t9Key3"))
      let k4 = try XCTUnwrap(skinView.buttonView(named: "t9Key4"))
      let k5 = try XCTUnwrap(skinView.buttonView(named: "t9Key5"))
      let k6 = try XCTUnwrap(skinView.buttonView(named: "t9Key6"))
      let k7 = try XCTUnwrap(skinView.buttonView(named: "t9Key7"))
      let k8 = try XCTUnwrap(skinView.buttonView(named: "t9Key8"))
      let k9 = try XCTUnwrap(skinView.buttonView(named: "t9Key9"))

      XCTAssertLessThan(abs(k1.frame.minY - k2.frame.minY), 1.0, "CSkin offset +\(offset): key1/key2 minY mismatch")
      XCTAssertLessThan(abs(k1.frame.height - k2.frame.height), 1.0, "CSkin offset +\(offset): key1/key2 height mismatch")
      XCTAssertLessThan(abs(k2.frame.minY - k3.frame.minY), 1.0, "CSkin offset +\(offset): key2/key3 minY mismatch")
      XCTAssertLessThan(abs(k2.frame.height - k3.frame.height), 1.0, "CSkin offset +\(offset): key2/key3 height mismatch")
      XCTAssertLessThan(abs(k4.frame.minY - k5.frame.minY), 1.0, "CSkin offset +\(offset): key4/key5 minY mismatch")
      XCTAssertLessThan(abs(k5.frame.height - k6.frame.height), 1.0, "CSkin offset +\(offset): key5/key6 height mismatch")
      XCTAssertLessThan(abs(k7.frame.minY - k8.frame.minY), 1.0, "CSkin offset +\(offset): key7/key8 minY mismatch")
      XCTAssertLessThan(abs(k8.frame.height - k9.frame.height), 1.0, "CSkin offset +\(offset): key8/key9 height mismatch")
      XCTAssertLessThan(abs(k1.frame.height - k4.frame.height), 1.0, "CSkin offset +\(offset): row0/row1 height mismatch")

      if offset == 24.0 {
        renderLiquidGlassSnapshot(
          keyboardView: skinView,
          keyboardHeight: skinView.preferredTotalHeight,
          dark: false,
          caption: "iOS26-T9 Height +24pt (All Keys Aligned)",
          fileName: "04_ios26_t9_height_plus24pt.png"
        )
      }
    }
  }

  // MARK: - Test 5: Real Offline Next-Word Prediction After "我想"

  func test05_IOS26T9OfflinePredictionAfterWoXiang() throws {
    let dbURL = try XCTUnwrap(
      FileManager.smartInputBundledResourceURL(subpath: "Prediction/predict.sqlite"),
      "Bundled predict.sqlite must exist in Hamster.app/SmartInput/Prediction/"
    )
    let predictor = try NextWordPredictor(bundledDatabaseURL: dbURL, userDatabaseURL: nil)
    defer { predictor.close() }

    let predictions = predictor.predict(afterContext: "我想", limit: 8)
    XCTAssertGreaterThanOrEqual(predictions.count, 4, "Expected offline predictions for '我想', got \(predictions.map(\.text))")

    let pkg = try loadBundledIOS26T9Package()
    let skinView = CSkinKeyboardRootView(frame: .zero)
    skinView.inlineInputMode = true
    XCTAssertTrue(skinView.load(skin: pkg, keyboardType: "pinyin", appearance: .light, device: .phone, orientation: .portrait))

    let items = predictions.enumerated().map { idx, cand in
      CSkinCandidateItem(index: idx, text: cand.text, comment: nil, label: "", isPreferred: false, isPrediction: true)
    }
    skinView.updateCandidates(items, t9PinyinSyllables: [], preeditText: "", isComposing: false)
    skinView.updateRuntimeContext(CSkinRuntimeContext(isPreediting: false, hasText: true, returnKeyTypeRawValue: UIReturnKeyType.send.rawValue))

    _ = layoutAndPump(view: skinView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)
    let candBar = try XCTUnwrap(skinView.activeCandidateBarView)
    XCTAssertFalse(candBar.isHidden)

    renderLiquidGlassSnapshot(
      keyboardView: skinView,
      keyboardHeight: skinView.preferredTotalHeight,
      dark: false,
      caption: "iOS26-T9 Prediction after '我想': \(predictions.prefix(5).map(\.text).joined(separator: " "))",
      fileName: "05_ios26_t9_prediction_woxiang.png"
    )
  }

  // MARK: - Test 6: Legacy Hamster T9 (+24pt Height Alignment, Preedit 'z' Size/Padding, Enlarged Candidate Font)

  func test06_LegacyHamsterT9HeightAlignmentPreeditZAndCandidateFont() throws {
    let controller = KeyboardInputViewController()
    let context = controller.keyboardContext
    context.setKeyboardType(.chineseNineGrid)
    context.hamsterConfiguration = HamsterConfiguration(
      general: GeneralConfiguration(),
      toolbar: KeyboardToolbarConfiguration(
        enableToolbar: true,
        heightOfToolbar: 58,
        displayAppIconButton: false,
        displayKeyboardDismissButton: false,
        heightOfCodingArea: 22,
        codingAreaFontSize: 15,
        candidateLabelFontSize: 12,
        candidateWordFontSize: 18,
        candidateCommentFontSize: 12,
        displayIndexOfCandidateWord: false,
        displayCommentOfCandidateWord: false,
        swipePaging: true
      ),
      keyboard: KeyboardConfiguration(
        enableEmbeddedInputMode: false,
        symbolsOfChineseNineGridKeyboard: [], // Intentionally empty to prove fallback populates all 22 symbols!
        enableColorSchema: false
      ),
      rime: RimeConfiguration(),
      swipe: KeyboardSwipeConfiguration(),
      keyboards: nil
    )

    XCTAssertGreaterThanOrEqual(
      context.symbolsOfChineseNineGridKeyboard.count,
      20,
      "Empty configured symbolsOfChineseNineGridKeyboard must fall back to full default Chinese symbol list"
    )

    let appearance = controller.keyboardAppearance
    let baseCandidateFont = appearance.candidateBarStyle.candidateTextFont.pointSize

    // Raise candidate font size to 26pt in configuration and confirm appearance reflects it immediately
    context.hamsterConfiguration?.toolbar?.candidateWordFontSize = 26
    let enlargedStyle = appearance.candidateBarStyle
    XCTAssertGreaterThan(
      enlargedStyle.candidateTextFont.pointSize,
      baseCandidateFont + 5.0,
      "Raising candidateWordFontSize must produce strictly larger UIFont (\(baseCandidateFont) -> \(enlargedStyle.candidateTextFont.pointSize))"
    )
    XCTAssertGreaterThanOrEqual(
      enlargedStyle.phoneticTextFont.pointSize,
      15.0,
      "Legacy preedit phoneticTextFont must be >= 15pt, got \(enlargedStyle.phoneticTextFont.pointSize)"
    )

    let rimeContext = controller.rimeContext
    let rootView = KeyboardRootView(
      keyboardLayoutProvider: controller.keyboardLayoutProvider,
      appearance: appearance,
      actionHandler: controller.keyboardActionHandler,
      keyboardContext: context,
      calloutContext: controller.calloutContext,
      rimeContext: rimeContext,
      smartInputCoordinator: nil
    )

    // Inject typing `z` and candidates
    rimeContext.suggestions = Self.sampleLegacyZCandidates()
    rimeContext.userInputKey = "z"

    let layoutConfig = KeyboardLayoutConfiguration.standard(for: context)
    let baseTotal = layoutConfig.rowHeight * 4 + context.heightOfToolbar

    // Verify zero key `1` misalignment across +0, +16, +24, +32pt!
    for offset in [0.0, 16.0, 24.0, 32.0] {
      let targetHeight = baseTotal + CGFloat(offset)
      _ = layoutAndPump(view: rootView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: targetHeight)

      let t9View = try XCTUnwrap(findFirstSubview(ofType: ChineseNineGridKeyboard.self, in: rootView))
      let buttons = t9View.subviews.compactMap { $0 as? KeyboardButton }
      let key1 = try XCTUnwrap(buttons.first(where: { $0.row == 0 && $0.column == 0 }))
      let key2 = try XCTUnwrap(buttons.first(where: { $0.row == 0 && $0.column == 1 }))
      let key3 = try XCTUnwrap(buttons.first(where: { $0.row == 0 && $0.column == 2 }))
      let key4 = try XCTUnwrap(buttons.first(where: { $0.row == 1 && $0.column == 0 }))

      XCTAssertLessThan(abs(key1.frame.minY - key2.frame.minY), 1.0, "Legacy T9 offset +\(offset): key1/key2 minY mismatch")
      XCTAssertLessThan(abs(key1.frame.height - key2.frame.height), 1.0, "Legacy T9 offset +\(offset): key1/key2 height mismatch (\(key1.frame.height) vs \(key2.frame.height))")
      XCTAssertLessThan(abs(key2.frame.height - key3.frame.height), 1.0, "Legacy T9 offset +\(offset): key2/key3 height mismatch")
      XCTAssertLessThan(abs(key1.frame.height - key4.frame.height), 1.0, "Legacy T9 offset +\(offset): row0/row1 height mismatch (\(key1.frame.height) vs \(key4.frame.height))")

      if offset == 24.0 {
        let candidateBar = try XCTUnwrap(findFirstSubview(ofType: CandidateBarView.self, in: rootView))
        XCTAssertGreaterThanOrEqual(candidateBar.phoneticLabel.frame.minX, 12.0, "Legacy preedit 'z' must have >= 12pt left padding, got \(candidateBar.phoneticLabel.frame.minX)")
        XCTAssertGreaterThanOrEqual(candidateBar.phoneticLabel.font.pointSize, 15.0, "Legacy preedit 'z' font must be >= 15pt, got \(candidateBar.phoneticLabel.font.pointSize)")
        XCTAssertEqual(candidateBar.currentStyle.candidateTextFont.pointSize, 26.0, accuracy: 0.5)

        renderLiquidGlassSnapshot(
          keyboardView: rootView,
          keyboardHeight: targetHeight,
          dark: false,
          caption: "Legacy Hamster T9 +24pt, 'z' padded & 26pt candidates",
          fileName: "06_legacy_t9_height_plus24pt_and_z.png"
        )
      }
    }
  }

  // MARK: - Helpers

  private func loadBundledIOS26T9Package() throws -> CSkinPackage {
    let archiveURL = try XCTUnwrap(FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin"))
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("cskin-snapshot-cache", isDirectory: true)
    let manager = CSkinManager(storageDirectoryURL: tempDir)
    return try manager.loadOrInstallSkin(named: "iOS26-T9", bundledArchiveURL: archiveURL)
  }

  @discardableResult
  private func layoutAndPump(view: UIView, dark: Bool, targetWidth: CGFloat, targetHeight: CGFloat) -> CGSize {
    let rootVC = hostWindow.rootViewController!
    rootVC.overrideUserInterfaceStyle = dark ? .dark : .light
    hostWindow.overrideUserInterfaceStyle = dark ? .dark : .light
    if view.superview !== rootVC.view {
      rootVC.view.subviews.forEach { $0.removeFromSuperview() }
      view.translatesAutoresizingMaskIntoConstraints = true
      rootVC.view.addSubview(view)
    }
    view.overrideUserInterfaceStyle = dark ? .dark : .light
    view.frame = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
    view.setNeedsLayout()
    view.layoutIfNeeded()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    view.setNeedsLayout()
    view.layoutIfNeeded()
    return view.bounds.size
  }

  private func renderLiquidGlassSnapshot(
    keyboardView: UIView,
    keyboardHeight: CGFloat,
    dark: Bool,
    caption: String,
    fileName: String
  ) {
    let width = Self.iPhoneProMaxWidth
    let topChatHeight: CGFloat = 78
    let bottomSafeInset: CGFloat = 24
    let totalHeight = topChatHeight + keyboardHeight + bottomSafeInset

    let stage = UIView(frame: CGRect(x: 0, y: 0, width: width, height: totalHeight))
    stage.overrideUserInterfaceStyle = dark ? .dark : .light
    stage.backgroundColor = dark
      ? UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1)
      : UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1)

    // Simulated iOS 26 chat bar above keyboard
    let inputPill = UIView(frame: CGRect(x: 16, y: 18, width: width - 32, height: 42))
    inputPill.backgroundColor = dark ? UIColor(white: 0.16, alpha: 1) : .white
    inputPill.layer.cornerRadius = 21
    inputPill.layer.borderWidth = 0.5
    inputPill.layer.borderColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(0.1).cgColor
    let captionLabel = UILabel(frame: inputPill.bounds.insetBy(dx: 16, dy: 0))
    captionLabel.text = caption
    captionLabel.font = .systemFont(ofSize: 13, weight: .medium)
    captionLabel.textColor = dark ? UIColor(white: 0.8, alpha: 1) : UIColor(white: 0.3, alpha: 1)
    inputPill.addSubview(captionLabel)
    stage.addSubview(inputPill)

    // Simulated iOS 26 rounded Liquid Glass keyboard platter behind the transparent keyboard view
    let platterFrame = CGRect(x: 0, y: topChatHeight, width: width, height: keyboardHeight + bottomSafeInset)
    let platter = UIView(frame: platterFrame)
    platter.backgroundColor = dark
      ? UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 0.92)
      : UIColor(red: 0.85, green: 0.87, blue: 0.90, alpha: 0.92)
    platter.layer.cornerRadius = 28
    platter.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    platter.layer.cornerCurve = .continuous
    platter.layer.borderWidth = 0.5
    platter.layer.borderColor = (dark ? UIColor.white : UIColor.white).withAlphaComponent(dark ? 0.14 : 0.65).cgColor
    stage.addSubview(platter)

    keyboardView.removeFromSuperview()
    keyboardView.translatesAutoresizingMaskIntoConstraints = true
    keyboardView.frame = CGRect(x: 0, y: topChatHeight, width: width, height: keyboardHeight)
    stage.addSubview(keyboardView)

    let rootVC = hostWindow.rootViewController!
    rootVC.overrideUserInterfaceStyle = dark ? .dark : .light
    rootVC.view.subviews.forEach { $0.removeFromSuperview() }
    rootVC.view.addSubview(stage)
    stage.setNeedsLayout()
    stage.layoutIfNeeded()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.10))
    keyboardView.setNeedsLayout()
    keyboardView.layoutIfNeeded()

    let format = UIGraphicsImageRendererFormat()
    format.scale = 3.0
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: stage.bounds.size, format: format)
    let image = renderer.image { ctx in
      if !stage.drawHierarchy(in: stage.bounds, afterScreenUpdates: true) {
        stage.layer.render(in: ctx.cgContext)
      }
    }

    if let pngData = image.pngData() {
      let fileURL = screenshotDirURL.appendingPathComponent(fileName)
      try? pngData.write(to: fileURL, options: .atomic)
      XCTAssertGreaterThan(pngData.count, 10_000, "Rendered screenshot \(fileName) unexpectedly small (\(pngData.count) bytes)")
    } else {
      XCTFail("Failed to encode PNG for \(fileName)")
    }

    let attachment = XCTAttachment(image: image)
    attachment.name = fileName
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  // MARK: - Test 7: Inline Typing 'ni h' (Top Horizontal Pinyin Strip, Zero Extra Preedit Gap)

  func test07_IOS26T9InlineTypingNiHMatchesNativeImage2() throws {
    let pkg = try loadBundledIOS26T9Package()
    let skinView = CSkinKeyboardRootView(frame: CGRect(x: 0, y: 0, width: Self.iPhoneProMaxWidth, height: 304))
    skinView.inlineInputMode = true
    skinView.hideFirstCandidate = false
    skinView.showCandidateComments = false

    XCTAssertTrue(
      skinView.load(skin: pkg, keyboardType: "pinyin", appearance: .light, device: .phone, orientation: .portrait)
    )
    skinView.updateRuntimeContext(
      CSkinRuntimeContext(
        isPreediting: true,
        keyboardCase: .lowercased,
        hasText: true,
        enablesReturnKeyAutomatically: false,
        returnKeyTypeRawValue: UIReturnKeyType.send.rawValue,
        rimeSchemaId: "t9",
        rimeSchemaName: "中文九键",
        rimePreedit: "ni h",
        rimeFirstCandidate: "你好"
      )
    )
    let words = ["你好", "你会", "你还", "你和", "你很", "你个", "你们"]
    let items = words.enumerated().map { idx, w in
      CSkinCandidateItem(index: idx, text: w, comment: nil, label: "\(idx + 1)", isPreferred: idx == 0, isPrediction: false)
    }
    skinView.updateCandidates(items, t9PinyinSyllables: ["ni", "mi", "n", "m"], preeditText: "ni h", isComposing: true)

    _ = layoutAndPump(view: skinView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)
    XCTAssertEqual(skinView.preeditBarView.frame.height, 0, accuracy: 0.5, "Inline mode must not add extra blank preedit row above top pinyin strip")
    let pinyinStrip = try XCTUnwrap(skinView.activeT9PinyinStripView)
    XCTAssertFalse(pinyinStrip.isHidden)
    XCTAssertLessThan(pinyinStrip.frame.minY, 4.0, "Top horizontal pinyin strip (ni mi n m) must sit directly at the top of the keyboard")

    renderLiquidGlassSnapshot(
      keyboardView: skinView,
      keyboardHeight: skinView.preferredTotalHeight,
      dark: false,
      caption: "ni h (iPhone 17 Pro Max · iOS 26 SDK)",
      fileName: "07_ios26_t9_inline_ni_h_native_match.png"
    )
  }

  // MARK: - Test 8: English 26-key Return & Top-Right Pinyin Pill + Official Edge Insets

  func test08_IOS26T9AlphabeticReturnAndPinyinButtonsAndEdgeMargin() throws {
    let pkg = try loadBundledIOS26T9Package()
    let skinView = CSkinKeyboardRootView(frame: .zero)
    skinView.inlineInputMode = true
    XCTAssertTrue(skinView.load(skin: pkg, keyboardType: "alphabetic", appearance: .light, device: .phone, orientation: .portrait))
    skinView.updateRuntimeContext(CSkinRuntimeContext(isPreediting: false, hasText: false, returnKeyTypeRawValue: UIReturnKeyType.send.rawValue))

    _ = layoutAndPump(view: skinView, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: skinView.preferredTotalHeight)

    let returnBtn = try XCTUnwrap(skinView.buttonView(named: "returnToChineseBtn"))
    XCTAssertTrue(returnBtn.visibleTexts.joined().contains("返回"), "Bottom-left return button must show 返回")
    let pinyinPill = try XCTUnwrap(skinView.buttonView(named: "toolbarPinyinPillBtn"))
    XCTAssertTrue(pinyinPill.visibleTexts.joined().contains("拼音"), "Top-right pill button must show 拼音")
    let qBtn = try XCTUnwrap(skinView.buttonView(named: "qButton"))
    XCTAssertGreaterThanOrEqual(qBtn.frame.minX, 5.0, "Outer keys must have >= 5pt margin from glass border, got \(qBtn.frame.minX)")

    renderLiquidGlassSnapshot(
      keyboardView: skinView,
      keyboardHeight: skinView.preferredTotalHeight,
      dark: false,
      caption: "iOS26-T9 English: 返回 + 拼音 + Official Edge Margin",
      fileName: "08_ios26_t9_alphabetic_with_return_and_pinyin.png"
    )
  }

  // MARK: - Test 9: Quick Menu Overlay (Zero Bleed-Through) + T9 5-Letter Syllable (`chong`)

  func test09_IOS26T9QuickMenuOverlayHidesKeyboardAndChongSyllable() throws {
    // 1. Verify T9 prefix lookup finds 5-6 letter syllables without stopping at intermediate non-words (`2466`)
    for (digits, expected) in [("24664", "chong"), ("94664", "zhong"), ("248264", "chuang")] {
      var found: [String] = []
      for count in 1 ... min(6, digits.count) {
        let sub = String(digits.prefix(count))
        if let list = t9ToPinyinMapping[sub] {
          found.append(contentsOf: list)
        }
      }
      XCTAssertTrue(found.contains(expected), "T9 digits \(digits) must include '\(expected)', got \(found)")
    }

    // 2. Verify presenting SmartInputQuickMenuView hides CSkinKeyboardRootView cleanly (zero bleed-through)
    let controller = KeyboardInputViewController()
    controller.view.frame = CGRect(x: 0, y: 0, width: Self.iPhoneProMaxWidth, height: 304)
    let coordinator = controller.smartInputCoordinator
    XCTAssertTrue(coordinator.setupKeyboardIfCSkinEnabled(in: controller.view))
    let skinView = try XCTUnwrap(coordinator.activeSkinRootView)
    XCTAssertFalse(skinView.isHidden)

    // The idle icon was retired. Swipe up on 选拼音, then tap 工具.
    coordinator.skinKeyboard(skinView, didRequestShortcut: .switchSchema)
    let switcher = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? SmartInputQuickMenuView }.first)
    let tools = try XCTUnwrap(switcher.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIButton }
      .first { $0.accessibilityIdentifier == "smartinput.schema.tools" })
    tools.sendActions(for: .touchUpInside)
    XCTAssertNil(switcher.superview)
    XCTAssertTrue(skinView.isHidden, "CSkinKeyboardRootView must be hidden while SmartInputQuickMenuView overlay is active")

    let overlayMenu = try XCTUnwrap(controller.view.subviews.last(where: { $0 !== skinView && !$0.isHidden }))
    _ = layoutAndPump(view: overlayMenu, dark: false, targetWidth: Self.iPhoneProMaxWidth, targetHeight: 304)
    renderLiquidGlassSnapshot(
      keyboardView: overlayMenu,
      keyboardHeight: 304,
      dark: false,
      caption: "SmartInput Quick Menu (Zero Keyboard Bleed-Through)",
      fileName: "09_ios26_t9_quick_menu_clean_overlay.png"
    )

    coordinator.dismissActiveOverlay()
    XCTAssertFalse(skinView.isHidden, "CSkinKeyboardRootView must be restored after dismissing overlay")
  }

  func test10_HostInsetsDoNotShrinkKeyboardOrHideSyllables() throws {
    let controller = KeyboardInputViewController()
    let host = try XCTUnwrap(controller.view)
    let outer = UIView(frame: CGRect(x: 0, y: 120, width: 390, height: 360))
    hostWindow.rootViewController?.view.addSubview(outer)
    outer.addSubview(host)
    host.frame = CGRect(x: 0, y: 0, width: 390, height: 294)
    let coordinator = controller.smartInputCoordinator
    XCTAssertTrue(coordinator.setupKeyboardIfCSkinEnabled(in: host))
    let root = try XCTUnwrap(coordinator.activeSkinRootView)
    root.updateCandidates(Self.sampleZCandidates(), t9PinyinSyllables: ["w", "x", "y", "z"],
                          preeditText: "z", isComposing: true)
    for offset in [CGFloat(0), 12, 22, 48, 0] {
      host.frame.origin.y = offset
      controller.additionalSafeAreaInsets.top = offset
      host.setNeedsLayout()
      host.layoutIfNeeded()
      controller.viewDidLayoutSubviews()
      root.layoutIfNeeded()
      XCTAssertEqual(root.preferredTotalHeight, 294, accuracy: 0.5)
      let strip = try XCTUnwrap(root.activeT9PinyinStripView)
      XCTAssertFalse(strip.isHidden)
      XCTAssertEqual(strip.bounds.height, 22, accuracy: 0.5)
      let bar = try XCTUnwrap(root.activeCandidateBarView)
      XCTAssertEqual(bar.convert(bar.bounds, to: host).minY, 22, accuracy: 0.5)
      XCTAssertEqual(bar.bounds.height, 52, accuracy: 0.5)
    }
  }

  func test11_CandidatePanelWithAndWithoutWindowBand() throws {
    let package = try loadBundledIOS26T9Package()
    for gap in [CGFloat(0), 18] {
      let width = Self.iPhoneProMaxWidth
      let stage = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 294))
      let root = CSkinKeyboardRootView(frame: CGRect(x: 0, y: gap, width: width, height: 294))
      stage.addSubview(root)
      XCTAssertTrue(root.load(skin: package, keyboardType: "pinyin", appearance: .light, device: .phone, orientation: .portrait))
      root.updateKeyboardWindowGeometry(inputFrame: root.frame, windowBounds: CGRect(x: 0, y: 0, width: width, height: 354))
      root.frame.size.height = root.preferredTotalHeight
      root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: true))
      let words = ["啊", "😮", "😟", "😧", "阿", "吖", "锕", "腌", "呵", "爱", "哎"]
      let items = words.enumerated().map { CSkinCandidateItem(index: $0.offset, text: $0.element) }
      root.updateCandidates(items, t9PinyinSyllables: ["a", "b", "c", "2"], preeditText: "a", isComposing: true)
      root.layoutIfNeeded()
      for expanded in [false, true] {
        if expanded { root.candidateExpandButtonView.sendActions(for: .touchDown) }
        XCTAssertEqual(root.isCandidateFilterPanelVisible, expanded)
        XCTAssertEqual(root.frame.maxY, 294, accuracy: 0.5)
        renderLiquidGlassSnapshot(
          keyboardView: stage, keyboardHeight: 294, dark: false,
          caption: "Window top band \(Int(gap)) pt · \(expanded ? "expanded" : "composing")",
          fileName: "11_band_\(Int(gap))_expanded_\(expanded).png"
        )
      }
    }
  }

  private func findFirstSubview<T: UIView>(ofType type: T.Type, in view: UIView) -> T? {
    if let match = view as? T { return match }
    for sub in view.subviews {
      if let match = findFirstSubview(ofType: type, in: sub) {
        return match
      }
    }
    return nil
  }

  private static func sampleZCandidates() -> [CSkinCandidateItem] {
    let words = ["再", "载", "我", "灾", "也", "有", "中", "与", "这", "为"]
    return words.enumerated().map { idx, word in
      CSkinCandidateItem(
        index: idx,
        text: word,
        comment: nil,
        label: "\(idx + 1)",
        isPreferred: idx == 0,
        isPrediction: false
      )
    }
  }

  private static func sampleLegacyZCandidates() -> [CandidateSuggestion] {
    let words = ["再", "载", "我", "灾", "也", "有", "中", "与", "这", "为"]
    return words.enumerated().map { idx, word in
      CandidateSuggestion(
        index: idx,
        label: "\(idx + 1)",
        text: word,
        title: word,
        isAutocomplete: idx == 0,
        subtitle: nil
      )
    }
  }
}
