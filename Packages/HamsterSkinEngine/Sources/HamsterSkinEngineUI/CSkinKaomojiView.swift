#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import QuartzCore
import UIKit

// MARK: - Category List View (`classifiedSymbols`)

/// Renders a vertical `classifiedSymbols` list (e.g. `kaoCategoryList` in `iOS26-T9` `kaomoji`).
public final class CSkinClassifiedCategoryListView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  private let collectionView: UICollectionView
  private let flowLayout = UICollectionViewFlowLayout()
  private var backgroundLayerView: UIView?

  private var categories: [CSkinDataSourceItem] = []
  private var selectedIndex: Int = 0
  private var contentInsets: UIEdgeInsets = .zero
  private var maximumRow: Int = 5
  private var cellInsets: UIEdgeInsets = .zero
  private var cellBgStyle: CSkinGeometryStyle?
  private var cellTextStyle: CSkinTextStyle?

  public var onSelectCategoryIndex: ((Int) -> Void)?

  public override init(frame: CGRect) {
    flowLayout.scrollDirection = .vertical
    flowLayout.minimumInteritemSpacing = 0
    flowLayout.minimumLineSpacing = 0
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    super.init(frame: frame)

    isOpaque = false
    backgroundColor = .clear
    collectionView.backgroundColor = .clear
    collectionView.isOpaque = false
    collectionView.showsVerticalScrollIndicator = false
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(CSkinSymbolTextCell.self, forCellWithReuseIdentifier: CSkinSymbolTextCell.reuseId)
    addSubview(collectionView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func configure(
    node: CSkinCollectionNode,
    categories: [CSkinDataSourceItem],
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance,
    assetCache: CSkinAssetCache
  ) {
    self.categories = categories
    self.selectedIndex = 0
    self.contentInsets = node.insets.uiEdgeInsets
    self.maximumRow = max(1, node.maximumRow ?? 5)

    backgroundLayerView?.removeFromSuperview()
    backgroundLayerView = nil
    if let bgName = node.backgroundStyle,
       let bgStyle = layout.subStyles[bgName],
       let bgView = CSkinSubStyleViewFactory.makeView(
         style: bgStyle,
         highlighted: false,
         context: context,
         package: package,
         appearance: appearance,
         assetCache: assetCache
       )
    {
      insertSubview(bgView, belowSubview: collectionView)
      backgroundLayerView = bgView
    }

    if let cellStyleName = node.cellStyle, let cellBtn = layout.buttons[cellStyleName] {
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

  public func selectCategory(at index: Int) {
    guard index >= 0, index < categories.count else { return }
    selectedIndex = index
    collectionView.reloadData()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    backgroundLayerView?.frame = bounds
    collectionView.frame = bounds.inset(by: contentInsets)
    collectionView.collectionViewLayout.invalidateLayout()
  }

  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    categories.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: CSkinSymbolTextCell.reuseId,
      for: indexPath
    ) as? CSkinSymbolTextCell else {
      return UICollectionViewCell()
    }
    cell.configure(
      text: categories[indexPath.item].label,
      insets: cellInsets,
      bgStyle: cellBgStyle,
      textStyle: cellTextStyle,
      isSelectedCell: indexPath.item == selectedIndex,
      showBottomSeparator: false,
      showRightSeparator: false,
      separatorColor: nil
    )
    return cell
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let rowH = max(24, floor(collectionView.bounds.height / CGFloat(maximumRow)))
    return CGSize(width: max(1, collectionView.bounds.width), height: rowH)
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    selectedIndex = indexPath.item
    collectionView.reloadData()
    onSelectCategoryIndex?(indexPath.item)
  }
}

// MARK: - Sub-Classified Symbols Grid (`subClassifiedSymbols` / `symbols`)

/// Renders a multi-column scrollable `subClassifiedSymbols` grid (e.g. `kaoSubGrid` in `iOS26-T9` `kaomoji`)
/// with optional separator lines, `maximumRow` & `maximumColumn` sizing, and 1-tap item insertion.
public final class CSkinSubClassifiedGridView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  private let collectionView: UICollectionView
  private let flowLayout = UICollectionViewFlowLayout()
  private var backgroundLayerView: UIView?

  private var items: [CSkinDataSourceItem] = []
  private var contentInsets: UIEdgeInsets = .zero
  private var maximumRow: Int = 4
  private var maximumColumn: Int = 3
  private var displaySeparatorLine: Bool = true
  private var separatorColor: UIColor = UIColor.separator
  private var cellInsets: UIEdgeInsets = .zero
  private var cellBgStyle: CSkinGeometryStyle?
  private var cellTextStyle: CSkinTextStyle?

  public var onSelectItem: ((CSkinDataSourceItem) -> Void)?

  public override init(frame: CGRect) {
    flowLayout.scrollDirection = .vertical
    flowLayout.minimumInteritemSpacing = 0
    flowLayout.minimumLineSpacing = 0
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    super.init(frame: frame)

    isOpaque = false
    backgroundColor = .clear
    collectionView.backgroundColor = .clear
    collectionView.isOpaque = false
    collectionView.showsVerticalScrollIndicator = false
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(CSkinSymbolTextCell.self, forCellWithReuseIdentifier: CSkinSymbolTextCell.reuseId)
    addSubview(collectionView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func configure(
    node: CSkinCollectionNode,
    items: [CSkinDataSourceItem],
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance,
    assetCache: CSkinAssetCache
  ) {
    self.items = items
    self.contentInsets = node.insets.uiEdgeInsets
    self.maximumRow = max(1, node.maximumRow ?? 4)
    self.maximumColumn = max(1, node.maximumColumn ?? 3)
    self.displaySeparatorLine = node.displaySeparatorLine
    self.separatorColor = node.separatorLineColor?.uiColor ?? node.separatorColor?.uiColor ?? .separator

    backgroundLayerView?.removeFromSuperview()
    backgroundLayerView = nil
    if let bgName = node.backgroundStyle,
       let bgStyle = layout.subStyles[bgName],
       let bgView = CSkinSubStyleViewFactory.makeView(
         style: bgStyle,
         highlighted: false,
         context: context,
         package: package,
         appearance: appearance,
         assetCache: assetCache
       )
    {
      insertSubview(bgView, belowSubview: collectionView)
      backgroundLayerView = bgView
    }

    if let cellStyleName = node.cellStyle, let cellBtn = layout.buttons[cellStyleName] {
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

  public func updateItems(_ newItems: [CSkinDataSourceItem]) {
    items = newItems
    collectionView.reloadData()
    if !items.isEmpty {
      collectionView.setContentOffset(.zero, animated: false)
    }
  }

  public func scrollPage(up: Bool) {
    let pageH = collectionView.bounds.height
    let maxOffset = max(0, collectionView.contentSize.height - pageH)
    let nextY = up
      ? max(0, collectionView.contentOffset.y - pageH)
      : min(maxOffset, collectionView.contentOffset.y + pageH)
    collectionView.setContentOffset(CGPoint(x: 0, y: nextY), animated: true)
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    backgroundLayerView?.frame = bounds
    collectionView.frame = bounds.inset(by: contentInsets)
    collectionView.collectionViewLayout.invalidateLayout()
  }

  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    items.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: CSkinSymbolTextCell.reuseId,
      for: indexPath
    ) as? CSkinSymbolTextCell else {
      return UICollectionViewCell()
    }
    let col = indexPath.item % maximumColumn
    cell.configure(
      text: items[indexPath.item].label,
      insets: cellInsets,
      bgStyle: cellBgStyle,
      textStyle: cellTextStyle,
      isSelectedCell: false,
      showBottomSeparator: displaySeparatorLine,
      showRightSeparator: displaySeparatorLine && (col < maximumColumn - 1),
      separatorColor: separatorColor
    )
    return cell
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let w = max(20, floor(collectionView.bounds.width / CGFloat(maximumColumn)))
    let h = max(24, floor(collectionView.bounds.height / CGFloat(maximumRow)))
    return CGSize(width: w, height: h)
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: true)
    guard indexPath.item < items.count else { return }
    onSelectItem?(items[indexPath.item])
  }
}

// MARK: - Composite Kaomoji 2-Pane View (`CSkinKaomojiView`)

/// Self-contained 2-pane Kaomoji view pairing `classifiedSymbols` and `subClassifiedSymbols`.
public final class CSkinKaomojiView: UIView {
  public let categoryListView = CSkinClassifiedCategoryListView(frame: .zero)
  public let subGridView = CSkinSubClassifiedGridView(frame: .zero)

  private var model: CSkinSubClassifiedSymbols?
  private var leftWidthRatio: CGFloat = 0.2

  public var onSelectItem: ((CSkinDataSourceItem) -> Void)?

  public override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    addSubview(categoryListView)
    addSubview(subGridView)

    categoryListView.onSelectCategoryIndex = { [weak self] idx in
      guard let self = self, let model = self.model else { return }
      self.subGridView.updateItems(model.items(forCategoryIndex: idx))
    }
    subGridView.onSelectItem = { [weak self] item in
      self?.onSelectItem?(item)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func configure(
    subClassified: CSkinSubClassifiedSymbols,
    layout: CSkinKeyboardLayout,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance,
    assetCache: CSkinAssetCache
  ) {
    self.model = subClassified
    if case .percentage(let ratio) = subClassified.categoriesNode.size?.width {
      leftWidthRatio = CGFloat(ratio)
    } else {
      leftWidthRatio = 0.2
    }
    categoryListView.configure(
      node: subClassified.categoriesNode,
      categories: subClassified.categories,
      layout: layout,
      context: context,
      package: package,
      appearance: appearance,
      assetCache: assetCache
    )
    subGridView.configure(
      node: subClassified.subGridNode,
      items: subClassified.items(forCategoryIndex: 0),
      layout: layout,
      context: context,
      package: package,
      appearance: appearance,
      assetCache: assetCache
    )
    setNeedsLayout()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    let leftW = floor(bounds.width * leftWidthRatio)
    categoryListView.frame = CGRect(x: 0, y: 0, width: leftW, height: bounds.height)
    subGridView.frame = CGRect(x: leftW, y: 0, width: max(0, bounds.width - leftW), height: bounds.height)
  }
}

// MARK: - Shared Symbol Cell

private final class CSkinSymbolTextCell: UICollectionViewCell {
  static let reuseId = "CSkinSymbolTextCell"

  private let bgView = UIView(frame: .zero)
  private let label = UILabel(frame: .zero)
  private let bottomLine = CALayer()
  private let rightLine = CALayer()

  private var cellInsets: UIEdgeInsets = .zero
  private var bgStyle: CSkinGeometryStyle?
  private var isSelectedCell = false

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
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.65
    contentView.addSubview(label)

    contentView.layer.addSublayer(bottomLine)
    contentView.layer.addSublayer(rightLine)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet { updateBackground() }
  }

  func configure(
    text: String,
    insets: UIEdgeInsets,
    bgStyle: CSkinGeometryStyle?,
    textStyle: CSkinTextStyle?,
    isSelectedCell: Bool,
    showBottomSeparator: Bool,
    showRightSeparator: Bool,
    separatorColor: UIColor?
  ) {
    self.cellInsets = insets
    self.bgStyle = bgStyle
    self.isSelectedCell = isSelectedCell

    label.text = text
    let size = CGFloat(textStyle?.fontSize?.resolve() ?? 15.0)
    let weight = textStyle?.fontWeight?.uiFontWeight ?? .regular
    label.font = UIFont.systemFont(ofSize: size, weight: weight)
    label.textColor = textStyle?.normalColor?.uiColor ?? .label
    bgView.layer.cornerRadius = CGFloat(bgStyle?.cornerRadius ?? 4)

    bottomLine.isHidden = !showBottomSeparator
    rightLine.isHidden = !showRightSeparator
    let sepCG = (separatorColor ?? .separator).cgColor
    bottomLine.backgroundColor = sepCG
    rightLine.backgroundColor = sepCG

    updateBackground()
    setNeedsLayout()
  }

  private func updateBackground() {
    if isHighlighted || isSelectedCell {
      if let hi = bgStyle?.highlightColor?.primaryColor {
        bgView.backgroundColor = hi.uiColor
      } else {
        bgView.backgroundColor = UIColor.systemGray4.withAlphaComponent(0.3)
      }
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
    label.frame = rect.insetBy(dx: 3, dy: 0)

    let scale = max(1.0, window?.screen.scale ?? UIScreen.main.scale)
    let hairline = 1.0 / scale
    bottomLine.frame = CGRect(x: 0, y: contentView.bounds.height - hairline, width: contentView.bounds.width, height: hairline)
    rightLine.frame = CGRect(x: contentView.bounds.width - hairline, y: 0, width: hairline, height: contentView.bounds.height)
  }
}
#endif
