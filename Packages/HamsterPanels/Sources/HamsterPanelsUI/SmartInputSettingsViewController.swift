#if canImport(UIKit)
import HamsterPanelsCore
import UIKit

/// Delegate allowing the host Hamster app (`integrator`) to react to SmartInput setting changes,
/// `.cskin` file imports, and one-tap preset applications without tight coupling between packages.
public protocol SmartInputSettingsDelegate: AnyObject {
  func smartInputSettingsDidChange(_ settings: SmartInputSettings)
  func smartInputSettingsDidApplyIOS26T9Preset(_ settings: SmartInputSettings)
  func smartInputSettings(_ controller: UIViewController, importSkinFileAt url: URL) throws -> String
  func smartInputSettings(_ controller: UIViewController, didDeleteSkinNamed name: String)
  func smartInputAvailableBundledSkins() -> [String]
  func smartInputOctagramModelStatusSummary() -> String
  func smartInputSettings(_ controller: UIViewController, didRequestManageOctagramModel sender: UIViewController)
  func smartInputUserHabitStatusSummary() -> String
  func smartInputSettings(_ controller: UIViewController, didRequestManageUserHabits sender: UIViewController)
  func smartInputSettings(_ controller: UIViewController, didRequestImportExportHabits sender: UIViewController)
}

public extension SmartInputSettingsDelegate {
  func smartInputSettingsDidChange(_ settings: SmartInputSettings) {}
  func smartInputSettingsDidApplyIOS26T9Preset(_ settings: SmartInputSettings) {}
  func smartInputSettings(_ controller: UIViewController, importSkinFileAt url: URL) throws -> String {
    try SmartInputSkinFileHelper.copySkinIntoSharedDirectory(from: url)
  }
  func smartInputSettings(_ controller: UIViewController, didDeleteSkinNamed name: String) {
    SmartInputSkinFileHelper.removeSkinFromSharedDirectory(named: name)
  }
  func smartInputAvailableBundledSkins() -> [String] {
    ["iOS26-T9"]
  }
  func smartInputOctagramModelStatusSummary() -> String {
    "未下载"
  }
  func smartInputSettings(_ controller: UIViewController, didRequestManageOctagramModel sender: UIViewController) {}
  func smartInputUserHabitStatusSummary() -> String {
    "0 条"
  }
  func smartInputSettings(_ controller: UIViewController, didRequestManageUserHabits sender: UIViewController) {}
  func smartInputSettings(_ controller: UIViewController, didRequestImportExportHabits sender: UIViewController) {}
}

/// Default file helper for importing and deleting `.cskin` archives in the resolved App Group skins directory.
public enum SmartInputSkinFileHelper {
  public enum ImportError: Error, LocalizedError {
    case emptyFile
    case unsupportedExtension(String)

    public var errorDescription: String? {
      switch self {
      case .emptyFile:
        return "所选皮肤文件为空。"
      case .unsupportedExtension(let ext):
        return "不支持的文件格式（.\(ext)），请选择 .cskin 或 .zip 皮肤包。"
      }
    }
  }

  public static func copySkinIntoSharedDirectory(from sourceURL: URL) throws -> String {
    let ext = sourceURL.pathExtension.lowercased()
    if !ext.isEmpty && ext != "cskin" && ext != "zip" {
      throw ImportError.unsupportedExtension(ext)
    }

    let accessed = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    let attributes = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
    let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
    guard fileSize > 0 else {
      throw ImportError.emptyFile
    }

    let rawName = sourceURL.deletingPathExtension().lastPathComponent
    let skinName = rawName.isEmpty ? "CustomSkin" : rawName
    let targetDir = AppGroupResolver.shared.skinsDirectoryURL()
    let targetFile = targetDir.appendingPathComponent("\(skinName).cskin")

    if FileManager.default.fileExists(atPath: targetFile.path) {
      try FileManager.default.removeItem(at: targetFile)
    }
    try FileManager.default.copyItem(at: sourceURL, to: targetFile)
    return skinName
  }

