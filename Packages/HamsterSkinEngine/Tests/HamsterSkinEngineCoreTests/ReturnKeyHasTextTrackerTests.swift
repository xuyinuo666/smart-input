import Foundation
import Testing
@testable import HamsterSkinEngineCore

@Suite("ReturnKeyHasTextTracker & Enter/Send State Tests")
struct ReturnKeyHasTextTrackerTests {
  private func loadBundledPinyinLayout() throws -> CSkinKeyboardLayout {
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // HamsterSkinEngineCoreTests
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // HamsterSkinEngine
      .deletingLastPathComponent() // Packages
      .deletingLastPathComponent() // repo root
    let bundledSkinsDir = repoRoot.appendingPathComponent("Resources/SmartInput/BundledSkins", isDirectory: true)
    let manager = CSkinManager(storageDirectoryURL: bundledSkinsDir)
    let pkg = try manager.loadSkin(named: "iOS26-T9")
    let layout = try pkg.loadKeyboardLayout(keyboardType: "pinyin", device: .phone, orientation: .portrait, appearance: .light)
    return try #require(layout)
  }

  private func resolveEnter(
    button: CSkinButtonNode,
    hasText: Bool,
    isPreediting: Bool = false,
    enablesReturnKeyAutomatically: Bool = true,
    returnKeyTypeRawValue: Int = 7 // .send (WeChat)
  ) -> CSkinResolvedButtonState {
    let ctx = CSkinRuntimeContext(
      isPreediting: isPreediting,
      hasText: hasText,
      enablesReturnKeyAutomatically: enablesReturnKeyAutomatically,
      returnKeyTypeRawValue: returnKeyTypeRawValue
    )
    return CSkinStateResolver.resolve(button: button, context: ctx)
  }

