#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import UIKit

// MARK: - Preedit Area View (Non-Inline Mode)

public final class CSkinPreeditView: UIView {
  private let label = UILabel(frame: .zero)
  private var insets: UIEdgeInsets = UIEdgeInsets(top: 2, left: 14, bottom: 2, right: 14)
  private var lastRegionStyle: CSkinRegionStyle?
  private var lastForegroundStyle: CSkinPreeditForegroundStyle?

  public var text: String = "" {
    didSet { label.text = text }
  }

  /// Optional user font-size override (pt). Clamped to `>= 14pt` for readability.
  public var preeditFontSizeOverride: CGFloat? {
    didSet {
      if oldValue != preeditFontSizeOverride {
        applyTypographyAndInsets()
      }
    }
  }

  /// Current rendered font size (pt), exposed for layout & snapshot verification.
  public var currentFontPointSize: CGFloat {
    label.font.pointSize
  }

  /// Current frame of the preedit text label inside `CSkinPreeditView`.
  public var preeditLabelFrame: CGRect {
    label.frame
  }

  public override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    label.numberOfLines = 1
    label.lineBreakMode = .byTruncatingHead
    label.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
    label.textColor = .label
    addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func configure(
    regionStyle: CSkinRegionStyle?,
    foregroundStyle: CSkinPreeditForegroundStyle?
  ) {
    lastRegionStyle = regionStyle
    lastForegroundStyle = foregroundStyle
    applyTypographyAndInsets()
  }

  private func applyTypographyAndInsets() {
    let raw = lastRegionStyle?.insets.uiEdgeInsets ?? .zero
    // Keep generous horizontal padding (>= 14pt) so preedit never hugs x = 0 inside iOS 26 rounded corners.
    insets = UIEdgeInsets(
      top: raw.top,
      left: max(14.0, raw.left),
      bottom: raw.bottom,
      right: max(14.0, raw.right)
    )
    let skinSize = CGFloat(lastForegroundStyle?.fontSize?.resolve() ?? 15.0)
    let effectiveSize: CGFloat
    if let override = preeditFontSizeOverride, override > 0 {
      effectiveSize = max(14.0, min(32.0, override))
    } else {
      effectiveSize = max(15.0, skinSize)
    }
    let weight = lastForegroundStyle?.fontWeight?.uiFontWeight ?? .regular
    label.font = UIFont.systemFont(ofSize: effectiveSize, weight: weight)
    label.textColor = lastForegroundStyle?.textColor?.uiColor ?? .label
    setNeedsLayout()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    // The native landscape top row is only 18pt high.
    let height = max(0, bounds.height)
    let font: UIFont = label.font
    let scale = min(1, height / max(1, font.lineHeight))
    label.transform = .identity
    let rect = bounds.inset(by: insets)
    guard height > 0 else {
      label.frame = .zero
      return
    }
    if rect.height >= font.lineHeight {
      label.frame = rect
      return
    }
    label.bounds = CGRect(x: 0, y: 0, width: max(0, rect.width) / scale, height: font.lineHeight)
    label.center = CGPoint(x: rect.midX, y: bounds.midY)
    label.transform = CGAffineTransform(scaleX: scale, y: scale)
  }
}

// MARK: - Horizontal Candidates Bar (`horizontalCandidates`)

