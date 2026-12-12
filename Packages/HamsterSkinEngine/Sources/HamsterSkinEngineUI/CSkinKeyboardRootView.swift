#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import UIKit

/// Descriptor for a customizable native `UIButton` mounted in the CSkin idle toolbar (left or right slot).
public struct CSkinCustomToolbarButton: Equatable, Sendable {
  public var systemImageName: String
  public var tintColorHex: String?
  public var accessibilityLabel: String
  public var iconPointSize: Double

  public init(
    systemImageName: String,
    tintColorHex: String? = nil,
    accessibilityLabel: String,
    iconPointSize: Double = 16
  ) {
    self.systemImageName = systemImageName
    self.tintColorHex = tintColorHex
    self.accessibilityLabel = accessibilityLabel
    self.iconPointSize = iconPointSize
  }
}

/// Lightweight, zero-churn direct-touch button for the left/right CSkin toolbar slots.
/// Avoids `UIButton.Configuration` mid-touch layout invalidation on iOS 26/27 and tolerates
/// thumb roll near curved screen edges so every single tap fires reliably on the first try.
public final class CSkinToolbarTapButton: UIView {
  public enum HorizontalAlignment {
    case left
    case right
  }

  public var onTap: (() -> Void)?
  public var onPressFeedback: (() -> Void)?

  public var horizontalAlignment: HorizontalAlignment = .left {
    didSet {
      if oldValue != horizontalAlignment { setNeedsLayout() }
    }
  }
  public var topContentInset: CGFloat = 0 {
    didSet {
      if abs(oldValue - topContentInset) > 0.25 { setNeedsLayout() }
    }
  }
  public var horizontalEdgeInset: CGFloat = 20 {
    didSet {
      if abs(oldValue - horizontalEdgeInset) > 0.25 { setNeedsLayout() }
    }
  }
  /// Horizontal center distance from the button's outer screen edge (native iOS 26 uses `22 pt` inside a `44 pt` slot).
  public var iconCenterOffsetFromEdge: CGFloat = 22 {
    didSet {
      if abs(oldValue - iconCenterOffsetFromEdge) > 0.25 { setNeedsLayout() }
    }
  }
  /// Whether to render the native iOS 26 vertical hairline separator adjacent to the button slot.
  public var showsVerticalDivider: Bool = true {
    didSet {
      verticalDividerView.isHidden = !showsVerticalDivider
      if oldValue != showsVerticalDivider { setNeedsLayout() }
    }
  }
  /// Horizontal distance from the outer screen edge to the vertical hairline divider (`44 pt` in native iOS 26).
  public var verticalDividerOffsetFromEdge: CGFloat = 44 {
    didSet {
      if abs(oldValue - verticalDividerOffsetFromEdge) > 0.25 { setNeedsLayout() }
    }
  }
  public var verticalDividerColor: UIColor = UIColor.black.withAlphaComponent(0.10) {
    didSet {
      verticalDividerView.backgroundColor = verticalDividerColor
    }
  }
  /// When `true`, invokes `onTap` immediately on `touchesBegan` (with a short anti-bounce cooldown),
  /// making screen-edge buttons (`⌄`) 100% immune to `touchesCancelled` from iOS 26/27 right-edge gates
  /// and host-app scroll-to-dismiss pan gestures.
  public var firesOnTouchDown: Bool = false
  /// Minimum interval (seconds) between consecutive touch-down fires when `firesOnTouchDown == true`.
  public var touchDownCooldown: CFTimeInterval = 0.16

  private let iconImageView = UIImageView(frame: .zero)
  private let verticalDividerView = UIView(frame: .zero)
  private var isTrackingTouch = false
  private var lastTouchDownFireTime: CFTimeInterval = 0

  public override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    isUserInteractionEnabled = true
    isMultipleTouchEnabled = false
    isExclusiveTouch = false
    isAccessibilityElement = true
    accessibilityTraits = .button

    iconImageView.isUserInteractionEnabled = false
    iconImageView.contentMode = .center
    addSubview(iconImageView)

    verticalDividerView.isUserInteractionEnabled = false
    verticalDividerView.backgroundColor = verticalDividerColor
    verticalDividerView.isHidden = !showsVerticalDivider
    addSubview(verticalDividerView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public var iconFrame: CGRect {
    iconImageView.frame
  }

  public var verticalDividerFrame: CGRect {
    verticalDividerView.frame
  }

  public var isVerticalDividerVisible: Bool {
    !verticalDividerView.isHidden
  }

  public func configure(image: UIImage?, tintColor: UIColor, accessibilityLabel: String) {
    iconImageView.image = image?.withRenderingMode(.alwaysTemplate)
    iconImageView.tintColor = tintColor
    self.accessibilityLabel = accessibilityLabel
    setNeedsLayout()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    let rowTop = min(max(0, topContentInset), max(0, bounds.height - 28))
    let rowHeight = max(24, bounds.height - rowTop)
    let iconSize = iconImageView.image?.size ?? CGSize(width: 20, height: 20)
    let boxW = max(24, ceil(iconSize.width))
    let boxH = max(24, ceil(iconSize.height))
    let x: CGFloat = (horizontalAlignment == .left)
      ? max(0, iconCenterOffsetFromEdge - boxW / 2.0)
      : max(0, bounds.width - iconCenterOffsetFromEdge - boxW / 2.0)
    let y: CGFloat = rowTop + (rowHeight - boxH) / 2.0
    iconImageView.frame = CGRect(x: x, y: y, width: boxW, height: boxH)

    if showsVerticalDivider {
      let dividerH = min(30, max(16, rowHeight - 22))
      let dividerY = rowTop + (rowHeight - dividerH) / 2.0
      let dividerX: CGFloat = (horizontalAlignment == .left)
        ? min(bounds.width - 1, verticalDividerOffsetFromEdge)
        : max(0, bounds.width - verticalDividerOffsetFromEdge - 1)
      verticalDividerView.frame = CGRect(x: dividerX, y: dividerY, width: 1, height: dividerH)
    }
  }

  public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    guard !isHidden, alpha > 0.01, bounds.width > 0, bounds.height > 0 else { return false }
    if firesOnTouchDown { return bounds.contains(point) }
    return bounds.insetBy(dx: -16, dy: -16).contains(point)
  }

  public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    isTrackingTouch = true
    iconImageView.alpha = 0.35
    onPressFeedback?()
    if firesOnTouchDown {
      let now = CACurrentMediaTime()
      if now - lastTouchDownFireTime >= touchDownCooldown {
        lastTouchDownFireTime = now
        onTap?()
      }
    }
  }

  public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isTrackingTouch, let pt = touches.first?.location(in: self) else { return }
    let inside = bounds.insetBy(dx: -44, dy: -44).contains(pt)
    iconImageView.alpha = inside ? 0.35 : 1.0
  }

  public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    defer {
      isTrackingTouch = false
      iconImageView.alpha = 1.0
    }
    guard isTrackingTouch else { return }
    if firesOnTouchDown {
      return
    }
    if let pt = touches.first?.location(in: self), !bounds.insetBy(dx: -44, dy: -44).contains(pt) {
      return
    }
    onTap?()
  }

  public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    isTrackingTouch = false
    iconImageView.alpha = 1.0
  }

  /// Resets anti-bounce cooldown (useful in fast consecutive UIKit unit tests).
  public func resetTouchDownCooldownForTesting() {
    lastTouchDownFireTime = 0
  }

  /// Direct programmatic tap helper for automated UIKit verification tests.
  public func triggerTapForTesting() {
    onPressFeedback?()
    onTap?()
  }
}

