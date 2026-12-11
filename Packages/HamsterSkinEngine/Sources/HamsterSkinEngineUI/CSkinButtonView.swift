#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import QuartzCore
import UIKit

/// Interactive Schema v2 button view (`type: button`).
///
/// Honors every Schema v2 & `iOS26-T9` rule:
/// - Touch frame (`bounds`) vs visual frame (`buttonNode.bounds` alignment/sizing)
/// - Multi-layer `foregroundStyle` (e.g., `t9Key1` 4-layer `center.x` punctuation labels)
/// - `disabled: true` reserves hit area to prevent touch bleed to neighbor keys, swallows all gestures/feedback, and applies NO automatic alpha dimming
/// - Vertical-only swipe recognition (`swipeUpAction`/`swipeDownAction`, swaps foreground during drag)
/// - `repeatAction` timer (stops immediately if button transitions to `disabled: true`)
/// - Long-press `hintSymbolsGridStyle` / `hintSymbolsStyle` & short-press `hintStyle` bubble
/// - Spacebar horizontal cursor drag when `action == .space`
/// - `keyStrikeAnim` (`transform` w/ `holdUntilRelease`, `completePressOnTap`, `releaseTiming`) & `scale` animations
public final class CSkinButtonView: UIView {
  public enum ActiveSwipeDirection {
    case none
    case up
    case down
  }

  public let buttonNode: CSkinButtonNode
  public private(set) var resolvedState: CSkinResolvedButtonState

  private let keyboardLayout: CSkinKeyboardLayout
  private weak var skinPackage: CSkinPackage?
  private let appearance: CSkinAppearance
  private let assetCache: CSkinAssetCache
  private var runtimeContext: CSkinRuntimeContext

  private let visualContainerView = UIView(frame: .zero)
  private var namedSublayers: [String: CALayer] = [:]
  private let animationRunner = CSkinAnimationRunner()

  // Gesture state
  private var isPressed = false
  private var touchDownPoint: CGPoint = .zero
  private var activeSwipe: ActiveSwipeDirection = .none
  private var didTriggerRepeat = false
  private var didOpenHintOverlay = false
  private var isSpaceDragging = false
  private var lastSpaceDragX: CGFloat = 0
  private var spaceDragAccumulator: CGFloat = 0
  private var lastSpaceDragEmitTime: TimeInterval = 0

  private var longPressTimer: Timer?
  private var repeatTimer: Timer?

  public var swipeThreshold: CGFloat = 20
  public var spaceDragSensitivity: CGFloat = 10
  public var longPressDelay: TimeInterval = 0.35
  public var repeatInterval: TimeInterval = 0.085

  // Callbacks wired by CSkinKeyboardRootView
  public var onAction: ((CSkinAction, String) -> Void)?
  public var onRepeatAction: ((CSkinAction, String) -> Void)?
  public var onPressFeedback: ((CSkinAction?) -> Void)?
  public var onSpaceDragOffset: ((Int) -> Void)?
  public var onShowHintBubble: ((CSkinHintStyle, CGRect) -> Void)?
  public var onShowHintGrid: ((CSkinHintSymbolsGridStyle, CGRect, CGPoint) -> Void)?
  public var onShowHintRow: ((CSkinHintSymbolsStyle, CGRect) -> Void)?
  public var onUpdateHintSelection: ((CGPoint) -> Void)?
  public var onCommitHintSelection: (() -> CSkinAction?)?
  public var onDismissHintOverlay: (() -> Void)?

  public init(
    buttonNode: CSkinButtonNode,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance,
    assetCache: CSkinAssetCache
  ) {
    self.buttonNode = buttonNode
    self.keyboardLayout = layout
    self.runtimeContext = context
    self.skinPackage = package
    self.appearance = appearance
    self.assetCache = assetCache
    self.resolvedState = CSkinStateResolver.resolve(button: buttonNode, context: context)

    super.init(frame: .zero)
    isOpaque = false
    backgroundColor = .clear
    isMultipleTouchEnabled = false

    // Always keep user interaction enabled so `disabled: true` buttons swallow touches
    // and prevent accidental touch bleed to adjacent keys.
    isUserInteractionEnabled = true

    visualContainerView.isUserInteractionEnabled = false
    visualContainerView.isOpaque = false
    visualContainerView.backgroundColor = .clear
    addSubview(visualContainerView)

    rebuildVisualLayers()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    longPressTimer?.invalidate()
    repeatTimer?.invalidate()
  }

  public override func removeFromSuperview() {
    invalidateTimers()
    animationRunner.cancelAll(buttonLayer: visualContainerView.layer, namedSublayers: namedSublayers)
    super.removeFromSuperview()
  }