public final class CSkinCandidateBarView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  private let collectionView: UICollectionView
  private let flowLayout = UICollectionViewFlowLayout()
  private let dismissPredictionsButton = UIButton(type: .system)

  private var rawCandidates: [CSkinCandidateItem] = []
  private var visibleCandidates: [CSkinCandidateItem] = []
  private var candidateStyle = CSkinCandidateStyle()
  private var contextMenuItems: [CSkinCandidateContextMenuItem] = []
  private var contentInsets: UIEdgeInsets = .zero
  private var interCellSpacing: CGFloat = 6

  /// When `true` and composing, hides index 0 from the bar (used with inline first-candidate display).
  public var hideFirstCandidate: Bool = false {
    didSet {
      if oldValue != hideFirstCandidate { rebuildVisibleCandidates() }
    }
  }

  /// Controls whether candidate comments are rendered alongside candidate text.
  public var showComments: Bool = false {
    didSet {
      if oldValue != showComments { collectionView.reloadData() }
    }
  }

  /// Optional user font-size override (pt). Immediately rescales candidate text and recalculates pill widths.
  public var candidateFontSizeOverride: CGFloat? {
    didSet {
      if oldValue != candidateFontSizeOverride {
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.reloadData()
      }
    }
  }

  /// Effective rendered candidate text font size (pt).
  public var effectiveCandidateFontPointSize: CGFloat {
    if let override = candidateFontSizeOverride, override > 0 {
      return max(12.0, min(36.0, override))
    }
    return CGFloat(candidateStyle.textFontSize.resolve())
  }

  /// Optional inline preedit display string exposed for coordinator inspection.
  public var preeditDisplayText: String = ""

  public var onSelectCandidate: ((CSkinCandidateItem) -> Void)?
  public var onInvokeContextMenu: ((CSkinAction, CSkinCandidateItem) -> Void)?
  public var onDismissPredictions: (() -> Void)?

  private var isShowingPredictionsOnly: Bool {
    !visibleCandidates.isEmpty && visibleCandidates.allSatisfy(\.isPrediction)
  }

  public override init(frame: CGRect) {
    flowLayout.scrollDirection = .horizontal
    flowLayout.minimumInteritemSpacing = 6
    flowLayout.minimumLineSpacing = 6
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    super.init(frame: frame)

    isOpaque = false
    backgroundColor = .clear

    collectionView.backgroundColor = .clear
    collectionView.isOpaque = false
    collectionView.showsHorizontalScrollIndicator = false
    collectionView.showsVerticalScrollIndicator = false
    collectionView.alwaysBounceHorizontal = true
    collectionView.contentInsetAdjustmentBehavior = .never
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(CSkinCandidateCell.self, forCellWithReuseIdentifier: CSkinCandidateCell.reuseId)
    addSubview(collectionView)

    let closeCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    dismissPredictionsButton.setImage(UIImage(systemName: "xmark", withConfiguration: closeCfg), for: .normal)
    dismissPredictionsButton.tintColor = .secondaryLabel
    dismissPredictionsButton.isHidden = true
    dismissPredictionsButton.addTarget(self, action: #selector(handleDismissPredictions), for: .touchUpInside)
    addSubview(dismissPredictionsButton)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func configure(
    collectionNode: CSkinCollectionNode?,
    candidateStyle: CSkinCandidateStyle?,
    contextMenu: [CSkinCandidateContextMenuItem],
    predictCloseButtonStyle: CSkinButtonStyle? = nil
  ) {
    self.candidateStyle = candidateStyle ?? CSkinCandidateStyle()
    self.contextMenuItems = contextMenu
    self.contentInsets = collectionNode?.insets.uiEdgeInsets ?? .zero
    self.interCellSpacing = CGFloat(collectionNode?.interCellSpacing ?? 6)
    flowLayout.minimumLineSpacing = interCellSpacing
    flowLayout.minimumInteritemSpacing = interCellSpacing

    if case .systemImage(let sysImg) = predictCloseButtonStyle,
       let name = sysImg.resolvedImageName(highlighted: false)
    {
      let cfg = UIImage.SymbolConfiguration(
        pointSize: CGFloat(sysImg.fontSize?.resolve() ?? 14),
        weight: sysImg.fontWeight?.uiSymbolWeight ?? .medium
      )
      dismissPredictionsButton.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
      if let tint = sysImg.normalColor?.uiColor {
        dismissPredictionsButton.tintColor = tint
      }
    } else if let textColor = self.candidateStyle.commentColor?.uiColor ?? self.candidateStyle.textColor?.uiColor {
      dismissPredictionsButton.tintColor = textColor
    }

    collectionView.reloadData()
    setNeedsLayout()
  }

  public func updateCandidates(_ items: [CSkinCandidateItem]) {
    rawCandidates = items
    rebuildVisibleCandidates()
  }

  private func rebuildVisibleCandidates() {
    let isPredictionMode = !rawCandidates.isEmpty && rawCandidates.allSatisfy(\.isPrediction)
    if hideFirstCandidate && !isPredictionMode && rawCandidates.count > 1 {
      visibleCandidates = Array(rawCandidates.dropFirst())
    } else {
      visibleCandidates = rawCandidates
    }
    dismissPredictionsButton.isHidden = !isShowingPredictionsOnly
    collectionView.reloadData()
    if !visibleCandidates.isEmpty {
      collectionView.setContentOffset(.zero, animated: false)
    }
    setNeedsLayout()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    let insetRect = bounds.inset(by: contentInsets)
    if !dismissPredictionsButton.isHidden {
      let btnW: CGFloat = 32
      collectionView.frame = CGRect(
        x: insetRect.minX,
        y: insetRect.minY,
        width: max(0, insetRect.width - btnW),
        height: insetRect.height
      )
      dismissPredictionsButton.frame = CGRect(
        x: insetRect.maxX - btnW,
        y: insetRect.minY,
        width: btnW,
        height: insetRect.height
      )
    } else {
      collectionView.frame = insetRect
    }
  }

  @objc private func handleDismissPredictions() {
    onDismissPredictions?()
  }

  // MARK: - UICollectionViewDataSource

  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    visibleCandidates.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: CSkinCandidateCell.reuseId,
      for: indexPath
    ) as? CSkinCandidateCell else {
      return UICollectionViewCell()
    }
    cell.configure(
      item: visibleCandidates[indexPath.item],
      style: candidateStyle,
      showComments: showComments,
      fontSizeOverride: candidateFontSizeOverride
    )
    return cell
  }

  // MARK: - UICollectionViewDelegateFlowLayout

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let item = visibleCandidates[indexPath.item]
    let fontSize = effectiveCandidateFontPointSize
    let weight = candidateStyle.textFontWeight?.uiFontWeight ?? .regular
    let textFont = UIFont.systemFont(ofSize: fontSize, weight: weight)
    let textWidth = (item.text as NSString).size(withAttributes: [.font: textFont]).width

    var extraWidth: CGFloat = 0
    if showComments, let comment = item.comment, !comment.isEmpty {
      let cFont = UIFont.systemFont(
        ofSize: CGFloat(candidateStyle.commentFontSize.resolve()),
        weight: candidateStyle.commentFontWeight?.uiFontWeight ?? .regular
      )
      extraWidth = (comment as NSString).size(withAttributes: [.font: cFont]).width + 4
    }

    // Schema v2 horizontal pill sizing (generous 9pt horizontal breathing room per side matching iOS 26 demo).
    let width = ceil(max(36, textWidth + extraWidth + 18))
    return CGSize(width: width, height: max(1, collectionView.bounds.height))
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: true)
    guard indexPath.item < visibleCandidates.count else { return }
    onSelectCandidate?(visibleCandidates[indexPath.item])
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfigurationForItemAt indexPath: IndexPath,
    point: CGPoint
  ) -> UIContextMenuConfiguration? {
    guard indexPath.item < visibleCandidates.count else { return nil }
    let item = visibleCandidates[indexPath.item]
    if item.isPrediction {
      return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
        let forgetAction = UIAction(
          title: "遗忘联想词",
          image: UIImage(systemName: "trash"),
          attributes: .destructive
        ) { _ in
          self?.onInvokeContextMenu?(.sendKeys("Shift+Delete"), item)
        }
        let copyAction = UIAction(
          title: "复制候选",
          image: UIImage(systemName: "doc.on.doc")
        ) { _ in
          self?.onInvokeContextMenu?(.shortcut(.copy), item)
        }
        return UIMenu(title: item.text, children: [forgetAction, copyAction])
      }
    }
    guard !contextMenuItems.isEmpty else { return nil }
    let menuSpecs = contextMenuItems
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
      let actions = menuSpecs.map { spec in
        UIAction(title: spec.name) { _ in
          self?.onInvokeContextMenu?(spec.action, item)
        }
      }
      return UIMenu(title: item.text, children: actions)
    }
  }
}