/// Full UIKit Schema v2 `.cskin` keyboard renderer.
///
/// Key guarantees:
/// - Root view is strictly `.clear` & `isOpaque = false` so iOS 26 alpha=`01` (`#D0D3DB01`/`#1B1B1D01`)
///   lets the native rounded Liquid Glass keyboard platter shine through cleanly.
/// - Dynamic 3-region + overlay layout (`preedit`, `toolbar` ↔ `horizontalCandidates`, `keyboard`,
///   `candidateFilterPanel`, `hintOverlay`) respecting `KeyboardHeightConfig` and inline mode.
/// - In-place 4-layer Schema v2 state re-evaluation (`updateRuntimeContext`) without view rebuilds.
public final class CSkinKeyboardRootView: UIView {
  // MARK: - Public Configuration & State

  public weak var delegate: CSkinKeyboardDelegate?

  public private(set) var skinPackage: CSkinPackage?
  public private(set) var activeLayout: CSkinKeyboardLayout?
  public private(set) var activeKeyboardType: String = "pinyin"
  public private(set) var appearance: CSkinAppearance = .light
  public private(set) var deviceIdiom: CSkinDeviceIdiom = .phone
  public private(set) var orientation: CSkinOrientation = .portrait
  public private(set) var runtimeContext = CSkinRuntimeContext()
  public private(set) var preferredTotalHeight: CGFloat = 304

  public var heightConfig: KeyboardHeightConfig = .default {
    didSet {
      if oldValue != heightConfig {
        setNeedsLayout()
        notifyPreferredHeightIfChanged()
      }
    }
  }

  // The root is pinned to the input view edges. Ancestor origins and safe areas
  // describe the host, not padding applied to our manually positioned rows.
  private var usesNativeTopRow: Bool {
    skinPackage?.metadata.folderName == "iOS原生九键" && activeLayout?.containerSizes["topStripRowStyle"] != nil
  }

  public var inlineInputMode: Bool = true {
    didSet {
      if oldValue != inlineInputMode {
        setNeedsLayout()
        notifyPreferredHeightIfChanged()
      }
    }
  }

  public var hideFirstCandidate: Bool = false {
    didSet {
      candidateBarViews.forEach { $0.hideFirstCandidate = hideFirstCandidate }
    }
  }

  public var showCandidateComments: Bool = false {
    didSet {
      candidateBarViews.forEach { $0.showComments = showCandidateComments }
    }
  }

  public var preeditDisplayText: String = "" {
    didSet {
      preeditView.text = preeditDisplayText
      candidateBarViews.forEach { $0.preeditDisplayText = preeditDisplayText }
    }
  }

  /// Optional user font-size override (pt) for horizontal candidate bar and expanded candidate filter panel.
  public var candidateFontSizeOverride: CGFloat? {
    didSet {
      if oldValue != candidateFontSizeOverride {
        candidateBarViews.forEach { $0.candidateFontSizeOverride = candidateFontSizeOverride }
        filterPanelView.candidateFontSizeOverride = candidateFontSizeOverride
      }
    }
  }

  /// Optional user font-size override (pt) for the non-inline preedit bar (`>= 14pt`).
  public var preeditFontSizeOverride: CGFloat? {
    didSet {
      if oldValue != preeditFontSizeOverride {
        preeditView.preeditFontSizeOverride = preeditFontSizeOverride
        setNeedsLayout()
        notifyPreferredHeightIfChanged()
      }
    }
  }

  public var isCandidateFilterPanelVisible: Bool {
    !filterPanelView.isHidden
  }

  /// Read-only inspection helpers for layout & snapshot tests.
  public func buttonView(named name: String) -> CSkinButtonView? {
    allButtonViews.first { $0.buttonNode.name == name }
  }

  public var activeCandidateBarView: CSkinCandidateBarView? {
    candidateBarViews.first
  }

  public var preeditBarView: CSkinPreeditView {
    preeditView
  }

  public var activeT9PinyinStripView: CSkinT9PinyinStripView? {
    t9PinyinStripViews.first
  }

  public var leftToolbarButtonView: CSkinToolbarTapButton {
    customLeftToolbarButton
  }

  public var rightToolbarButtonView: CSkinToolbarTapButton {
    customRightToolbarButton
  }

  public var candidateExpandButtonView: CSkinToolbarTapButton {
    expandChevronTapButton
  }

  // MARK: - Region Containers & Overlays

  private let assetCache = CSkinAssetCache()

  private let preeditContainer = UIView(frame: .zero)
  private let toolbarContainer = UIView(frame: .zero)
  private let horizontalCandidatesContainer = UIView(frame: .zero)
  private let keyboardContainer = UIView(frame: .zero)

  private let preeditView = CSkinPreeditView(frame: .zero)
  private let filterPanelView = CSkinCandidateFilterPanelView(frame: .zero)
  private let hintOverlayView: CSkinHintOverlayView

  // Active subviews tracked for layout & live updates
  private var regionBgViews: [UIView] = []
  private var buttonViewsByRegion: [ObjectIdentifier: [CSkinButtonView]] = [:]
  private var allButtonViews: [CSkinButtonView] = []
  private var placedCellsByRegion: [ObjectIdentifier: [(name: String, view: UIView)]] = [:]

  private var candidateBarViews: [CSkinCandidateBarView] = []
  private var t9PinyinStripViews: [CSkinT9PinyinStripView] = []
  private var subClassifiedGridViews: [CSkinSubClassifiedGridView] = []

  // Live candidate & prediction state
  private var currentCandidates: [CSkinCandidateItem] = []
  private var currentT9PinyinSyllables: [String] = []
  private var isShowingCandidatesOverlay = false
  private var lastNotifiedHeight: CGFloat = 0

