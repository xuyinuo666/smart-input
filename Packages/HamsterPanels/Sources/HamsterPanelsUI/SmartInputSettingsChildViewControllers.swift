#if canImport(UIKit)
import HamsterPanelsCore
import UIKit
import UniformTypeIdentifiers

// MARK: - 1. Skin Picker & .cskin Importer

public final class SmartInputSkinPickerViewController: UITableViewController, UIDocumentPickerDelegate {
  private let settingsStore: SmartInputSettingsStore
  private weak var delegate: SmartInputSettingsDelegate?
  private var settings: SmartInputSettings
  private var bundledSkins: [String]

  public init(
    settingsStore: SmartInputSettingsStore = .shared,
    delegate: SmartInputSettingsDelegate? = nil
  ) {
    self.settingsStore = settingsStore
    self.delegate = delegate
    self.settings = settingsStore.load()
    self.bundledSkins = delegate?.smartInputAvailableBundledSkins() ?? ["iOS26-T9"]
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.settingsStore = .shared
    self.settings = settingsStore.load()
    self.bundledSkins = ["iOS26-T9"]
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "CSkin 皮肤管理"
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .add,
      target: self,
      action: #selector(handleImportTap)
    )
  }

  public override func numberOfSections(in tableView: UITableView) -> Int {
    3
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    switch section {
    case 0: return bundledSkins.count
    case 1: return max(1, settings.importedSkinNames.count)
    default: return 1
    }
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    switch section {
    case 0: return "内置皮肤"
    case 1: return "已导入皮肤"
    default: return nil
    }
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    switch indexPath.section {
    case 0:
      let name = bundledSkins[indexPath.row]
      let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
      cell.textLabel?.text = name
      cell.detailTextLabel?.text = name == "iOS26-T9" ? "iOS 26 原生风格九宫格皮肤（内置）" : "内置皮肤"
      cell.detailTextLabel?.textColor = .secondaryLabel
      cell.accessoryType = (settings.selectedSkinName == name) ? .checkmark : .none
      return cell

    case 1:
      if settings.importedSkinNames.isEmpty {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = "尚未导入自定义 .cskin 皮肤"
        cell.textLabel?.textColor = .secondaryLabel
        cell.selectionStyle = .none
        return cell
      }
      let name = settings.importedSkinNames[indexPath.row]
      let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
      cell.textLabel?.text = name
      cell.accessoryType = (settings.selectedSkinName == name) ? .checkmark : .none
      return cell

    default:
      let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
      cell.textLabel?.text = "从「文件」导入 .cskin 皮肤"
      cell.textLabel?.textColor = .systemBlue
      cell.imageView?.image = UIImage(systemName: "square.and.arrow.down")
      cell.imageView?.tintColor = .systemBlue
      return cell
    }
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    switch indexPath.section {
    case 0:
      selectSkin(named: bundledSkins[indexPath.row])
    case 1:
      guard !settings.importedSkinNames.isEmpty else { return }
      selectSkin(named: settings.importedSkinNames[indexPath.row])
    default:
      handleImportTap()
    }
  }

  public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
    indexPath.section == 1 && !settings.importedSkinNames.isEmpty
  }

  public override func tableView(
    _ tableView: UITableView,
    commit editingStyle: UITableViewCell.EditingStyle,
    forRowAt indexPath: IndexPath
  ) {
    guard editingStyle == .delete, indexPath.section == 1, settings.importedSkinNames.indices.contains(indexPath.row) else {
      return
    }
    let removed = settings.importedSkinNames[indexPath.row]
    if let delegate {
      delegate.smartInputSettings(self, didDeleteSkinNamed: removed)
    } else {
      SmartInputSkinFileHelper.removeSkinFromSharedDirectory(named: removed)
    }

    settings = settingsStore.update { s in
      s.importedSkinNames.removeAll { $0 == removed }
      if s.selectedSkinName == removed {
        s.selectedSkinName = bundledSkins.first ?? "iOS26-T9"
      }
    }
    delegate?.smartInputSettingsDidChange(settings)
    tableView.reloadData()
  }

  // MARK: - UIDocumentPickerDelegate

  public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else { return }
    do {
      let skinName: String
      if let delegate {
        skinName = try delegate.smartInputSettings(self, importSkinFileAt: url)
      } else {
        skinName = try SmartInputSkinFileHelper.copySkinIntoSharedDirectory(from: url)
      }

      settings = settingsStore.update { s in
        if !s.importedSkinNames.contains(skinName) && !bundledSkins.contains(skinName) {
          s.importedSkinNames.append(skinName)
        }
        s.selectedSkinName = skinName
        s.enableCSkinEngine = true
      }
      delegate?.smartInputSettingsDidChange(settings)
      tableView.reloadData()
    } catch {
      let alert = UIAlertController(
        title: "导入皮肤失败",
        message: error.localizedDescription,
        preferredStyle: .alert
      )
      alert.addAction(UIAlertAction(title: "好", style: .default))
      present(alert, animated: true)
    }
  }

  private func selectSkin(named name: String) {
    settings = settingsStore.update { s in
      s.selectedSkinName = name
    }
    delegate?.smartInputSettingsDidChange(settings)
    tableView.reloadData()
  }

  @objc private func handleImportTap() {
    var types: [UTType] = [.zip, .archive, .data]
    if let cskinType = UTType(filenameExtension: "cskin") {
      types.insert(cskinType, at: 0)
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    present(picker, animated: true)
  }
}

