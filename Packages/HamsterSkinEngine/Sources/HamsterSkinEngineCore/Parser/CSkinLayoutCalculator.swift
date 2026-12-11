import Foundation

// MARK: - Calculated Region & Cell Frames

public struct CSkinRegionFrames: Equatable, Sendable {
  public var preeditFrame: CSkinRect
  public var toolbarFrame: CSkinRect
  public var keyboardFrame: CSkinRect
  public var totalHeight: Double

  public init(
    preeditFrame: CSkinRect,
    toolbarFrame: CSkinRect,
    keyboardFrame: CSkinRect
  ) {
    self.preeditFrame = preeditFrame
    self.toolbarFrame = toolbarFrame
    self.keyboardFrame = keyboardFrame
    self.totalHeight = preeditFrame.height + toolbarFrame.height + keyboardFrame.height
  }

  /// Expanded candidate overlay frame (`toolbar + keyboard`, covering everything below `preedit`).
  public var expandedCandidatesFrame: CSkinRect {
    CSkinRect(
      x: 0,
      y: preeditFrame.maxY,
      width: keyboardFrame.width,
      height: toolbarFrame.height + keyboardFrame.height
    )
  }
}

public struct CSkinPlacedCell: Equatable, Sendable {
  public var name: String
  /// Full hit-testing rectangle allocated by `HStack`/`VStack`.
  public var touchRect: CSkinRect
  /// Visual drawing rectangle after applying `bounds` alignment/sizing.
  public var visualRect: CSkinRect

  public init(name: String, touchRect: CSkinRect, visualRect: CSkinRect) {
    self.name = name
    self.touchRect = touchRect
    self.visualRect = visualRect
  }
}

public struct CSkinPlacedHintGrid: Equatable, Sendable {
  public var panelRect: CSkinRect
  public var cellRects: [[CSkinRect]]
  public var cellStyleNames: [[String?]]
  public var initialSelected: CSkinGridCell

  public init(
    panelRect: CSkinRect,
    cellRects: [[CSkinRect]],
    cellStyleNames: [[String?]],
    initialSelected: CSkinGridCell
  ) {
    self.panelRect = panelRect
    self.cellRects = cellRects
    self.cellStyleNames = cellStyleNames
    self.initialSelected = initialSelected
  }
}

/// Pure-Swift deterministic layout geometry calculator for Schema v2 skins.
public enum CSkinLayoutCalculator {
  public struct TopStripAdjustment: Equatable, Sendable {
    public let baseTopStripHeight: Double
    public let effectiveTopStripHeight: Double
    public let candidateRowHeight: Double
    public let delta: Double
  }

  /// Computes adjusted heights for skins that define `topStripRowStyle` (e.g. `iOS26-T9` top pinyin/spacer strip),
  /// keeping `candidateRowStyle` fixed at its base height while expanding or collapsing only the top strip.
  public static func topStripAdjustment(
    layout: CSkinKeyboardLayout,
    baseToolbarHeight: Double,
    heightConfig: KeyboardHeightConfig
  ) -> TopStripAdjustment? {
    guard baseToolbarHeight > 0,
          let topStripDim = layout.containerSizes["topStripRowStyle"]?.height
    else {
      return nil
    }
    let baseTopH = max(0, topStripDim.resolve(parentSpan: baseToolbarHeight))
    let effectiveTopH = heightConfig.effectiveTopStripHeight(baseHeight: baseTopH)
    let candidateRowH = max(0, baseToolbarHeight - baseTopH)
    return TopStripAdjustment(
      baseTopStripHeight: baseTopH,
      effectiveTopStripHeight: effectiveTopH,
      candidateRowHeight: candidateRowH,
      delta: effectiveTopH - baseTopH
    )
  }

