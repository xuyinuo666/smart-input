#if canImport(UIKit)
import HamsterSkinEngineCore
import HamsterSkinEngineUI
import UIKit
import XCTest

private final class CapturingSkinDelegate: CSkinKeyboardDelegate {
  var triggeredActions: [CSkinAction] = []

  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didTriggerAction action: CSkinAction,
    sourceKey: String?
  ) {
    triggeredActions.append(action)
  }

  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectCandidate item: CSkinCandidateItem
  ) {}
}

@MainActor
final class CSkinToolbarAndEnterUIKitTests: XCTestCase {
  private func loadBundledSkinPackage() throws -> CSkinPackage {
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // HamsterSkinEngineCoreTests
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // HamsterSkinEngine
      .deletingLastPathComponent() // Packages
      .deletingLastPathComponent() // repo root
    let bundledSkinsDir = repoRoot.appendingPathComponent("Resources/SmartInput/BundledSkins", isDirectory: true)
    let manager = CSkinManager(storageDirectoryURL: bundledSkinsDir)
    return try manager.loadSkin(named: "iOS26-T9")
  }

  private func makeMountedKeyboard(
    keyboardType: String = "pinyin",
    topStripOffset: Double = 0,
    width: CGFloat = 440
  ) throws -> CSkinKeyboardRootView {
    let pkg = try loadBundledSkinPackage()
    let root = CSkinKeyboardRootView(frame: CGRect(x: 0, y: 0, width: width, height: 320))
    root.inlineInputMode = true
    root.heightConfig = KeyboardHeightConfig(topStripOffset: topStripOffset)
    let loaded = root.load(
      skin: pkg,
      keyboardType: keyboardType,
      appearance: .light,
      device: .phone,
      orientation: .portrait
    )
    XCTAssertTrue(loaded, "Failed to load bundled iOS26-T9 layout: \(keyboardType)")
    root.frame = CGRect(x: 0, y: 0, width: width, height: root.preferredTotalHeight)
    root.setNeedsLayout()
    root.layoutIfNeeded()
    return root
  }