// MARK: - 2. Keyboard Height Slider VC

public final class SmartInputKeyboardHeightViewController: UITableViewController {
  private let settingsStore: SmartInputSettingsStore
  private weak var delegate: SmartInputSettingsDelegate?
  private var settings: SmartInputSettings

  private let portraitValueLabel = UILabel()
  private let portraitSlider = UISlider()
  private let landscapeValueLabel = UILabel()
  private let landscapeSlider = UISlider()
  private let topStripValueLabel = UILabel()
  private let topStripSlider = UISlider()

  public init(
    settingsStore: SmartInputSettingsStore = .shared,
    delegate: SmartInputSettingsDelegate? = nil
  ) {
    self.settingsStore = settingsStore
    self.delegate = delegate
    self.settings = settingsStore.load()
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.settingsStore = .shared
    self.settings = settingsStore.load()
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "键盘高度调节"
    configureSliders()
  }

  private func configureSliders() {
    portraitSlider.minimumValue = Float(SmartInputSettings.portraitOffsetRange.lowerBound)
    portraitSlider.maximumValue = Float(SmartInputSettings.portraitOffsetRange.upperBound)
    portraitSlider.value = Float(settings.keyboardHeightPortraitOffset)
    portraitSlider.addTarget(self, action: #selector(handlePortraitChanged(_:)), for: .valueChanged)

    landscapeSlider.minimumValue = Float(SmartInputSettings.landscapeOffsetRange.lowerBound)
    landscapeSlider.maximumValue = Float(SmartInputSettings.landscapeOffsetRange.upperBound)
    landscapeSlider.value = Float(settings.keyboardHeightLandscapeOffset)
    landscapeSlider.addTarget(self, action: #selector(handleLandscapeChanged(_:)), for: .valueChanged)

    topStripSlider.minimumValue = Float(SmartInputSettings.toolbarTopStripHeightOffsetRange.lowerBound)
    topStripSlider.maximumValue = Float(SmartInputSettings.toolbarTopStripHeightOffsetRange.upperBound)
    topStripSlider.value = Float(settings.toolbarTopStripHeightOffset)
    topStripSlider.addTarget(self, action: #selector(handleTopStripChanged(_:)), for: .valueChanged)

    updateLabels()
  }

  private func updateLabels() {
    let p = Int(settings.keyboardHeightPortraitOffset.rounded())
    let l = Int(settings.keyboardHeightLandscapeOffset.rounded())
    let t = Int(settings.toolbarTopStripHeightOffset.rounded())
    let effectiveTop = max(0, 22 + t)
    portraitValueLabel.text = "竖屏高度偏移：\(p > 0 ? "+\(p)" : "\(p)") pt"
    landscapeValueLabel.text = "横屏高度偏移：\(l > 0 ? "+\(l)" : "\(l)") pt"
    topStripValueLabel.text = effectiveTop == 0
      ? "顶部拼音/留白栏：\(t) pt（已收起）"
      : "顶部拼音/留白栏：\(t > 0 ? "+\(t)" : "\(t)") pt（约 \(effectiveTop) pt）"
  }

  public override func numberOfSections(in tableView: UITableView) -> Int {
    4
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    1
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    switch section {
    case 0: return "竖屏高度（-60 pt ~ +120 pt）"
    case 1: return "横屏高度（-40 pt ~ +80 pt）"
    case 2: return "顶部拼音 / 留白栏高度（-32 pt ~ +30 pt）"
    default: return nil
    }
  }

  public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    if section == 2 {
      return "控制候选栏上方（九宫格拼音条/留白区域）的高度，默认 22 pt；调至 -22 pt 及以下可完全收起该区域，不影响下方候选栏和按键区高度。"
    }
    return nil
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    switch indexPath.section {
    case 0:
      return makeSliderCell(label: portraitValueLabel, slider: portraitSlider)
    case 1:
      return makeSliderCell(label: landscapeValueLabel, slider: landscapeSlider)
    case 2:
      return makeSliderCell(label: topStripValueLabel, slider: topStripSlider)
    default:
      let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
      cell.textLabel?.text = "恢复默认高度"
      cell.textLabel?.textColor = .systemBlue
      cell.textLabel?.textAlignment = .center
      return cell
    }
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    if indexPath.section == 3 {
      settings = settingsStore.update { s in
        s.keyboardHeightPortraitOffset = 0
        s.keyboardHeightLandscapeOffset = 0
        s.toolbarTopStripHeightOffset = 0
      }
      portraitSlider.setValue(0, animated: true)
      landscapeSlider.setValue(0, animated: true)
      topStripSlider.setValue(0, animated: true)
      updateLabels()
      delegate?.smartInputSettingsDidChange(settings)
    }
  }

  private func makeSliderCell(label: UILabel, slider: UISlider) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none

    label.removeFromSuperview()
    slider.removeFromSuperview()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
    label.textColor = .label

    slider.translatesAutoresizingMaskIntoConstraints = false

    cell.contentView.addSubview(label)
    cell.contentView.addSubview(slider)

    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
      label.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
      label.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),

      slider.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
      slider.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
      slider.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
      slider.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
    ])

    return cell
  }

  @objc private func handlePortraitChanged(_ sender: UISlider) {
    let snapped = (Double(sender.value) / 2.0).rounded() * 2.0
    settings = settingsStore.update { $0.keyboardHeightPortraitOffset = snapped }
    updateLabels()
    delegate?.smartInputSettingsDidChange(settings)
  }

  @objc private func handleLandscapeChanged(_ sender: UISlider) {
    let snapped = (Double(sender.value) / 2.0).rounded() * 2.0
    settings = settingsStore.update { $0.keyboardHeightLandscapeOffset = snapped }
    updateLabels()
    delegate?.smartInputSettingsDidChange(settings)
  }

  @objc private func handleTopStripChanged(_ sender: UISlider) {
    let snapped = (Double(sender.value) / 2.0).rounded() * 2.0
    settings = settingsStore.update { $0.toolbarTopStripHeightOffset = snapped }
    updateLabels()
    delegate?.smartInputSettingsDidChange(settings)
  }
}