// MARK: - Candidate Cell

private final class CSkinCandidateCell: UICollectionViewCell {
  static let reuseId = "CSkinCandidateCell"

  private let pillBackgroundView = UIView(frame: .zero)
  private let titleLabel = UILabel(frame: .zero)
  private let commentLabel = UILabel(frame: .zero)
  private var style = CSkinCandidateStyle()
  private var isPreferredItem = false
  private var hasComment = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.backgroundColor = .clear
    contentView.isOpaque = false
    backgroundColor = .clear
    isOpaque = false

    pillBackgroundView.layer.cornerCurve = .continuous
    pillBackgroundView.isUserInteractionEnabled = false
    contentView.addSubview(pillBackgroundView)

    titleLabel.textAlignment = .center
    titleLabel.numberOfLines = 1
    contentView.addSubview(titleLabel)

    commentLabel.textAlignment = .left
    commentLabel.numberOfLines = 1
    contentView.addSubview(commentLabel)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet { updatePillColor() }
  }

  func configure(
    item: CSkinCandidateItem,
    style: CSkinCandidateStyle,
    showComments: Bool,
    fontSizeOverride: CGFloat? = nil
  ) {
    self.style = style
    self.isPreferredItem = item.isPreferred

    let effectiveFontSize: CGFloat
    if let override = fontSizeOverride, override > 0 {
      effectiveFontSize = max(12.0, min(36.0, override))
    } else {
      effectiveFontSize = CGFloat(style.textFontSize.resolve())
    }
    let textFont = UIFont.systemFont(
      ofSize: effectiveFontSize,
      weight: style.textFontWeight?.uiFontWeight ?? .regular
    )
    titleLabel.font = textFont
    titleLabel.text = item.text
    let textColor = (item.isPreferred ? style.preferredTextColor : nil) ?? style.textColor
    titleLabel.textColor = textColor?.uiColor ?? .label

    if showComments, let comment = item.comment, !comment.isEmpty {
      hasComment = true
      commentLabel.isHidden = false
      commentLabel.text = comment
      commentLabel.font = UIFont.systemFont(
        ofSize: CGFloat(style.commentFontSize.resolve()),
        weight: style.commentFontWeight?.uiFontWeight ?? .regular
      )
      let cColor = (item.isPreferred ? style.preferredCommentColor : nil) ?? style.commentColor
      commentLabel.textColor = cColor?.uiColor ?? .secondaryLabel
    } else {
      hasComment = false
      commentLabel.isHidden = true
      commentLabel.text = nil
    }

    pillBackgroundView.layer.cornerRadius = CGFloat(style.backgroundCornerRadius ?? 0)
    updatePillColor()
    setNeedsLayout()
  }

  private func updatePillColor() {
    if isHighlighted, let hi = style.highlightBackgroundColor {
      pillBackgroundView.backgroundColor = hi.uiColor
    } else if isPreferredItem, let pref = style.preferredBackgroundColor {
      pillBackgroundView.backgroundColor = pref.uiColor
    } else {
      pillBackgroundView.backgroundColor = .clear
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // `candidateStyle.insets` shrinks the highlight/preferred background pill, NOT text padding.
    pillBackgroundView.frame = contentView.bounds.inset(by: style.insets.uiEdgeInsets)

    if hasComment {
      let tSize = titleLabel.sizeThatFits(contentView.bounds.size)
      let cSize = commentLabel.sizeThatFits(contentView.bounds.size)
      let totalW = tSize.width + 4 + cSize.width
      let startX = max(8, (contentView.bounds.width - totalW) / 2.0)
      titleLabel.frame = CGRect(x: startX, y: 0, width: tSize.width, height: contentView.bounds.height)
      commentLabel.frame = CGRect(x: startX + tSize.width + 4, y: 0, width: cSize.width, height: contentView.bounds.height)
    } else {
      titleLabel.frame = contentView.bounds
    }
  }
}

