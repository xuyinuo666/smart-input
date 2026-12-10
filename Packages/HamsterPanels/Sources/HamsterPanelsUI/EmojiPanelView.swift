#if canImport(UIKit)
import HamsterPanelsCore
import UIKit

/// Full keyboard-embedded Emoji picker panel (replaces upstream Hamster's red-box stub).
/// Features category icon bar, recent-used tracking, hold-to-repeat backspace, and return-to-keyboard.
public final class EmojiPanelView: UIView {
  public var onInsertEmoji: ((String) -> Void)?
  public var onBackspace: (() -> Void)?
  public var onDismiss: (() -> Void)?

  public var theme: PanelTheme {
    didSet { applyTheme() }
  }

  private let catalog: EmojiCatalog
  private var selectedCategory: EmojiCategory
  private var emojis: [String] = []
  private var backspaceRepeatTimer: Timer?

  private let titleLabel = UILabel()
  private let collectionView: UICollectionView
  private let emptyLabel = UILabel()
  private let bottomBar = UIView()
  private let returnButton = UIButton(type: .system)
  private let categoryStack = UIStackView()
  private var categoryButtons: [EmojiCategory: UIButton] = [:]
  private let backspaceButton = UIButton(type: .system)

  public init(
    catalog: EmojiCatalog = .shared,
    theme: PanelTheme = PanelTheme()
  ) {
    self.catalog = catalog
    self.theme = theme
    self.selectedCategory = catalog.recentEmojis().isEmpty ? .smileys : .recent

    let layout = UICollectionViewFlowLayout()
    layout.minimumLineSpacing = 4
    layout.minimumInteritemSpacing = 4
    layout.sectionInset = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
    self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    super.init(frame: .zero)
    setupViews()
    applyTheme()
    loadCategory(selectedCategory)
  }

  public required init?(coder: NSCoder) {
    self.catalog = .shared
    self.theme = PanelTheme()
    self.selectedCategory = .smileys

    let layout = UICollectionViewFlowLayout()
    layout.minimumLineSpacing = 4
    layout.minimumInteritemSpacing = 4
    layout.sectionInset = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
    self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    super.init(coder: coder)
    setupViews()
    applyTheme()
    loadCategory(selectedCategory)
  }

  deinit {
    backspaceRepeatTimer?.invalidate()
    catalog.trimMemoryCache()
  }

  public override func removeFromSuperview() {
    stopBackspaceRepeat()
    super.removeFromSuperview()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    collectionView.collectionViewLayout.invalidateLayout()
  }

  /// Refreshes the recent-used category if it is currently displayed.
  public func reloadRecents() {
    if selectedCategory == .recent {
      loadCategory(.recent)
    }
  }

  /// Programmatically switches the active Emoji category.
  public func selectCategory(_ category: EmojiCategory) {
    loadCategory(category)
  }

  // MARK: - Setup

  private func setupViews() {
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    emptyLabel.translatesAutoresizingMaskIntoConstraints = false
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    returnButton.translatesAutoresizingMaskIntoConstraints = false
    categoryStack.translatesAutoresizingMaskIntoConstraints = false
    backspaceButton.translatesAutoresizingMaskIntoConstraints = false

    titleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)

