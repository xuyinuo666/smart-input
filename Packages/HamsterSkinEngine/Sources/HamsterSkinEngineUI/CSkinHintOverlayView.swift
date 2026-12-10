#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import UIKit

/// Overlay host inside `CSkinKeyboardRootView` that renders:
/// 1. Short-press `hintStyle` pop-up bubbles
/// 2. Long-press 2D `hintSymbolsGridStyle` drag-selectable grids (e.g. `iOS26-T9` T9 keys & `.,:`)
/// 3. Long-press 1D `hintSymbolsStyle` single-row popups
public final class CSkinHintOverlayView: UIView {
  private enum ActiveMode {
    case none
    case bubble
    case grid(
      spec: CSkinHintSymbolsGridStyle,
      placed: CSkinPlacedHintGrid,
      selectedCell: CSkinGridCell,
      anchorTouchPoint: CGPoint,
      layout: CSkinKeyboardLayout,
      context: CSkinRuntimeContext,
      package: CSkinPackage?,
      appearance: CSkinAppearance
    )
    case row(
      spec: CSkinHintSymbolsStyle,
      panelRect: CGRect,
      cellRects: [CGRect],
      selectedIndex: Int,
      layout: CSkinKeyboardLayout,
      context: CSkinRuntimeContext,
      package: CSkinPackage?,
      appearance: CSkinAppearance
    )
  }

  private let assetCache: CSkinAssetCache
  private var activeMode: ActiveMode = .none
  private var panelContainerView: UIView?

  public var isShowingInteractiveSymbols: Bool {
    switch activeMode {
    case .grid, .row: return true
    case .none, .bubble: return false
    }
  }