// MARK: - T9 Horizontal Pinyin Syllable Strip (`t9HorizontalSymbols`)

public final class CSkinT9PinyinStripView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  private let collectionView: UICollectionView
  private let flowLayout = UICollectionViewFlowLayout()
  private var backgroundLayerView: UIView?

  private var syllables: [String] = []
  private var cellInsets: UIEdgeInsets = .zero
  private var contentInsets: UIEdgeInsets = .zero
  private var cellBgStyle: CSkinGeometryStyle?
  private var cellTextStyle: CSkinTextStyle?

  public var onSelectSyllable: ((String) -> Void)?

  /// Whether the T9 strip divider background is currently visible (shown only while syllables exist).
  public var isDividerBackgroundVisible: Bool {
    !(backgroundLayerView?.isHidden ?? true)
  }

  public override init(frame: CGRect) {
    flowLayout.scrollDirection = .horizontal
    flowLayout.minimumInteritemSpacing = 4
    flowLayout.minimumLineSpacing = 4
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    super.init(frame: frame)

    isOpaque = false
    backgroundColor = .clear
    collectionView.backgroundColor = .clear
    collectionView.isOpaque = false
    collectionView.showsHorizontalScrollIndicator = false
    collectionView.showsVerticalScrollIndicator = false
    collectionView.contentInsetAdjustmentBehavior = .never
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(CSkinT9SyllableCell.self, forCellWithReuseIdentifier: CSkinT9SyllableCell.reuseId)
    addSubview(collectionView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func configure(
    collectionNode: CSkinCollectionNode,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext = CSkinRuntimeContext(),
    package: CSkinPackage? = nil,
    appearance: CSkinAppearance = .light,
    assetCache: CSkinAssetCache? = nil
  ) {
    let rawInsets = collectionNode.insets.uiEdgeInsets
    contentInsets = UIEdgeInsets(
      top: rawInsets.top,
      left: max(10.0, rawInsets.left),
      bottom: rawInsets.bottom,
      right: max(10.0, rawInsets.right)
    )

    backgroundLayerView?.removeFromSuperview()
    backgroundLayerView = nil
    if let bgName = collectionNode.backgroundStyle,
       let bgStyle = layout.subStyles[bgName],
       let bgView = CSkinSubStyleViewFactory.makeView(
         style: bgStyle,
         highlighted: false,
         context: context,
         package: package,
         appearance: appearance,
         assetCache: assetCache ?? CSkinAssetCache()
       )
    {
      bgView.isHidden = syllables.isEmpty
      insertSubview(bgView, belowSubview: collectionView)
      backgroundLayerView = bgView
    }

    if let cellStyleName = collectionNode.cellStyle, let cellBtn = layout.buttons[cellStyleName] {
      cellInsets = cellBtn.insets.uiEdgeInsets
      if let bgName = cellBtn.backgroundStyle, case .geometry(let geo) = layout.subStyles[bgName] {
        cellBgStyle = geo
      }
      if let fgName = cellBtn.foregroundStyle.first, case .text(let ts) = layout.subStyles[fgName] {
        cellTextStyle = ts
      }
    }
    collectionView.reloadData()
    setNeedsLayout()
  }

  public func updateSyllables(_ items: [String]) {
    let changed = (items != syllables)
    syllables = items
    backgroundLayerView?.isHidden = syllables.isEmpty
    guard changed else { return }
    collectionView.reloadData()
    if !syllables.isEmpty {
      collectionView.setContentOffset(.zero, animated: false)
    }
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    backgroundLayerView?.frame = bounds
    collectionView.frame = bounds.inset(by: contentInsets)
  }

  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    syllables.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: CSkinT9SyllableCell.reuseId,
      for: indexPath
    ) as? CSkinT9SyllableCell else {
      return UICollectionViewCell()
    }
    cell.configure(
      text: syllables[indexPath.item],
      insets: cellInsets,
      bgStyle: cellBgStyle,
      textStyle: cellTextStyle
    )
    return cell
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let text = syllables[indexPath.item]
    let font = UIFont.systemFont(
      ofSize: CGFloat(cellTextStyle?.fontSize?.resolve() ?? 17.0),
      weight: cellTextStyle?.fontWeight?.uiFontWeight ?? .regular
    )
    let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 14
    return CGSize(width: max(28, w), height: max(1, collectionView.bounds.height))
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: true)
    guard indexPath.item < syllables.count else { return }
    onSelectSyllable?(syllables[indexPath.item])
  }
}

