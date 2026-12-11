#if canImport(UIKit)
import HamsterPanelsCore
import UIKit

/// Keyboard-embedded local clipboard history panel with pinned/OTP filters,
/// 1-tap text or OTP insertion, pin/delete/clear actions, and back-to-keyboard navigation.
public final class ClipboardHistoryPanelView: UIView {
  public enum FilterMode: Int, CaseIterable {
    case all = 0
    case pinned = 1
    case otp = 2

    public var title: String {
      switch self {
      case .all: return "全部"
      case .pinned: return "置顶"
      case .otp: return "验证码"
      }
    }
  }

  public var onInsertText: ((String) -> Void)?
  public var onDismiss: (() -> Void)?
  public var onRequestCloudSync: (() -> Void)? {
    didSet {
      cloudSyncButton.isHidden = (onRequestCloudSync == nil)
    }
  }

  public var theme: PanelTheme {
    didSet { applyTheme() }
  }

  private let store: ClipboardHistoryStore?
  private var items: [ClipboardItem] = []
  private var filterMode: FilterMode = .all
  private var searchQuery: String?
  private var awaitingClearConfirmation = false
  private var clearConfirmTimer: Timer?

  private let headerBar = UIView()
  private let backButton = UIButton(type: .system)
  private let filterControl = UISegmentedControl(items: FilterMode.allCases.map(\.title))
  private let cloudSyncButton = UIButton(type: .system)
  private let clearButton = UIButton(type: .system)
  private let tableView = UITableView(frame: .zero, style: .plain)
  private let emptyLabel = UILabel()

  public init(
    store: ClipboardHistoryStore? = try? ClipboardHistoryStore.makeShared(),
    theme: PanelTheme = PanelTheme()
  ) {
    self.store = store
    self.theme = theme
    super.init(frame: .zero)
    setupViews()
    applyTheme()
    reloadData()
  }

  public required init?(coder: NSCoder) {
    self.store = try? ClipboardHistoryStore.makeShared()
    self.theme = PanelTheme()
    super.init(coder: coder)
    setupViews()
    applyTheme()
    reloadData()
  }

  deinit {
    clearConfirmTimer?.invalidate()
  }

  public override func removeFromSuperview() {
    resetClearConfirmation()
    super.removeFromSuperview()
  }

  /// Applies an optional substring filter query and refreshes the displayed items.
  public func applySearchQuery(_ query: String?) {
    searchQuery = query
    reloadData()
  }

  /// Reloads items from `ClipboardHistoryStore` with the active filter and search query.
  public func reloadData() {
    let onlyPinned = (filterMode == .pinned)
    let onlyOTP = (filterMode == .otp)
    items = (try? store?.fetchItems(
      searchQuery: searchQuery,
      onlyPinned: onlyPinned,
      onlyOTP: onlyOTP
    )) ?? []
    tableView.reloadData()
    emptyLabel.isHidden = !items.isEmpty
    switch filterMode {
    case .all: emptyLabel.text = "暂无本地剪贴板历史"
    case .pinned: emptyLabel.text = "暂无置顶剪贴板内容"
    case .otp: emptyLabel.text = "暂无提取到的验证码"
    }
  }

  // MARK: - Private Setup

