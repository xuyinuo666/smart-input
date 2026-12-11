#if canImport(UIKit)
import HamsterPanelsCore
import UIKit

/// Full keyboard-embedded Kaomoji (颜文字) picker panel with category tabs and 1-tap insert.
public final class KaomojiPanelView: UIView {
  public var onInsertKaomoji: ((String) -> Void)?
  public var onBackspace: (() -> Void)?
  public var onDismiss: (() -> Void)?

  public var theme: PanelTheme {
    didSet { applyTheme() }
  }

  private let catalog: KaomojiCatalog
  private var selectedCategory: KaomojiCategory
  private var items: [String] = []

  private let headerBar = UIView()
  private let backButton = UIButton(type: .system)
  private let categoryScrollView = UIScrollView()
  private let categoryStack = UIStackView()
  private var categoryButtons: [KaomojiCategory: UIButton] = [:]
  private let backspaceButton = UIButton(type: .system)
  private let collectionView: UICollectionView
  private let emptyLabel = UILabel()

  public init(
    catalog: KaomojiCatalog = .shared,
    theme: PanelTheme = PanelTheme()
  ) {
    self.catalog = catalog
    self.theme = theme
    self.selectedCategory = catalog.recentKaomojis().isEmpty ? .happy : .recent

    let layout = UICollectionViewFlowLayout()
    layout.minimumLineSpacing = 8
    layout.minimumInteritemSpacing = 8
    layout.sectionInset = UIEdgeInsets(top: 8, left: 8, bottom: 10, right: 8)
    self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    super.init(frame: .zero)
    setupViews()
    applyTheme()
    loadCategory(selectedCategory)
  }

  public required init?(coder: NSCoder) {
    self.catalog = .shared
    self.theme = PanelTheme()
    self.selectedCategory = .happy

    let layout = UICollectionViewFlowLayout()
    layout.minimumLineSpacing = 8
    layout.minimumInteritemSpacing = 8
    layout.sectionInset = UIEdgeInsets(top: 8, left: 8, bottom: 10, right: 8)
    self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    super.init(coder: coder)
    setupViews()
    applyTheme()
    loadCategory(selectedCategory)
  }

  deinit {
    catalog.trimMemoryCache()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    collectionView.collectionViewLayout.invalidateLayout()
  }

  public func selectCategory(_ category: KaomojiCategory) {
    loadCategory(category)
  }

  // MARK: - Setup