  public init(assetCache: CSkinAssetCache) {
    self.assetCache = assetCache
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    isOpaque = false
    backgroundColor = .clear
    clipsToBounds = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - Short-Press Bubble (`hintStyle`)

  public func showBubble(
    hintStyle: CSkinHintStyle,
    keyVisualRect: CGRect,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance
  ) {
    dismiss()

    let w = CGFloat(hintStyle.size?.width?.resolve(parentSpan: Double(keyVisualRect.width)) ?? Double(keyVisualRect.width))
    let h = CGFloat(hintStyle.size?.height?.resolve(parentSpan: Double(keyVisualRect.height)) ?? Double(keyVisualRect.height))

    var x = keyVisualRect.midX - w / 2.0
    var y = keyVisualRect.minY - h - 6.0

    let margin: CGFloat = 4.0
    x = min(max(x, margin), max(margin, bounds.width - w - margin))
    if hintStyle.checkIfOverflowsParentHeight, y < margin {
      y = margin
    }

    let container = UIView(frame: CGRect(x: x, y: y, width: w, height: h))
    container.isUserInteractionEnabled = false
    container.backgroundColor = .clear

    renderSubStyles(
      into: container,
      visualRect: container.bounds,
      backgroundStyleName: hintStyle.backgroundStyle,
      foregroundStyleNames: hintStyle.foregroundStyleNames,
      highlighted: false,
      layout: layout,
      context: context,
      package: package,
      appearance: appearance
    )

    addSubview(container)
    panelContainerView = container
    activeMode = .bubble
  }

  // MARK: - Long-Press 2D Grid (`hintSymbolsGridStyle`)

  public func showHintGrid(
    grid: CSkinHintSymbolsGridStyle,
    keyVisualRect: CGRect,
    touchPointInOverlay: CGPoint,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance
  ) {
    dismiss()
    guard let placed = CSkinLayoutCalculator.calculateHintGrid(
      grid: grid,
      keyRect: CSkinRect(cgRect: keyVisualRect),
      containerBounds: CSkinRect(cgRect: bounds)
    ) else { return }

    activeMode = .grid(
      spec: grid,
      placed: placed,
      selectedCell: placed.initialSelected,
      anchorTouchPoint: touchPointInOverlay,
      layout: layout,
      context: context,
      package: package,
      appearance: appearance
    )
    rebuildInteractivePanel()
  }

  // MARK: - Long-Press 1D Row (`hintSymbolsStyle`)

  public func showHintSymbolsRow(
    row: CSkinHintSymbolsStyle,
    keyVisualRect: CGRect,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance
  ) {
    dismiss()
    guard !row.symbolStyles.isEmpty else { return }

    let cw = CGFloat(row.size?.width?.resolve(parentSpan: Double(keyVisualRect.width)) ?? Double(keyVisualRect.width))
    let ch = CGFloat(row.size?.height?.resolve(parentSpan: Double(keyVisualRect.height)) ?? Double(keyVisualRect.height))
    let ins = row.insets.uiEdgeInsets
    let panelW = CGFloat(row.symbolStyles.count) * cw + ins.left + ins.right
    let panelH = ch + ins.top + ins.bottom

    let margin: CGFloat = 4.0
    var px = keyVisualRect.midX - panelW / 2.0
    var py = keyVisualRect.minY - panelH - 6.0
    px = min(max(px, margin), max(margin, bounds.width - panelW - margin))
    if row.checkIfOverflowsParentHeight, py < margin {
      py = margin
    }

    let panelRect = CGRect(x: px, y: py, width: panelW, height: panelH)
    var cellRects: [CGRect] = []
    for idx in 0..<row.symbolStyles.count {
      cellRects.append(CGRect(x: px + ins.left + CGFloat(idx) * cw, y: py + ins.top, width: cw, height: ch))
    }

    let clampedIndex = min(max(0, row.selectedIndex), row.symbolStyles.count - 1)
    activeMode = .row(
      spec: row,
      panelRect: panelRect,
      cellRects: cellRects,
      selectedIndex: clampedIndex,
      layout: layout,
      context: context,
      package: package,
      appearance: appearance
    )
    rebuildInteractivePanel()
  }

  // MARK: - Drag Selection & Release

  public func updateSelection(forTouchPoint pointInOverlay: CGPoint) {
    switch activeMode {
    case .grid(let spec, let placed, let currentCell, let anchorPoint, let layout, let context, let package, let appearance):
      let dx = Double(pointInOverlay.x - anchorPoint.x)
      let dy = Double(pointInOverlay.y - anchorPoint.y)

      // Direct hit-test inside cell rects takes priority when finger enters panel directly
      var nextCell: CSkinGridCell?
      for (ri, rowRects) in placed.cellRects.enumerated() {
        for (ci, rect) in rowRects.enumerated() {
          if rect.cgRect.contains(pointInOverlay), placed.cellStyleNames[ri][ci] != nil {
            nextCell = CSkinGridCell(row: ri, col: ci)
            break
          }
        }
        if nextCell != nil { break }
      }

      // Relative displacement selection using moveThreshold & moveStep
      if nextCell == nil {
        let distance = hypot(dx, dy)
        if distance >= spec.moveThreshold {
          let cellW = placed.cellRects.first?.first?.width ?? 38
          let cellH = placed.cellRects.first?.first?.height ?? 40
          let stepX = max(8, spec.moveStep?.horizontal ?? (cellW + spec.spacing.horizontal))
          let stepY = max(8, spec.moveStep?.vertical ?? (cellH + spec.spacing.vertical))
          let colDelta = Int((dx / stepX).rounded())
          let rowDelta = Int((dy / stepY).rounded())
          let targetRow = min(max(0, placed.initialSelected.row + rowDelta), placed.cellStyleNames.count - 1)
          let maxCol = max(0, placed.cellStyleNames[targetRow].count - 1)
          let targetCol = min(max(0, placed.initialSelected.col + colDelta), maxCol)
          if placed.cellStyleNames[targetRow][targetCol] != nil {
            nextCell = CSkinGridCell(row: targetRow, col: targetCol)
          }
        } else {
          nextCell = placed.initialSelected
        }
      }

      if let resolved = nextCell, resolved != currentCell {
        activeMode = .grid(
          spec: spec,
          placed: placed,
          selectedCell: resolved,
          anchorTouchPoint: anchorPoint,
          layout: layout,
          context: context,
          package: package,
          appearance: appearance
        )
        rebuildInteractivePanel()
      }

    case .row(let spec, let panelRect, let cellRects, let currentIndex, let layout, let context, let package, let appearance):
      var bestIdx = currentIndex
      var bestDist = CGFloat.greatestFiniteMagnitude
      for (idx, rect) in cellRects.enumerated() {
        let dist = abs(pointInOverlay.x - rect.midX)
        if dist < bestDist {
          bestDist = dist
          bestIdx = idx
        }
      }
      if bestIdx != currentIndex {
        activeMode = .row(
          spec: spec,
          panelRect: panelRect,
          cellRects: cellRects,
          selectedIndex: bestIdx,
          layout: layout,
          context: context,
          package: package,
          appearance: appearance
        )
        rebuildInteractivePanel()
      }

    case .none, .bubble:
      break
    }
  }

  /// Resolves the currently selected cell's `CSkinAction` and dismisses the popup.
  public func commitSelectionAndDismiss() -> CSkinAction? {
    defer { dismiss() }
    switch activeMode {
    case .grid(_, let placed, let sel, _, let layout, let context, _, _):
      guard sel.row >= 0, sel.row < placed.cellStyleNames.count,
            sel.col >= 0, sel.col < placed.cellStyleNames[sel.row].count,
            let cellName = placed.cellStyleNames[sel.row][sel.col],
            let button = layout.buttons[cellName]
      else { return nil }
      return CSkinStateResolver.resolve(button: button, context: context).action

    case .row(let spec, _, _, let selIdx, let layout, let context, _, _):
      guard selIdx >= 0, selIdx < spec.symbolStyles.count,
            let button = layout.buttons[spec.symbolStyles[selIdx]]
      else { return nil }
      return CSkinStateResolver.resolve(button: button, context: context).action

    case .none, .bubble:
      return nil
    }
  }

  public func dismiss() {
    panelContainerView?.removeFromSuperview()
    panelContainerView = nil
    activeMode = .none
  }

  // MARK: - Internal Rendering

  private func rebuildInteractivePanel() {
    panelContainerView?.removeFromSuperview()
    panelContainerView = nil

    switch activeMode {
    case .grid(let spec, let placed, let sel, _, let layout, let context, let package, let appearance):
      let panelRect = placed.panelRect.cgRect
      let container = UIView(frame: panelRect)
      container.isUserInteractionEnabled = false
      container.backgroundColor = .clear

      if let bgName = spec.backgroundStyle, let bgStyle = layout.subStyles[bgName],
         let bgView = CSkinSubStyleViewFactory.makeView(
           style: bgStyle,
           highlighted: false,
           context: context,
           package: package,
           appearance: appearance,
           assetCache: assetCache
         )
      {
        bgView.frame = CSkinLayoutCalculator.resolveLayerRect(
          visualRect: CSkinRect(cgRect: container.bounds),
          insets: bgStyle.insets,
          center: bgStyle.center,
          offset: bgStyle.offset
        ).cgRect
        container.addSubview(bgView)
      }

      for (ri, rowNames) in placed.cellStyleNames.enumerated() {
        for (ci, maybeName) in rowNames.enumerated() {
          guard let cellName = maybeName, let cellBtn = layout.buttons[cellName] else { continue }
          let globalRect = placed.cellRects[ri][ci].cgRect
          let localRect = CGRect(
            x: globalRect.origin.x - panelRect.origin.x,
            y: globalRect.origin.y - panelRect.origin.y,
            width: globalRect.width,
            height: globalRect.height
          )
          let isSelected = (ri == sel.row && ci == sel.col)

          if isSelected, let selBgName = spec.selectedBackgroundStyle, let selBgStyle = layout.subStyles[selBgName],
             let selView = CSkinSubStyleViewFactory.makeView(
               style: selBgStyle,
               highlighted: true,
               context: context,
               package: package,
               appearance: appearance,
               assetCache: assetCache
             )
          {
            selView.frame = CSkinLayoutCalculator.resolveLayerRect(
              visualRect: CSkinRect(cgRect: localRect),
              insets: selBgStyle.insets,
              center: selBgStyle.center,
              offset: selBgStyle.offset
            ).cgRect
            container.addSubview(selView)
          }

          let resolved = CSkinStateResolver.resolve(button: cellBtn, context: context)
          renderSubStyles(
            into: container,
            visualRect: localRect,
            backgroundStyleName: resolved.backgroundStyle,
            foregroundStyleNames: resolved.foregroundStyle,
            highlighted: isSelected,
            layout: layout,
            context: context,
            package: package,
            appearance: appearance
          )
        }
      }

      addSubview(container)
      panelContainerView = container

    case .row(let spec, let panelRect, let cellRects, let selIdx, let layout, let context, let package, let appearance):
      let container = UIView(frame: panelRect)
      container.isUserInteractionEnabled = false
      container.backgroundColor = .clear

      if let bgName = spec.backgroundStyle, let bgStyle = layout.subStyles[bgName],
         let bgView = CSkinSubStyleViewFactory.makeView(
           style: bgStyle,
           highlighted: false,
           context: context,
           package: package,
           appearance: appearance,
           assetCache: assetCache
         )
      {
        bgView.frame = CSkinLayoutCalculator.resolveLayerRect(
          visualRect: CSkinRect(cgRect: container.bounds),
          insets: bgStyle.insets,
          center: bgStyle.center,
          offset: bgStyle.offset
        ).cgRect
        container.addSubview(bgView)
      }

      for (idx, cellName) in spec.symbolStyles.enumerated() {
        guard let cellBtn = layout.buttons[cellName] else { continue }
        let globalRect = cellRects[idx]
        let localRect = CGRect(
          x: globalRect.origin.x - panelRect.origin.x,
          y: globalRect.origin.y - panelRect.origin.y,
          width: globalRect.width,
          height: globalRect.height
        )
        let isSelected = (idx == selIdx)

        if isSelected, let selBgName = spec.selectedBackgroundStyle, let selBgStyle = layout.subStyles[selBgName],
           let selView = CSkinSubStyleViewFactory.makeView(
             style: selBgStyle,
             highlighted: true,
             context: context,
             package: package,
             appearance: appearance,
             assetCache: assetCache
           )
        {
          selView.frame = CSkinLayoutCalculator.resolveLayerRect(
            visualRect: CSkinRect(cgRect: localRect),
            insets: selBgStyle.insets,
            center: selBgStyle.center,
            offset: selBgStyle.offset
          ).cgRect
          container.addSubview(selView)
        }

        let resolved = CSkinStateResolver.resolve(button: cellBtn, context: context)
        renderSubStyles(
          into: container,
          visualRect: localRect,
          backgroundStyleName: resolved.backgroundStyle,
          foregroundStyleNames: resolved.foregroundStyle,
          highlighted: isSelected,
          layout: layout,
          context: context,
          package: package,
          appearance: appearance
        )
      }

      addSubview(container)
      panelContainerView = container

    case .none, .bubble:
      break
    }
  }

  private func renderSubStyles(
    into container: UIView,
    visualRect: CGRect,
    backgroundStyleName: String?,
    foregroundStyleNames: [String],
    highlighted: Bool,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance
  ) {
    let vRect = CSkinRect(cgRect: visualRect)

    if let bgName = backgroundStyleName, let bgStyle = layout.subStyles[bgName],
       let bgView = CSkinSubStyleViewFactory.makeView(
         style: bgStyle,
         highlighted: highlighted,
         context: context,
         package: package,
         appearance: appearance,
         assetCache: assetCache
       )
    {
      bgView.frame = CSkinLayoutCalculator.resolveLayerRect(
        visualRect: vRect,
        insets: bgStyle.insets,
        center: bgStyle.center,
        offset: bgStyle.offset
      ).cgRect
      container.addSubview(bgView)
    }

    for fgName in foregroundStyleNames {
      guard let fgStyle = layout.subStyles[fgName],
            let fgView = CSkinSubStyleViewFactory.makeView(
              style: fgStyle,
              highlighted: highlighted,
              context: context,
              package: package,
              appearance: appearance,
              assetCache: assetCache
            )
      else { continue }
      fgView.frame = CSkinLayoutCalculator.resolveLayerRect(
        visualRect: vRect,
        insets: fgStyle.insets,
        center: fgStyle.center,
        offset: fgStyle.offset
      ).cgRect
      container.addSubview(fgView)
    }
  }
}
#endif
