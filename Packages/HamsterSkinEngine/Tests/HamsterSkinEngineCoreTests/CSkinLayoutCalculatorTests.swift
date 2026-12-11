import Foundation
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

  @Test("iOS26-T9 height scaling keeps all T9 keys pixel-aligned across offsets [-20, 0, +8, +16, +24, +32, +40]")
  func ios26T9HeightScalingKeepsAllKeysPixelAligned() throws {
    let testFile = URL(fileURLWithPath: #filePath)
    let archiveURL = testFile
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Resources/SmartInput/Skins/iOS26-T9.cskin")
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("cskin-height-align-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let pkg = try CSkinLoader.extractArchive(at: archiveURL, into: tempDir)
    let layout = try #require(try pkg.loadKeyboardLayout(
      keyboardType: "pinyin",
      device: .phone,
      orientation: .portrait,
      appearance: .light
    ))

    let offsets: [Double] = [-20, 0, 8, 16, 24, 32, 40]
    for width in [390.0, 440.0] {
      for scale in [2.0, 3.0] {
        for offset in offsets {
          let config = KeyboardHeightConfig(portraitOffset: offset)
          let regionFrames = CSkinLayoutCalculator.calculateRegionFrames(
            layout: layout,
            width: width,
            screenHeight: 956,
            inlineInputMode: true,
            orientation: .portrait,
            heightConfig: config
          )
          let kbRect = CSkinRect(x: 0, y: 0, width: regionFrames.keyboardFrame.width, height: regionFrames.keyboardFrame.height)
          let cells = CSkinLayoutCalculator.calculateCells(
            nodes: layout.keyboardLayout,
            in: kbRect,
            layout: layout,
            displayScale: scale
          )
          let byName = Dictionary(uniqueKeysWithValues: cells.map { ($0.name, $0) })

          let k1 = try #require(byName["t9Key1"])
          let k2 = try #require(byName["t9Key2"])
          let k3 = try #require(byName["t9Key3"])
          let k4 = try #require(byName["t9Key4"])
          let k5 = try #require(byName["t9Key5"])
          let k6 = try #require(byName["t9Key6"])
          let k7 = try #require(byName["t9Key7"])
          let k8 = try #require(byName["t9Key8"])
          let k9 = try #require(byName["t9Key9"])
          let key123 = try #require(byName["key123"])
          let keySym = try #require(byName["keySymbolic"])
          let keyABC = try #require(byName["keyABC"])
          let bs = try #require(byName["backspaceButton"])
          let kao = try #require(byName["kaomojiSplitButton"])
          let enter = try #require(byName["enterButton"])
          let selectPy = try #require(byName["keySelectPinyin"])
          let space = try #require(byName["spaceButton"])

          // Every T9 row shares exact minY & height
          #expect(abs(k1.touchRect.minY - k2.touchRect.minY) < 0.001)
          #expect(abs(k2.touchRect.minY - k3.touchRect.minY) < 0.001)
          #expect(abs(k1.touchRect.height - k2.touchRect.height) < 0.001)
          #expect(abs(k2.touchRect.height - k3.touchRect.height) < 0.001)

          #expect(abs(k4.touchRect.minY - k5.touchRect.minY) < 0.001)
          #expect(abs(k5.touchRect.minY - k6.touchRect.minY) < 0.001)
          #expect(abs(k4.touchRect.height - k5.touchRect.height) < 0.001)
          #expect(abs(k5.touchRect.height - k6.touchRect.height) < 0.001)

          #expect(abs(k7.touchRect.minY - k8.touchRect.minY) < 0.001)
          #expect(abs(k8.touchRect.minY - k9.touchRect.minY) < 0.001)
          #expect(abs(k7.touchRect.height - k8.touchRect.height) < 0.001)
          #expect(abs(k8.touchRect.height - k9.touchRect.height) < 0.001)

          // Cross-column alignment (left/right columns align with center T9 rows within 1px)
          #expect(abs(key123.touchRect.minY - k1.touchRect.minY) < 0.5)
          #expect(abs(key123.touchRect.height - k1.touchRect.height) < 0.5)
          #expect(abs(bs.touchRect.minY - k1.touchRect.minY) < 0.5)
          #expect(abs(bs.touchRect.height - k1.touchRect.height) < 0.5)

          #expect(abs(keySym.touchRect.minY - k4.touchRect.minY) < 0.5)
          #expect(abs(keySym.touchRect.height - k4.touchRect.height) < 0.5)
          #expect(abs(kao.touchRect.minY - k4.touchRect.minY) < 0.5)
          #expect(abs(kao.touchRect.height - k4.touchRect.height) < 0.5)

          // Bottom edge flush across all 3 columns
          #expect(abs(keyABC.touchRect.maxY - kbRect.height) < 0.5)
          #expect(abs(enter.touchRect.maxY - kbRect.height) < 0.5)
          #expect(abs(selectPy.touchRect.maxY - kbRect.height) < 0.5)
          #expect(abs(space.touchRect.maxY - kbRect.height) < 0.5)

          // T9 key widths consistent across all 9 keys (within 1px)
          for k in [k2, k3, k4, k5, k6, k7, k8, k9] {
            #expect(abs(k.touchRect.width - k1.touchRect.width) < 0.5)
          }
        }
      }
    }
  }
}