  /// Calculates the 3 stacked region frames (`preedit`, `toolbar`, `keyboard`).
  public static func calculateRegionFrames(
    layout: CSkinKeyboardLayout,
    width: Double,
    screenHeight: Double,
    inlineInputMode: Bool,
    orientation: CSkinOrientation,
    heightConfig: KeyboardHeightConfig = .default
  ) -> CSkinRegionFrames {
    let rawPreeditH = inlineInputMode ? 0 : layout.preeditHeight.resolve(screenHeight: screenHeight)
    let preeditH = (layout.preeditStyle != nil && !inlineInputMode) ? max(0, rawPreeditH) : 0
    let baseToolbarH = layout.toolbarStyle != nil ? max(0, layout.toolbarHeight.resolve(screenHeight: screenHeight)) : 0
    let toolbarH: Double
    if let strip = topStripAdjustment(layout: layout, baseToolbarHeight: baseToolbarH, heightConfig: heightConfig) {
      toolbarH = max(0, baseToolbarH + strip.delta)
    } else {
      toolbarH = baseToolbarH
    }
    let baseKeyboardH = layout.keyboardStyle != nil ? max(0, layout.keyboardHeight.resolve(screenHeight: screenHeight)) : 0
    let keyboardH = baseKeyboardH > 0
      ? heightConfig.effectiveKeyboardHeight(baseHeight: baseKeyboardH, orientation: orientation)
      : 0

    let preeditFrame = CSkinRect(x: 0, y: 0, width: width, height: preeditH)
    let toolbarFrame = CSkinRect(x: 0, y: preeditH, width: width, height: toolbarH)
    let keyboardFrame = CSkinRect(x: 0, y: preeditH + toolbarH, width: width, height: keyboardH)

    return CSkinRegionFrames(
      preeditFrame: preeditFrame,
      toolbarFrame: toolbarFrame,
      keyboardFrame: keyboardFrame
    )
  }

  /// Recursively resolves all leaf `Cell` frames within `containerRect` for a layout tree.
  ///
  /// Remember Schema v2 stack convention:
  /// - Sibling `HStack`s stack vertically (divide height); children inside `HStack` flow horizontally (divide width).
  /// - Sibling `VStack`s flow horizontally (divide width); children inside `VStack` stack vertically (divide height).
  public static func calculateCells(
    nodes: [CSkinLayoutNode],
    in containerRect: CSkinRect,
    layout: CSkinKeyboardLayout,
    isSplit: Bool = false,
    displayScale: Double = 3.0,
    containerHeightOverrides: [String: Double] = [:]
  ) -> [CSkinPlacedCell] {
    guard !nodes.isEmpty, !containerRect.isEmpty else { return [] }
    let rootVertical: Bool
    switch nodes[0] {
    case .hStack: rootVertical = true
    case .vStack: rootVertical = false
    case .cell: rootVertical = false
    }
    var result: [CSkinPlacedCell] = []
    layoutSequence(
      nodes: nodes,
      rect: containerRect,
      vertical: rootVertical,
      layout: layout,
      isSplit: isSplit,
      displayScale: max(1.0, displayScale),
      containerHeightOverrides: containerHeightOverrides,
      into: &result
    )
    return result
  }

  /// Computes `visualRect` inside `touchRect` using a button's optional `bounds`.
  public static func resolveVisualRect(touchRect: CSkinRect, bounds: CSkinBounds?) -> CSkinRect {
    guard let bounds = bounds else { return touchRect }
    let bw = bounds.width?.resolve(parentSpan: touchRect.width) ?? touchRect.width
    let bh = bounds.height?.resolve(parentSpan: touchRect.height) ?? touchRect.height

    let bx: Double
    switch bounds.alignment {
    case .leftTop, .left, .leftBottom:
      bx = touchRect.x
    case .centerTop, .center, .centerBottom:
      bx = touchRect.x + (touchRect.width - bw) / 2.0
    case .rightTop, .right, .rightBottom:
      bx = touchRect.x + touchRect.width - bw
    }

    let by: Double
    switch bounds.alignment {
    case .leftTop, .centerTop, .rightTop:
      by = touchRect.y
    case .left, .center, .right:
      by = touchRect.y + (touchRect.height - bh) / 2.0
    case .leftBottom, .centerBottom, .rightBottom:
      by = touchRect.y + touchRect.height - bh
    }

    return CSkinRect(x: bx, y: by, width: bw, height: bh)
  }