  private func setupViews() {
    headerBar.translatesAutoresizingMaskIntoConstraints = false
    backButton.translatesAutoresizingMaskIntoConstraints = false
    filterControl.translatesAutoresizingMaskIntoConstraints = false
    cloudSyncButton.translatesAutoresizingMaskIntoConstraints = false
    clearButton.translatesAutoresizingMaskIntoConstraints = false
    tableView.translatesAutoresizingMaskIntoConstraints = false
    emptyLabel.translatesAutoresizingMaskIntoConstraints = false

    let backConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: backConfig), for: .normal)
    backButton.setTitle(" 返回", for: .normal)
    backButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
    backButton.addTarget(self, action: #selector(handleBackTap), for: .touchUpInside)

    filterControl.selectedSegmentIndex = 0
    filterControl.addTarget(self, action: #selector(handleFilterChanged), for: .valueChanged)

    let syncConfig = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
    cloudSyncButton.setImage(UIImage(systemName: "arrow.triangle.2.circlepath.icloud", withConfiguration: syncConfig), for: .normal)
    cloudSyncButton.accessibilityLabel = "同步云剪贴板"
    cloudSyncButton.isHidden = (onRequestCloudSync == nil)
    cloudSyncButton.addTarget(self, action: #selector(handleCloudSyncTap), for: .touchUpInside)

    clearButton.setTitle("清空", for: .normal)
    clearButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
    clearButton.addTarget(self, action: #selector(handleClearTap), for: .touchUpInside)

    tableView.backgroundColor = .clear
    tableView.separatorStyle = .none
    tableView.rowHeight = UITableView.automaticDimension
    tableView.estimatedRowHeight = 56
    tableView.dataSource = self
    tableView.delegate = self
    tableView.register(ClipboardHistoryCell.self, forCellReuseIdentifier: ClipboardHistoryCell.reuseIdentifier)
    tableView.contentInset = UIEdgeInsets(top: 4, left: 0, bottom: 8, right: 0)

    emptyLabel.font = .systemFont(ofSize: 14, weight: .regular)
    emptyLabel.textAlignment = .center
    emptyLabel.numberOfLines = 0

    addSubview(headerBar)
    headerBar.addSubview(backButton)
    headerBar.addSubview(filterControl)
    headerBar.addSubview(cloudSyncButton)
    headerBar.addSubview(clearButton)
    addSubview(tableView)
    addSubview(emptyLabel)

    let filterCenterConstraint = filterControl.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor)
    filterCenterConstraint.priority = .defaultHigh

    NSLayoutConstraint.activate([
      headerBar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      headerBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      headerBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      headerBar.heightAnchor.constraint(equalToConstant: 40),

      backButton.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
      backButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

      filterCenterConstraint,
      filterControl.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 6),
      filterControl.trailingAnchor.constraint(lessThanOrEqualTo: cloudSyncButton.leadingAnchor, constant: -6),
      filterControl.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
      filterControl.widthAnchor.constraint(lessThanOrEqualToConstant: 186),
      filterControl.heightAnchor.constraint(equalToConstant: 28),

      cloudSyncButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -6),
      cloudSyncButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
      cloudSyncButton.widthAnchor.constraint(equalToConstant: 28),
      cloudSyncButton.heightAnchor.constraint(equalToConstant: 28),

      clearButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
      clearButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

      tableView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: bottomAnchor),

      emptyLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
      emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
      emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
    ])
  }

  private func applyTheme() {
    backgroundColor = theme.panelBackgroundColor
    headerBar.backgroundColor = theme.barBackgroundColor
    backButton.tintColor = theme.accentColor
    cloudSyncButton.tintColor = theme.accentColor
    clearButton.tintColor = awaitingClearConfirmation ? theme.destructiveColor : theme.secondaryTextColor
    emptyLabel.textColor = theme.secondaryTextColor
    tableView.reloadData()
  }

  private func resetClearConfirmation() {
    clearConfirmTimer?.invalidate()
    clearConfirmTimer = nil
    awaitingClearConfirmation = false
    clearButton.setTitle("清空", for: .normal)
    clearButton.tintColor = theme.secondaryTextColor
  }

  // MARK: - Actions

  @objc private func handleBackTap() {
    resetClearConfirmation()
    onDismiss?()
  }

  @objc private func handleFilterChanged() {
    filterMode = FilterMode(rawValue: filterControl.selectedSegmentIndex) ?? .all
    reloadData()
  }

  @objc private func handleCloudSyncTap() {
    onRequestCloudSync?()
  }

  @objc private func handleClearTap() {
    if awaitingClearConfirmation {
      _ = try? store?.clearUnpinned()
      resetClearConfirmation()
      reloadData()
      return
    }

    awaitingClearConfirmation = true
    clearButton.setTitle("确认清空", for: .normal)
    clearButton.tintColor = theme.destructiveColor
    clearConfirmTimer?.invalidate()
    let timer = Timer(timeInterval: 3.0, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.resetClearConfirmation()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    clearConfirmTimer = timer
  }
}

// MARK: - UITableViewDataSource & UITableViewDelegate

extension ClipboardHistoryPanelView: UITableViewDataSource, UITableViewDelegate {
  public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    items.count
  }

  public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    guard let cell = tableView.dequeueReusableCell(
      withIdentifier: ClipboardHistoryCell.reuseIdentifier,
      for: indexPath
    ) as? ClipboardHistoryCell else {
      return UITableViewCell()
    }

    let item = items[indexPath.row]
    cell.configure(item: item, theme: theme)
    cell.onInsertOTP = { [weak self] code in
      self?.onInsertText?(code)
    }
    cell.onTogglePin = { [weak self] in
      guard let self else { return }
      _ = try? self.store?.togglePin(id: item.id)
      self.reloadData()
    }
    cell.onDelete = { [weak self] in
      guard let self else { return }
      try? self.store?.delete(id: item.id)
      self.reloadData()
    }
    return cell
  }

  public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    let item = items[indexPath.row]
    onInsertText?(item.text)
  }
}

// MARK: - Cell