  private func setupViews() {
    headerBar.translatesAutoresizingMaskIntoConstraints = false
    backButton.translatesAutoresizingMaskIntoConstraints = false
    categoryScrollView.translatesAutoresizingMaskIntoConstraints = false
    categoryStack.translatesAutoresizingMaskIntoConstraints = false
    backspaceButton.translatesAutoresizingMaskIntoConstraints = false
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    emptyLabel.translatesAutoresizingMaskIntoConstraints = false

    let backConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: backConfig), for: .normal)
    backButton.setTitle(" 返回", for: .normal)
    backButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
    backButton.addTarget(self, action: #selector(handleBackTap), for: .touchUpInside)

    categoryScrollView.showsHorizontalScrollIndicator = false
    categoryStack.axis = .horizontal
    categoryStack.spacing = 6
    categoryStack.alignment = .center

    for (index, category) in KaomojiCategory.allCases.enumerated() {
      let button = UIButton(type: .system)
      button.tag = index
      var config = UIButton.Configuration.filled()
      config.title = category.displayName
      config.background.cornerRadius = 13
      config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
      button.configuration = config
      button.addTarget(self, action: #selector(handleCategoryTap(_:)), for: .touchUpInside)
      categoryButtons[category] = button
      categoryStack.addArrangedSubview(button)
    }

    let deleteConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
    backspaceButton.setImage(UIImage(systemName: "delete.left", withConfiguration: deleteConfig), for: .normal)
    backspaceButton.accessibilityLabel = "删除"
    backspaceButton.addTarget(self, action: #selector(handleBackspaceTap), for: .touchUpInside)

    collectionView.backgroundColor = .clear
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(KaomojiPillCell.self, forCellWithReuseIdentifier: KaomojiPillCell.reuseIdentifier)

    emptyLabel.text = "暂无最近使用的颜文字"
    emptyLabel.font = .systemFont(ofSize: 13.5)
    emptyLabel.textAlignment = .center

    addSubview(headerBar)
    headerBar.addSubview(backButton)
    headerBar.addSubview(categoryScrollView)
    categoryScrollView.addSubview(categoryStack)
    headerBar.addSubview(backspaceButton)
    addSubview(collectionView)
    addSubview(emptyLabel)

    NSLayoutConstraint.activate([
      headerBar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      headerBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      headerBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      headerBar.heightAnchor.constraint(equalToConstant: 40),

      backButton.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
      backButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

      categoryScrollView.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
      categoryScrollView.trailingAnchor.constraint(equalTo: backspaceButton.leadingAnchor, constant: -6),
      categoryScrollView.topAnchor.constraint(equalTo: headerBar.topAnchor),
      categoryScrollView.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),

      categoryStack.leadingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.leadingAnchor),
      categoryStack.trailingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.trailingAnchor),
      categoryStack.centerYAnchor.constraint(equalTo: categoryScrollView.frameLayoutGuide.centerYAnchor),
      categoryStack.heightAnchor.constraint(equalToConstant: 28),

      backspaceButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
      backspaceButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
      backspaceButton.widthAnchor.constraint(equalToConstant: 32),
      backspaceButton.heightAnchor.constraint(equalToConstant: 30),

      collectionView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
      collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),

      emptyLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
    ])
  }

  private func loadCategory(_ category: KaomojiCategory) {
    selectedCategory = category
    items = catalog.kaomojis(for: category)
    emptyLabel.isHidden = !items.isEmpty
    collectionView.setContentOffset(.zero, animated: false)
    collectionView.reloadData()
    updateCategoryStyles()
  }

  private func updateCategoryStyles() {
    for (category, button) in categoryButtons {
      let isSelected = (category == selectedCategory)
      var config = button.configuration ?? UIButton.Configuration.filled()
      config.title = category.displayName
      config.baseBackgroundColor = isSelected ? theme.accentColor : theme.cardBackgroundColor
      config.baseForegroundColor = isSelected ? .white : theme.primaryTextColor
      let fontWeight: UIFont.Weight = isSelected ? .semibold : .regular
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
        var outgoing = incoming
        outgoing.font = .systemFont(ofSize: 13, weight: fontWeight)
        return outgoing
      }
      button.configuration = config
    }
  }

  private func applyTheme() {
    backgroundColor = theme.panelBackgroundColor
    headerBar.backgroundColor = theme.barBackgroundColor
    backButton.tintColor = theme.accentColor
    backspaceButton.tintColor = theme.primaryTextColor
    emptyLabel.textColor = theme.secondaryTextColor
    updateCategoryStyles()
    collectionView.reloadData()
  }

  @objc private func handleBackTap() {
    onDismiss?()
  }

  @objc private func handleBackspaceTap() {
    onBackspace?()
  }

  @objc private func handleCategoryTap(_ sender: UIButton) {
    let all = KaomojiCategory.allCases
    guard all.indices.contains(sender.tag) else { return }
    loadCategory(all[sender.tag])
  }
}

// MARK: - UICollectionViewDataSource & UICollectionViewDelegateFlowLayout

extension KaomojiPanelView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    items.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: KaomojiPillCell.reuseIdentifier,
      for: indexPath
    ) as? KaomojiPillCell else {
      return UICollectionViewCell()
    }
    cell.configure(kaomoji: items[indexPath.item], theme: theme)
    return cell
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    let kaomoji = items[indexPath.item]
    catalog.recordUsage(kaomoji)
    let feedback = UIImpactFeedbackGenerator(style: .light)
    feedback.impactOccurred()
    onInsertKaomoji?(kaomoji)
    if selectedCategory == .recent {
      items = catalog.recentKaomojis()
      collectionView.reloadData()
    }
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let columns: CGFloat = collectionView.bounds.width >= 520 ? 4 : 3
    let horizontalPadding: CGFloat = 16 + (columns - 1) * 8
    let width = max(90, floor((collectionView.bounds.width - horizontalPadding) / columns))
    return CGSize(width: width, height: 42)
  }
}

// MARK: - Cell

private final class KaomojiPillCell: UICollectionViewCell {
  static let reuseIdentifier = "KaomojiPillCell"

  private let label = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.layer.cornerRadius = 9
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 13.5, weight: .regular)
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.68
    contentView.addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
      label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
      label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
      label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
    ])
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  func configure(kaomoji: String, theme: PanelTheme) {
    contentView.backgroundColor = theme.cardBackgroundColor
    label.textColor = theme.primaryTextColor
    label.text = kaomoji
  }
}
#endif