// MARK: - 3. Clipboard History Management VC

public final class SmartInputClipboardHistoryViewController: UITableViewController, UISearchResultsUpdating {
  private static let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter
  }()

  private let store: ClipboardHistoryStore?
  private var items: [ClipboardItem] = []
  private var currentQuery: String?
  private let searchController = UISearchController(searchResultsController: nil)

  public init(store: ClipboardHistoryStore? = try? ClipboardHistoryStore.makeShared()) {
    self.store = store
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.store = try? ClipboardHistoryStore.makeShared()
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "剪贴板历史"

    searchController.searchResultsUpdater = self
    searchController.obscuresBackgroundDuringPresentation = false
    searchController.searchBar.placeholder = "搜索剪贴板记录或验证码"
    navigationItem.searchController = searchController
    definesPresentationContext = true

    navigationItem.rightBarButtonItem = UIBarButtonItem(
      title: "清空未置顶",
      style: .plain,
      target: self,
      action: #selector(handleClearUnpinned)
    )
    reloadItems()
  }

  public func updateSearchResults(for searchController: UISearchController) {
    currentQuery = searchController.searchBar.text
    reloadItems()
  }

  private func reloadItems() {
    items = (try? store?.fetchItems(searchQuery: currentQuery)) ?? []
    tableView.reloadData()
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    max(1, items.count)
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    if items.isEmpty {
      let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
      cell.textLabel?.text = "暂无剪贴板记录"
      cell.textLabel?.textColor = .secondaryLabel
      cell.selectionStyle = .none
      return cell
    }

    let item = items[indexPath.row]
    let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
    cell.textLabel?.text = item.text
    cell.textLabel?.numberOfLines = 2
    var subtitleParts: [String] = []
    if item.isPinned { subtitleParts.append("置顶") }
    if item.isOTP, let code = item.otpCode { subtitleParts.append("验证码: \(code)") }
    subtitleParts.append(Self.dateFormatter.string(from: item.createdAt))
    cell.detailTextLabel?.text = subtitleParts.joined(separator: " · ")
    cell.detailTextLabel?.textColor = item.isOTP ? .systemBlue : .secondaryLabel
    return cell
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard !items.isEmpty else { return }
    let item = items[indexPath.row]
    UIPasteboard.general.string = item.isOTP ? (item.otpCode ?? item.text) : item.text
    let alert = UIAlertController(
      title: "已复制到剪贴板",
      message: item.isOTP ? "已复制验证码：\(item.otpCode ?? item.text)" : nil,
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "好", style: .default))
    present(alert, animated: true)
  }

  public override func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    guard !items.isEmpty else { return nil }
    let item = items[indexPath.row]

    let deleteAction = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
      try? self?.store?.delete(id: item.id)
      self?.reloadItems()
      done(true)
    }

    let pinTitle = item.isPinned ? "取消置顶" : "置顶"
    let pinAction = UIContextualAction(style: .normal, title: pinTitle) { [weak self] _, _, done in
      _ = try? self?.store?.togglePin(id: item.id)
      self?.reloadItems()
      done(true)
    }
    pinAction.backgroundColor = .systemOrange

    return UISwipeActionsConfiguration(actions: [deleteAction, pinAction])
  }

  @objc private func handleClearUnpinned() {
    let alert = UIAlertController(
      title: "清空未置顶记录",
      message: "置顶的剪贴板内容将被保留。",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
      _ = try? self?.store?.clearUnpinned()
      self?.reloadItems()
    })
    present(alert, animated: true)
  }
}

// MARK: - 4. Common Phrases Editor & Manager VC

public final class SmartInputCommonPhrasesViewController: UITableViewController {
  private let store: CommonPhraseStore?
  private var phrases: [CommonPhrase] = []