  private func untransformedVisualRect() -> CGRect {
    let localTouchRect = CSkinRect(x: 0, y: 0, width: Double(bounds.width), height: Double(bounds.height))
    return CSkinLayoutCalculator.resolveVisualRect(touchRect: localTouchRect, bounds: buttonNode.bounds).cgRect
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    let newVisualRect = untransformedVisualRect()
    let newBounds = CGRect(origin: .zero, size: newVisualRect.size)
    let newCenter = CGPoint(x: newVisualRect.midX, y: newVisualRect.midY)
    if visualContainerView.bounds != newBounds {
      visualContainerView.bounds = newBounds
    }
    if visualContainerView.center != newCenter {
      visualContainerView.center = newCenter
    }
    layoutVisualSublayers()
  }

  /// Visual rect in `superview` or target coordinate space.
  public func visualRect(in targetView: UIView?) -> CGRect {
    convert(untransformedVisualRect(), to: targetView)
  }

  /// Currently rendered text strings across all foreground text layers (useful for accessibility & snapshot verification).
  public var visibleTexts: [String] {
    visualContainerView.subviews.compactMap { ($0 as? UILabel)?.text }.filter { !$0.isEmpty }
  }

  /// Exercises the real `touchesEnded` action dispatch path for automated UIKit tests.
  public func simulateTapForTesting() {
    guard !resolvedState.disabled else { return }
    isPressed = true
    activeSwipe = .none
    didOpenHintOverlay = false
    isSpaceDragging = false
    didTriggerRepeat = false
    onPressFeedback?(resolvedState.action)
    touchesEnded([], with: nil)
  }

  /// Re-evaluates Schema v2 4-layer state overrides in-place without recreating the view.
  public func updateRuntimeContext(_ newContext: CSkinRuntimeContext) {
    let oldContext = runtimeContext
    runtimeContext = newContext
    let newState = CSkinStateResolver.resolve(button: buttonNode, context: newContext)

    let needsVariableRefresh = containsDynamicVariable(in: newState.foregroundStyle)
      && (oldContext.returnKeyTypeRawValue != newContext.returnKeyTypeRawValue
        || oldContext.rimeSchemaName != newContext.rimeSchemaName
        || oldContext.rimePreedit != newContext.rimePreedit
        || oldContext.rimeFirstCandidate != newContext.rimeFirstCandidate
        || oldContext.rimeFirstCandidateComment != newContext.rimeFirstCandidateComment)

    guard newState != resolvedState || needsVariableRefresh else { return }

    resolvedState = newState
    if resolvedState.disabled {
      // Immediately cancel any active repeat/highlight/animation if key became disabled mid-press
      cancelActiveInteraction()
    }
    rebuildVisualLayers()
  }

  // MARK: - Touch Handling

