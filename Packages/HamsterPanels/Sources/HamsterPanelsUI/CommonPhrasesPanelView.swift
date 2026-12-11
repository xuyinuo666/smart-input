#if canImport(UIKit)
import HamsterPanelsCore
import UIKit

/// Keyboard-embedded common phrases (常用语) panel with category tabs and 1-tap insert.
public final class CommonPhrasesPanelView: UIView {
  public var onInsertText: ((String) -> Void)?
  public var onDismiss: (() -> Void)?
  public var onOpenManager: (() -> Void)? {
    didSet { managerButton.isHidden = (onOpenManager == nil) }
  }

  public var theme: PanelTheme {
    didSet { applyTheme() }
  }

  private let store: CommonPhraseStore?
  private var categories: [String] = []
  private var selectedCategory: String? // nil == "全部"
  private var phrases: [CommonPhrase] = []

  private let headerBar = UIView()
  private let backButton = UIButton(type: .system)
  private let categoryScrollView = UIScrollView()
  private let categoryStack = UIStackView()
  private let managerButton = UIButton(type: .system)
  private let collectionView: UICollectionView
  private let emptyLabel = UILabel()

  public init(
    store: CommonPhraseStore? = try? CommonPhraseStore.makeShared(),
    theme: PanelTheme = PanelTheme()
  ) {
    self.store = store
    self.theme = theme
    let layout = UICollectionViewFlowLayout()
    layout.minimumLineSpacing = 8
    layout.minimumInteritemSpacing = 8
    layout.sectionInset = UIEdgeInsets(top: 8, left: 8, bottom: 10, right: 8)
    self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    super.init(frame: .zero)
    setupViews()
    applyTheme()
    reloadData()
  }

  public required init?(coder: NSCoder) {
    self.store = try? CommonPhraseStore.makeShared()
    self.theme = PanelTheme()
    let layout = UICollectionViewFlowLayout()
    layout.minimumLineSpacing = 8
    layout.minimumInteritemSpacing = 8
    layout.sectionInset = UIEdgeInsets(top: 8, left: 8, bottom: 10, right: 8)
    self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    super.init(coder: coder)
    setupViews()
    applyTheme()
    reloadData()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    collectionView.collectionViewLayout.invalidateLayout()
  }

  /// Reloads categories and phrases from `CommonPhraseStore`.
  public func reloadData() {
    categories = (try? store?.categories()) ?? []
    if let selected = selectedCategory, !categories.contains(selected) {
      selectedCategory = nil
    }
    phrases = (try? store?.fetchAll(category: selectedCategory)) ?? []
    rebuildCategoryTabs()
    collectionView.reloadData()
    emptyLabel.isHidden = !phrases.isEmpty
  }

  // MARK: - Setup