  public static func removeSkinFromSharedDirectory(named name: String) {
    let targetDir = AppGroupResolver.shared.skinsDirectoryURL()
    let candidates = [
      targetDir.appendingPathComponent("\(name).cskin"),
      targetDir.appendingPathComponent(name),
    ]
    for url in candidates where FileManager.default.fileExists(atPath: url.path) {
      try? FileManager.default.removeItem(at: url)
    }
  }
}

/// Clean native UIKit settings hub that can be mounted as a single entry in Hamster's main Settings screen.
public final class SmartInputSettingsViewController: UITableViewController {
  private enum Section: Int, CaseIterable {
    case preset
    case skinEngine
    case keyboardHeight
    case prediction
    case clipboardAndPhrases
    case toolbar
    case diagnostics
  }

  public weak var delegate: SmartInputSettingsDelegate?

  private let settingsStore: SmartInputSettingsStore
  private let clipboardStore: ClipboardHistoryStore?
  private let phraseStore: CommonPhraseStore?
  private var settings: SmartInputSettings

  private enum ToggleTag: Int {
    case enableCSkinEngine = 101
    case enableLiquidGlass = 102
    case enableNextWordPrediction = 103
    case enableSentenceGrammar = 104
    case inlinePreeditShowFirst = 105
    case hideFirstCandidateInBar = 106
    case enableClipboardMonitor = 107
    case enablePasteBanner = 108
    case enableOTPExtraction = 109
  }

  public init(
    settingsStore: SmartInputSettingsStore = .shared,
    clipboardStore: ClipboardHistoryStore? = try? ClipboardHistoryStore.makeShared(),
    phraseStore: CommonPhraseStore? = try? CommonPhraseStore.makeShared(),
    delegate: SmartInputSettingsDelegate? = nil
  ) {
    self.settingsStore = settingsStore
    self.clipboardStore = clipboardStore
    self.phraseStore = phraseStore
    self.delegate = delegate
    self.settings = settingsStore.load()
    super.init(style: .insetGrouped)
  }

  public required init?(coder: NSCoder) {
    self.settingsStore = .shared
    self.clipboardStore = try? ClipboardHistoryStore.makeShared()
    self.phraseStore = try? CommonPhraseStore.makeShared()
    self.settings = settingsStore.load()
    super.init(style: .insetGrouped)
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "SmartInput 增强设置"
    tableView.keyboardDismissMode = .onDrag
  }