  /// Computes sublayer drawing frame inside `visualRect` applying `insets`, `center` (relative to `visualRect`), and `offset`.
  public static func resolveLayerRect(
    visualRect: CSkinRect,
    insets: CSkinInsets,
    center: CSkinPoint?,
    offset: CSkinPoint?
  ) -> CSkinRect {
    var rect = visualRect.inset(by: insets)
    guard !rect.isEmpty else { return .zero }

    if let center = center {
      if let cx = center.x {
        rect.x = visualRect.x + visualRect.width * cx - rect.width / 2.0
      }
      if let cy = center.y {
        rect.y = visualRect.y + visualRect.height * cy - rect.height / 2.0
      }
    }

    if let offset = offset {
      rect.x += offset.resolvedX
      rect.y += offset.resolvedY
    }

    return rect
  }

  /// Calculates placement of a 2D `hintSymbolsGridStyle` panel and its cells relative to `keyRect`
  /// in keyboard root coordinates, clamping horizontally within `[edgeMargin, containerWidth - panelWidth - edgeMargin]`
  /// and vertically when `checkIfOverflowsParentHeight` is true.
  public static func calculateHintGrid(
    grid: CSkinHintSymbolsGridStyle,
    keyRect: CSkinRect,
    containerBounds: CSkinRect,
    edgeMargin: Double = 4.0
  ) -> CSkinPlacedHintGrid? {
    let rows = grid.symbolRows.filter { !$0.isEmpty }
    guard !rows.isEmpty else { return nil }
    let cols = rows.map(\.count).max() ?? 0
    guard cols > 0 else { return nil }

    let cw = grid.size?.width?.resolve(parentSpan: keyRect.width) ?? keyRect.width
    let ch = grid.size?.height?.resolve(parentSpan: keyRect.height) ?? keyRect.height
    let hs = grid.spacing.horizontal
    let vs = grid.spacing.vertical
    let ins = grid.insets

    let panelW = Double(cols) * cw + Double(max(0, cols - 1)) * hs + ins.left + ins.right
    let panelH = Double(rows.count) * ch + Double(max(0, rows.count - 1)) * vs + ins.top + ins.bottom

    var px = keyRect.x + (keyRect.width - panelW) / 2.0 + grid.offset.resolvedX
    var py = keyRect.y - panelH - 6.0 + grid.offset.resolvedY

    if let anchor = grid.anchor,
       anchor.row >= 0, anchor.row < rows.count,
       anchor.col >= 0, anchor.col < cols
    {
      let ax = ins.left + Double(anchor.col) * (cw + hs) + cw / 2.0
      let ay = ins.top + Double(anchor.row) * (ch + vs) + ch / 2.0
      px = keyRect.midX - ax + grid.offset.resolvedX
      py = keyRect.midY - ay + grid.offset.resolvedY
    }

    // Clamp horizontally within keyboard bounds so edge keys never clip off-screen
    let minX = containerBounds.minX + edgeMargin
    let maxX = max(minX, containerBounds.maxX - panelW - edgeMargin)
    px = min(max(px, minX), maxX)

    // Prevent overflowing above keyboard view (iOS clips outside UIInputViewController.view)
    if grid.checkIfOverflowsParentHeight, py < containerBounds.minY + edgeMargin {
      py = containerBounds.minY + edgeMargin
    }

    let panelRect = CSkinRect(x: px, y: py, width: panelW, height: panelH)

    var cellRects: [[CSkinRect]] = []
    for ri in 0..<rows.count {
      var rowRects: [CSkinRect] = []
      for ci in 0..<rows[ri].count {
        let r = CSkinRect(
          x: px + ins.left + Double(ci) * (cw + hs),
          y: py + ins.top + Double(ri) * (ch + vs),
          width: cw,
          height: ch
        )
        rowRects.append(r)
      }
      cellRects.append(rowRects)
    }

    let initialSelected: CSkinGridCell
    if let sel = grid.selected,
       sel.row >= 0, sel.row < rows.count,
       sel.col >= 0, sel.col < rows[sel.row].count,
       rows[sel.row][sel.col] != nil
    {
      initialSelected = sel
    } else {
      initialSelected = CSkinGridCell(row: 0, col: 0)
    }

    return CSkinPlacedHintGrid(
      panelRect: panelRect,
      cellRects: cellRects,
      cellStyleNames: rows,
      initialSelected: initialSelected
    )
  }