  public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    // Pure decorative/spacer disabled buttons (no action) should pass through touches so
    // adjacent toolbar icons (≡ / ⌄) can claim expanded hit-testing near screen edges.
    if resolvedState.disabled && resolvedState.action == nil {
      return false
    }
    if !resolvedState.disabled && bounds.width > 0 && bounds.width <= 68 && bounds.height > 0 && bounds.height <= 64 {
      return bounds.insetBy(dx: -10, dy: -8).contains(point)
    }
    return super.point(inside: point, with: event)
  }

  public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    // Disabled button silently swallows touch without visual/haptic/action feedback
    guard !resolvedState.disabled, let touch = touches.first else { return }

    invalidateTimers()
    isPressed = true
    activeSwipe = .none
    didTriggerRepeat = false
    didOpenHintOverlay = false
    isSpaceDragging = false
    spaceDragAccumulator = 0
    touchDownPoint = touch.location(in: self)
    lastSpaceDragX = touchDownPoint.x

    onPressFeedback?(resolvedState.action)
    rebuildVisualLayers()

    let animations = resolvedAnimations()
    if !animations.isEmpty {
      animationRunner.triggerPress(
        animations: animations,
        buttonLayer: visualContainerView.layer,
        namedSublayers: namedSublayers
      )
    }

    // Show short-press bubble if configured
    if let hintName = resolvedState.hintStyle, let hint = keyboardLayout.hints[hintName] {
      onShowHintBubble?(hint, untransformedVisualRect())
    }

    // Schedule long-press timer for hintSymbolsGridStyle / hintSymbolsStyle / repeatAction / spacebar cursor drag
    let hasHintGrid = resolvedState.hintSymbolsGridStyle.flatMap { keyboardLayout.hintSymbolGrids[$0] }?.hasNonEmptyCells == true
    let hasHintRow = resolvedState.hintSymbolsStyle.flatMap { keyboardLayout.hintSymbols[$0] } != nil
    let hasRepeat = resolvedState.repeatAction != nil
    let isSpace = resolvedState.action == .space

    if hasHintGrid || hasHintRow || hasRepeat || isSpace {
      let delay = hasRepeat ? 0.35 : longPressDelay
      longPressTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.handleLongPressTriggered()
        }
      }
    }
  }

  public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isPressed, !resolvedState.disabled, let touch = touches.first else { return }
    let pt = touch.location(in: self)

    if didOpenHintOverlay {
      onUpdateHintSelection?(pt)
      return
    }

    if isSpaceDragging {
      let deltaX = pt.x - lastSpaceDragX
      lastSpaceDragX = pt.x
      spaceDragAccumulator += deltaX
      let step = max(12, spaceDragSensitivity)
      let now = CACurrentMediaTime()
      if abs(spaceDragAccumulator) >= step && (now - lastSpaceDragEmitTime) >= 0.04 {
        let dir = spaceDragAccumulator > 0 ? 1 : -1
        spaceDragAccumulator = 0
        lastSpaceDragEmitTime = now
        onSpaceDragOffset?(dir)
      }
      return
    }

    // Schema v2 ONLY recognizes vertical swipes (|dy| >= threshold && |dy| > |dx|)
    let dx = pt.x - touchDownPoint.x
    let dy = pt.y - touchDownPoint.y

    let nextSwipe: ActiveSwipeDirection
    if abs(dy) >= swipeThreshold && abs(dy) > abs(dx) {
      if dy < 0 && resolvedState.swipeUpAction != nil {
        nextSwipe = .up
      } else if dy > 0 && resolvedState.swipeDownAction != nil {
        nextSwipe = .down
      } else {
        nextSwipe = .none
      }
    } else {
      nextSwipe = .none
    }

    if nextSwipe != .none {
      longPressTimer?.invalidate()
      longPressTimer = nil
      onDismissHintOverlay?()
    }

    if nextSwipe != activeSwipe {
      activeSwipe = nextSwipe
      rebuildVisualLayers()
    }
  }

  public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isPressed else { return }
    let wasDisabled = resolvedState.disabled
    let swipe = activeSwipe
    let openedHint = didOpenHintOverlay
    let wasSpaceDrag = isSpaceDragging
    let triggeredRepeat = didTriggerRepeat

    finishVisualPress()

    guard !wasDisabled else { return }

    if openedHint {
      if let selectedAction = onCommitHintSelection?() {
        onAction?(selectedAction, buttonNode.name)
      }
      return
    }

    onDismissHintOverlay?()

    if wasSpaceDrag || triggeredRepeat {
      return
    }

    switch swipe {
    case .up:
      if let upAction = resolvedState.swipeUpAction {
        onAction?(upAction, buttonNode.name)
      }
    case .down:
      if let downAction = resolvedState.swipeDownAction {
        onAction?(downAction, buttonNode.name)
      }
    case .none:
      if let tapAction = resolvedState.action {
        onAction?(tapAction, buttonNode.name)
      }
    }
  }

  public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    cancelActiveInteraction()
  }

  // MARK: - Long-Press & Repeat Timers

  private func handleLongPressTriggered() {
    guard isPressed, !resolvedState.disabled, activeSwipe == .none else { return }

    // 1. Long-press 2D grid takes priority over 1D row
    if let gridName = resolvedState.hintSymbolsGridStyle,
       let grid = keyboardLayout.hintSymbolGrids[gridName],
       grid.hasNonEmptyCells
    {
      didOpenHintOverlay = true
      onShowHintGrid?(grid, untransformedVisualRect(), touchDownPoint)
      return
    }

    // 2. Long-press 1D row
    if let rowName = resolvedState.hintSymbolsStyle,
       let row = keyboardLayout.hintSymbols[rowName]
    {
      didOpenHintOverlay = true
      onShowHintRow?(row, untransformedVisualRect())
      return
    }

    // 3. Repeat action (e.g. backspace)
    if let repAction = resolvedState.repeatAction {
      didTriggerRepeat = true
      onRepeatAction?(repAction, buttonNode.name)
      repeatTimer = Timer.scheduledTimer(withTimeInterval: repeatInterval, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self = self, self.isPressed, !self.resolvedState.disabled,
                let act = self.resolvedState.repeatAction
          else {
            self?.invalidateTimers()
            return
          }
          self.onRepeatAction?(act, self.buttonNode.name)
        }
      }
      return
    }

    // 4. Spacebar cursor drag
    if resolvedState.action == .space {
      isSpaceDragging = true
      spaceDragAccumulator = 0
    }
  }

  private func finishVisualPress() {
    invalidateTimers()
    isPressed = false
    activeSwipe = .none
    didOpenHintOverlay = false
    isSpaceDragging = false
    didTriggerRepeat = false

    rebuildVisualLayers()

    let animations = resolvedAnimations()
    if !animations.isEmpty {
      animationRunner.triggerRelease(
        animations: animations,
        buttonLayer: visualContainerView.layer,
        namedSublayers: namedSublayers
      )
    }
  }

  private func cancelActiveInteraction() {
    invalidateTimers()
    let wasActive = isPressed || didOpenHintOverlay
    isPressed = false
    activeSwipe = .none
    didOpenHintOverlay = false
    isSpaceDragging = false
    didTriggerRepeat = false

    animationRunner.cancelAll(buttonLayer: visualContainerView.layer, namedSublayers: namedSublayers)
    if wasActive {
      onDismissHintOverlay?()
      rebuildVisualLayers()
    }
  }

  private func invalidateTimers() {
    longPressTimer?.invalidate()
    longPressTimer = nil
    repeatTimer?.invalidate()
    repeatTimer = nil
  }

  // MARK: - Visual Sublayer Construction

  private func activeForegroundStyleNames() -> [String] {
    switch activeSwipe {
    case .up where !resolvedState.swipeUpForegroundStyle.isEmpty:
      return resolvedState.swipeUpForegroundStyle
    case .down where !resolvedState.swipeDownForegroundStyle.isEmpty:
      return resolvedState.swipeDownForegroundStyle
    default:
      return resolvedState.foregroundStyle
    }
  }

  private func resolvedAnimations() -> [CSkinAnimation] {
    resolvedState.animation.compactMap { keyboardLayout.animations[$0] }
  }

  private func containsDynamicVariable(in styleNames: [String]) -> Bool {
    for name in styleNames {
      if case .text(let ts) = keyboardLayout.subStyles[name], let text = ts.text {
        if text == "$rimeSchemaName"
          || text == "$returnKeyType"
          || text == "$rimePreedit"
          || text == "$rimeCandidate"
          || text == "$rimeCandidateComment"
        {
          return true
        }
      }
    }
    return false
  }

  private func rebuildVisualLayers() {
    for subview in visualContainerView.subviews {
      subview.removeFromSuperview()
    }
    namedSublayers.removeAll(keepingCapacity: true)

    let highlighted = isPressed && !resolvedState.disabled

    if let bgName = resolvedState.backgroundStyle,
       let bgStyle = keyboardLayout.subStyles[bgName],
       let bgView = CSkinSubStyleViewFactory.makeView(
         style: bgStyle,
         highlighted: highlighted,
         context: runtimeContext,
         package: skinPackage,
         appearance: appearance,
         assetCache: assetCache
       )
    {
      bgView.tag = 0
      visualContainerView.addSubview(bgView)
      namedSublayers[bgName] = bgView.layer
    }

    for (index, fgName) in activeForegroundStyleNames().enumerated() {
      guard let fgStyle = keyboardLayout.subStyles[fgName],
            let fgView = CSkinSubStyleViewFactory.makeView(
              style: fgStyle,
              highlighted: highlighted,
              context: runtimeContext,
              package: skinPackage,
              appearance: appearance,
              assetCache: assetCache
            )
      else { continue }
      fgView.tag = index + 1
      visualContainerView.addSubview(fgView)
      namedSublayers[fgName] = fgView.layer
    }

    layoutVisualSublayers()
  }

  private func layoutVisualSublayers() {
    let vRect = CSkinRect(x: 0, y: 0, width: Double(visualContainerView.bounds.width), height: Double(visualContainerView.bounds.height))
    guard !vRect.isEmpty else { return }

    var styleList: [(Int, CSkinButtonStyle)] = []
    if let bgName = resolvedState.backgroundStyle, let bgStyle = keyboardLayout.subStyles[bgName] {
      styleList.append((0, bgStyle))
    }
    for (idx, fgName) in activeForegroundStyleNames().enumerated() {
      if let fgStyle = keyboardLayout.subStyles[fgName] {
        styleList.append((idx + 1, fgStyle))
      }
    }

    let styleByTag = Dictionary(uniqueKeysWithValues: styleList)
    for subview in visualContainerView.subviews {
      guard let style = styleByTag[subview.tag] else { continue }
      let rect = CSkinLayoutCalculator.resolveLayerRect(
        visualRect: vRect,
        insets: style.insets,
        center: style.center,
        offset: style.offset
      )
      subview.frame = rect.cgRect
    }
  }
}
#endif
