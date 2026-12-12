#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import UIKit

/// Built-in expandable Candidate Filter Panel triggered by `#candidateFilterPanelToggle`
/// and styled by `CSkinCandidateFilterPanelStyle`.
///
/// Supports:
/// - Scope filtering: `全部` / `单字` / `表情`
/// - First-stroke (`首笔`) toggle revealing 5 stroke filter chips (`一 丨 丿 丶 乙`)
/// - Collapse & Backspace utility buttons
/// - iOS 26 Liquid Glass transparent pass-through when `style.backgroundColor` is omitted
public final class CSkinCandidateFilterPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  private let topBarView = UIView(frame: .zero)
  private let strokeBarView = UIView(frame: .zero)
  private let collectionView: UICollectionView
  private let flowLayout = UICollectionViewFlowLayout()
  private let emptyHeadingLabel = UILabel(frame: .zero)

  private var scopeButtons: [UIButton] = []
  private let strokeToggleButton = UIButton(type: .custom)
  private let backspaceButton = UIButton(type: .custom)
  private let collapseButton = UIButton(type: .custom)
  private var strokeButtons: [UIButton] = []

  private var allCandidates: [CSkinCandidateItem] = []
  private var filteredCandidates: [CSkinCandidateItem] = []
  private var activeScope: CSkinCandidateFilterScope = .all
  private var isStrokeBarVisible = false
  private var activeStroke: CSkinStrokeCategory?

  private var panelStyle = CSkinCandidateFilterPanelStyle()
  private var candidateCornerRadius: CGFloat = 8

  public var onSelectCandidate: ((CSkinCandidateItem) -> Void)?
  // When embedded, the root keeps its existing toggle above both states.
  var externalChevronSize: CGSize = .zero {
    didSet {
      guard oldValue != externalChevronSize else { return }
      collapseButton.isHidden = externalChevronSize != .zero
      setNeedsLayout()
    }
  }

  public var onCollapse: (() -> Void)?
  public var onBackspace: (() -> Void)?
  public var strokeMatcher: ((CSkinCandidateItem, CSkinStrokeCategory) -> Bool)?

  /// Optional user font-size override (pt) for candidates inside the expanded filter panel.
  public var candidateFontSizeOverride: CGFloat? {
    didSet {
      if oldValue != candidateFontSizeOverride {
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.reloadData()
      }
    }
  }

  private var effectiveCandidateFontSize: CGFloat {
    if let override = candidateFontSizeOverride, override > 0 {
      return max(12.0, min(36.0, override))
    }
    return CGFloat(panelStyle.resolvedCandidateStyle().fontSize ?? 20)
  }

  public override init(frame: CGRect) {
    flowLayout.scrollDirection = .vertical
    flowLayout.minimumInteritemSpacing = 6
    flowLayout.minimumLineSpacing = 6
    flowLayout.sectionInset = UIEdgeInsets(top: 6, left: 8, bottom: 8, right: 8)
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)

    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear

    topBarView.isOpaque = false
    topBarView.backgroundColor = .clear
    strokeBarView.isOpaque = false
    strokeBarView.backgroundColor = .clear
    addSubview(topBarView)
    addSubview(strokeBarView)
    strokeBarView.isHidden = true

    setupTopBar()
    setupStrokeBar()

    collectionView.backgroundColor = .clear
    collectionView.isOpaque = false
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(CSkinFilterCandidateCell.self, forCellWithReuseIdentifier: CSkinFilterCandidateCell.reuseId)
    addSubview(collectionView)

    emptyHeadingLabel.textAlignment = .center
    emptyHeadingLabel.isHidden = true
    addSubview(emptyHeadingLabel)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupTopBar() {
    for scope in CSkinCandidateFilterScope.allCases {
      let btn = UIButton(type: .custom)
      btn.tag = scope.rawValue
      btn.setTitle(scope.title, for: .normal)
      btn.layer.cornerCurve = .continuous
      btn.layer.cornerRadius = 7
      btn.addTarget(self, action: #selector(handleScopeTap(_:)), for: .touchUpInside)
      topBarView.addSubview(btn)
      scopeButtons.append(btn)
    }

    strokeToggleButton.setTitle("首笔", for: .normal)
    strokeToggleButton.layer.cornerCurve = .continuous
    strokeToggleButton.layer.cornerRadius = 7
    strokeToggleButton.addTarget(self, action: #selector(handleToggleStrokeBar), for: .touchUpInside)
    topBarView.addSubview(strokeToggleButton)

    backspaceButton.layer.cornerCurve = .continuous
    backspaceButton.layer.cornerRadius = 7
    backspaceButton.addTarget(self, action: #selector(handleBackspaceTap), for: .touchUpInside)
    topBarView.addSubview(backspaceButton)

    collapseButton.layer.cornerCurve = .continuous
    collapseButton.layer.cornerRadius = 7
    collapseButton.addTarget(self, action: #selector(handleCollapseTap), for: .touchDown)
    topBarView.addSubview(collapseButton)
  }

  private func setupStrokeBar() {
    for (idx, stroke) in CSkinStrokeCategory.allCases.enumerated() {
      let btn = UIButton(type: .custom)
      btn.tag = idx
      btn.setTitle(stroke.rawValue, for: .normal)
      btn.layer.cornerCurve = .continuous
      btn.layer.cornerRadius = 7
      btn.addTarget(self, action: #selector(handleStrokeTap(_:)), for: .touchUpInside)
      strokeBarView.addSubview(btn)
      strokeButtons.append(btn)
    }
  }

  // MARK: - Configuration & Data Updates

  public func configure(
    style: CSkinCandidateFilterPanelStyle?,
    candidateCornerRadius: Double?
  ) {
    self.panelStyle = style ?? CSkinCandidateFilterPanelStyle()
    self.candidateCornerRadius = CGFloat(candidateCornerRadius ?? 8)

    if let bg = self.panelStyle.backgroundColor, !bg.isLiquidGlassPassThrough, !bg.isFullyTransparent {
      backgroundColor = bg.uiColor
    } else {
      // Omitted / Liquid Glass sentinel backgroundColor -> pure transparent pass-through
      backgroundColor = .clear
    }

    applyToolAndStrokeStyles()
    collectionView.reloadData()
  }

  public func updateCandidates(_ items: [CSkinCandidateItem]) {
    allCandidates = items
    refilter()
  }

  public func resetFilters() {
    activeScope = .all
    isStrokeBarVisible = false
    activeStroke = nil
    strokeBarView.isHidden = true
    applyToolAndStrokeStyles()
    refilter()
    setNeedsLayout()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    let topPad: CGFloat = max(6, externalChevronSize.height - 40)
    let topH: CGFloat = 40
    topBarView.frame = CGRect(x: 0, y: topPad, width: bounds.width, height: topH)
    layoutTopBarButtons()

    var contentTop = topPad + topH
    if isStrokeBarVisible {
      let strokeH: CGFloat = 36
      strokeBarView.frame = CGRect(x: 0, y: contentTop, width: bounds.width, height: strokeH)
      layoutStrokeButtons()
      contentTop += strokeH
    }

    let gridFrame = CGRect(x: 0, y: contentTop, width: bounds.width, height: max(0, bounds.height - contentTop))
    collectionView.frame = gridFrame
    emptyHeadingLabel.frame = gridFrame
  }

  private func layoutTopBarButtons() {
    let padX: CGFloat = 8
    let padY: CGFloat = 4
    let h = max(28, topBarView.bounds.height - padY * 2)
    let rightBtnW: CGFloat = 46

    collapseButton.frame = CGRect(x: topBarView.bounds.width - padX - rightBtnW, y: padY, width: rightBtnW, height: h)
    let rightEdge = collapseButton.isHidden ? topBarView.bounds.width - externalChevronSize.width : collapseButton.frame.minX
    backspaceButton.frame = CGRect(x: rightEdge - 6 - rightBtnW, y: padY, width: rightBtnW, height: h)

    let leftMaxX = backspaceButton.frame.minX - 8
    let leftButtons = scopeButtons + [strokeToggleButton]
    let spacing: CGFloat = 6
    let totalSpacing = spacing * CGFloat(max(0, leftButtons.count - 1))
    let eachW = min(64, max(0, (leftMaxX - padX - totalSpacing) / CGFloat(leftButtons.count)))

    var x = padX
    for btn in leftButtons {
      btn.frame = CGRect(x: x, y: padY, width: eachW, height: h)
      x += eachW + spacing
    }
  }

  private func layoutStrokeButtons() {
    let padX: CGFloat = 10
    let padY: CGFloat = 3
    let spacing: CGFloat = 8
    let count = strokeButtons.count
    guard count > 0 else { return }
    let h = max(24, strokeBarView.bounds.height - padY * 2)
    let w = (strokeBarView.bounds.width - padX * 2 - spacing * CGFloat(count - 1)) / CGFloat(count)
    for (i, btn) in strokeButtons.enumerated() {
      btn.frame = CGRect(x: padX + CGFloat(i) * (w + spacing), y: padY, width: w, height: h)
    }
  }

  // MARK: - Actions & Filtering

  @objc private func handleScopeTap(_ sender: UIButton) {
    guard let scope = CSkinCandidateFilterScope(rawValue: sender.tag) else { return }
    activeScope = scope
    applyToolAndStrokeStyles()
    refilter()
  }

  @objc private func handleToggleStrokeBar() {
    isStrokeBarVisible.toggle()
    if !isStrokeBarVisible {
      activeStroke = nil
    }
    strokeBarView.isHidden = !isStrokeBarVisible
    applyToolAndStrokeStyles()
    refilter()
    setNeedsLayout()
  }

  @objc private func handleStrokeTap(_ sender: UIButton) {
    let all = CSkinStrokeCategory.allCases
    guard sender.tag >= 0, sender.tag < all.count else { return }
    let tapped = all[sender.tag]
    activeStroke = (activeStroke == tapped) ? nil : tapped
    applyToolAndStrokeStyles()
    refilter()
  }

  @objc private func handleBackspaceTap() {
    onBackspace?()
  }

  @objc private func handleCollapseTap() {
    onCollapse?()
  }

  private func refilter() {
    var result = allCandidates

    switch activeScope {
    case .all:
      break
    case .singleChar:
      result = result.filter { item in
        item.text.count == 1 && !Self.isEmojiString(item.text)
      }
    case .emoji:
      result = result.filter { Self.isEmojiString($0.text) }
    }

    if let stroke = activeStroke, let matcher = strokeMatcher {
      result = result.filter { matcher($0, stroke) }
    }

    filteredCandidates = result
    collectionView.reloadData()

    let isEmpty = filteredCandidates.isEmpty
    emptyHeadingLabel.isHidden = !isEmpty
    if isEmpty {
      switch activeScope {
      case .all: emptyHeadingLabel.text = "暂无候选"
      case .singleChar: emptyHeadingLabel.text = "未找到单字"
      case .emoji: emptyHeadingLabel.text = "未找到表情"
      }
    }
  }

  private func applyToolAndStrokeStyles() {
    let tool = panelStyle.resolvedToolStyle()
    let stroke = panelStyle.resolvedStrokeStyle()
    let heading = panelStyle.resolvedHeadingStyle()

    let toolFont = UIFont.systemFont(ofSize: CGFloat(tool.fontSize ?? 15), weight: .regular)
    let toolNormalText = tool.normal?.textColor?.uiColor ?? .label
    let toolNormalBg = tool.normal?.backgroundColor?.uiColor ?? .clear
    let toolSelectedText = tool.selected?.textColor?.uiColor ?? toolNormalText
    let toolSelectedBg = tool.selected?.backgroundColor?.uiColor ?? UIColor.systemGray4.withAlphaComponent(0.35)

    for btn in scopeButtons {
      let isSelected = (btn.tag == activeScope.rawValue)
      btn.titleLabel?.font = toolFont
      btn.setTitleColor(isSelected ? toolSelectedText : toolNormalText, for: .normal)
      btn.backgroundColor = isSelected ? toolSelectedBg : toolNormalBg
    }

    strokeToggleButton.titleLabel?.font = toolFont
    strokeToggleButton.setTitleColor(isStrokeBarVisible ? toolSelectedText : toolNormalText, for: .normal)
    strokeToggleButton.backgroundColor = isStrokeBarVisible ? toolSelectedBg : toolNormalBg

    let iconCfg = UIImage.SymbolConfiguration(pointSize: CGFloat(tool.fontSize ?? 15), weight: .regular)
    let bsImg = UIImage(systemName: "delete.left", withConfiguration: iconCfg)?.withTintColor(toolNormalText, renderingMode: .alwaysOriginal)
    backspaceButton.setImage(bsImg, for: .normal)
    backspaceButton.backgroundColor = toolNormalBg

    let upImg = UIImage(systemName: "chevron.up", withConfiguration: iconCfg)?.withTintColor(toolNormalText, renderingMode: .alwaysOriginal)
    collapseButton.setImage(upImg, for: .normal)
    collapseButton.backgroundColor = toolNormalBg

    let strokeFont = UIFont.systemFont(ofSize: CGFloat(stroke.fontSize ?? 17), weight: .regular)
    let strokeNormalText = stroke.normal?.textColor?.uiColor ?? .label
    let strokeNormalBg = stroke.normal?.backgroundColor?.uiColor ?? .clear
    let strokeSelectedText = stroke.selected?.textColor?.uiColor ?? strokeNormalText
    let strokeSelectedBg = stroke.selected?.backgroundColor?.uiColor ?? toolSelectedBg

    for (idx, btn) in strokeButtons.enumerated() {
      let cat = CSkinStrokeCategory.allCases[idx]
      let isSel = (activeStroke == cat)
      btn.titleLabel?.font = strokeFont
      btn.setTitleColor(isSel ? strokeSelectedText : strokeNormalText, for: .normal)
      btn.backgroundColor = isSel ? strokeSelectedBg : strokeNormalBg
    }

    emptyHeadingLabel.font = UIFont.systemFont(ofSize: CGFloat(heading.fontSize ?? 13), weight: .regular)
    emptyHeadingLabel.textColor = heading.normal?.textColor?.uiColor ?? .secondaryLabel
  }

  private static func isEmojiString(_ text: String) -> Bool {
    guard !text.isEmpty else { return false }
    return text.unicodeScalars.contains { scalar in
      scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && !scalar.isASCII)
    }
  }

  // MARK: - UICollectionViewDataSource & Delegate

  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    filteredCandidates.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: CSkinFilterCandidateCell.reuseId,
      for: indexPath
    ) as? CSkinFilterCandidateCell else {
      return UICollectionViewCell()
    }
    let item = filteredCandidates[indexPath.item]
    cell.configure(
      item: item,
      partStyle: panelStyle.resolvedCandidateStyle(),
      cornerRadius: candidateCornerRadius,
      fontSizeOverride: candidateFontSizeOverride
    )
    return cell
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let item = filteredCandidates[indexPath.item]
    let fontSize = effectiveCandidateFontSize
    let font = UIFont.systemFont(ofSize: fontSize, weight: .regular)
    let textW = ceil((item.text as NSString).size(withAttributes: [.font: font]).width)
    let minColW = max(44, floor((collectionView.bounds.width - 16 - 30) / 6.0))
    return CGSize(width: max(minColW, textW + 18), height: max(42, ceil(fontSize * 1.9)))
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: true)
    guard indexPath.item < filteredCandidates.count else { return }
    onSelectCandidate?(filteredCandidates[indexPath.item])
  }
}