  // MARK: - Private Recursive Allocation

  private static func layoutSequence(
    nodes: [CSkinLayoutNode],
    rect: CSkinRect,
    vertical: Bool,
    layout: CSkinKeyboardLayout,
    isSplit: Bool,
    displayScale: Double,
    containerHeightOverrides: [String: Double],
    into result: inout [CSkinPlacedCell]
  ) {
    let total = vertical ? rect.height : rect.width
    var rawSizes: [Double?] = []
    rawSizes.reserveCapacity(nodes.count)

    for node in nodes {
      if vertical {
        switch node {
        case .hStack(let style, _), .vStack(let style, _):
          if let styleName = style, let overrideH = containerHeightOverrides[styleName] {
            rawSizes.append(max(0, overrideH))
            continue
          }
        case .cell:
          break
        }
      }
      let sizeSpec: CSkinSize?
      switch node {
      case .cell(let name):
        if let btn = layout.buttons[name] {
          if isSplit, case .value(let splitSize) = btn.split?.size {
            sizeSpec = splitSize
          } else {
            sizeSpec = btn.size
          }
        } else if let coll = layout.collections[name] {
          sizeSpec = coll.size
        } else {
          sizeSpec = layout.containerSizes[name]
        }
      case .hStack(let style, _), .vStack(let style, _):
        sizeSpec = style.flatMap { layout.containerSizes[$0] }
      }

      let dim = vertical ? sizeSpec?.height : sizeSpec?.width
      rawSizes.append(dim?.resolve(parentSpan: total))
    }

    let fixedSum = rawSizes.compactMap { $0 }.reduce(0, +)
    let autoCount = rawSizes.filter { $0 == nil }.count
    let autoSpan = autoCount > 0 ? max(0, total - fixedSum) / Double(autoCount) : 0
    let unrounded = rawSizes.map { $0 ?? autoSpan }
    let snapped = distributePixels(spans: unrounded, total: total, scale: displayScale)

    var cursor = vertical ? rect.y : rect.x
    for (node, span) in zip(nodes, snapped) {
      let childRect = vertical
        ? CSkinRect(x: rect.x, y: cursor, width: rect.width, height: span)
        : CSkinRect(x: cursor, y: rect.y, width: span, height: rect.height)
      cursor += span

      switch node {
      case .cell(let name):
        let bounds = layout.buttons[name]?.bounds
        let visual = resolveVisualRect(touchRect: childRect, bounds: bounds)
        result.append(CSkinPlacedCell(name: name, touchRect: childRect, visualRect: visual))
      case .hStack(_, let subviews):
        layoutSequence(
          nodes: subviews,
          rect: childRect,
          vertical: false,
          layout: layout,
          isSplit: isSplit,
          displayScale: displayScale,
          containerHeightOverrides: containerHeightOverrides,
          into: &result
        )
      case .vStack(_, let subviews):
        layoutSequence(
          nodes: subviews,
          rect: childRect,
          vertical: true,
          layout: layout,
          isSplit: isSplit,
          displayScale: displayScale,
          containerHeightOverrides: containerHeightOverrides,
          into: &result
        )
      }
    }
  }

  /// Snaps spans to `1 / scale` pixel boundaries and distributes rounding remainder across leading elements
  /// so rows/columns fill `total` seamlessly without 1px subpixel seams.
  private static func distributePixels(spans: [Double], total: Double, scale: Double) -> [Double] {
    guard !spans.isEmpty else { return [] }
    let totalPixels = Int((total * scale).rounded())
    var intSpans = spans.map { max(0, Int(floor($0 * scale))) }
    let sumPixels = intSpans.reduce(0, +)
    let remainder = totalPixels - sumPixels

    if remainder > 0 && abs(remainder) <= spans.count {
      for i in 0..<min(remainder, intSpans.count) {
        intSpans[i] += 1
      }
      return intSpans.map { Double($0) / scale }
    }
    return spans
  }
}