  // Customizable direct-touch toolbar slots (large effortless hit area + zero mid-touch layout churn)
  private var customLeftToolbarConfig: CSkinCustomToolbarButton?
  private var customRightToolbarConfig: CSkinCustomToolbarButton?
  private var onTapCustomLeftToolbar: (() -> Void)?
  private var onTapCustomRightToolbar: (() -> Void)?
  private lazy var customLeftToolbarButton: CSkinToolbarTapButton = {
    let btn = CSkinToolbarTapButton(frame: .zero)
    btn.horizontalAlignment = .left
    btn.onPressFeedback = { [weak self] in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didPressKeyWithAction: nil)
    }
    btn.onTap = { [weak self] in
      self?.handleTapCustomLeftToolbar()
    }
    return btn
  }()
  private lazy var customRightToolbarButton: CSkinToolbarTapButton = {
    let btn = CSkinToolbarTapButton(frame: .zero)
    btn.horizontalAlignment = .right
    btn.onPressFeedback = { [weak self] in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didPressKeyWithAction: nil)
    }
    btn.onTap = { [weak self] in
      self?.handleTapCustomRightToolbar()
    }
    return btn
  }()
  /// Dedicated touch-down chevron button mounted over `expandFilterBtn` inside `horizontalCandidatesContainer`.
  /// Fires on `touchesBegan` so iOS 26/27 right-edge system gates and WeChat/Telegram scroll-to-dismiss
  /// pan gestures (`touchesCancelled`) can never drop taps on the candidate-bar `⌄` button.
  private lazy var expandChevronTapButton: CSkinToolbarTapButton = {
    let btn = CSkinToolbarTapButton(frame: .zero)
    btn.horizontalAlignment = .right
    btn.showsVerticalDivider = false
    btn.firesOnTouchDown = true
    btn.onPressFeedback = { [weak self] in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didPressKeyWithAction: .shortcut(.candidateFilterPanelToggle))
    }
    btn.onTap = { [weak self] in
      self?.handleCandidateChevronTap(sourceKey: "expandFilterBtn")
    }
    return btn
  }()

  // MARK: - Initialization

  public override init(frame: CGRect) {
    self.hintOverlayView = CSkinHintOverlayView(assetCache: assetCache)
    super.init(frame: frame)

    // CRITICAL for iOS 26 Liquid Glass pass-through: NEVER paint an opaque backdrop!
    isOpaque = false
    backgroundColor = .clear
    clipsToBounds = false

    for container in [toolbarContainer, horizontalCandidatesContainer, preeditContainer, keyboardContainer] {
      container.isOpaque = false
      container.backgroundColor = .clear
      addSubview(container)
    }

    preeditContainer.addSubview(preeditView)
    horizontalCandidatesContainer.isHidden = true

    filterPanelView.isHidden = true
    filterPanelView.onSelectCandidate = { [weak self] item in
      guard let self = self else { return }
      self.setCandidateFilterPanelVisible(false)
      self.delegate?.skinKeyboard(self, didSelectCandidate: item)
    }
    filterPanelView.onCollapse = { [weak self] in
      self?.setCandidateFilterPanelVisible(false)
    }
    filterPanelView.onBackspace = { [weak self] in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didTriggerAction: .backspace, sourceKey: "filterPanelBackspace")
    }
    filterPanelView.strokeMatcher = { [weak self] item, stroke in
      guard let self = self, let delegate = self.delegate else { return true }
      return delegate.skinKeyboard(self, candidate: item, matchesStroke: stroke)
    }
    addSubview(filterPanelView)
    addSubview(hintOverlayView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - Public Loading & State API

  /// Loads a `.cskin` package and renders the specified keyboard type, appearance, device, and orientation.
  @discardableResult
  public func load(
    skin: CSkinPackage,
    keyboardType: String = "pinyin",
    appearance: CSkinAppearance,
    device: CSkinDeviceIdiom,
    orientation: CSkinOrientation
  ) -> Bool {
    if skinPackage?.metadata.folderName != skin.metadata.folderName {
      // Schema v2: switching skins clears custom skinStates
      runtimeContext.skinStates.removeAll()
      assetCache.clearAll()
    }
    self.skinPackage = skin
    self.activeKeyboardType = keyboardType
    self.appearance = appearance
    self.deviceIdiom = device
    self.orientation = orientation
    return reloadActiveKeyboardLayout()
  }

  /// Switches to another keyboard page (`pinyin`, `alphabetic`, `numeric`, `symbolic`, `kaomoji`, `abcNumeric`, `abcSymbolic`, `cnSymbolic`, `emojis`, etc.).
  /// If `emojis` is not declared in `config.yaml`, notifies `delegate?.skinKeyboardDidRequestBuiltInEmojiPanel`.
  public func switchKeyboardType(_ keyboardType: String) {
    guard let skin = skinPackage else {
      if keyboardType == "emojis" {
        delegate?.skinKeyboardDidRequestBuiltInEmojiPanel(self)
      }
      return
    }

    if keyboardType == "emojis",
       skin.config.resolveFileName(keyboardType: "emojis", device: deviceIdiom, orientation: orientation) == nil
    {
      delegate?.skinKeyboardDidRequestBuiltInEmojiPanel(self)
      return
    }

    let previousType = activeKeyboardType
    activeKeyboardType = keyboardType
    guard reloadActiveKeyboardLayout() else {
      activeKeyboardType = previousType
      if keyboardType == "emojis" {
        delegate?.skinKeyboardDidRequestBuiltInEmojiPanel(self)
      }
      return
    }
    setCandidateFilterPanelVisible(false)
    delegate?.skinKeyboard(self, didSwitchKeyboardType: keyboardType)
  }

  public func setAppearance(_ newAppearance: CSkinAppearance) {
    guard newAppearance != appearance else { return }
    appearance = newAppearance
    _ = reloadActiveKeyboardLayout()
  }

  public func setOrientation(_ newOrientation: CSkinOrientation, device: CSkinDeviceIdiom? = nil) {
    let targetDevice = device ?? deviceIdiom
    guard newOrientation != orientation || targetDevice != deviceIdiom else { return }
    orientation = newOrientation
    deviceIdiom = targetDevice
    _ = reloadActiveKeyboardLayout()
  }

  /// Updates the live runtime context (preediting, shift case, returnKeyType, hasText, enablesReturnKeyAutomatically,
  /// RIME schema/options, lock states) and refreshes all buttons in-place.
  public func updateRuntimeContext(_ newContext: CSkinRuntimeContext) {
    var merged = newContext
    // Preserve engine-managed skinStates unless caller explicitly supplied non-empty states
    if merged.skinStates.isEmpty && !runtimeContext.skinStates.isEmpty {
      merged.skinStates = runtimeContext.skinStates
    }
    runtimeContext = merged
    for btn in allButtonViews {
      btn.updateRuntimeContext(runtimeContext)
    }
  }

  /// Updates candidates, T9 pinyin syllables, preedit text, and composing state.
  /// Automatically switches the toolbar region between `toolbarLayout` (idle) and `horizontalCandidatesLayout`
  /// (composing OR post-commit prediction chips).
  public func updateCandidates(
    _ candidates: [CSkinCandidateItem],
    t9PinyinSyllables: [String] = [],
    preeditText: String = "",
    isComposing: Bool
  ) {
    currentCandidates = candidates
    if !inlineInputMode && usesNativeTopRow { setNeedsLayout() }
    currentT9PinyinSyllables = t9PinyinSyllables
    preeditDisplayText = preeditText

    let hasCandidateBar = !(activeLayout?.horizontalCandidatesLayout.isEmpty ?? true)
    let shouldShowCandidates = hasCandidateBar && (isComposing || !candidates.isEmpty)
    isShowingCandidatesOverlay = shouldShowCandidates

    if !shouldShowCandidates && !filterPanelView.isHidden {
      filterPanelView.isHidden = true
    }
    updateRegionVisibility()

    for bar in candidateBarViews {
      bar.updateCandidates(candidates)
    }
    for strip in t9PinyinStripViews {
      strip.updateSyllables(t9PinyinSyllables)
    }
    if !filterPanelView.isHidden {
      filterPanelView.updateCandidates(candidates)
    }
  }

  public func toggleCandidateFilterPanel() {
    setCandidateFilterPanelVisible(filterPanelView.isHidden)
  }

  public func setCandidateFilterPanelVisible(_ visible: Bool) {
    if visible {
      filterPanelView.resetFilters()
      filterPanelView.updateCandidates(currentCandidates)
      filterPanelView.isHidden = false
      bringSubviewToFront(filterPanelView)
      bringSubviewToFront(hintOverlayView)
    } else {
      filterPanelView.isHidden = true
    }
    updateRegionVisibility()
    setNeedsLayout()
  }

  private func updateRegionVisibility() {
    let filterVisible = !filterPanelView.isHidden
    let hasCandidateBar = !(activeLayout?.horizontalCandidatesLayout.isEmpty ?? true)
    let showCandidates = !filterVisible && hasCandidateBar && isShowingCandidatesOverlay

    keyboardContainer.isHidden = filterVisible
    horizontalCandidatesContainer.isHidden = !showCandidates
    toolbarContainer.isHidden = filterVisible || showCandidates
  }

  /// Configures customizable native `UIButton`s for the left and right slots of the idle toolbar
  /// (replacing the small YAML `toolbarMenuBtn` / `toolbarDismissBtn` with large, effortless hit targets
  /// and user-selected icons/actions).
  public func setCustomToolbarButtons(
    left: CSkinCustomToolbarButton?,
    right: CSkinCustomToolbarButton?,
    onTapLeft: (() -> Void)?,
    onTapRight: (() -> Void)?
  ) {
    customLeftToolbarConfig = left
    customRightToolbarConfig = right
    onTapCustomLeftToolbar = onTapLeft
    onTapCustomRightToolbar = onTapRight
    syncCustomToolbarButtons()
    setNeedsLayout()
  }

  @objc private func handleTapCustomLeftToolbar() {
    onTapCustomLeftToolbar?()
  }

  @objc private func handleTapCustomRightToolbar() {
    onTapCustomRightToolbar?()
  }

  private func syncCustomToolbarButtons() {
    let isDark = (appearance == .dark)
    // Match native iOS 26 T9 crisp primary ink (`#000000` light / `#FFFFFF` dark) and separator hairline.
    let defaultTint: UIColor = isDark ? .white : .black
    let dividerColor: UIColor = isDark
      ? UIColor.white.withAlphaComponent(0.14)
      : UIColor.black.withAlphaComponent(0.10)
    func apply(_ config: CSkinCustomToolbarButton?, to button: CSkinToolbarTapButton, hiddenYamlNames: [String]) {
      if let cfg = config {
        if button.superview !== toolbarContainer {
          toolbarContainer.addSubview(button)
        }
        button.isHidden = false
        let clampedSize = CGFloat(min(max(cfg.iconPointSize, 12), 28))
        let symbolCfg = UIImage.SymbolConfiguration(pointSize: clampedSize, weight: .regular)
        let image = UIImage(systemName: cfg.systemImageName, withConfiguration: symbolCfg)
        let tint: UIColor
        if let hex = cfg.tintColorHex, let parsed = CSkinColor(hexString: hex) {
          tint = parsed.uiColor
        } else {
          tint = defaultTint
        }
        button.verticalDividerColor = dividerColor
        button.showsVerticalDivider = true
        button.configure(image: image, tintColor: tint, accessibilityLabel: cfg.accessibilityLabel)
        toolbarContainer.bringSubviewToFront(button)
        for name in hiddenYamlNames {
          buttonView(named: name)?.isHidden = true
        }
      } else {
        button.isHidden = true
        button.removeFromSuperview()
        for name in hiddenYamlNames {
          buttonView(named: name)?.isHidden = false
        }
      }
    }

    apply(customLeftToolbarConfig, to: customLeftToolbarButton, hiddenYamlNames: ["toolbarMenuBtn"])
    apply(customRightToolbarConfig, to: customRightToolbarButton, hiddenYamlNames: ["toolbarDismissBtn"])
  }

  private func layoutCustomToolbarButtons() {
    let tbBounds = toolbarContainer.bounds
    guard tbBounds.width > 0, tbBounds.height > 0 else { return }

    // On T9 (`topStripRowStyle` present), offset the icon downward by the effective top-strip height
    // so it stays vertically centered in the candidate/toolbar row while the full height stays tappable.
    let topStripOffset: CGFloat = {
      if let layout = activeLayout {
        let screenH = Double(window?.screen.bounds.height ?? UIScreen.main.bounds.height)
        let baseToolbarH = layout.toolbarStyle != nil ? max(0, layout.toolbarHeight.resolve(screenHeight: screenH)) : 0
        if let strip = CSkinLayoutCalculator.topStripAdjustment(
          layout: layout,
          baseToolbarHeight: baseToolbarH,
          heightConfig: heightConfig
        ) {
          return CGFloat(strip.effectiveTopStripHeight)
        }
      }
      return max(0, tbBounds.height - 52)
    }()
    let hasRightPill = buttonView(named: "toolbarPinyinPillBtn") != nil
    let leftWidth: CGFloat = min(104, tbBounds.width * 0.30)
    let rightWidth: CGFloat = hasRightPill ? min(60, tbBounds.width * 0.17) : min(104, tbBounds.width * 0.30)

    if !customLeftToolbarButton.isHidden {
      customLeftToolbarButton.frame = CGRect(x: 0, y: 0, width: leftWidth, height: tbBounds.height)
      customLeftToolbarButton.horizontalAlignment = .left
      customLeftToolbarButton.topContentInset = topStripOffset
      customLeftToolbarButton.iconCenterOffsetFromEdge = 22
      customLeftToolbarButton.verticalDividerOffsetFromEdge = 44
      customLeftToolbarButton.showsVerticalDivider = true
      toolbarContainer.bringSubviewToFront(customLeftToolbarButton)
    }

    if !customRightToolbarButton.isHidden {
      customRightToolbarButton.frame = CGRect(
        x: tbBounds.width - rightWidth,
        y: 0,
        width: rightWidth,
        height: tbBounds.height
      )
      customRightToolbarButton.horizontalAlignment = .right
      customRightToolbarButton.topContentInset = topStripOffset
      customRightToolbarButton.iconCenterOffsetFromEdge = 22
      customRightToolbarButton.verticalDividerOffsetFromEdge = 44
      customRightToolbarButton.showsVerticalDivider = true
      toolbarContainer.bringSubviewToFront(customRightToolbarButton)
    }
  }

  private func syncCandidateExpandButton(for layout: CSkinKeyboardLayout) {
    if let yamlBtn = buttonView(named: "expandFilterBtn"),
       yamlBtn.superview === horizontalCandidatesContainer
    {
      yamlBtn.isHidden = true
      if expandChevronTapButton.superview !== horizontalCandidatesContainer {
        horizontalCandidatesContainer.addSubview(expandChevronTapButton)
      }
      expandChevronTapButton.isHidden = false
      let isDark = (appearance == .dark)
      let tint: UIColor = isDark ? .white : .black
      let symbolCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
      let image = UIImage(systemName: "chevron.down", withConfiguration: symbolCfg)
      expandChevronTapButton.configure(image: image, tintColor: tint, accessibilityLabel: "展开候选或收起键盘")
      horizontalCandidatesContainer.bringSubviewToFront(expandChevronTapButton)
    } else {
      expandChevronTapButton.isHidden = true
      expandChevronTapButton.removeFromSuperview()
    }
  }

  private func layoutCandidateExpandButton() {
    guard !expandChevronTapButton.isHidden,
          expandChevronTapButton.superview === horizontalCandidatesContainer
    else { return }
    let hcBounds = horizontalCandidatesContainer.bounds
    guard hcBounds.width > 0, hcBounds.height > 0 else { return }

    let topStripOffset: CGFloat = {
      if let layout = activeLayout {
        let screenH = Double(window?.screen.bounds.height ?? UIScreen.main.bounds.height)
        let baseToolbarH = layout.toolbarStyle != nil ? max(0, layout.toolbarHeight.resolve(screenHeight: screenH)) : 0
        if let strip = CSkinLayoutCalculator.topStripAdjustment(
          layout: layout,
          baseToolbarHeight: baseToolbarH,
          heightConfig: heightConfig
        ) {
          return CGFloat(strip.effectiveTopStripHeight)
        }
      }
      return max(0, hcBounds.height - 52)
    }()

    let yamlW = buttonView(named: "expandFilterBtn")?.frame.width ?? 54
    let chevronW = max(54, yamlW)
    expandChevronTapButton.frame = CGRect(
      x: hcBounds.width - chevronW,
      y: 0,
      width: chevronW,
      height: hcBounds.height
    )
    expandChevronTapButton.horizontalAlignment = .right
    expandChevronTapButton.showsVerticalDivider = false
    expandChevronTapButton.topContentInset = topStripOffset
    expandChevronTapButton.iconCenterOffsetFromEdge = chevronW / 2.0
    horizontalCandidatesContainer.bringSubviewToFront(expandChevronTapButton)
  }

  private func handleCandidateChevronTap(sourceKey: String) {
    // When NOT composing RIME pinyin (only post-commit prediction chips are shown),
    // the right chevron (`⌄`) dismisses the keyboard (or runs custom right handler if configured)
    // so tapping `⌄` on the right cleanly dismisses the keyboard even right after committing text.
    if !runtimeContext.isPreediting,
       !currentCandidates.isEmpty,
       currentCandidates.allSatisfy(\.isPrediction)
    {
      if let rightHandler = onTapCustomRightToolbar {
        rightHandler()
      } else {
        delegate?.skinKeyboard(self, didTriggerAction: .dismissKeyboard, sourceKey: sourceKey)
      }
      return
    }
    toggleCandidateFilterPanel()
  }

  public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard !isHidden, isUserInteractionEnabled, alpha > 0.01 else { return nil }

    // Guarantee idle toolbar left/right buttons ALWAYS win touches in their region (never stolen by spacers/edges).
    if filterPanelView.isHidden, !toolbarContainer.isHidden {
      if !customRightToolbarButton.isHidden, customRightToolbarButton.superview === toolbarContainer {
        let pt = convert(point, to: customRightToolbarButton)
        if customRightToolbarButton.point(inside: pt, with: event) {
          return customRightToolbarButton
        }
      }
      if !customLeftToolbarButton.isHidden, customLeftToolbarButton.superview === toolbarContainer {
        let pt = convert(point, to: customLeftToolbarButton)
        if customLeftToolbarButton.point(inside: pt, with: event) {
          return customLeftToolbarButton
        }
      }
    }

    // When candidates/predictions bar is visible, route touches around the right `| ⌄` chevron directly
    // to our touch-down `expandChevronTapButton` before `UICollectionView` can intercept them.
    if filterPanelView.isHidden, !horizontalCandidatesContainer.isHidden,
       !expandChevronTapButton.isHidden,
       expandChevronTapButton.superview === horizontalCandidatesContainer
    {
      let isPredictionOnly = !currentCandidates.isEmpty && currentCandidates.allSatisfy(\.isPrediction)
      let leftPad: CGFloat = isPredictionOnly ? 2 : 8
      let pt = convert(point, to: expandChevronTapButton)
      let expanded = CGRect(
        x: -leftPad,
        y: 0,
        width: expandChevronTapButton.bounds.width + leftPad + 20,
        height: expandChevronTapButton.bounds.height
      )
      if expanded.contains(pt) {
        return expandChevronTapButton
      }
    }

    return super.hitTest(point, with: event)
  }

  /// Purges cached sprite images, decoded YAML layouts, and sprite atlases under memory pressure
  /// (wire from `UIInputViewController.didReceiveMemoryWarning()`).
  public func purgeMemoryCaches() {
    assetCache.clearAll()
    skinPackage?.clearCaches()
  }

  // MARK: - Layout & Dynamic Height

  public override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: preferredTotalHeight)
  }

  private func computeRegionFrames(layout: CSkinKeyboardLayout, width: Double, screenHeight: Double) -> CSkinRegionFrames {
    var frames = CSkinLayoutCalculator.calculateRegionFrames(
      layout: layout,
      width: width,
      screenHeight: screenHeight,
      inlineInputMode: inlineInputMode || usesNativeTopRow,
      orientation: orientation,
      heightConfig: heightConfig
    )
    if !inlineInputMode, frames.preeditFrame.height > 0 {
      let minRequiredPreeditH = ceil(Double(preeditView.currentFontPointSize) + 10.0)
      if minRequiredPreeditH > frames.preeditFrame.height {
        let delta = minRequiredPreeditH - frames.preeditFrame.height
        frames = CSkinRegionFrames(
          preeditFrame: CSkinRect(x: 0, y: 0, width: width, height: minRequiredPreeditH),
          toolbarFrame: CSkinRect(
            x: 0,
            y: frames.toolbarFrame.y + delta,
            width: width,
            height: frames.toolbarFrame.height
          ),
          keyboardFrame: CSkinRect(
            x: 0,
            y: frames.keyboardFrame.y + delta,
            width: width,
            height: frames.keyboardFrame.height
          )
        )
      }
    }
    return frames
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    guard let layout = activeLayout, bounds.width > 0 else { return }

    let screenH = Double(window?.screen.bounds.height ?? UIScreen.main.bounds.height)
    let scale = Double(window?.screen.scale ?? UIScreen.main.scale)
    let frames = computeRegionFrames(
      layout: layout,
      width: Double(bounds.width),
      screenHeight: screenH
    )

    preferredTotalHeight = CGFloat(frames.totalHeight)
    notifyPreferredHeightIfChanged()

    toolbarContainer.frame = frames.toolbarFrame.cgRect
    horizontalCandidatesContainer.frame = frames.toolbarFrame.cgRect
    keyboardContainer.frame = frames.keyboardFrame.cgRect

    filterPanelView.frame = frames.expandedCandidatesFrame.cgRect
    hintOverlayView.frame = bounds

    let baseToolbarH = layout.toolbarStyle != nil ? max(0, layout.toolbarHeight.resolve(screenHeight: screenH)) : 0
    let toolbarOverrides: [String: Double]
    let adjustment = CSkinLayoutCalculator.topStripAdjustment(
      layout: layout, baseToolbarHeight: baseToolbarH, heightConfig: heightConfig
    )
    if let strip = adjustment, abs(strip.delta) > 0.001 {
      toolbarOverrides = [
        "topStripRowStyle": strip.effectiveTopStripHeight,
        "candidateRowStyle": strip.candidateRowHeight,
      ]
      for stripView in t9PinyinStripViews {
        stripView.isHidden = strip.effectiveTopStripHeight < 1
      }
    } else {
      toolbarOverrides = [:]
      for stripView in t9PinyinStripViews {
        stripView.isHidden = false
      }
    }

    // Non-inline input uses the same row as the syllable picker. Keep a
    // scrollable picker beside the preedit instead of inserting a second row.
    var preeditFrame = frames.preeditFrame.cgRect
    if usesNativeTopRow, !inlineInputMode, !preeditDisplayText.isEmpty,
       let strip = adjustment {
      let hasSyllables = !currentT9PinyinSyllables.isEmpty && !t9PinyinStripViews.isEmpty
      let available = max(0, bounds.width - 54)
      let width = hasSyllables ? floor(available * 0.4) : available
      preeditFrame = CGRect(x: 0, y: 0, width: width, height: CGFloat(strip.effectiveTopStripHeight))
    }
    preeditContainer.frame = preeditFrame
    preeditContainer.isHidden = preeditFrame.isEmpty
    preeditView.frame = preeditContainer.bounds

    layoutRegion(
      container: preeditContainer,
      regionStyle: layout.preeditStyle,
      layoutNodes: [],
      layout: layout,
      scale: scale
    )
    layoutRegion(
      container: toolbarContainer,
      regionStyle: layout.toolbarStyle,
      layoutNodes: layout.toolbarLayout,
      layout: layout,
      scale: scale,
      containerHeightOverrides: toolbarOverrides
    )
    layoutRegion(
      container: horizontalCandidatesContainer,
      regionStyle: layout.horizontalCandidatesStyle,
      layoutNodes: layout.horizontalCandidatesLayout,
      layout: layout,
      scale: scale,
      containerHeightOverrides: toolbarOverrides
    )
    if usesNativeTopRow, !preeditFrame.isEmpty {
      for strip in t9PinyinStripViews {
        strip.frame = strip.frame.divided(atDistance: preeditFrame.width, from: .minXEdge).remainder
      }
    }
    layoutRegion(
      container: keyboardContainer,
      regionStyle: layout.keyboardStyle,
      layoutNodes: layout.keyboardLayout,
      layout: layout,
      scale: scale
    )
    layoutCustomToolbarButtons()
    layoutCandidateExpandButton()
  }

  private func notifyPreferredHeightIfChanged() {
    guard let layout = activeLayout else { return }
    let screenH = Double(window?.screen.bounds.height ?? UIScreen.main.bounds.height)
    let frames = computeRegionFrames(
      layout: layout,
      width: Double(max(bounds.width, 390)),
      screenHeight: screenH
    )
    let nextHeight = CGFloat(frames.totalHeight)
    preferredTotalHeight = nextHeight
    if abs(nextHeight - lastNotifiedHeight) > 0.5 {
      lastNotifiedHeight = nextHeight
      invalidateIntrinsicContentSize()
      delegate?.skinKeyboard(self, didChangePreferredHeight: nextHeight)
    }
  }

  // MARK: - View Hierarchy Reconstruction

  private func reloadActiveKeyboardLayout() -> Bool {
    hintOverlayView.dismiss()

    guard let skin = skinPackage else { return false }
    guard var loaded = try? skin.loadKeyboardLayout(
      keyboardType: activeKeyboardType,
      device: deviceIdiom,
      orientation: orientation,
      appearance: appearance
    ) else {
      return false
    }

    // Use the bundled pinyin page as the geometry source for single-row
    // pages too. This also follows iPad floating vs full-width mappings.
    if skin.metadata.folderName == "iOS原生九键",
       loaded.containerSizes["topStripRowStyle"] == nil,
       let reference = try? skin.loadKeyboardLayout(
         keyboardType: "pinyin", device: deviceIdiom, orientation: orientation, appearance: appearance
       ), let top = reference.containerSizes["topStripRowStyle"],
       let row = reference.containerSizes["candidateRowStyle"] {
      loaded.toolbarHeight = reference.toolbarHeight
      loaded.containerSizes["topStripRowStyle"] = top
      loaded.containerSizes["candidateRowStyle"] = row
      loaded.buttons["expandFilterBtn"]?.size = reference.buttons["expandFilterBtn"]?.size
      let spacer = CSkinLayoutNode.hStack(style: "topStripRowStyle", subviews: [])
      loaded.toolbarLayout.insert(spacer, at: 0)
      loaded.horizontalCandidatesLayout.insert(spacer, at: 0)
    }
    activeLayout = loaded
    rebuildAllRegionViews(for: loaded)
    setNeedsLayout()
    layoutIfNeeded()
    notifyPreferredHeightIfChanged()
    return true
  }

  private func rebuildAllRegionViews(for layout: CSkinKeyboardLayout) {
    // Tear down existing region subviews cleanly
    for container in [preeditContainer, toolbarContainer, horizontalCandidatesContainer, keyboardContainer] {
      for sub in container.subviews where sub !== preeditView {
        sub.removeFromSuperview()
      }
    }
    regionBgViews.removeAll(keepingCapacity: true)
    buttonViewsByRegion.removeAll(keepingCapacity: true)
    allButtonViews.removeAll(keepingCapacity: true)
    placedCellsByRegion.removeAll(keepingCapacity: true)
    candidateBarViews.removeAll(keepingCapacity: true)
    t9PinyinStripViews.removeAll(keepingCapacity: true)
    subClassifiedGridViews.removeAll(keepingCapacity: true)

    // Preedit area
    installRegionBackground(regionStyle: layout.preeditStyle, in: preeditContainer, layout: layout)
    preeditContainer.bringSubviewToFront(preeditView)
    preeditView.preeditFontSizeOverride = preeditFontSizeOverride
    preeditView.configure(regionStyle: layout.preeditStyle, foregroundStyle: layout.resolvedPreeditForegroundStyle)
    preeditView.text = preeditDisplayText

    // Toolbar area
    installRegionBackground(regionStyle: layout.toolbarStyle, in: toolbarContainer, layout: layout)
    buildCellViews(for: layout.toolbarLayout, in: toolbarContainer, layout: layout)
    syncCustomToolbarButtons()

    // Horizontal candidates overlay
    installRegionBackground(regionStyle: layout.horizontalCandidatesStyle, in: horizontalCandidatesContainer, layout: layout)
    buildCellViews(for: layout.horizontalCandidatesLayout, in: horizontalCandidatesContainer, layout: layout)
    syncCandidateExpandButton(for: layout)

    // Main keyboard area
    installRegionBackground(regionStyle: layout.keyboardStyle, in: keyboardContainer, layout: layout)
    buildCellViews(for: layout.keyboardLayout, in: keyboardContainer, layout: layout)

    // Pair classifiedSymbols <-> subClassifiedSymbols if present (e.g. kaomoji)
    wireSubClassifiedPairIfNeeded(in: keyboardContainer, layout: layout)

    // Configure candidate filter panel
    filterPanelView.candidateFontSizeOverride = candidateFontSizeOverride
    filterPanelView.configure(
      style: layout.candidateFilterPanelStyle,
      candidateCornerRadius: layout.resolvedHorizontalCandidateStyle?.backgroundCornerRadius
    )

    // Re-apply current candidates & syllables to freshly built views
    for bar in candidateBarViews {
      bar.hideFirstCandidate = hideFirstCandidate
      bar.showComments = showCandidateComments
      bar.candidateFontSizeOverride = candidateFontSizeOverride
      bar.preeditDisplayText = preeditDisplayText
      bar.updateCandidates(currentCandidates)
    }
    for strip in t9PinyinStripViews {
      strip.updateSyllables(currentT9PinyinSyllables)
    }
    updateRegionVisibility()
  }

  private func installRegionBackground(
    regionStyle: CSkinRegionStyle?,
    in container: UIView,
    layout: CSkinKeyboardLayout
  ) {
    guard let bgName = regionStyle?.backgroundStyle,
          let bgStyle = layout.subStyles[bgName],
          let bgView = CSkinSubStyleViewFactory.makeView(
            style: bgStyle,
            highlighted: false,
            context: runtimeContext,
            package: skinPackage,
            appearance: appearance,
            assetCache: assetCache
          )
    else { return }
    bgView.tag = 999_001
    container.insertSubview(bgView, at: 0)
    regionBgViews.append(bgView)
  }

  private func buildCellViews(
    for nodes: [CSkinLayoutNode],
    in container: UIView,
    layout: CSkinKeyboardLayout
  ) {
    let cellNames = collectCellNames(from: nodes)
    let regionId = ObjectIdentifier(container)
    var entries: [(String, UIView)] = []
    var buttons: [CSkinButtonView] = []

    for name in cellNames {
      if let collection = layout.collections[name] {
        let view = makeCollectionView(for: collection, layout: layout)
        container.addSubview(view)
        entries.append((name, view))
      } else if let buttonNode = layout.buttons[name] {
        let btnView = makeButtonView(for: buttonNode, layout: layout)
        container.addSubview(btnView)
        entries.append((name, btnView))
        buttons.append(btnView)
        allButtonViews.append(btnView)
      }
    }

    placedCellsByRegion[regionId] = entries
    buttonViewsByRegion[regionId] = buttons
  }

  private func makeButtonView(for node: CSkinButtonNode, layout: CSkinKeyboardLayout) -> CSkinButtonView {
    let btn = CSkinButtonView(
      buttonNode: node,
      layout: layout,
      context: runtimeContext,
      package: skinPackage,
      appearance: appearance,
      assetCache: assetCache
    )

    btn.onPressFeedback = { [weak self] action in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didPressKeyWithAction: action)
    }
    btn.onAction = { [weak self] action, keyName in
      self?.handleButtonAction(action, sourceKey: keyName)
    }
    btn.onRepeatAction = { [weak self] action, keyName in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didTriggerRepeatAction: action, sourceKey: keyName)
    }
    btn.onSpaceDragOffset = { [weak self] offset in
      guard let self = self else { return }
      self.delegate?.skinKeyboard(self, didDragSpaceByCharacterOffset: offset)
    }
    btn.onShowHintBubble = { [weak self, weak btn] hintStyle, localVisualRect in
      guard let self = self, let btn = btn, let activeLayout = self.activeLayout else { return }
      let rectInOverlay = btn.convert(localVisualRect, to: self.hintOverlayView)
      self.hintOverlayView.showBubble(
        hintStyle: hintStyle,
        keyVisualRect: rectInOverlay,
        layout: activeLayout,
        context: self.runtimeContext,
        package: self.skinPackage,
        appearance: self.appearance
      )
    }
    btn.onShowHintGrid = { [weak self, weak btn] grid, localVisualRect, localTouchPt in
      guard let self = self, let btn = btn, let activeLayout = self.activeLayout else { return }
      let rectInOverlay = btn.convert(localVisualRect, to: self.hintOverlayView)
      let touchInOverlay = btn.convert(localTouchPt, to: self.hintOverlayView)
      self.hintOverlayView.showHintGrid(
        grid: grid,
        keyVisualRect: rectInOverlay,
        touchPointInOverlay: touchInOverlay,
        layout: activeLayout,
        context: self.runtimeContext,
        package: self.skinPackage,
        appearance: self.appearance
      )
    }
    btn.onShowHintRow = { [weak self, weak btn] row, localVisualRect in
      guard let self = self, let btn = btn, let activeLayout = self.activeLayout else { return }
      let rectInOverlay = btn.convert(localVisualRect, to: self.hintOverlayView)
      self.hintOverlayView.showHintSymbolsRow(
        row: row,
        keyVisualRect: rectInOverlay,
        layout: activeLayout,
        context: self.runtimeContext,
        package: self.skinPackage,
        appearance: self.appearance
      )
    }
    btn.onUpdateHintSelection = { [weak self, weak btn] localTouchPt in
      guard let self = self, let btn = btn else { return }
      let ptInOverlay = btn.convert(localTouchPt, to: self.hintOverlayView)
      self.hintOverlayView.updateSelection(forTouchPoint: ptInOverlay)
    }
    btn.onCommitHintSelection = { [weak self] in
      self?.hintOverlayView.commitSelectionAndDismiss()
    }
    btn.onDismissHintOverlay = { [weak self] in
      self?.hintOverlayView.dismiss()
    }
    return btn
  }

  private func makeCollectionView(for node: CSkinCollectionNode, layout: CSkinKeyboardLayout) -> UIView {
    switch node.type {
    case .horizontalCandidates:
      let bar = CSkinCandidateBarView(frame: .zero)
      let style = node.candidateStyle.flatMap { layout.candidateStyles[$0] }
      let closeStyle = layout.predictCloseButton?.foregroundStyle.first.flatMap { layout.subStyles[$0] }
      bar.configure(
        collectionNode: node,
        candidateStyle: style,
        contextMenu: layout.candidateContextMenu,
        predictCloseButtonStyle: closeStyle
      )
      bar.onSelectCandidate = { [weak self] item in
        guard let self = self else { return }
        self.delegate?.skinKeyboard(self, didSelectCandidate: item)
      }
      bar.onInvokeContextMenu = { [weak self] action, item in
        guard let self = self else { return }
        self.delegate?.skinKeyboard(self, didInvokeCandidateContextAction: action, candidate: item)
      }
      bar.onDismissPredictions = { [weak self] in
        guard let self = self else { return }
        self.delegate?.skinKeyboardDidDismissPredictions(self)
      }
      candidateBarViews.append(bar)
      return bar

    case .t9HorizontalSymbols:
      let strip = CSkinT9PinyinStripView(frame: .zero)
      strip.configure(
        collectionNode: node,
        layout: layout,
        context: runtimeContext,
        package: skinPackage,
        appearance: appearance,
        assetCache: assetCache
      )
      strip.onSelectSyllable = { [weak self] syllable in
        guard let self = self else { return }
        self.delegate?.skinKeyboard(self, didSelectT9PinyinSyllable: syllable)
      }
      t9PinyinStripViews.append(strip)
      return strip

    case .classifiedSymbols:
      let catView = CSkinClassifiedCategoryListView(frame: .zero)
      let items = node.dataSource.flatMap { layout.dataSources[$0] } ?? []
      catView.configure(
        node: node,
        categories: items,
        layout: layout,
        context: runtimeContext,
        package: skinPackage,
        appearance: appearance,
        assetCache: assetCache
      )
      return catView

    case .subClassifiedSymbols, .symbols, .horizontalSymbols, .numericSymbols, .categorySymbols, .t9Symbols:
      let gridView = CSkinSubClassifiedGridView(frame: .zero)
      let items = node.dataSource.flatMap { layout.dataSources[$0] } ?? []
      gridView.configure(
        node: node,
        items: items,
        layout: layout,
        context: runtimeContext,
        package: skinPackage,
        appearance: appearance,
        assetCache: assetCache
      )
      gridView.onSelectItem = { [weak self] item in
        guard let self = self else { return }
        self.delegate?.skinKeyboard(self, didSelectSymbol: item)
      }
      if node.type == .subClassifiedSymbols {
        subClassifiedGridViews.append(gridView)
      }
      return gridView

    case .verticalCandidates, .button:
      return UIView(frame: .zero)
    }
  }

  /// Wires `classifiedSymbols` category taps directly to the sibling `subClassifiedSymbols` grid
  /// using `layout.resolveSubClassifiedSymbols()` (handles `kaomoji` dynamic `root[categoryName]` arrays).
  private func wireSubClassifiedPairIfNeeded(in container: UIView, layout: CSkinKeyboardLayout) {
    guard let paired = layout.resolveSubClassifiedSymbols() else { return }
    let entries = placedCellsByRegion[ObjectIdentifier(container)] ?? []
    guard
      let catView = entries.first(where: { $0.name == paired.categoriesNode.name })?.view as? CSkinClassifiedCategoryListView,
      let subView = entries.first(where: { $0.name == paired.subGridNode.name })?.view as? CSkinSubClassifiedGridView
    else { return }

    subView.updateItems(paired.items(forCategoryIndex: 0))
    catView.onSelectCategoryIndex = { [weak subView] index in
      subView?.updateItems(paired.items(forCategoryIndex: index))
    }
  }

  private func layoutRegion(
    container: UIView,
    regionStyle: CSkinRegionStyle?,
    layoutNodes: [CSkinLayoutNode],
    layout: CSkinKeyboardLayout,
    scale: Double,
    containerHeightOverrides: [String: Double] = [:]
  ) {
    if let bgView = container.viewWithTag(999_001) {
      bgView.frame = container.bounds
    }

    guard !layoutNodes.isEmpty, !container.bounds.isEmpty else { return }
    let innerRect = CSkinRect(cgRect: container.bounds).inset(by: regionStyle?.insets ?? .zero)
    let placed = CSkinLayoutCalculator.calculateCells(
      nodes: layoutNodes,
      in: innerRect,
      layout: layout,
      isSplit: runtimeContext.isSplit,
      displayScale: scale,
      containerHeightOverrides: containerHeightOverrides
    )

    let entries = placedCellsByRegion[ObjectIdentifier(container)] ?? []
    var viewIndexByName: [String: [UIView]] = [:]
    for (name, view) in entries {
      viewIndexByName[name, default: []].append(view)
    }
    var consumed: [String: Int] = [:]

    for cell in placed {
      let idx = consumed[cell.name] ?? 0
      if let views = viewIndexByName[cell.name], idx < views.count {
        views[idx].frame = cell.touchRect.cgRect
        consumed[cell.name] = idx + 1
      }
    }
  }

  private func collectCellNames(from nodes: [CSkinLayoutNode]) -> [String] {
    var names: [String] = []
    for node in nodes {
      switch node {
      case .cell(let name):
        names.append(name)
      case .hStack(_, let subviews), .vStack(_, let subviews):
        names.append(contentsOf: collectCellNames(from: subviews))
      }
    }
    return names
  }

  // MARK: - Action Routing

  private func handleButtonAction(_ action: CSkinAction, sourceKey: String) {
    // Track lastAction for Schema v2 `when.lastAction` predicate
    runtimeContext.lastAction = action

    // Skin-internal state toggles (`setSkinState` / `toggleSkinState`)
    if CSkinStateResolver.applySkinStateAction(action, to: &runtimeContext.skinStates) {
      updateRuntimeContext(runtimeContext)
      return
    }

    switch action {
    case .keyboardType(let targetType):
      switchKeyboardType(targetType)
      return

    case .returnPrimaryKeyboard:
      if activeKeyboardType != "pinyin" {
        switchKeyboardType("pinyin")
      }
      delegate?.skinKeyboardDidRequestReturnPrimaryKeyboard(self)
      return

    case .returnLastKeyboard:
      delegate?.skinKeyboardDidRequestReturnLastKeyboard(self)
      return

    case .shortcut(let cmd):
      switch cmd {
      case .candidateFilterPanelToggle, .candidatesBarStateToggle:
        handleCandidateChevronTap(sourceKey: sourceKey)
        return
      case .subCollectionPageUp:
        subClassifiedGridViews.forEach { $0.scrollPage(up: true) }
        return
      case .subCollectionPageDown:
        subClassifiedGridViews.forEach { $0.scrollPage(up: false) }
        return
      default:
        delegate?.skinKeyboard(self, didRequestShortcut: cmd)
        return
      }

    case .none:
      return

    default:
      delegate?.skinKeyboard(self, didTriggerAction: action, sourceKey: sourceKey)
    }
  }
}
#endif
