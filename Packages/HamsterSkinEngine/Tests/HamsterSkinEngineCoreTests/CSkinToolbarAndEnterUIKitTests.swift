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

  /// The package tests have no host UIApplication. Exercise accessibility
  /// here, UIControl dispatch in the app tests and actual taps in XCUITest.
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

    let chevronBtn = root.candidateExpandButtonView
    XCTAssertFalse(chevronBtn.isHidden)
    XCTAssertTrue(chevronBtn.superview === root)
    XCTAssertGreaterThanOrEqual(chevronBtn.bounds.width, 64)

    let chevronInRoot = chevronBtn.convert(chevronBtn.bounds, to: root)
    let icon = try XCTUnwrap(chevronBtn.imageView)
    let iconInRoot = icon.convert(icon.bounds, to: root)
    let predProbePoints: [CGPoint] = [
      CGPoint(x: iconInRoot.midX, y: iconInRoot.midY),
      CGPoint(x: chevronInRoot.maxX - 1, y: iconInRoot.midY),
      CGPoint(x: chevronInRoot.maxX - 4, y: 4),
      CGPoint(x: chevronInRoot.minX + 2, y: iconInRoot.midY),
    ]
    for pt in predProbePoints {
      XCTAssertTrue(
        root.hitTest(pt, with: nil) === chevronBtn,
        "Expected candidateExpandButtonView at \(pt), got \(String(describing: root.hitTest(pt, with: nil)))"
      )
    }

    XCTAssertTrue(chevronBtn.accessibilityActivate())
    XCTAssertEqual(delegate.triggeredActions, [.dismissKeyboard])
    XCTAssertFalse(root.isCandidateFilterPanelVisible)

    // 2. Active composing (e.g. punctuation key `1`: , 。 ? ! ... | ⌄)
    let punctCandidates = [
      CSkinCandidateItem(index: 0, text: "，", isPrediction: false),
      CSkinCandidateItem(index: 1, text: "。", isPrediction: false),
      CSkinCandidateItem(index: 2, text: "？", isPrediction: false),
      CSkinCandidateItem(index: 3, text: "！", isPrediction: false),
    ]
    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: false))
    root.updateCandidates(punctCandidates, t9PinyinSyllables: [], isComposing: true)
    root.setNeedsLayout()
    root.layoutIfNeeded()

    XCTAssertFalse(root.hitTest(CGPoint(x: chevronInRoot.minX - 6, y: iconInRoot.midY), with: nil) === chevronBtn)
    let center = CGPoint(x: iconInRoot.midX, y: iconInRoot.midY)
    for i in 1...20 {
      for expectedOpen in [true, false] {
        let hit = try XCTUnwrap(root.hitTest(center, with: nil) as? UIButton)
        XCTAssertTrue(hit === chevronBtn)
        XCTAssertTrue(hit.accessibilityActivate())
        root.layoutIfNeeded()
        XCTAssertEqual(root.isCandidateFilterPanelVisible, expectedOpen, "cycle #\(i)")
        XCTAssertEqual(chevronBtn.frame, chevronInRoot)
        XCTAssertEqual(chevronBtn.accessibilityLabel, expectedOpen ? "收起候选" : "展开候选")
      }
    }
    XCTAssertEqual(root.candidateToggleCount, 41)
    XCTAssertEqual(delegate.triggeredActions, [.dismissKeyboard], "Composing chevron must not dismiss keyboard")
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

  /// Verifies compact fixed keyboard height (74pt toolbar = 22pt topStrip + 52pt candidate row, + 220pt keys = 294pt),
  /// zero idle hairline divider, syllable-only T9 divider, NO idle left/right icons, retained `| ⌄` touch-down chevron,
  /// and a stable layout independent of outer host geometry.
  func testNativeFixedHeightAndSyllableDivider() throws {
    let root = try makeMountedKeyboard(keyboardType: "pinyin", topStripOffset: 0, width: 440)
    root.setCustomToolbarButtons(left: nil, right: nil, onTapLeft: nil, onTapRight: nil)
    root.setNeedsLayout()
    root.layoutIfNeeded()

    XCTAssertEqual(root.preferredTotalHeight, 294, accuracy: 0.5)

    // Idle top strip has NO horizontal hairline slicing empty air
    let idleTopStrip = try XCTUnwrap(root.buttonView(named: "toolbarTopStrip"))
    XCTAssertEqual(idleTopStrip.resolvedState.backgroundStyle, "transparentBg")

    // Idle left/right toolbar buttons & icons are completely absent (both custom & YAML)
    XCTAssertNil(root.buttonView(named: "toolbarMenuBtn"))
    XCTAssertNil(root.buttonView(named: "toolbarDismissBtn"))
    XCTAssertTrue(root.leftToolbarButtonView.isHidden)
    XCTAssertTrue(root.rightToolbarButtonView.isHidden)
    XCTAssertNil(root.leftToolbarButtonView.superview)
    XCTAssertNil(root.rightToolbarButtonView.superview)
    XCTAssertFalse(root.hitTest(CGPoint(x: 22, y: 48), with: nil) === root.leftToolbarButtonView)
    XCTAssertFalse(root.hitTest(CGPoint(x: 418, y: 48), with: nil) === root.rightToolbarButtonView)

    // Candidate bar keeps `|` divider + dedicated touch-down `candidateExpandButtonView`
    XCTAssertNotNil(root.buttonView(named: "candidateVertDivider"))
    XCTAssertTrue(root.candidateExpandButtonView.isHidden, "No invisible tap area while idle")

    // T9 strip hairline is HIDDEN when empty (idle, predictions, key-1 punctuation) and SHOWN only when syllables exist
    let t9Strip = try XCTUnwrap(root.activeT9PinyinStripView)
    XCTAssertFalse(t9Strip.isDividerBackgroundVisible)

    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: false, hasText: true))
    root.updateCandidates([CSkinCandidateItem(index: 0, text: "好的", isPrediction: true)], t9PinyinSyllables: [], isComposing: false)
    root.setNeedsLayout()
    root.layoutIfNeeded()
    XCTAssertEqual(root.preferredTotalHeight, 294, accuracy: 0.5)
    XCTAssertFalse(t9Strip.isDividerBackgroundVisible)

    root.updateRuntimeContext(CSkinRuntimeContext(isPreediting: true, hasText: false))
    root.updateCandidates([CSkinCandidateItem(index: 0, text: "你好", isPrediction: false)], t9PinyinSyllables: ["ni", "mi"], isComposing: true)
    root.setNeedsLayout()
    root.layoutIfNeeded()
    XCTAssertEqual(root.preferredTotalHeight, 294, accuracy: 0.5)
    XCTAssertTrue(t9Strip.isDividerBackgroundVisible)

    let chevron = root.candidateExpandButtonView
    let keyPoint = CGPoint(x: root.bounds.maxX - 20, y: 78)
    XCTAssertFalse(root.hitTest(keyPoint, with: nil) === chevron, "Chevron must not steal first-row touches")
  }

  func testMeasuredKeyboardWindowBandKeepsKeysAndPickerUsable() throws {
    let root = try makeMountedKeyboard()
    let item = CSkinCandidateItem(index: 0, text: "啊")
    root.updateCandidates([item], t9PinyinSyllables: ["a", "b", "c", "2"], isComposing: true)
    for gap in [CGFloat(0), 18, 18, 12, 0] {
      let input = CGRect(x: 0, y: gap, width: 440, height: root.bounds.height)
      let window = CGRect(x: 0, y: 0, width: 440, height: input.maxY + 60)
      root.updateKeyboardWindowGeometry(inputFrame: input, windowBounds: window)
      root.frame.size.height = root.preferredTotalHeight
      root.layoutIfNeeded()
      XCTAssertEqual(root.preferredTotalHeight + gap, 294, accuracy: 0.5)
      let strip = try XCTUnwrap(root.activeT9PinyinStripView)
      let bar = try XCTUnwrap(root.activeCandidateBarView)
      XCTAssertGreaterThanOrEqual(strip.bounds.height, 18)
      XCTAssertGreaterThanOrEqual(bar.bounds.height, 38)
      XCTAssertEqual(bar.convert(bar.bounds, to: root).maxY + gap, 74, accuracy: 0.5)
      XCTAssertEqual(root.candidateExpandButtonView.frame.maxY + gap, 74, accuracy: 0.5)
    }
    root.updateKeyboardWindowGeometry(inputFrame: CGRect(x: 0, y: 18, width: 440, height: 294),
                                      windowBounds: CGRect(x: 0, y: 0, width: 440, height: 956))
    XCTAssertEqual(root.preferredTotalHeight, 294, accuracy: 0.5)
  }

  func testCandidateGeometryAcrossHostsPagesAndCompositionModes() throws {
    let root = try makeMountedKeyboard()
    let outer = UIView(frame: CGRect(x: 0, y: 0, width: 440, height: 390))
    outer.addSubview(root)
    let word = CSkinCandidateItem(index: 0, text: "你好", isPrediction: false)
    let prediction = CSkinCandidateItem(index: 0, text: "好的", isPrediction: true)
    for landscape in [false, true] {
      root.setOrientation(landscape ? .landscape : .portrait)
      let total: CGFloat = landscape ? 218 : 294
      let top: CGFloat = landscape ? 18 : 22
      let row: CGFloat = landscape ? 38 : 52
      for page in ["alphabetic", "abcNumeric", "abcSymbolic", "cnSymbolic", "symbolic", "kaomoji", "numeric", "pinyin"] {
        root.switchKeyboardType(page)
        XCTAssertEqual(root.activeKeyboardType, page)
        for inline in [true, false] {
          root.inlineInputMode = inline
          root.preeditFontSizeOverride = 28
          for offset in [CGFloat(0), 12, 22, 48] {
            root.frame = CGRect(x: 0, y: offset, width: landscape ? 844 : 390, height: total)
            let composing = offset != 12
            root.updateCandidates(
              [composing ? word : prediction], t9PinyinSyllables: composing ? ["ni", "mi"] : [],
              preeditText: composing ? "ni" : "", isComposing: composing
            )
            root.setNeedsLayout()
            root.layoutIfNeeded()
            XCTAssertEqual(root.preferredTotalHeight, total, accuracy: 0.5, page)
            let bar = try XCTUnwrap(root.activeCandidateBarView)
            XCTAssertFalse(bar.superview?.isHidden ?? true)
            let frame = bar.convert(bar.bounds, to: root)
            XCTAssertEqual(frame.minY, top, accuracy: 0.5, page)
            XCTAssertEqual(frame.height, row, accuracy: 0.5, page)
            let list = try XCTUnwrap(bar.subviews.compactMap { $0 as? UICollectionView }.first)
            XCTAssertEqual(list.contentInsetAdjustmentBehavior, .never)
            let preedit = root.preeditBarView
            XCTAssertEqual(preedit.bounds.height, !inline && composing ? top : 0, accuracy: 0.5, page)
            if page == "pinyin" && composing {
              let strip = try XCTUnwrap(root.activeT9PinyinStripView)
              XCTAssertFalse(strip.isHidden)
              XCTAssertEqual(strip.bounds.height, top, accuracy: 0.5)
              XCTAssertGreaterThan(strip.bounds.width, 100)
              let pickerFrame = strip.convert(strip.bounds, to: root)
              let textFrame = preedit.convert(preedit.bounds, to: root)
              if inline {
                XCTAssertTrue(textFrame.isEmpty)
                XCTAssertEqual(pickerFrame.minX, 0, accuracy: 0.5)
              } else {
                XCTAssertGreaterThan(textFrame.width, 0)
                XCTAssertGreaterThanOrEqual(pickerFrame.minX, textFrame.maxX)
              }
            }
          }
        }
      }
    }
  }
}
#endif