  private func setupViews() {
    headerBar.translatesAutoresizingMaskIntoConstraints = false
    backButton.translatesAutoresizingMaskIntoConstraints = false
    categoryScrollView.translatesAutoresizingMaskIntoConstraints = false
    categoryStack.translatesAutoresizingMaskIntoConstraints = false
    managerButton.translatesAutoresizingMaskIntoConstraints = false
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

    managerButton.setTitle("管理", for: .normal)
    managerButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
    managerButton.isHidden = true
    managerButton.addTarget(self, action: #selector(handleManagerTap), for: .touchUpInside)

    collectionView.backgroundColor = .clear
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(CommonPhraseCardCell.self, forCellWithReuseIdentifier: CommonPhraseCardCell.reuseIdentifier)

    emptyLabel.text = "暂无常用语，可在主应用设置中添加"
    emptyLabel.font = .systemFont(ofSize: 14)
    emptyLabel.textAlignment = .center

    addSubview(headerBar)
    headerBar.addSubview(backButton)
    headerBar.addSubview(categoryScrollView)
    categoryScrollView.addSubview(categoryStack)
    headerBar.addSubview(managerButton)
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
      categoryScrollView.trailingAnchor.constraint(equalTo: managerButton.leadingAnchor, constant: -6),
      categoryScrollView.topAnchor.constraint(equalTo: headerBar.topAnchor),
      categoryScrollView.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),

      categoryStack.leadingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.leadingAnchor),
      categoryStack.trailingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.trailingAnchor),
      categoryStack.centerYAnchor.constraint(equalTo: categoryScrollView.frameLayoutGuide.centerYAnchor),
      categoryStack.heightAnchor.constraint(equalToConstant: 28),

      managerButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
      managerButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

      collectionView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
      collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),

      emptyLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
    ])
  }

  private func rebuildCategoryTabs() {
    for subview in categoryStack.arrangedSubviews {
      categoryStack.removeArrangedSubview(subview)
      subview.removeFromSuperview()
    }

    let tabs: [(title: String, category: String?)] = [("全部", nil)] + categories.map { ($0, $0) }
    for (index, tab) in tabs.enumerated() {
      let button = UIButton(type: .system)
      button.tag = index
      let isSelected = (selectedCategory == tab.category)
      var config = UIButton.Configuration.filled()
      config.title = tab.title
      config.background.cornerRadius = 13
      config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
      config.baseBackgroundColor = isSelected ? theme.accentColor : theme.cardBackgroundColor
      config.baseForegroundColor = isSelected ? .white : theme.primaryTextColor
      let fontWeight: UIFont.Weight = isSelected ? .semibold : .regular
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
        var outgoing = incoming
        outgoing.font = .systemFont(ofSize: 13, weight: fontWeight)
        return outgoing
      }
      button.configuration = config
      button.addTarget(self, action: #selector(handleCategoryTap(_:)), for: .touchUpInside)
      categoryStack.addArrangedSubview(button)
    }
  }

  private func applyTheme() {
    backgroundColor = theme.panelBackgroundColor
    headerBar.backgroundColor = theme.barBackgroundColor
    backButton.tintColor = theme.accentColor
    managerButton.tintColor = theme.accentColor
    emptyLabel.textColor = theme.secondaryTextColor
    rebuildCategoryTabs()
    collectionView.reloadData()
  }

  @objc private func handleBackTap() {
    onDismiss?()
  }

  @objc private func handleManagerTap() {
    onOpenManager?()
  }

  @objc private func handleCategoryTap(_ sender: UIButton) {
    if sender.tag == 0 {
      selectedCategory = nil
    } else {
      let idx = sender.tag - 1
      selectedCategory = categories.indices.contains(idx) ? categories[idx] : nil
    }
    phrases = (try? store?.fetchAll(category: selectedCategory)) ?? []
    rebuildCategoryTabs()
    collectionView.reloadData()
    emptyLabel.isHidden = !phrases.isEmpty
  }
}

// MARK: - UICollectionViewDataSource & UICollectionViewDelegateFlowLayout

extension CommonPhrasesPanelView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    phrases.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: CommonPhraseCardCell.reuseIdentifier,
      for: indexPath
    ) as? CommonPhraseCardCell else {
      return UICollectionViewCell()
    }
    cell.configure(phrase: phrases[indexPath.item], theme: theme)
    return cell
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    let phrase = phrases[indexPath.item]
    let feedback = UIImpactFeedbackGenerator(style: .light)
    feedback.impactOccurred()
    onInsertText?(phrase.content)
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let columns: CGFloat = collectionView.bounds.width >= 520 ? 3 : 2
    let horizontalPadding: CGFloat = 16 + (columns - 1) * 8
    let width = max(120, floor((collectionView.bounds.width - horizontalPadding) / columns))
    return CGSize(width: width, height: 64)
  }
}

// MARK: - Cell

private final class CommonPhraseCardCell: UICollectionViewCell {
  static let reuseIdentifier = "CommonPhraseCardCell"

  private let titleLabel = UILabel()
  private let previewLabel = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    setupViews()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupViews()
  }

  func configure(phrase: CommonPhrase, theme: PanelTheme) {
    contentView.backgroundColor = theme.cardBackgroundColor
    titleLabel.textColor = theme.primaryTextColor
    previewLabel.textColor = theme.secondaryTextColor
    titleLabel.text = phrase.title
    previewLabel.text = phrase.content
  }

  private func setupViews() {
    contentView.layer.cornerRadius = 10

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
    titleLabel.lineBreakMode = .byTruncatingTail

    previewLabel.translatesAutoresizingMaskIntoConstraints = false
    previewLabel.font = .systemFont(ofSize: 12, weight: .regular)
    previewLabel.numberOfLines = 2
    previewLabel.lineBreakMode = .byTruncatingTail

    contentView.addSubview(titleLabel)
    contentView.addSubview(previewLabel)

    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
      titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 9),
      titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -9),

      previewLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
      previewLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 9),
      previewLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -9),
      previewLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -6),
    ])
  }
}
#endif