private final class CSkinT9SyllableCell: UICollectionViewCell {
  static let reuseId = "CSkinT9SyllableCell"

  private let bgView = UIView(frame: .zero)
  private let label = UILabel(frame: .zero)
  private var cellInsets: UIEdgeInsets = .zero
  private var bgStyle: CSkinGeometryStyle?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    contentView.isOpaque = false
    contentView.backgroundColor = .clear
    bgView.layer.cornerCurve = .continuous
    contentView.addSubview(bgView)

    label.textAlignment = .center
    label.numberOfLines = 1
    contentView.addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet { updateHighlight() }
  }

  func configure(text: String, insets: UIEdgeInsets, bgStyle: CSkinGeometryStyle?, textStyle: CSkinTextStyle?) {
    self.cellInsets = insets
    self.bgStyle = bgStyle
    label.text = text
    let size = CGFloat(textStyle?.fontSize?.resolve() ?? 17.0)
    let weight = textStyle?.fontWeight?.uiFontWeight ?? .regular
    label.font = UIFont.systemFont(ofSize: size, weight: weight)
    label.textColor = textStyle?.normalColor?.uiColor ?? .label
    bgView.layer.cornerRadius = CGFloat(bgStyle?.cornerRadius ?? 4)
    updateHighlight()
    setNeedsLayout()
  }

  private func updateHighlight() {
    if isHighlighted, let hi = bgStyle?.highlightColor?.primaryColor {
      bgView.backgroundColor = hi.uiColor
    } else if let norm = bgStyle?.normalColor?.primaryColor {
      bgView.backgroundColor = norm.uiColor
    } else {
      bgView.backgroundColor = .clear
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let rect = contentView.bounds.inset(by: cellInsets)
    bgView.frame = rect
    label.frame = rect
  }
}
#endif