  public init(store: CommonPhraseStore? = try? CommonPhraseStore.makeShared()) {
    self.store = store
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.store = try? CommonPhraseStore.makeShared()
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "常用语管理"
    let addButton = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(handleAddTap))
    navigationItem.rightBarButtonItems = [addButton, editButtonItem]
    reloadPhrases()
  }

  private func reloadPhrases() {
    phrases = (try? store?.fetchAll()) ?? []
    tableView.reloadData()
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    max(1, phrases.count)
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    if phrases.isEmpty {
      let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
      cell.textLabel?.text = "暂无常用语，点击右上角 + 添加"
      cell.textLabel?.textColor = .secondaryLabel
      cell.selectionStyle = .none
      return cell
    }

    let phrase = phrases[indexPath.row]
    let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
    cell.textLabel?.text = "[\(phrase.category)] \(phrase.title)"
    cell.detailTextLabel?.text = phrase.content
    cell.detailTextLabel?.textColor = .secondaryLabel
    cell.detailTextLabel?.numberOfLines = 2
    cell.accessoryType = .disclosureIndicator
    return cell
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard !phrases.isEmpty else { return }
    presentEditor(editing: phrases[indexPath.row])
  }

  public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
    !phrases.isEmpty
  }

  public override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
    !phrases.isEmpty
  }

  public override func tableView(
    _ tableView: UITableView,
    commit editingStyle: UITableViewCell.EditingStyle,
    forRowAt indexPath: IndexPath
  ) {
    guard editingStyle == .delete, phrases.indices.contains(indexPath.row) else { return }
    let phrase = phrases[indexPath.row]
    try? store?.delete(id: phrase.id)
    reloadPhrases()
  }

  public override func tableView(
    _ tableView: UITableView,
    moveRowAt sourceIndexPath: IndexPath,
    to destinationIndexPath: IndexPath
  ) {
    guard phrases.indices.contains(sourceIndexPath.row),
          phrases.indices.contains(destinationIndexPath.row) else { return }
    let moved = phrases.remove(at: sourceIndexPath.row)
    phrases.insert(moved, at: destinationIndexPath.row)
    try? store?.reorder(orderedIDs: phrases.map(\.id))
  }

  @objc private func handleAddTap() {
    presentEditor(editing: nil)
  }

  private func presentEditor(editing phrase: CommonPhrase?) {
    let editor = SmartInputPhraseEditorViewController(existingPhrase: phrase) { [weak self] title, content, category in
      guard let self else { return }
      if let phrase {
        try? self.store?.update(id: phrase.id, title: title, content: content, category: category)
      } else {
        _ = try? self.store?.add(title: title, content: content, category: category)
      }
      self.reloadPhrases()
    }
    let nav = UINavigationController(rootViewController: editor)
    present(nav, animated: true)
  }
}

/// Modal form controller for creating or editing a single `CommonPhrase`.
public final class SmartInputPhraseEditorViewController: UITableViewController {
  private let existingPhrase: CommonPhrase?
  private let onSave: (String, String, String) -> Void

  private let titleField = UITextField()
  private let categoryField = UITextField()
  private let contentTextView = UITextView()

  public init(
    existingPhrase: CommonPhrase?,
    onSave: @escaping (String, String, String) -> Void
  ) {
    self.existingPhrase = existingPhrase
    self.onSave = onSave
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.existingPhrase = nil
    self.onSave = { _, _, _ in }
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = existingPhrase == nil ? "新增常用语" : "编辑常用语"
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .cancel,
      target: self,
      action: #selector(handleCancel)
    )
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .save,
      target: self,
      action: #selector(handleSave)
    )

    titleField.placeholder = "标题（例如：收货地址）"
    titleField.text = existingPhrase?.title

    categoryField.placeholder = "分类（默认：常用）"
    categoryField.text = existingPhrase?.category ?? CommonPhraseStore.defaultCategory

    contentTextView.translatesAutoresizingMaskIntoConstraints = false
    contentTextView.font = .systemFont(ofSize: 16)
    contentTextView.backgroundColor = .clear
    contentTextView.text = existingPhrase?.content ?? ""
    contentTextView.heightAnchor.constraint(equalToConstant: 120).isActive = true
  }

  public override func numberOfSections(in tableView: UITableView) -> Int {
    3
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    1
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    switch section {
    case 0: return "短标题"
    case 1: return "分类"
    default: return "完整内容"
    }
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none

    switch indexPath.section {
    case 0:
      titleField.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(titleField)
      NSLayoutConstraint.activate([
        titleField.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
        titleField.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
        titleField.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
        titleField.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
      ])
    case 1:
      categoryField.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(categoryField)
      NSLayoutConstraint.activate([
        categoryField.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
        categoryField.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
        categoryField.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
        categoryField.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
      ])
    default:
      cell.contentView.addSubview(contentTextView)
      NSLayoutConstraint.activate([
        contentTextView.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 8),
        contentTextView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -8),
        contentTextView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 12),
        contentTextView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -12),
      ])
    }
    return cell
  }

  @objc private func handleCancel() {
    dismiss(animated: true)
  }

  @objc private func handleSave() {
    let content = (contentTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !content.isEmpty else {
      let alert = UIAlertController(title: "请输入内容", message: "常用语内容不能为空。", preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "好", style: .default))
      present(alert, animated: true)
      return
    }
    let phraseTitle = titleField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let category = categoryField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? CommonPhraseStore.defaultCategory
    onSave(phraseTitle, content, category)
    dismiss(animated: true)
  }
}