  /// Verifies that the right dismiss button and left menu button win `hitTest` across every coordinate
  /// inside/near their hit areas across all top-strip heights (-32pt collapsed to +20pt expanded)
  /// and fire 20/20 consecutive taps even when `layoutSubviews()` runs mid-touch.
  func testLeftAndRightToolbarButtonsHitTestAnd20ConsecutiveTaps() throws {
    for topOffset in [-32.0, -16.0, 0.0, 20.0] {
      let root = try makeMountedKeyboard(keyboardType: "pinyin", topStripOffset: topOffset, width: 440)
      var leftTaps = 0
      var rightTaps = 0

      root.setCustomToolbarButtons(
        left: CSkinCustomToolbarButton(systemImageName: "line.3.horizontal", accessibilityLabel: "工具菜单", iconPointSize: 16),
        right: CSkinCustomToolbarButton(systemImageName: "chevron.down", accessibilityLabel: "收起键盘", iconPointSize: 16),
        onTapLeft: { leftTaps += 1 },
        onTapRight: { rightTaps += 1 }
      )
      root.setNeedsLayout()
      root.layoutIfNeeded()

      let rightBtn = root.rightToolbarButtonView
      let leftBtn = root.leftToolbarButtonView
      XCTAssertFalse(rightBtn.isHidden)
      XCTAssertFalse(leftBtn.isHidden)
      XCTAssertGreaterThanOrEqual(rightBtn.bounds.width, 96, "Right button hit width too narrow at offset \(topOffset)")
      XCTAssertGreaterThanOrEqual(leftBtn.bounds.width, 96, "Left button hit width too narrow at offset \(topOffset)")

      // Verify hitTest across 6 points on the right button (center, icon center, far right screen edge, top-right, inner-left)
      let rightFrameInRoot = rightBtn.convert(rightBtn.bounds, to: root)
      let rightIconInRoot = rightBtn.convert(rightBtn.iconFrame, to: root)
      let rightProbePoints: [CGPoint] = [
        CGPoint(x: rightIconInRoot.midX, y: rightIconInRoot.midY),
        CGPoint(x: rightFrameInRoot.maxX - 2, y: rightIconInRoot.midY),
        CGPoint(x: rightFrameInRoot.maxX - 10, y: rightFrameInRoot.minY + 4),
        CGPoint(x: rightFrameInRoot.maxX - 10, y: rightFrameInRoot.maxY - 4),
        CGPoint(x: rightFrameInRoot.minX + 6, y: rightIconInRoot.midY),
        CGPoint(x: rightIconInRoot.midX, y: max(1, rightIconInRoot.minY - 8)),
      ]
      for pt in rightProbePoints {
        let hit = root.hitTest(pt, with: nil)
        XCTAssertTrue(
          hit === rightBtn,
          "Expected rightToolbarButtonView at \(pt) (topOffset=\(topOffset)), got \(String(describing: hit))"
        )
      }

      // Verify hitTest across 4 points on the left button
      let leftFrameInRoot = leftBtn.convert(leftBtn.bounds, to: root)
      let leftIconInRoot = leftBtn.convert(leftBtn.iconFrame, to: root)
      let leftProbePoints: [CGPoint] = [
        CGPoint(x: leftIconInRoot.midX, y: leftIconInRoot.midY),
        CGPoint(x: leftFrameInRoot.minX + 2, y: leftIconInRoot.midY),
        CGPoint(x: leftFrameInRoot.maxX - 6, y: leftIconInRoot.midY),
        CGPoint(x: leftIconInRoot.midX, y: leftFrameInRoot.maxY - 4),
      ]
      for pt in leftProbePoints {
        let hit = root.hitTest(pt, with: nil)
        XCTAssertTrue(
          hit === leftBtn,
          "Expected leftToolbarButtonView at \(pt) (topOffset=\(topOffset)), got \(String(describing: hit))"
        )
      }

      // Simulate 20 consecutive touch sequences WITH mid-touch layoutSubviews() invalidation (the old UIButton bug!)
      for i in 1...20 {
        rightBtn.touchesBegan([], with: nil)
        root.setNeedsLayout()
        root.layoutIfNeeded()
        rightBtn.touchesEnded([], with: nil)
        XCTAssertEqual(rightTaps, i, "Right dismiss button dropped tap #\(i) at topOffset=\(topOffset)")

        leftBtn.touchesBegan([], with: nil)
        root.setNeedsLayout()
        root.layoutIfNeeded()
        leftBtn.touchesEnded([], with: nil)
        XCTAssertEqual(leftTaps, i, "Left menu button dropped tap #\(i) at topOffset=\(topOffset)")
      }
    }
  }