private final class ClipboardHistoryCell: UITableViewCell {
  static let reuseIdentifier = "ClipboardHistoryCell"

  private static let relativeDateFormatter: RelativeDateTimeFormatter = {
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.unitsStyle = .abbreviated
    return formatter
  }()

  var onInsertOTP: ((String) -> Void)?
  var onTogglePin: (() -> Void)?
  var onDelete: (() -> Void)?

  private var otpCode: String?

  private let cardView = UIView()
  private let otpPillButton = UIButton(type: .system)
  private let contentLabel = UILabel()
  private let metaLabel = UILabel()
  private let pinButton = UIButton(type: .system)
  private let deleteButton = UIButton(type: .system)
  private let textStack = UIStackView()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    setupViews()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupViews()
  }

  func configure(item: ClipboardItem, theme: PanelTheme) {
    cardView.backgroundColor = theme.cardBackgroundColor
    contentLabel.textColor = theme.primaryTextColor
    metaLabel.textColor = theme.secondaryTextColor

    contentLabel.text = item.text

    let timeText = Self.relativeDateFormatter.localizedString(for: item.createdAt, relativeTo: Date())
    metaLabel.text = item.isPinned ? "置顶 · \(timeText)" : timeText

    if item.isOTP, let code = item.otpCode, !code.isEmpty {
      otpCode = code
      otpPillButton.isHidden = false
      var config = otpPillButton.configuration ?? UIButton.Configuration.filled()
      config.title = "验证码 \(code) · 点此填入"
      config.baseBackgroundColor = .systemBlue
      config.baseForegroundColor = .white
      otpPillButton.configuration = config
    } else {
      otpCode = nil
      otpPillButton.isHidden = true
    }

    let pinImage = UIImage(systemName: item.isPinned ? "pin.fill" : "pin")
    pinButton.setImage(pinImage, for: .normal)
    pinButton.tintColor = item.isPinned ? theme.accentColor : theme.secondaryTextColor
    deleteButton.tintColor = theme.secondaryTextColor
  }

  private func setupViews() {
    backgroundColor = .clear
    contentView.backgroundColor = .clear
    selectionStyle = .none

    cardView.translatesAutoresizingMaskIntoConstraints = false
    cardView.layer.cornerRadius = 10

    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.axis = .vertical
    textStack.spacing = 4
    textStack.alignment = .leading

    otpPillButton.translatesAutoresizingMaskIntoConstraints = false
    var pillConfig = UIButton.Configuration.filled()
    pillConfig.baseBackgroundColor = .systemBlue
    pillConfig.baseForegroundColor = .white
    pillConfig.background.cornerRadius = 8
    pillConfig.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8)
    pillConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var outgoing = incoming
      outgoing.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
      return outgoing
    }
    otpPillButton.configuration = pillConfig
    otpPillButton.addTarget(self, action: #selector(handleOTPTap), for: .touchUpInside)

    contentLabel.font = .systemFont(ofSize: 14, weight: .regular)
    contentLabel.numberOfLines = 2
    contentLabel.lineBreakMode = .byTruncatingTail

    metaLabel.font = .systemFont(ofSize: 11, weight: .regular)

    pinButton.translatesAutoresizingMaskIntoConstraints = false
    pinButton.addTarget(self, action: #selector(handlePinTap), for: .touchUpInside)

    deleteButton.translatesAutoresizingMaskIntoConstraints = false
    deleteButton.setImage(UIImage(systemName: "trash"), for: .normal)
    deleteButton.addTarget(self, action: #selector(handleDeleteTap), for: .touchUpInside)

    textStack.addArrangedSubview(otpPillButton)
    textStack.addArrangedSubview(contentLabel)
    textStack.addArrangedSubview(metaLabel)

    contentView.addSubview(cardView)
    cardView.addSubview(textStack)
    cardView.addSubview(pinButton)
    cardView.addSubview(deleteButton)

    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
      cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3),
      cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
      cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),

      textStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
      textStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),
      textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 10),
      textStack.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -6),

      pinButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
      pinButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -2),
      pinButton.widthAnchor.constraint(equalToConstant: 32),
      pinButton.heightAnchor.constraint(equalToConstant: 32),

      deleteButton.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
      deleteButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
      deleteButton.widthAnchor.constraint(equalToConstant: 32),
      deleteButton.heightAnchor.constraint(equalToConstant: 32),
    ])
  }

  @objc private func handleOTPTap() {
    if let code = otpCode {
      onInsertOTP?(code)
    }
  }

  @objc private func handlePinTap() {
    onTogglePin?()
  }

  @objc private func handleDeleteTap() {
    onDelete?()
  }
}
#endif