// MARK: - 5. Enhanced Toolbar Config VC

public final class SmartInputToolbarConfigViewController: UITableViewController {
  private let settingsStore: SmartInputSettingsStore
  private weak var delegate: SmartInputSettingsDelegate?
  private var leftAction: EnhancedToolbarAction
  private var rightAction: EnhancedToolbarAction
  private var iconPointSize: Double
  private var enabledItems: [EnhancedToolbarAction]
  private var disabledItems: [EnhancedToolbarAction]
  private weak var iconSizeValueLabel: UILabel?

  public init(
    settingsStore: SmartInputSettingsStore = .shared,
    delegate: SmartInputSettingsDelegate? = nil
  ) {
    self.settingsStore = settingsStore
    self.delegate = delegate
    let loaded = settingsStore.load()
    self.leftAction = loaded.toolbarLeftAction
    self.rightAction = loaded.toolbarRightAction
    self.iconPointSize = loaded.toolbarIconPointSize
    self.enabledItems = loaded.enhancedToolbarItems
    self.disabledItems = EnhancedToolbarAction.allCases.filter { !loaded.enhancedToolbarItems.contains($0) }
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.settingsStore = .shared
    let loaded = settingsStore.load()
    self.leftAction = loaded.toolbarLeftAction
    self.rightAction = loaded.toolbarRightAction
    self.iconPointSize = loaded.toolbarIconPointSize
    self.enabledItems = loaded.enhancedToolbarItems
    self.disabledItems = EnhancedToolbarAction.allCases.filter { !loaded.enhancedToolbarItems.contains($0) }
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "工具栏按钮与位置"
    navigationItem.rightBarButtonItem = editButtonItem
  }

  public override func numberOfSections(in tableView: UITableView) -> Int {
    3
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    switch section {
    case 0: return 3
    case 1: return enabledItems.count
    default: return disabledItems.count
    }
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    switch section {
    case 0: return "键盘顶部左右按钮（点击更换外观与功能）"
    case 1: return "快捷菜单内按钮（点击编辑可拖拽排序）"
    default: return "未启用菜单按钮（点击添加）"
    }
  }

  public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    if section == 0 {
      return "修改后立即生效：键盘左上角（原菜单按钮）和右上角（原收起按钮）会切换为所选按钮的图标与功能。"
    }
    return nil
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    if indexPath.section == 0 {
      if indexPath.row == 2 {
        return makeIconSizeSliderCell()
      }
      let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
      let action = indexPath.row == 0 ? leftAction : rightAction
      cell.textLabel?.text = indexPath.row == 0 ? "左侧按钮（原菜单位）" : "右侧按钮（原收起位）"
      cell.detailTextLabel?.text = action.displayName
      cell.imageView?.image = UIImage(systemName: action.systemImageName)
      cell.accessoryType = .disclosureIndicator
      return cell
    }
    let action = indexPath.section == 1 ? enabledItems[indexPath.row] : disabledItems[indexPath.row]
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.textLabel?.text = action.displayName
    cell.imageView?.image = UIImage(systemName: action.systemImageName)
    cell.accessoryType = indexPath.section == 1 ? .checkmark : .none
    return cell
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    if indexPath.section == 0 {
      guard indexPath.row < 2 else { return }
      presentSlotActionPicker(isLeft: indexPath.row == 0)
      return
    }
    if indexPath.section == 1 {
      let item = enabledItems.remove(at: indexPath.row)
      disabledItems.append(item)
    } else {
      let item = disabledItems.remove(at: indexPath.row)
      enabledItems.append(item)
    }
    saveItems()
    tableView.reloadData()
  }

  private func presentSlotActionPicker(isLeft: Bool) {
    let title = isLeft ? "选择左侧按钮功能" : "选择右侧按钮功能"
    let current = isLeft ? leftAction : rightAction
    let sheet = UIAlertController(title: title, message: "保存后键盘对应位置的按钮图标和功能会立即切换", preferredStyle: .actionSheet)
    for action in EnhancedToolbarAction.allCases {
      let label = action == current ? "✓ \(action.displayName)" : action.displayName
      sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
        guard let self = self else { return }
        if isLeft {
          self.leftAction = action
        } else {
          self.rightAction = action
        }
        self.saveItems()
        self.tableView.reloadSections(IndexSet(integer: 0), with: .automatic)
      })
    }
    sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
    if let pop = sheet.popoverPresentationController {
      pop.sourceView = view
      pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
    }
    present(sheet, animated: true)
  }

  public override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
    indexPath.section == 1
  }

  public override func tableView(
    _ tableView: UITableView,
    editingStyleForRowAt indexPath: IndexPath
  ) -> UITableViewCell.EditingStyle {
    .none
  }

  public override func tableView(
    _ tableView: UITableView,
    shouldIndentWhileEditingRowAt indexPath: IndexPath
  ) -> Bool {
    false
  }

  public override func tableView(
    _ tableView: UITableView,
    targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
    toProposedIndexPath proposedDestinationIndexPath: IndexPath
  ) -> IndexPath {
    if proposedDestinationIndexPath.section != 1 {
      return IndexPath(row: max(0, enabledItems.count - 1), section: 1)
    }
    return proposedDestinationIndexPath
  }

  public override func tableView(
    _ tableView: UITableView,
    moveRowAt sourceIndexPath: IndexPath,
    to destinationIndexPath: IndexPath
  ) {
    guard sourceIndexPath.section == 1,
          destinationIndexPath.section == 1,
          enabledItems.indices.contains(sourceIndexPath.row),
          enabledItems.indices.contains(destinationIndexPath.row) else {
      return
    }
    let moved = enabledItems.remove(at: sourceIndexPath.row)
    enabledItems.insert(moved, at: destinationIndexPath.row)
    saveItems()
  }

  private func makeIconSizeSliderCell() -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none

    let titleLabel = UILabel()
    titleLabel.text = "左右按钮图标大小"
    titleLabel.font = .systemFont(ofSize: 16)

    let valueLabel = UILabel()
    valueLabel.text = "\(Int(iconPointSize.rounded())) pt"
    valueLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
    valueLabel.textColor = .secondaryLabel
    valueLabel.textAlignment = .right
    iconSizeValueLabel = valueLabel

    let headerRow = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
    headerRow.axis = .horizontal
    headerRow.alignment = .center
    headerRow.distribution = .fill

    let slider = UISlider()
    slider.minimumValue = Float(SmartInputSettings.toolbarIconPointSizeRange.lowerBound)
    slider.maximumValue = Float(SmartInputSettings.toolbarIconPointSizeRange.upperBound)
    slider.value = Float(iconPointSize)
    slider.addTarget(self, action: #selector(handleIconSizeChanged(_:)), for: .valueChanged)

    let stack = UIStackView(arrangedSubviews: [headerRow, slider])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.spacing = 8

    cell.contentView.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
      stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
      stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
    ])
    return cell
  }

  @objc private func handleIconSizeChanged(_ sender: UISlider) {
    let stepped = Double(sender.value.rounded())
    sender.value = Float(stepped)
    guard stepped != iconPointSize else { return }
    iconPointSize = stepped
    iconSizeValueLabel?.text = "\(Int(stepped)) pt"
    saveItems()
  }

  private func saveItems() {
    let updated = settingsStore.update {
      $0.toolbarLeftAction = leftAction
      $0.toolbarRightAction = rightAction
      $0.toolbarIconPointSize = iconPointSize
      $0.enhancedToolbarItems = enabledItems
    }
    delegate?.smartInputSettingsDidChange(updated)
  }
}