  /// Verifies that when post-commit prediction chips are visible (NOT composing), tapping the right `⌄` chevron
  /// hits `expandFilterBtn` reliably and dismisses the keyboard even with idle left/right buttons removed,
  /// while during active RIME composing it opens the candidate filter panel.
  func testRightChevronDismissesDuringPredictionsAndExpandsDuringComposing() throws {
    let root = try makeMountedKeyboard(keyboardType: "pinyin", topStripOffset: 0, width: 440)
    let delegate = CapturingSkinDelegate()
    root.delegate = delegate
    root.setCustomToolbarButtons(left: nil, right: nil, onTapLeft: nil, onTapRight: nil)

    // 1. Show post-commit predictions (not composing)
    let predictions = [
      CSkinCandidateItem(index: 0, text: "不需要", isPrediction: true),
      CSkinCandidateItem(index: 1, text: "人员", isPrediction: true),
      CSkinCandidateItem(index: 2, text: "结果", isPrediction: true),
    ]
    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: false, hasText: true))
    root.updateCandidates(predictions, isComposing: false)
    root.setNeedsLayout()
    root.layoutIfNeeded()

    let chevronBtn = try XCTUnwrap(root.buttonView(named: "expandFilterBtn"))
    let chevronInRoot = chevronBtn.convert(chevronBtn.bounds, to: root)
    // Even tapping near the right screen edge or slightly above in the top strip must hit `expandFilterBtn`
    XCTAssertTrue(root.hitTest(CGPoint(x: chevronInRoot.midX, y: chevronInRoot.midY), with: nil) === chevronBtn)
    XCTAssertTrue(root.hitTest(CGPoint(x: chevronInRoot.maxX - 1, y: chevronInRoot.midY), with: nil) === chevronBtn)
    XCTAssertTrue(root.hitTest(CGPoint(x: chevronInRoot.midX, y: max(1, chevronInRoot.minY - 12)), with: nil) === chevronBtn)

    // Tap chevron during predictions -> MUST trigger dismissKeyboard via delegate, NOT open filter panel
    chevronBtn.simulateTapForTesting()
    XCTAssertEqual(delegate.triggeredActions, [.dismissKeyboard])
    XCTAssertFalse(root.isCandidateFilterPanelVisible)

    // 2. Switch to active RIME composing -> tapping chevron MUST open candidate filter panel instead
    let rimeCandidates = [
      CSkinCandidateItem(index: 0, text: "测试", isPrediction: false),
      CSkinCandidateItem(index: 1, text: "侧室", isPrediction: false),
    ]
    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: false))
    root.updateCandidates(rimeCandidates, isComposing: true)
    root.setNeedsLayout()
    root.layoutIfNeeded()

    chevronBtn.simulateTapForTesting()
    XCTAssertEqual(delegate.triggeredActions, [.dismissKeyboard], "Composing chevron must not dismiss keyboard")
    XCTAssertTrue(root.isCandidateFilterPanelVisible, "Composing chevron must open candidate filter panel")
  }

  /// End-to-end UIKit check of `enterButton` (`CSkinButtonView`) through the full WeChat Send lifecycle.
  func testWeChatEnterButtonVisualAndDisabledStateInMountedRootView() throws {
    let root = try makeMountedKeyboard(keyboardType: "pinyin", topStripOffset: 0, width: 440)
    let enterBtn = try XCTUnwrap(root.buttonView(named: "enterButton"))
    var tracker = ReturnKeyHasTextTracker()
    var t = 1000.0

    func applyWeChatContext(proxyHasText: Bool, isPreediting: Bool = false) {
      let effectiveHasText = tracker.resolveHasText(proxyHasText: proxyHasText, now: t)
      root.updateRuntimeContext(CSkinRuntimeContext(
        isPreediting: isPreediting,
        hasText: effectiveHasText,
        enablesReturnKeyAutomatically: true,
        returnKeyTypeRawValue: 7 // .send
      ))
    }

    // Empty -> GRAY & disabled
    applyWeChatContext(proxyHasText: false)
    XCTAssertTrue(enterBtn.resolvedState.disabled)
    XCTAssertEqual(enterBtn.visibleTexts, ["发送"])

    // Commit "测试" (with XPC lag proxyHasText == false) -> BLUE & enabled immediately
    t += 0.1
    tracker.noteTextInserted(now: t)
    applyWeChatContext(proxyHasText: false)
    XCTAssertFalse(enterBtn.resolvedState.disabled)
    XCTAssertEqual(enterBtn.resolvedState.backgroundStyle, "accentKeyBg")

    // Delete last char -> GRAY & disabled immediately even before XPC flushes
    t += 0.2
    tracker.noteTextDeletedOrSubmitted(likelyEmpty: true, now: t)
    applyWeChatContext(proxyHasText: true)
    XCTAssertTrue(enterBtn.resolvedState.disabled)
    XCTAssertEqual(enterBtn.resolvedState.backgroundStyle, "disabledKeyBg")

    // XPC flushes to proxyHasText == false -> stays GRAY & disabled
    t += 0.1
    applyWeChatContext(proxyHasText: false)
    XCTAssertTrue(enterBtn.resolvedState.disabled)
  }

  /// Verifies native iOS 26 fixed keyboard height (84pt toolbar + 220pt keys = 304pt) across
  /// idle / predictions / composing, always-visible horizontal divider, NO left/right buttons or icons
  /// in idle state, retained `| ⌄` in candidate bar, and uniform height under system top-inset compensation.
  func testNativeFixedHeightAlwaysVisibleDividerAndUniformCrossAppCompensation() throws {
    let root = try makeMountedKeyboard(keyboardType: "pinyin", topStripOffset: 0, width: 440)
    root.setCustomToolbarButtons(left: nil, right: nil, onTapLeft: nil, onTapRight: nil)
    root.setNeedsLayout()
    root.layoutIfNeeded()

    XCTAssertEqual(root.preferredTotalHeight, 304, accuracy: 0.5)

    // Idle top strip always keeps its crisp horizontal divider
    let idleTopStrip = try XCTUnwrap(root.buttonView(named: "toolbarTopStrip"))
    XCTAssertEqual(idleTopStrip.resolvedState.backgroundStyle, "topDividerStripBg")

    // Idle left/right toolbar buttons & icons are completely absent (both custom & YAML)
    XCTAssertNil(root.buttonView(named: "toolbarMenuBtn"))
    XCTAssertNil(root.buttonView(named: "toolbarDismissBtn"))
    XCTAssertTrue(root.leftToolbarButtonView.isHidden)
    XCTAssertTrue(root.rightToolbarButtonView.isHidden)
    XCTAssertNil(root.leftToolbarButtonView.superview)
    XCTAssertNil(root.rightToolbarButtonView.superview)
    XCTAssertFalse(root.hitTest(CGPoint(x: 22, y: 58), with: nil) === root.leftToolbarButtonView)
    XCTAssertFalse(root.hitTest(CGPoint(x: 418, y: 58), with: nil) === root.rightToolbarButtonView)

    // Candidate bar keeps `| ⌄` when candidates / predictions appear
    XCTAssertNotNil(root.buttonView(named: "candidateVertDivider"))
    XCTAssertNotNil(root.buttonView(named: "expandFilterBtn"))

    // T9 strip divider remains always visible across idle, predictions, and active composing
    let t9Strip = try XCTUnwrap(root.activeT9PinyinStripView)
    XCTAssertTrue(t9Strip.isDividerBackgroundVisible)

    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: false, hasText: true))
    root.updateCandidates([CSkinCandidateItem(index: 0, text: "好的", isPrediction: true)], t9PinyinSyllables: [], isComposing: false)
    root.setNeedsLayout()
    root.layoutIfNeeded()
    XCTAssertEqual(root.preferredTotalHeight, 304, accuracy: 0.5)
    XCTAssertTrue(t9Strip.isDividerBackgroundVisible)

    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: false))
    root.updateCandidates([CSkinCandidateItem(index: 0, text: "你好", isPrediction: false)], t9PinyinSyllables: ["ni", "mi"], isComposing: true)
    root.setNeedsLayout()
    root.layoutIfNeeded()
    XCTAssertEqual(root.preferredTotalHeight, 304, accuracy: 0.5)
    XCTAssertTrue(t9Strip.isDividerBackgroundVisible)

    // System top-inset compensation keeps total visible height (systemInset + preferredTotalHeight) == 304pt
    let simulatedSystemTopInset: CGFloat = 12
    root.systemTopInsetCompensation = simulatedSystemTopInset
    root.setNeedsLayout()
    root.layoutIfNeeded()
    XCTAssertEqual(root.preferredTotalHeight + simulatedSystemTopInset, 304, accuracy: 0.5)
  }
}
#endif