  @Test("Full WeChat Send lifecycle: empty -> preedit -> commit -> partial delete -> delete all -> empty")
  func weChatFullLifecycle() throws {
    let layout = try loadBundledPinyinLayout()
    let enterBtn = try #require(layout.buttons["enterButton"])
    var tracker = ReturnKeyHasTextTracker()
    var t = 100.0

    // 1. Initial empty WeChat field -> Send MUST be gray & disabled
    let s1 = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(s1.disabled == true)
    #expect(s1.backgroundStyle == "disabledKeyBg")

    // 2. User starts typing T9 preedit ("2374") -> button switches to "确认" (enabled)
    t += 0.1
    let s2 = resolveEnter(
      button: enterBtn,
      hasText: tracker.resolveHasText(proxyHasText: false, now: t),
      isPreediting: true
    )
    #expect(s2.disabled == false)
    #expect(s2.foregroundStyle == ["enterConfirmLabel"])

    // 3. User commits "测试": XPC lags so proxy.hasText is STILL false at t+0.001s -> Send MUST be BLUE immediately!
    t += 0.001
    tracker.noteTextInserted(now: t)
    let s3 = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(s3.disabled == false)
    #expect(s3.backgroundStyle == "accentKeyBg")

    // 4. Stale intermediate textDidChange(hasText=false) from setMarkedText("") 5ms later MUST NOT flicker gray
    t += 0.005
    let confirmedEmpty4 = tracker.noteHostTextDidChange(proxyHasText: false, now: t)
    #expect(confirmedEmpty4 == false)
    let s4 = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(s4.disabled == false)
    #expect(s4.backgroundStyle == "accentKeyBg")

    // 5. XPC catches up (proxy.hasText == true at +80ms) -> stays BLUE even after window expires (+1.0s)
    t += 0.08
    tracker.noteHostTextDidChange(proxyHasText: true, now: t)
    t += 1.0
    let s5 = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: true, now: t))
    #expect(s5.disabled == false)
    #expect(s5.backgroundStyle == "accentKeyBg")

    // 6. User deletes 1st char ("测试" -> "测", likelyEmpty = false) -> stays BLUE
    t += 0.2
    tracker.noteTextDeletedOrSubmitted(likelyEmpty: false, now: t)
    let s6 = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: true, now: t))
    #expect(s6.disabled == false)
    #expect(s6.backgroundStyle == "accentKeyBg")

    // 7. User deletes LAST char ("测" -> "", likelyEmpty = true): even while proxy.hasText lags `true` for 60ms,
    //    Send MUST turn GRAY immediately at 0ms!
    t += 0.2
    tracker.noteTextDeletedOrSubmitted(likelyEmpty: true, now: t)
    let s7Immediate = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: true, now: t))
    #expect(s7Immediate.disabled == true)
    #expect(s7Immediate.backgroundStyle == "disabledKeyBg")

    // 8. 80ms later XPC updates proxy.hasText = false -> stays GRAY forever!
    t += 0.08
    let s7Settled = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(s7Settled.disabled == true)
    #expect(s7Settled.backgroundStyle == "disabledKeyBg")
  }

  @Test("Fast repeat backspace deleting all chars turns Send gray as soon as proxy.hasText becomes false (no stale optimistic true)")
  func fastRepeatBackspaceClearsOptimisticInsert() throws {
    let layout = try loadBundledPinyinLayout()
    let enterBtn = try #require(layout.buttons["enterButton"])
    var tracker = ReturnKeyHasTextTracker()
    var t = 200.0

    // Commit "测试"
    tracker.noteTextInserted(now: t)
    #expect(tracker.resolveHasText(proxyHasText: false, now: t) == true)

    // User immediately holds backspace 50ms later (before 350ms insert window elapsed!)
    // Even if `likelyEmpty` was false due to stale `documentContextBeforeInput`,
    // `noteTextDeletedOrSubmitted` MUST immediately clear `optimisticInsertUntil` so
    // as soon as `proxy.hasText == false` arrives, Send turns GRAY without waiting!
    t += 0.05
    tracker.noteTextDeletedOrSubmitted(likelyEmpty: false, now: t)
    t += 0.06
    let state = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(state.disabled == true)
    #expect(state.backgroundStyle == "disabledKeyBg")
  }

  @Test("Deleting preedit back to empty (no prior text) turns Send gray immediately")
  func deletingPreeditBackToEmpty() throws {
    let layout = try loadBundledPinyinLayout()
    let enterBtn = try #require(layout.buttons["enterButton"])
    var tracker = ReturnKeyHasTextTracker()
    var t = 300.0

    // Preedit deleted to empty: `setMarkedText("")` runs and calls `noteTextDeletedOrSubmitted(likelyEmpty: true)`
    tracker.noteTextDeletedOrSubmitted(likelyEmpty: true, now: t)
    // Even if proxy.hasText still momentarily reads `true` during XPC flush of `setMarkedText("")`
    let sImmediate = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: true, now: t))
    #expect(sImmediate.disabled == true)

    // Once proxy.hasText flushes to false, stays gray
    t += 0.06
    let sSettled = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(sSettled.disabled == true)
  }

  @Test("Tap Send clears insert optimism and turns gray once host empties input box")
  func tapSendThenHostEmpties() throws {
    let layout = try loadBundledPinyinLayout()
    let enterBtn = try #require(layout.buttons["enterButton"])
    var tracker = ReturnKeyHasTextTracker()
    var t = 400.0

    tracker.noteTextInserted(now: t)
    t += 0.1
    tracker.noteTextDeletedOrSubmitted(likelyEmpty: false, now: t)
    t += 0.08
    let state = resolveEnter(button: enterBtn, hasText: tracker.resolveHasText(proxyHasText: false, now: t))
    #expect(state.disabled == true)
    #expect(state.backgroundStyle == "disabledKeyBg")
  }

  @Test("Optimistic insert window auto-expires so Send can never stick bright if host rejected text")
  func optimisticInsertAutoExpires() {
    var tracker = ReturnKeyHasTextTracker()
    tracker.noteTextInserted(now: 500.0, window: 0.35)
    #expect(tracker.resolveHasText(proxyHasText: false, now: 500.10) == true)
    #expect(tracker.resolveHasText(proxyHasText: false, now: 500.36) == false)
  }

  @Test("Apple Notes (enablesReturnKeyAutomatically = false) keeps Return enabled even when empty")
  func notesReturnAlwaysEnabled() throws {
    let layout = try loadBundledPinyinLayout()
    let enterBtn = try #require(layout.buttons["enterButton"])
    var tracker = ReturnKeyHasTextTracker()
    let state = resolveEnter(
      button: enterBtn,
      hasText: tracker.resolveHasText(proxyHasText: false, now: 600.0),
      enablesReturnKeyAutomatically: false,
      returnKeyTypeRawValue: 0 // .default
    )
    #expect(state.disabled == false)
    #expect(state.backgroundStyle == "funcKeyBg")
  }

  @Test("Compact iOS 26 T9 fixed top strip (22pt, no idle hairline) and candidateRowStyle (52pt) geometry")
  func topStripHeightAdjustment() throws {
    let layout = try loadBundledPinyinLayout()
    let idleTopStrip = try #require(layout.buttons["toolbarTopStrip"])
    #expect(idleTopStrip.backgroundStyle == "transparentBg")

    let expandBtn = try #require(layout.buttons["expandFilterBtn"])
    #expect(expandBtn.size?.width?.resolve(parentSpan: 440) == 54)

    for offset in [-22.0, -14.0, -8.0, 0.0] {
      let cfg = KeyboardHeightConfig(topStripOffset: offset)
      let frames = CSkinLayoutCalculator.calculateRegionFrames(
        layout: layout,
        width: 440,
        screenHeight: 956,
        inlineInputMode: true,
        orientation: .portrait,
        heightConfig: cfg
      )
      let expectedTop = max(0, 22.0 + offset)
      #expect(abs(frames.toolbarFrame.height - (expectedTop + 52.0)) < 0.01)

      let strip = try #require(
        CSkinLayoutCalculator.topStripAdjustment(layout: layout, baseToolbarHeight: 74, heightConfig: cfg)
      )
      #expect(abs(strip.effectiveTopStripHeight - expectedTop) < 0.01)
      #expect(abs(strip.candidateRowHeight - 52.0) < 0.01)

      let cells = CSkinLayoutCalculator.calculateCells(
        nodes: layout.toolbarLayout,
        in: CSkinRect(x: 0, y: 0, width: 440, height: frames.toolbarFrame.height),
        layout: layout,
        containerHeightOverrides: [
          "topStripRowStyle": strip.effectiveTopStripHeight,
          "candidateRowStyle": strip.candidateRowHeight,
        ]
      )
      #expect(cells.first(where: { $0.name == "toolbarMenuBtn" }) == nil)
      #expect(cells.first(where: { $0.name == "toolbarDismissBtn" }) == nil)
      let spacerCell = try #require(cells.first(where: { $0.name == "toolbarSpacer" }))
      #expect(abs(spacerCell.touchRect.y - expectedTop) < 0.5)
      #expect(abs(spacerCell.touchRect.height - 52.0) < 0.5)
    }
  }
}