  public override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    settings = settingsStore.load()
    tableView.reloadData()
  }

  // MARK: - UITableViewDataSource

  public override func numberOfSections(in tableView: UITableView) -> Int {
    Section.allCases.count
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    guard let sec = Section(rawValue: section) else { return 0 }
    switch sec {
    case .preset: return 1
    case .skinEngine: return 3
    case .keyboardHeight: return 1
    case .prediction: return 9
    case .clipboardAndPhrases: return 7
    case .toolbar: return 1
    case .diagnostics: return 3
    }
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    guard let sec = Section(rawValue: section) else { return nil }
    switch sec {
    case .preset: return "快速推荐"
    case .skinEngine: return "CSkin 皮肤引擎"
    case .keyboardHeight: return "键盘高度"
    case .prediction: return "智能联想与内嵌候选"
    case .clipboardAndPhrases:
      return settings.enableCloudClipboardSync
        ? "剪贴板与常用语（本机 + E2EE 云同步）"
        : "剪贴板与常用语（离线本机）"
    case .toolbar: return "增强工具栏"
    case .diagnostics: return "隐私与共享容器"
    }
  }

  public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    guard let sec = Section(rawValue: section) else { return nil }
    switch sec {
    case .preset:
      return "一键启用 iOS 26 原生风格九宫格皮肤、液态玻璃背景、智能联想与短信验证码提取；不影响原有仓输入法配置。"
    case .skinEngine:
      return "默认启用内置 iOS26-T9 皮肤；关闭后可一键切回原有仓输入法外观，也支持导入任意 .cskin (Schema v2) 皮肤。"
    case .prediction:
      return "上屏后自动联想常用后续词，结合 Rime Octagram 语法模型提升整句输入体验。"
    case .clipboardAndPhrases:
      return settings.enableCloudClipboardSync
        ? "已启用多端云剪贴板端到端加密同步（AES-256-GCM），明文仅在您的设备本地加解密。"
        : "剪贴板与常用语默认仅保存在本机，可按需开启 E2EE 多端云剪贴板同步。"
    case .diagnostics:
      return settings.enableCloudClipboardSync
        ? "本地记录保存于 App Group 共享容器；云剪贴板仅将端到端加密密文上传至您自建的同步服务器。"
        : "所有剪贴板记录、验证码与常用语仅保存于本机，不进行任何云端同步或网络上传。"
    default:
      return nil
    }
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    guard let sec = Section(rawValue: indexPath.section) else { return UITableViewCell() }

    switch sec {
    case .preset:
      let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
      cell.textLabel?.text = "一键应用 iOS 26 九宫格推荐配置"
      cell.textLabel?.textColor = .systemBlue
      cell.textLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
      cell.detailTextLabel?.text = "启用 CSkin (iOS26-T9) + 液态玻璃 + 联想 + 验证码提示"
      cell.detailTextLabel?.textColor = .secondaryLabel
      cell.imageView?.image = UIImage(systemName: "sparkles")
      cell.imageView?.tintColor = .systemBlue
      return cell

    case .skinEngine:
      switch indexPath.row {
      case 0:
        return makeSwitchCell(
          title: "启用 CSkin 皮肤引擎",
          isOn: settings.enableCSkinEngine,
          tag: .enableCSkinEngine
        )
      case 1:
        return makeSwitchCell(
          title: "iOS 26 液态玻璃透明背景",
          isOn: settings.enableLiquidGlassTransparentBackground,
          tag: .enableLiquidGlass
        )
      default:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "皮肤选择与导入 (.cskin)"
        cell.detailTextLabel?.text = settings.selectedSkinName
        cell.accessoryType = .disclosureIndicator
        return cell
      }

    case .keyboardHeight:
      let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
      cell.textLabel?.text = "调节键盘高度"
      let p = Int(settings.keyboardHeightPortraitOffset.rounded())
      let l = Int(settings.keyboardHeightLandscapeOffset.rounded())
      cell.detailTextLabel?.text = "竖 \(formatSigned(p)) / 横 \(formatSigned(l))"
      cell.accessoryType = .disclosureIndicator
      return cell

    case .prediction:
      switch indexPath.row {
      case 0:
        return makeSwitchCell(
          title: "上屏后智能联想",
          isOn: settings.enableNextWordPrediction,
          tag: .enableNextWordPrediction
        )
      case 1:
        return makePredictionCountCell()
      case 2:
        return makeWholeWordThresholdCell()
      case 3:
        return makeSwitchCell(
          title: "整句语法预测 (Octagram)",
          isOn: settings.enableSentenceGrammarPrediction,
          tag: .enableSentenceGrammar
        )
      case 4:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "整句语法模型管理 (.gram)"
        cell.detailTextLabel?.text = delegate?.smartInputOctagramModelStatusSummary() ?? "未下载"
        cell.accessoryType = .disclosureIndicator
        return cell
      case 5:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "个人习惯词库管理"
        cell.detailTextLabel?.text = delegate?.smartInputUserHabitStatusSummary() ?? "0 条"
        cell.accessoryType = .disclosureIndicator
        return cell
      case 6:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "习惯与常用语导入 / 导出"
        cell.accessoryType = .disclosureIndicator
        return cell
      case 7:
        return makeSwitchCell(
          title: "内嵌预编辑显示首选词",
          isOn: settings.inlinePreeditShowFirstCandidate,
          tag: .inlinePreeditShowFirst
        )
      default:
        return makeSwitchCell(
          title: "候选栏隐藏首选词",
          isOn: settings.hideFirstCandidateInBar,
          tag: .hideFirstCandidateInBar,
          isEnabled: settings.inlinePreeditShowFirstCandidate
        )
      }

    case .clipboardAndPhrases:
      switch indexPath.row {
      case 0:
        return makeSwitchCell(
          title: "本地剪贴板历史记录",
          isOn: settings.enableClipboardMonitor,
          tag: .enableClipboardMonitor
        )
      case 1:
        return makeSwitchCell(
          title: "新复制内容悬浮粘贴条",
          isOn: settings.enablePasteBanner,
          tag: .enablePasteBanner
        )
      case 2:
        return makeSwitchCell(
          title: "短信验证码智能提取 (OTP)",
          isOn: settings.enableOTPExtraction,
          tag: .enableOTPExtraction
        )
      case 3:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "剪贴板历史上限"
        cell.detailTextLabel?.text = "\(settings.clipboardMaxHistory) 条"
        cell.accessoryType = .disclosureIndicator
        return cell
      case 4:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "管理剪贴板历史"
        let count = (try? clipboardStore?.count()) ?? 0
        cell.detailTextLabel?.text = "\(count) 条"
        cell.accessoryType = .disclosureIndicator
        return cell
      case 5:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "管理常用语"
        let count = (try? phraseStore?.count()) ?? 0
        cell.detailTextLabel?.text = "\(count) 条"
        cell.accessoryType = .disclosureIndicator
        return cell
      default:
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = "多端云剪贴板同步 (E2EE)"
        cell.detailTextLabel?.text = settings.enableCloudClipboardSync ? "已开启" : "未开启"
        cell.accessoryType = .disclosureIndicator
        return cell
      }

    case .toolbar:
      let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
      cell.textLabel?.text = "工具栏按钮与位置"
      cell.detailTextLabel?.text = "左:\(settings.toolbarLeftAction.displayName) · 右:\(settings.toolbarRightAction.displayName)"
      cell.accessoryType = .disclosureIndicator
      return cell

    case .diagnostics:
      if indexPath.row == 0 {
        let resolution = AppGroupResolver.shared.resolveContainer()
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        cell.textLabel?.text = resolution.isSharedAppGroup ? "App Group 共享容器正常" : "本地沙盒降级模式"
        cell.detailTextLabel?.text = resolution.groupIdentifier ?? resolution.source.rawValue
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.imageView?.image = UIImage(systemName: resolution.isSharedAppGroup ? "checkmark.shield.fill" : "exclamationmark.shield")
        cell.imageView?.tintColor = resolution.isSharedAppGroup ? .systemGreen : .systemOrange
        return cell
      } else if indexPath.row == 1 {
        let sharedUD = AppGroupResolver.shared.sharedUserDefaults()
        let diag = sharedUD.string(forKey: "smartinput.diagnostic.lastSkinLoadStatus")
          ?? UserDefaults.standard.string(forKey: "smartinput.diagnostic.lastSkinLoadStatus")
          ?? "等待键盘首次调出"
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        cell.textLabel?.text = diag.hasPrefix("ok:") ? "CSkin 引擎加载正常" : "CSkin 引擎状态"
        cell.detailTextLabel?.text = diag
        cell.detailTextLabel?.numberOfLines = 2
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.imageView?.image = UIImage(systemName: diag.hasPrefix("ok:") ? "checkmark.circle.fill" : "info.circle")
        cell.imageView?.tintColor = diag.hasPrefix("ok:") ? .systemGreen : .systemBlue
        return cell
      } else {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = "恢复 SmartInput 默认设置"
        cell.textLabel?.textColor = .systemRed
        cell.textLabel?.textAlignment = .center
        return cell
      }
    }
  }

  // MARK: - UITableViewDelegate

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard let sec = Section(rawValue: indexPath.section) else { return }

    switch sec {
    case .preset:
      applyRecommendedPreset()

    case .skinEngine:
      if indexPath.row == 2 {
        let vc = SmartInputSkinPickerViewController(settingsStore: settingsStore, delegate: delegate)
        navigationController?.pushViewController(vc, animated: true)
      }

    case .keyboardHeight:
      let vc = SmartInputKeyboardHeightViewController(settingsStore: settingsStore, delegate: delegate)
      navigationController?.pushViewController(vc, animated: true)

    case .prediction:
      switch indexPath.row {
      case 4:
        delegate?.smartInputSettings(self, didRequestManageOctagramModel: self)
      case 5:
        delegate?.smartInputSettings(self, didRequestManageUserHabits: self)
      case 6:
        delegate?.smartInputSettings(self, didRequestImportExportHabits: self)
      default:
        break
      }

    case .clipboardAndPhrases:
      switch indexPath.row {
      case 3:
        presentClipboardCapPicker()
      case 4:
        let vc = SmartInputClipboardHistoryViewController(store: clipboardStore)
        navigationController?.pushViewController(vc, animated: true)
      case 5:
        let vc = SmartInputCommonPhrasesViewController(store: phraseStore)
        navigationController?.pushViewController(vc, animated: true)
      case 6:
        let vc = SmartInputClipboardSyncViewController(
          settingsStore: settingsStore,
          clipboardStore: clipboardStore,
          delegate: delegate
        )
        navigationController?.pushViewController(vc, animated: true)
      default:
        break
      }

    case .toolbar:
      let vc = SmartInputToolbarConfigViewController(settingsStore: settingsStore, delegate: delegate)
      navigationController?.pushViewController(vc, animated: true)

    case .diagnostics:
      if indexPath.row == 2 {
        confirmResetDefaults()
      }
    }
  }

  // MARK: - Cell Builders

  private func makeSwitchCell(
    title: String,
    isOn: Bool,
    tag: ToggleTag,
    isEnabled: Bool = true
  ) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none
    cell.textLabel?.text = title
    cell.textLabel?.textColor = isEnabled ? .label : .secondaryLabel
    let toggle = UISwitch()
    toggle.isOn = isOn
    toggle.isEnabled = isEnabled
    toggle.tag = tag.rawValue
    toggle.addTarget(self, action: #selector(handleSwitchChanged(_:)), for: .valueChanged)
    cell.accessoryView = toggle
    return cell
  }

  private func makePredictionCountCell() -> UITableViewCell {
    let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
    cell.selectionStyle = .none
    cell.textLabel?.text = "联想候选数量（\(settings.predictionMaxCandidates)）"
    let stepper = UIStepper()
    stepper.minimumValue = Double(SmartInputSettings.predictionMaxCandidatesRange.lowerBound)
    stepper.maximumValue = Double(SmartInputSettings.predictionMaxCandidatesRange.upperBound)
    stepper.stepValue = 1
    stepper.value = Double(settings.predictionMaxCandidates)
    stepper.addTarget(self, action: #selector(handlePredictionStepperChanged(_:)), for: .valueChanged)
    cell.accessoryView = stepper
    return cell
  }

  private func makeWholeWordThresholdCell() -> UITableViewCell {
    let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
    cell.selectionStyle = .none
    cell.textLabel?.text = "整词切分高优阈值（>\(settings.wholeWordPromotionThreshold - 1) 次）"
    let stepper = UIStepper()
    stepper.minimumValue = Double(SmartInputSettings.wholeWordPromotionThresholdRange.lowerBound)
    stepper.maximumValue = Double(SmartInputSettings.wholeWordPromotionThresholdRange.upperBound)
    stepper.stepValue = 1
    stepper.value = Double(settings.wholeWordPromotionThreshold)
    stepper.addTarget(self, action: #selector(handleWholeWordThresholdStepperChanged(_:)), for: .valueChanged)
    cell.accessoryView = stepper
    return cell
  }

  // MARK: - Actions

  private func mutateSettings(_ mutate: (inout SmartInputSettings) -> Void) {
    settings = settingsStore.update(mutate)
    delegate?.smartInputSettingsDidChange(settings)
  }

  private func applyRecommendedPreset() {
    mutateSettings { $0.applyIOS26T9RecommendedPreset() }
    delegate?.smartInputSettingsDidApplyIOS26T9Preset(settings)
    tableView.reloadData()

    let alert = UIAlertController(
      title: "已应用 iOS 26 九宫格推荐配置",
      message: "已启用 CSkin 皮肤引擎 (iOS26-T9)、液态玻璃透明背景、上屏后智能联想及验证码提取。",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "好", style: .default))
    present(alert, animated: true)
  }

  private func presentClipboardCapPicker() {
    let alert = UIAlertController(title: "剪贴板历史上限", message: "超出上限时自动清理最早的未置顶记录。", preferredStyle: .actionSheet)
    for cap in [50, 100, 200, 300] {
      let title = cap == settings.clipboardMaxHistory ? "\(cap) 条（当前）" : "\(cap) 条"
      alert.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
        guard let self else { return }
        self.mutateSettings { $0.clipboardMaxHistory = cap }
        try? self.clipboardStore?.updateMaxHistory(cap)
        self.tableView.reloadData()
      })
    }
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    if let popover = alert.popoverPresentationController {
      popover.sourceView = view
      popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
    }
    present(alert, animated: true)
  }

  private func confirmResetDefaults() {
    let alert = UIAlertController(
      title: "恢复 SmartInput 默认设置",
      message: "仅重置 SmartInput 增强配置，不会删除您的剪贴板、常用语或原有仓输入法配置。",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    alert.addAction(UIAlertAction(title: "恢复默认", style: .destructive) { [weak self] _ in
      guard let self else { return }
      self.settingsStore.resetToDefaults()
      self.settings = self.settingsStore.load()
      self.delegate?.smartInputSettingsDidChange(self.settings)
      self.tableView.reloadData()
    })
    present(alert, animated: true)
  }

  @objc private func handleSwitchChanged(_ sender: UISwitch) {
    guard let tag = ToggleTag(rawValue: sender.tag) else { return }
    let value = sender.isOn
    mutateSettings { s in
      switch tag {
      case .enableCSkinEngine: s.enableCSkinEngine = value
      case .enableLiquidGlass: s.enableLiquidGlassTransparentBackground = value
      case .enableNextWordPrediction: s.enableNextWordPrediction = value
      case .enableSentenceGrammar: s.enableSentenceGrammarPrediction = value
      case .inlinePreeditShowFirst: s.inlinePreeditShowFirstCandidate = value
      case .hideFirstCandidateInBar: s.hideFirstCandidateInBar = value
      case .enableClipboardMonitor: s.enableClipboardMonitor = value
      case .enablePasteBanner: s.enablePasteBanner = value
      case .enableOTPExtraction: s.enableOTPExtraction = value
      }
    }
    if tag == .inlinePreeditShowFirst {
      tableView.reloadSections(IndexSet(integer: Section.prediction.rawValue), with: .none)
    }
  }

  @objc private func handlePredictionStepperChanged(_ sender: UIStepper) {
    let count = Int(sender.value.rounded())
    mutateSettings { $0.predictionMaxCandidates = count }
    let indexPath = IndexPath(row: 1, section: Section.prediction.rawValue)
    tableView.reloadRows(at: [indexPath], with: .none)
  }

  @objc private func handleWholeWordThresholdStepperChanged(_ sender: UIStepper) {
    let threshold = Int(sender.value.rounded())
    mutateSettings { $0.wholeWordPromotionThreshold = threshold }
    let indexPath = IndexPath(row: 2, section: Section.prediction.rawValue)
    tableView.reloadRows(at: [indexPath], with: .none)
  }

  private func formatSigned(_ value: Int) -> String {
    value > 0 ? "+\(value)" : "\(value)"
  }
}
#endif