// MARK: - 6. Cloud Clipboard Sync (E2EE) Config VC

public final class SmartInputClipboardSyncViewController: UITableViewController, UITextFieldDelegate {
  private enum Section: Int, CaseIterable {
    case switches
    case configuration
    case actions
  }

  private enum SwitchTag: Int {
    case enableSync = 201
    case autoPull = 202
    case autoPush = 203
    case trustSelfSignedTLS = 204
  }

  private let settingsStore: SmartInputSettingsStore
  private let clipboardStore: ClipboardHistoryStore?
  private weak var delegate: SmartInputSettingsDelegate?
  private var settings: SmartInputSettings
  private var isActionRunning = false

  private let serverURLField = UITextField()
  private let authTokenField = UITextField()
  private let secretKeyField = UITextField()
  private let deviceNameField = UITextField()
  private let randomSecretButton = UIButton(type: .system)

  public init(
    settingsStore: SmartInputSettingsStore = .shared,
    clipboardStore: ClipboardHistoryStore? = try? ClipboardHistoryStore.makeShared(),
    delegate: SmartInputSettingsDelegate? = nil
  ) {
    self.settingsStore = settingsStore
    self.clipboardStore = clipboardStore
    self.delegate = delegate
    self.settings = settingsStore.load()
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.settingsStore = .shared
    self.clipboardStore = try? ClipboardHistoryStore.makeShared()
    self.settings = settingsStore.load()
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "多端云剪贴板 (E2EE)"
    tableView.keyboardDismissMode = .onDrag
    configureFields()
  }