private final class CSkinFilterCandidateCell: UICollectionViewCell {
  static let reuseId = "CSkinFilterCandidateCell"

  private let label = UILabel(frame: .zero)
  private var partStyle = CSkinFilterPartStyle()
  private var isPreferred = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    contentView.isOpaque = false
    contentView.backgroundColor = .clear
    contentView.layer.cornerCurve = .continuous
    label.textAlignment = .center
    label.numberOfLines = 1
    contentView.addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet { updateColors() }
  }

  func configure(
    item: CSkinCandidateItem,
    partStyle: CSkinFilterPartStyle,
    cornerRadius: CGFloat,
    fontSizeOverride: CGFloat? = nil
  ) {
    self.partStyle = partStyle
    self.isPreferred = item.isPreferred
    contentView.layer.cornerRadius = cornerRadius
    label.text = item.text
    let size: CGFloat
    if let override = fontSizeOverride, override > 0 {
      size = max(12.0, min(36.0, override))
    } else {
      size = CGFloat(partStyle.fontSize ?? 20)
    }
    label.font = UIFont.systemFont(ofSize: size, weight: .regular)
    updateColors()
  }

  private func updateColors() {
    if isHighlighted {
      contentView.backgroundColor = partStyle.pressed?.backgroundColor?.uiColor ?? UIColor.systemGray4.withAlphaComponent(0.35)
      label.textColor = partStyle.pressed?.textColor?.uiColor ?? partStyle.normal?.textColor?.uiColor ?? .label
    } else if isPreferred {
      contentView.backgroundColor = partStyle.selected?.backgroundColor?.uiColor ?? .clear
      label.textColor = partStyle.selected?.textColor?.uiColor ?? partStyle.normal?.textColor?.uiColor ?? .label
    } else {
      contentView.backgroundColor = partStyle.normal?.backgroundColor?.uiColor ?? .clear
      label.textColor = partStyle.normal?.textColor?.uiColor ?? .label
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    label.frame = contentView.bounds
  }
}
#endif
