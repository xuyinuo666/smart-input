import Testing
@testable import HamsterSkinEngineCore

@Suite("CSkin Layout Calculator Tests")
struct CSkinLayoutCalculatorTests {
  @Test("3-region frames in inline vs non-inline modes with KeyboardHeightConfig")
  func threeRegionFramesInlineVsNonInlineAndHeightConfig() {
    let layout = CSkinKeyboardLayout(
      preeditHeight: .points(24),
      toolbarHeight: .points(84),
      keyboardHeight: .points(220),
      preeditStyle: CSkinRegionStyle(backgroundStyle: "areaBg"),
      toolbarStyle: CSkinRegionStyle(backgroundStyle: "areaBg"),
      keyboardStyle: CSkinRegionStyle(backgroundStyle: "areaBg")
    )

    let inlineFrames = CSkinLayoutCalculator.calculateRegionFrames(
      layout: layout,
      width: 440,
      screenHeight: 956,
      inlineInputMode: true,
      orientation: .portrait
    )
    #expect(inlineFrames.preeditFrame.height == 0)
    #expect(inlineFrames.toolbarFrame.y == 0)
    #expect(inlineFrames.toolbarFrame.height == 84)
    #expect(inlineFrames.keyboardFrame.y == 84)
    #expect(inlineFrames.keyboardFrame.height == 220)
    #expect(inlineFrames.totalHeight == 304)

    let nonInlineFrames = CSkinLayoutCalculator.calculateRegionFrames(
      layout: layout,
      width: 440,
      screenHeight: 956,
      inlineInputMode: false,
      orientation: .portrait,
      heightConfig: KeyboardHeightConfig(portraitOffset: 16)
    )
    #expect(nonInlineFrames.preeditFrame.height == 24)
    #expect(nonInlineFrames.toolbarFrame.y == 24)
    #expect(nonInlineFrames.keyboardFrame.height == 236)
    #expect(nonInlineFrames.totalHeight == 344)
  }

  @Test("Bounds visual alignment and foreground layer center positioning")
  func boundsAlignmentAndLayerCenterOffset() {
    // Alphabetic `aButton`: touch width 66pt (15% of 440), visual width 44pt (10/15), right aligned
    let touch = CSkinRect(x: 0, y: 55, width: 66, height: 55)
    let visual = CSkinLayoutCalculator.resolveVisualRect(
      touchRect: touch,
      bounds: CSkinBounds(alignment: .right, width: .percentage(10.0 / 15.0))
    )
    #expect(abs(visual.x - 22) < 0.01)
    #expect(abs(visual.width - 44) < 0.01)
    #expect(abs(visual.height - 55) < 0.01)

    // Layer center.x positioning (e.g. t9Key1 4 punctuation glyphs)
    let keyVisual = CSkinRect(x: 0, y: 0, width: 88, height: 55)
    let commaRect = CSkinLayoutCalculator.resolveLayerRect(
      visualRect: keyVisual,
      insets: .zero,
      center: CSkinPoint(x: 0.37, y: 0.5),
      offset: nil
    )
    #expect(abs(commaRect.midX - 88 * 0.37) < 0.01)
    #expect(abs(commaRect.midY - 55 * 0.5) < 0.01)
  }

  @Test("Hint grid popup clamps inside screen bounds")
  func hintGridScreenClamping() throws {
    let grid = CSkinHintSymbolsGridStyle(
      symbolRows: [
        ["h0", "h1", "h2", "h3", "h4"],
        ["h5", "h6", "h7", "h8", "h9", "h10"],
      ],
      size: CSkinSize(width: .points(38), height: .points(40)),
      spacing: CSkinSpacing(horizontal: 2, vertical: 2),
      insets: CSkinInsets(top: 4, left: 4, bottom: 4, right: 4),
      selected: CSkinGridCell(row: 0, col: 0)
    )

    // Key near top-left edge: panel must clamp cleanly inside [4, 390 - panelW - 4] and >= 4 from top
    let placed = try #require(CSkinLayoutCalculator.calculateHintGrid(
      grid: grid,
      keyRect: CSkinRect(x: 10, y: 20, width: 78, height: 55),
      containerBounds: CSkinRect(x: 0, y: 0, width: 390, height: 304)
    ))
    #expect(placed.panelRect.minX >= 4.0)
    #expect(placed.panelRect.maxX <= 386.0)
    #expect(placed.panelRect.minY >= 4.0)
    #expect(placed.cellRects.count == 2)
    #expect(placed.cellRects[0].count == 5)
    #expect(placed.cellRects[1].count == 6)
  }
}