  public override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    settings = settingsStore.load()
    syncFieldsFromSettings()
    tableView.reloadData()
  }

  public override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    persistTextFields()
  }

  private func configureFields() {
    configureTextField(
      serverURLField,
      placeholder: "https://your-host:8443/smartinput-sync",
      keyboardType: .URL,
      monospaced: true
    )
    configureTextField(
      authTokenField,
      placeholder: "输入 Bearer Token",
      keyboardType: .asciiCapable,
      monospaced: true
    )
    configureTextField(
      secretKeyField,
      placeholder: "输入或随机生成 E2EE 密钥",
      keyboardType: .asciiCapable,
      monospaced: true
    )
    configureTextField(
      deviceNameField,
      placeholder: UIDevice.current.name,
      keyboardType: .default,
      monospaced: false
    )

    randomSecretButton.setTitle("随机生成", for: .normal)
    randomSecretButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
    randomSecretButton.setContentHuggingPriority(.required, for: .horizontal)
    randomSecretButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    randomSecretButton.addTarget(self, action: #selector(handleGenerateRandomSecret), for: .touchUpInside)

    syncFieldsFromSettings()
  }

  private func configureTextField(
    _ field: UITextField,
    placeholder: String,
    keyboardType: UIKeyboardType,
    monospaced: Bool
  ) {
    field.translatesAutoresizingMaskIntoConstraints = false
    field.placeholder = placeholder
    field.keyboardType = keyboardType
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.clearButtonMode = .whileEditing
    field.returnKeyType = .done
    field.delegate = self
    field.font = monospaced
      ? .monospacedSystemFont(ofSize: 14, weight: .regular)
      : .systemFont(ofSize: 15, weight: .regular)
    field.addTarget(self, action: #selector(handleTextFieldEditingChanged), for: .editingChanged)
  }

  private func syncFieldsFromSettings() {
    serverURLField.text = settings.cloudClipboardServerURL
    authTokenField.text = settings.cloudClipboardAuthToken
    secretKeyField.text = settings.cloudClipboardSecretKey
    deviceNameField.text = settings.cloudClipboardDeviceName
  }

  public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }

  // MARK: - UITableViewDataSource

  public override func numberOfSections(in tableView: UITableView) -> Int {
    Section.allCases.count
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    guard let sec = Section(rawValue: section) else { return 0 }
    switch sec {
    case .switches: return 4
    case .configuration: return 4
    case .actions: return 3
    }
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    guard let sec = Section(rawValue: section) else { return nil }
    switch sec {
    case .switches: return "同步开关"
    case .configuration: return "服务器与端到端加密配置"
    case .actions: return "连接测试与手动同步"
    }
  }

  public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    guard let sec = Section(rawValue: section) else { return nil }
    switch sec {
    case .configuration:
      return "端到端加密密钥仅保存在本地设备，服务器只接收并保存 AES-256-GCM 密文；所有同步设备需填写一致的服务器地址、Token 与密钥。"
    case .actions:
      return "提示：所有输入框内容在编辑时会自动保存；如服务器使用自签名 HTTPS 证书，请打开上方「信任自签名 HTTPS 证书」。"
    default:
      return nil
    }
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    guard let sec = Section(rawValue: indexPath.section) else { return UITableViewCell() }

    switch sec {
    case .switches:
      switch indexPath.row {
      case 0:
        return makeSwitchCell(
          title: "启用多端云剪贴板同步",
          isOn: settings.enableCloudClipboardSync,
          tag: .enableSync
        )
      case 1:
        return makeSwitchCell(
          title: "打开键盘时自动拉取",
          isOn: settings.cloudClipboardAutoPull,
          tag: .autoPull
        )
      case 2:
        return makeSwitchCell(
          title: "打开键盘时自动上传",
          isOn: settings.cloudClipboardAutoPush,
          tag: .autoPush
        )
      default:
        return makeSwitchCell(
          title: "信任自签名 HTTPS 证书",
          isOn: settings.cloudClipboardTrustSelfSignedTLS,
          tag: .trustSelfSignedTLS
        )
      }

    case .configuration:
      switch indexPath.row {
      case 0:
        return makeInputCell(title: "服务器", field: serverURLField)
      case 1:
        return makeInputCell(title: "Token", field: authTokenField)
      case 2:
        return makeInputCell(title: "加密密钥", field: secretKeyField, accessoryButton: randomSecretButton)
      default:
        return makeInputCell(title: "设备名称", field: deviceNameField)
      }

    case .actions:
      let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
      cell.textLabel?.textColor = isActionRunning ? .secondaryLabel : .systemBlue
      cell.selectionStyle = isActionRunning ? .none : .default
      switch indexPath.row {
      case 0:
        cell.textLabel?.text = "测试服务器连接"
        cell.imageView?.image = UIImage(systemName: "network")
      case 1:
        cell.textLabel?.text = "立即上传当前剪贴板"
        cell.imageView?.image = UIImage(systemName: "icloud.and.arrow.up")
      default:
        cell.textLabel?.text = "立即从云端拉取最新剪贴板"
        cell.imageView?.image = UIImage(systemName: "icloud.and.arrow.down")
      }
      cell.imageView?.tintColor = isActionRunning ? .secondaryLabel : .systemBlue
      return cell
    }
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard Section(rawValue: indexPath.section) == .actions, !isActionRunning else { return }
    view.endEditing(true)
    persistTextFields()

    switch indexPath.row {
    case 0:
      runPingTest()
    case 1:
      runManualPush()
    default:
      runManualPull()
    }
  }

  // MARK: - Cell Builders

  private func makeSwitchCell(title: String, isOn: Bool, tag: SwitchTag) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none
    cell.textLabel?.text = title
    let toggle = UISwitch()
    toggle.isOn = isOn
    toggle.tag = tag.rawValue
    toggle.addTarget(self, action: #selector(handleSwitchChanged(_:)), for: .valueChanged)
    cell.accessoryView = toggle
    return cell
  }

  private func makeInputCell(
    title: String,
    field: UITextField,
    accessoryButton: UIButton? = nil
  ) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none

    let titleLabel = UILabel()
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.text = title
    titleLabel.font = .systemFont(ofSize: 15, weight: .regular)
    titleLabel.setContentHuggingPriority(.required, for: .horizontal)
    titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    field.removeFromSuperview()
    accessoryButton?.removeFromSuperview()

    let stack = UIStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 10
    stack.addArrangedSubview(titleLabel)
    stack.addArrangedSubview(field)
    if let accessoryButton {
      stack.addArrangedSubview(accessoryButton)
    }

    cell.contentView.addSubview(stack)
    NSLayoutConstraint.activate([
      titleLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
      stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
      stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
      stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
    ])
    return cell
  }

  // MARK: - Actions & Persistence

  private func currentConfig() -> ClipboardSyncConfig {
    ClipboardSyncConfig(settings: settings, fallbackDeviceName: UIDevice.current.name)
  }

  private func persistTextFields() {
    let serverURL = serverURLField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let authToken = authTokenField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let secretKey = secretKeyField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let deviceName = deviceNameField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

    guard serverURL != settings.cloudClipboardServerURL
      || authToken != settings.cloudClipboardAuthToken
      || secretKey != settings.cloudClipboardSecretKey
      || deviceName != settings.cloudClipboardDeviceName else {
      return
    }

    settings = settingsStore.update { s in
      s.cloudClipboardServerURL = serverURL
      s.cloudClipboardAuthToken = authToken
      s.cloudClipboardSecretKey = secretKey
      s.cloudClipboardDeviceName = deviceName
    }
    delegate?.smartInputSettingsDidChange(settings)
  }

  @objc private func handleTextFieldEditingChanged() {
    persistTextFields()
  }

  @objc private func handleGenerateRandomSecret() {
    let generated = ClipboardSyncCrypto.generateRandomSecret()
    secretKeyField.text = generated
    persistTextFields()
  }

  @objc private func handleSwitchChanged(_ sender: UISwitch) {
    guard let tag = SwitchTag(rawValue: sender.tag) else { return }
    let isOn = sender.isOn
    settings = settingsStore.update { s in
      switch tag {
      case .enableSync: s.enableCloudClipboardSync = isOn
      case .autoPull: s.cloudClipboardAutoPull = isOn
      case .autoPush: s.cloudClipboardAutoPush = isOn
      case .trustSelfSignedTLS: s.cloudClipboardTrustSelfSignedTLS = isOn
      }
    }
    delegate?.smartInputSettingsDidChange(settings)
  }

  private func setBusy(_ busy: Bool) {
    isActionRunning = busy
    tableView.reloadSections(IndexSet(integer: Section.actions.rawValue), with: .none)
  }

  private func runPingTest() {
    let config = currentConfig()
    setBusy(true)
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.setBusy(false) }
      do {
        let result = try await ClipboardSyncClient.shared.ping(config: config)
        self.presentAlert(
          title: "服务器连接成功",
          message: "延迟：\(result.latencyMs) ms\n云端当前记录数：\(result.itemCount) 条"
        )
      } catch {
        self.presentAlert(title: "连接失败", message: error.localizedDescription)
      }
    }
  }

  private func runManualPush() {
    guard let rawText = UIPasteboard.general.string,
          !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      presentAlert(title: "剪贴板为空", message: "当前系统剪贴板没有可上传的文本内容。")
      return
    }

    let config = currentConfig()
    let extractOTP = settings.enableOTPExtraction
    setBusy(true)
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.setBusy(false) }
      do {
        let itemID = try await ClipboardSyncClient.shared.push(
          text: rawText,
          config: config,
          skipIfEchoOrDuplicate: false
        )
        _ = try? self.clipboardStore?.upsertAutoDetectingOTP(text: rawText, extractOTP: extractOTP)
        let idDesc = itemID.map { "#\($0)" } ?? "已同步"
        let preview = PasteBannerPayload.singleLinePreview(of: rawText, maxLength: 60)
        self.presentAlert(title: "上传成功（\(idDesc)）", message: preview)
      } catch {
        self.presentAlert(title: "上传失败", message: error.localizedDescription)
      }
    }
  }

  private func runManualPull() {
    let config = currentConfig()
    let extractOTP = settings.enableOTPExtraction
    setBusy(true)
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.setBusy(false) }
      do {
        guard let item = try await ClipboardSyncClient.shared.pullLatest(config: config, ignoreCursor: true) else {
          self.presentAlert(title: "暂无云端记录", message: "服务器上目前没有可拉取的剪贴板内容。")
          return
        }
        UIPasteboard.general.string = item.text
        _ = try? self.clipboardStore?.upsertAutoDetectingOTP(
          text: item.text,
          extractOTP: extractOTP,
          createdAt: item.createdAt
        )
        let preview = PasteBannerPayload.singleLinePreview(of: item.text, maxLength: 80)
        self.presentAlert(
          title: "已拉取并写入本机剪贴板",
          message: "来源：\(item.deviceName)\n内容：\(preview)"
        )
      } catch {
        self.presentAlert(title: "拉取失败", message: error.localizedDescription)
      }
    }
  }

  private func presentAlert(title: String, message: String) {
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "好", style: .default))
    present(alert, animated: true)
  }
}
#endif