    collectionView.backgroundColor = .clear
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)

    emptyLabel.text = "暂无最近使用的表情"
    emptyLabel.font = .systemFont(ofSize: 13.5)
    emptyLabel.textAlignment = .center

    returnButton.setTitle("返回", for: .normal)
    returnButton.titleLabel?.font = .systemFont(ofSize: 13.5, weight: .medium)
    returnButton.layer.cornerRadius = 7
    returnButton.addTarget(self, action: #selector(handleDismissTap), for: .touchUpInside)

    categoryStack.axis = .horizontal
    categoryStack.distribution = .fillEqually
    categoryStack.alignment = .center
    categoryStack.spacing = 2

    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
    for (index, category) in EmojiCategory.allCases.enumerated() {
      let button = UIButton(type: .system)
      button.tag = index
      button.setImage(UIImage(systemName: category.systemImageName, withConfiguration: symbolConfig), for: .normal)
      button.layer.cornerRadius = 13
      button.accessibilityLabel = category.displayName
      button.addTarget(self, action: #selector(handleCategoryTap(_:)), for: .touchUpInside)
      categoryButtons[category] = button
      categoryStack.addArrangedSubview(button)
    }

    let deleteConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    backspaceButton.setImage(UIImage(systemName: "delete.left", withConfiguration: deleteConfig), for: .normal)
    backspaceButton.layer.cornerRadius = 7
    backspaceButton.accessibilityLabel = "删除"
    backspaceButton.addTarget(self, action: #selector(handleBackspaceTap), for: .touchUpInside)

    let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleBackspaceLongPress(_:)))
    longPress.minimumPressDuration = 0.35
    backspaceButton.addGestureRecognizer(longPress)

    addSubview(titleLabel)
    addSubview(collectionView)
    addSubview(emptyLabel)
    addSubview(bottomBar)
    bottomBar.addSubview(returnButton)
    bottomBar.addSubview(categoryStack)
    bottomBar.addSubview(backspaceButton)

    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      titleLabel.heightAnchor.constraint(equalToConstant: 18),

      collectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
      collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

      emptyLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),

      bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor),
      bottomBar.bottomAnchor.constraint(equalTo: bottomAnchor),
      bottomBar.heightAnchor.constraint(equalToConstant: 42),

      returnButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 6),
      returnButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
      returnButton.widthAnchor.constraint(equalToConstant: 46),
      returnButton.heightAnchor.constraint(equalToConstant: 30),

      backspaceButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -6),
      backspaceButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
      backspaceButton.widthAnchor.constraint(equalToConstant: 40),
      backspaceButton.heightAnchor.constraint(equalToConstant: 30),

      categoryStack.leadingAnchor.constraint(equalTo: returnButton.trailingAnchor, constant: 4),
      categoryStack.trailingAnchor.constraint(equalTo: backspaceButton.leadingAnchor, constant: -4),
      categoryStack.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
      categoryStack.heightAnchor.constraint(equalToConstant: 30),
    ])
  }

  private func loadCategory(_ category: EmojiCategory) {
    selectedCategory = category
    emojis = catalog.emojis(for: category)
    titleLabel.text = category.displayName
    emptyLabel.isHidden = !emojis.isEmpty
    collectionView.setContentOffset(.zero, animated: false)
    collectionView.reloadData()
    updateCategoryHighlights()
  }

  private func updateCategoryHighlights() {
    for (category, button) in categoryButtons {
      let isSelected = (category == selectedCategory)
      button.tintColor = isSelected ? theme.accentColor : theme.secondaryTextColor
      button.backgroundColor = isSelected ? theme.cardBackgroundColor : .clear
    }
  }

  private func applyTheme() {
    backgroundColor = theme.panelBackgroundColor
    titleLabel.textColor = theme.secondaryTextColor
    emptyLabel.textColor = theme.secondaryTextColor
    bottomBar.backgroundColor = theme.barBackgroundColor
    returnButton.backgroundColor = theme.cardBackgroundColor
    returnButton.setTitleColor(theme.primaryTextColor, for: .normal)
    backspaceButton.backgroundColor = theme.cardBackgroundColor
    backspaceButton.tintColor = theme.primaryTextColor
    updateCategoryHighlights()
  }

  private func stopBackspaceRepeat() {
    backspaceRepeatTimer?.invalidate()
    backspaceRepeatTimer = nil
  }

  // MARK: - Actions

  @objc private func handleDismissTap() {
    stopBackspaceRepeat()
    onDismiss?()
  }

  @objc private func handleCategoryTap(_ sender: UIButton) {
    let all = EmojiCategory.allCases
    guard all.indices.contains(sender.tag) else { return }
    loadCategory(all[sender.tag])
  }

  @objc private func handleBackspaceTap() {
    onBackspace?()
  }

  @objc private func handleBackspaceLongPress(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      stopBackspaceRepeat()
      onBackspace?()
      let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.onBackspace?()
        }
      }
      RunLoop.main.add(timer, forMode: .common)
      backspaceRepeatTimer = timer
    case .ended, .cancelled, .failed:
      stopBackspaceRepeat()
    default:
      break
    }
  }
}

// MARK: - UICollectionViewDataSource & UICollectionViewDelegateFlowLayout

extension EmojiPanelView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    emojis.count
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    guard let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: EmojiGridCell.reuseIdentifier,
      for: indexPath
    ) as? EmojiGridCell else {
      return UICollectionViewCell()
    }
    cell.configure(emoji: emojis[indexPath.item])
    return cell
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    let emoji = emojis[indexPath.item]
    catalog.recordUsage(emoji)
    let feedback = UIImpactFeedbackGenerator(style: .light)
    feedback.impactOccurred()
    onInsertEmoji?(emoji)
    if selectedCategory == .recent {
      emojis = catalog.recentEmojis()
      collectionView.reloadData()
    }
  }

  public func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    let targetWidth: CGFloat = 44
    let available = max(200, collectionView.bounds.width - 12)
    let columns = max(6, floor(available / targetWidth))
    let totalSpacing = (columns - 1) * 4
    let itemWidth = floor((available - totalSpacing) / columns)
    return CGSize(width: itemWidth, height: 40)
  }
}

// MARK: - Cell

private final class EmojiGridCell: UICollectionViewCell {
  static let reuseIdentifier = "EmojiGridCell"

  private let emojiLabel = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    emojiLabel.translatesAutoresizingMaskIntoConstraints = false
    emojiLabel.font = .systemFont(ofSize: 28)
    emojiLabel.textAlignment = .center
    contentView.addSubview(emojiLabel)
    NSLayoutConstraint.activate([
      emojiLabel.topAnchor.constraint(equalTo: contentView.topAnchor),
      emojiLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      emojiLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      emojiLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
    ])
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  func configure(emoji: String) {
    emojiLabel.text = emoji
  }
}
#endif
