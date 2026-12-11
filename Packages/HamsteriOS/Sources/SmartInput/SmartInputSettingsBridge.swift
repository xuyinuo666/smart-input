import Foundation
import HamsterKeyboardKit
import HamsterKit
import HamsterPanelsCore
import HamsterPanelsUI
import HamsterPredictionCore
import HamsterSkinEngineCore
import OSLog
import ProgressHUD
import UIKit
import UniformTypeIdentifiers

/// Main-app bridge connecting `SmartInputSettingsViewController` (`HamsterPanelsUI`)
/// to `CSkinManager` (`HamsterSkinEngineCore`), `OctagramModelManager` (`HamsterPredictionCore`),
/// and Hamster's `RimeViewModel` + `HamsterAppDependencyContainer`.
public final class SmartInputSettingsBridge: SmartInputSettingsDelegate {
  private let rimeViewModel: RimeViewModel
  private let settingsStore: SmartInputSettingsStore
  private let skinManager: CSkinManager
  private let octagramManager: OctagramModelManager
  private var lastGrammarEnabled: Bool
  private var transferPickerCoordinator: TransferDocumentPickerCoordinator?

  public init(
    rimeViewModel: RimeViewModel,
    settingsStore: SmartInputSettingsStore = .shared,
    octagramManager: OctagramModelManager = OctagramModelManager()
  ) {
    self.rimeViewModel = rimeViewModel
    self.settingsStore = settingsStore
    self.skinManager = CSkinManager(storageDirectoryURL: AppGroupResolver.shared.skinsDirectoryURL())
    self.octagramManager = octagramManager
    self.lastGrammarEnabled = settingsStore.load().enableSentenceGrammarPrediction
  }

  /// Ensures the bundled `iOS26-T9.cskin` archive is extracted into App Group `Skins/`.
  public func ensureBundledSkinsInstalled() {
    Self.ensureBundledSkinsInstalledShared(using: skinManager)
  }

  /// Idempotent shared helper called on every app launch so `iOS26-T9.cskin` is always ready and up-to-date in App Group `Skins/`.
  public static func ensureBundledSkinsInstalledShared(
    using manager: CSkinManager = CSkinManager(storageDirectoryURL: AppGroupResolver.shared.skinsDirectoryURL())
  ) {
    applyOneTimeIOS26T9DefaultMigrationIfNeeded()
    guard let archiveURL = FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin") else {
      return
    }
    let fingerprintKey = "smartinput.bundledSkin.iOS26T9.fingerprint"
    let attrs = try? FileManager.default.attributesOfItem(atPath: archiveURL.path)
    let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    let mtime = Int64(((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0))
    let currentFingerprint = "\(size)-\(mtime)"
    let sharedUD = AppGroupResolver.shared.sharedUserDefaults()
    let storedFingerprint = sharedUD.string(forKey: fingerprintKey)

    if storedFingerprint != currentFingerprint,
       (try? manager.installBundledSkinIfNeeded(archiveURL: archiveURL, overwrite: true)) != nil
    {
      sharedUD.set(currentFingerprint, forKey: fingerprintKey)
      return
    }

    _ = try? manager.loadOrInstallSkin(
      named: "iOS26-T9",
      bundledArchiveURL: archiveURL
    )
  }

  /// One-time migration upgrading installs from `v3.0.5`–`v3.0.7` where `enableCSkinEngine = false` was persisted.
  public static func applyOneTimeIOS26T9DefaultMigrationIfNeeded(
    settingsStore: SmartInputSettingsStore = .shared
  ) {
    let migrationKey = "smartinput.migration.ios26T9DefaultV3"
    let sharedUD = AppGroupResolver.shared.sharedUserDefaults()
    let localUD = UserDefaults.standard
    guard !sharedUD.bool(forKey: migrationKey) && !localUD.bool(forKey: migrationKey) else {
      return
    }
    sharedUD.set(true, forKey: migrationKey)
    localUD.set(true, forKey: migrationKey)
    _ = settingsStore.update { s in
      s.enableCSkinEngine = true
      if s.selectedSkinName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        s.selectedSkinName = "iOS26-T9"
      }
      s.enableLiquidGlassTransparentBackground = true
      s.inlinePreeditShowFirstCandidate = true
      s.hideFirstCandidateInBar = true
      s.enableNextWordPrediction = true
    }
  }

  /// Repairs an empty `symbolsOfChineseNineGridKeyboard` left over from earlier builds without overwriting custom non-empty lists.
  public static func repairEmptyChineseNineGridSymbolsIfNeeded() {
    let container = HamsterAppDependencyContainer.shared
    if (container.configuration.keyboard?.symbolsOfChineseNineGridKeyboard ?? []).isEmpty {
      container.configuration.keyboard?.symbolsOfChineseNineGridKeyboard = KeyboardContext.defaultChineseNineGridSymbols
    }
    if (container.applicationConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard ?? []).isEmpty {
      container.applicationConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard = KeyboardContext.defaultChineseNineGridSymbols
    }
  }

  /// Non-destructively installs bundled SmartInput RIME T9 Lua & custom YAML patches on first launch.
  public static func installBundledRimeT9PatchesIfNeeded(
    in rimeDir: URL = FileManager.sandboxUserDataDirectory,
    grammarEnabled: Bool = SmartInputSettingsStore.shared.load().enableSentenceGrammarPrediction,
    octagramManager: OctagramModelManager = OctagramModelManager()
  ) {
    let fm = FileManager.default
    let luaDir = rimeDir.appendingPathComponent("lua", isDirectory: true)
    do {
      try fm.createDirectory(at: rimeDir, withIntermediateDirectories: true)
      try fm.createDirectory(at: luaDir, withIntermediateDirectories: true)

      if let luaSrc = FileManager.smartInputBundledResourceURL(subpath: "RimePatches/ios_t9_punct.lua") {
        let luaDst = luaDir.appendingPathComponent("ios_t9_punct.lua")
        if !fm.fileExists(atPath: luaDst.path) {
          try fm.copyItem(at: luaSrc, to: luaDst)
        }
      }

      let t9Schemas = ["t9", "wanxiang_t9", "wanxiang_t9i"]
      let effectiveGrammarEnabled = grammarEnabled && octagramManager.isInstalled(in: rimeDir)
      for schemaID in t9Schemas {
        let dstURL = rimeDir.appendingPathComponent("\(schemaID).custom.yaml")
        if let srcURL = FileManager.smartInputBundledResourceURL(subpath: "RimePatches/\(schemaID).custom.yaml"),
           let patchTemplate = try? String(contentsOf: srcURL, encoding: .utf8)
        {
          if fm.fileExists(atPath: dstURL.path),
             let existing = try? String(contentsOf: dstURL, encoding: .utf8)
          {
            if !existing.contains("ios_t9_punct") {
              let merged = Self.appendT9PatchLines(fromTemplate: patchTemplate, intoExistingYAML: existing)
              try merged.write(to: dstURL, atomically: true, encoding: .utf8)
            }
          } else {
            try patchTemplate.write(to: dstURL, atomically: true, encoding: .utf8)
          }
        }
        try? octagramManager.applyPatch(to: dstURL, enabled: effectiveGrammarEnabled, schemaID: schemaID)
      }
    } catch {
      Logger.statistics.error("installBundledRimeT9PatchesIfNeeded error: \(error.localizedDescription)")
    }
  }

  // MARK: - SmartInputSettingsDelegate

  public func smartInputSettingsDidChange(_ settings: SmartInputSettings) {
    if settings.enableCSkinEngine {
      ensureBundledSkinsInstalled()
    }
    if settings.enableSentenceGrammarPrediction != lastGrammarEnabled {
      lastGrammarEnabled = settings.enableSentenceGrammarPrediction
      let rimeDir = FileManager.sandboxUserDataDirectory
      let effectiveGrammarEnabled = settings.enableSentenceGrammarPrediction && octagramManager.isInstalled(in: rimeDir)
      try? octagramManager.applyPatchToSchemas(
        in: rimeDir,
        schemaIDs: ["t9", "rime_ice", "wanxiang", "wanxiang_t9", "wanxiang_t9i"],
        enabled: effectiveGrammarEnabled
      )
      try? FileManager.syncSandboxUserDataDirectoryToAppGroup(override: true)
    }
  }

  public func smartInputSettingsDidApplyIOS26T9Preset(_ settings: SmartInputSettings) {
    lastGrammarEnabled = settings.enableSentenceGrammarPrediction
    ensureBundledSkinsInstalled()

    Task { @MainActor in
      await self.applyIOS26T9RimePatchesAndDeploy(grammarEnabled: settings.enableSentenceGrammarPrediction)
    }
  }

  public func smartInputSettings(_ controller: UIViewController, importSkinFileAt url: URL) throws -> String {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    let pkg = try skinManager.importSkinArchive(at: url, overwrite: true)
    return pkg.metadata.folderName
  }

  public func smartInputSettings(_ controller: UIViewController, didDeleteSkinNamed name: String) {
    if let match = skinManager.listInstalledSkins().first(where: { $0.folderName == name || $0.displayName == name }) {
      try? skinManager.removeSkin(folderName: match.folderName)
    } else {
      try? skinManager.removeSkin(folderName: name)
    }
    SmartInputSkinFileHelper.removeSkinFromSharedDirectory(named: name)
  }

  public func smartInputAvailableBundledSkins() -> [String] {
    ensureBundledSkinsInstalled()
    return ["iOS26-T9"]
  }

  public func smartInputOctagramModelStatusSummary() -> String {
    switch octagramManager.status(in: FileManager.sandboxUserDataDirectory) {
    case .installed(_, let bytes):
      let mb = Double(bytes) / (1024.0 * 1024.0)
      return String(format: "已安装 (%.0f MB)", mb)
    case .corrupted:
      return "文件异常"
    case .notInstalled:
      return "未下载 (可选 366 MB)"
    }
  }

  public func smartInputSettings(_ controller: UIViewController, didRequestManageOctagramModel sender: UIViewController) {
    Task { @MainActor in
      let vc = SmartInputOctagramModelViewController(
        manager: self.octagramManager,
        rimeViewModel: self.rimeViewModel,
        settingsStore: self.settingsStore
      )
      sender.navigationController?.pushViewController(vc, animated: true)
    }
  }

  public func smartInputUserHabitStatusSummary() -> String {
    let url = AppGroupResolver.shared.databaseURL(filename: UserHabitStore.defaultFilename)
    guard let store = try? UserHabitStore(databaseURL: url),
          let counts = try? store.counts()
    else {
      return "0 条"
    }
    let total = counts.habits + counts.lexicon
    return total == 0 ? "0 条" : "习惯 \(counts.habits) · 词条 \(counts.lexicon)"
  }

  public func smartInputSettings(_ controller: UIViewController, didRequestManageUserHabits sender: UIViewController) {
    Task { @MainActor in
      let vc = SmartInputUserHabitsViewController(settingsStore: self.settingsStore)
      vc.onRequestImportExport = { [weak self] hostVC in
        self?.presentImportExportSheet(from: hostVC) {
          (hostVC as? SmartInputUserHabitsViewController)?.reloadData()
        }
      }
      sender.navigationController?.pushViewController(vc, animated: true)
    }
  }

  public func smartInputSettings(_ controller: UIViewController, didRequestImportExportHabits sender: UIViewController) {
    Task { @MainActor in
      self.presentImportExportSheet(from: sender, onImported: nil)
    }
  }

  // MARK: - Habits & Common Phrases Transfer (Import / Export)

  private enum TransferExportFormat {
    case json
    case txt

    var fileExtension: String {
      switch self {
      case .json: return "json"
      case .txt: return "txt"
      }
    }
  }

  @MainActor
  private func presentImportExportSheet(from sender: UIViewController, onImported: (() -> Void)?) {
    let sheet = UIAlertController(
      title: "习惯与常用语导入 / 导出",
      message: "支持导出或导入个人上下文习惯、自学习词条与常用语（.json 或 .txt 格式）。",
      preferredStyle: .actionSheet
    )
    sheet.addAction(UIAlertAction(title: "导出为 JSON (.json)", style: .default) { [weak self] _ in
      self?.exportTransferData(format: .json, from: sender)
    })
    sheet.addAction(UIAlertAction(title: "导出为纯文本 (.txt)", style: .default) { [weak self] _ in
      self?.exportTransferData(format: .txt, from: sender)
    })
    sheet.addAction(UIAlertAction(title: "从文件导入 (.json / .txt)", style: .default) { [weak self] _ in
      self?.presentTransferDocumentPicker(from: sender, onImported: onImported)
    })
    sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
    if let pop = sheet.popoverPresentationController {
      pop.sourceView = sender.view
      pop.sourceRect = CGRect(x: sender.view.bounds.midX, y: sender.view.bounds.midY, width: 1, height: 1)
    }
    sender.present(sheet, animated: true)
  }

  @MainActor
  private func exportTransferData(format: TransferExportFormat, from sender: UIViewController) {
    do {
      let habitDBURL = AppGroupResolver.shared.databaseURL(filename: UserHabitStore.defaultFilename)
      let habitStore = try UserHabitStore(databaseURL: habitDBURL)
      let habits = try habitStore.fetchHabits(limit: 20_000)
      let lexicon = try habitStore.fetchLexicon(limit: 20_000)
      let phraseStore = try CommonPhraseStore.makeShared()
      let phrases = try phraseStore.fetchAll()

      let bundle = SmartInputTransferBundle(
        habits: habits.map {
          TransferHabitRule(context: $0.context, candidate: $0.candidate, freq: $0.freq, lastUsed: $0.lastUsed)
        },
        lexicon: lexicon.map {
          TransferLexiconEntry(term: $0.term, freq: $0.freq, lastUsed: $0.lastUsed)
        },
        commonPhrases: phrases.map {
          TransferPhraseEntry(title: $0.title, content: $0.content, category: $0.category, sortOrder: $0.sortOrder)
        }
      )

      let data: Data
      switch format {
      case .json:
        data = try SmartInputDataTransfer.exportJSON(bundle)
      case .txt:
        data = Data(SmartInputDataTransfer.exportPlainText(bundle).utf8)
      }

      let timestamp = Int(Date().timeIntervalSince1970)
      let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("SmartInputBackup-\(timestamp).\(format.fileExtension)")
      try data.write(to: fileURL, options: .atomic)

      let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
      activityVC.completionWithItemsHandler = { _, _, _, _ in
        try? FileManager.default.removeItem(at: fileURL)
      }
      if let pop = activityVC.popoverPresentationController {
        pop.sourceView = sender.view
        pop.sourceRect = CGRect(x: sender.view.bounds.midX, y: sender.view.bounds.midY, width: 1, height: 1)
      }
      sender.present(activityVC, animated: true)
    } catch {
      Self.presentSimpleAlert(on: sender, title: "导出失败", message: error.localizedDescription)
    }
  }

  @MainActor
  private func presentTransferDocumentPicker(from sender: UIViewController, onImported: (() -> Void)?) {
    var types: [UTType] = [.json, .plainText, .text, .data]
    if let smartInputType = UTType(filenameExtension: "smartinput") {
      types.insert(smartInputType, at: 0)
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.allowsMultipleSelection = false

    let defaultFreq = max(4, settingsStore.load().wholeWordPromotionThreshold)
    let coordinator = TransferDocumentPickerCoordinator { [weak self, weak sender] url in
      self?.transferPickerCoordinator = nil
      guard let url, let sender else { return }
      do {
        let bundle = try Self.readAndParseTransferFile(at: url, defaultFreq: defaultFreq)
        Self.presentImportModeAlert(for: bundle, on: sender) {
          onImported?()
        }
      } catch {
        Self.presentSimpleAlert(on: sender, title: "解析文件失败", message: error.localizedDescription)
      }
    }
    transferPickerCoordinator = coordinator
    picker.delegate = coordinator
    sender.present(picker, animated: true)
  }

  private static func readAndParseTransferFile(at url: URL, defaultFreq: Int) throws -> SmartInputTransferBundle {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    let data = try Data(contentsOf: url)
    let bundle = try SmartInputDataTransfer.parse(data, defaultFreq: defaultFreq)
    if bundle.habits.isEmpty && bundle.lexicon.isEmpty && bundle.commonPhrases.isEmpty {
      throw SmartInputDataTransferError.invalidFormat("未找到任何习惯、词条或常用语数据。")
    }
    return bundle
  }

  private static func applyTransferBundle(
    _ bundle: SmartInputTransferBundle,
    mode: SmartInputImportMode
  ) throws -> (habits: Int, lexicon: Int, phrases: Int) {
    if !bundle.habits.isEmpty || !bundle.lexicon.isEmpty {
      let habitDBURL = AppGroupResolver.shared.databaseURL(filename: UserHabitStore.defaultFilename)
      let habitStore = try UserHabitStore(databaseURL: habitDBURL)
      let habitRecords = bundle.habits.map {
        UserHabitRecord(context: $0.context, candidate: $0.candidate, freq: $0.freq, lastUsed: $0.lastUsed)
      }
      let lexiconRecords = bundle.lexicon.map {
        UserLexiconRecord(term: $0.term, freq: $0.freq, lastUsed: $0.lastUsed)
      }
      try habitStore.importRecords(
        habits: habitRecords,
        lexicon: lexiconRecords,
        replaceExisting: mode == .replace
      )
    }

    var importedPhrases = 0
    if !bundle.commonPhrases.isEmpty {
      let phraseStore = try CommonPhraseStore.makeShared()
      importedPhrases = try phraseStore.importPhrases(bundle.commonPhrases, mode: mode)
    }
    return (bundle.habits.count, bundle.lexicon.count, importedPhrases)
  }

  @MainActor
  private static func presentImportModeAlert(
    for bundle: SmartInputTransferBundle,
    on presenter: UIViewController,
    onCompleted: (() -> Void)? = nil
  ) {
    let alert = UIAlertController(
      title: "导入习惯与常用语",
      message: "解析到 \(bundle.habits.count) 条上下文习惯、\(bundle.lexicon.count) 条自学习词条、\(bundle.commonPhrases.count) 条常用语，请选择导入方式：",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "合并导入（保留现有）", style: .default) { _ in
      do {
        let counts = try Self.applyTransferBundle(bundle, mode: .merge)
        onCompleted?()
        ProgressHUD.success(
          "已合并导入：习惯 \(counts.habits) · 词条 \(counts.lexicon) · 常用语 \(counts.phrases)",
          interaction: false,
          delay: 2.2
        )
      } catch {
        Self.presentSimpleAlert(on: presenter, title: "导入失败", message: error.localizedDescription)
      }
    })
    alert.addAction(UIAlertAction(title: "覆盖替换", style: .destructive) { _ in
      do {
        let counts = try Self.applyTransferBundle(bundle, mode: .replace)
        onCompleted?()
        ProgressHUD.success(
          "已覆盖导入：习惯 \(counts.habits) · 词条 \(counts.lexicon) · 常用语 \(counts.phrases)",
          interaction: false,
          delay: 2.2
        )
      } catch {
        Self.presentSimpleAlert(on: presenter, title: "导入失败", message: error.localizedDescription)
      }
    })
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    presenter.present(alert, animated: true)
  }

  @MainActor
  private static func presentSimpleAlert(on presenter: UIViewController, title: String, message: String) {
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "好", style: .default))
    presenter.present(alert, animated: true)
  }

  @MainActor
  private static func topMostViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
    let root = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
      ?? scenes.flatMap(\.windows).first?.rootViewController
    var current = root
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }

  // MARK: - External Transfer File Import & Cloud Clipboard Shortcut Helpers

  public static func importExternalTransferFile(at url: URL) async {
    let defaultFreq = max(4, SmartInputSettingsStore.shared.load().wholeWordPromotionThreshold)
    do {
      let bundle = try readAndParseTransferFile(at: url, defaultFreq: defaultFreq)
      await MainActor.run {
        if let topVC = topMostViewController() {
          presentImportModeAlert(for: bundle, on: topVC)
        } else {
          do {
            let counts = try applyTransferBundle(bundle, mode: .merge)
            ProgressHUD.success(
              "已导入：习惯 \(counts.habits) · 词条 \(counts.lexicon) · 常用语 \(counts.phrases)",
              interaction: false,
              delay: 2.2
            )
          } catch {
            ProgressHUD.failed("导入失败：\(error.localizedDescription)", interaction: false, delay: 3)
          }
        }
      }
    } catch {
      Logger.statistics.error("Import external transfer file failed: \(error.localizedDescription)")
      await ProgressHUD.failed("导入失败：\(error.localizedDescription)", interaction: false, delay: 3)
    }
  }

  public static func pushSystemClipboardToCloudNow() async -> String {
    let settings = SmartInputSettingsStore.shared.load()
    guard settings.enableCloudClipboardSync else {
      return "未开启多端云剪贴板同步，请先在 SmartInput 设置中开启"
    }
    let deviceName = await MainActor.run { UIDevice.current.name }
    let config = ClipboardSyncConfig(settings: settings, fallbackDeviceName: deviceName)
    guard config.isConfigured else {
      return "云剪贴板配置不完整，请先填写服务器地址、Token 与加密密钥"
    }

    let text = await MainActor.run { UIPasteboard.general.string ?? "" }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return "当前系统剪贴板为空"
    }

    do {
      let pushedID = try await ClipboardSyncClient.shared.push(
        text: text,
        config: config,
        skipIfEchoOrDuplicate: false
      )
      if let pushedID {
        return "已加密上传到云端（#\(pushedID)，\(text.count) 字）"
      }
      return "已加密上传到云端（\(text.count) 字）"
    } catch {
      return "上传失败：\(error.localizedDescription)"
    }
  }

  // MARK: - External `.cskin` Import (Open-In / AirDrop from SceneDelegate)

  public static func importExternalCSkinFile(at url: URL) async {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }

    let manager = CSkinManager(storageDirectoryURL: AppGroupResolver.shared.skinsDirectoryURL())
    do {
      let pkg = try manager.importSkinArchive(at: url, overwrite: true)
      let skinId = pkg.metadata.folderName
      _ = SmartInputSettingsStore.shared.update { s in
        if skinId != "iOS26-T9" && skinId != "iOS原生九键" && !s.importedSkinNames.contains(skinId) {
          s.importedSkinNames.append(skinId)
        }
        s.selectedSkinName = skinId
        s.enableCSkinEngine = true
      }
      await ProgressHUD.success("已导入皮肤：\(pkg.metadata.displayName)", interaction: false, delay: 2)
    } catch {
      Logger.statistics.error("Import external .cskin failed: \(error.localizedDescription)")
      await ProgressHUD.failed("导入 .cskin 失败：\(error.localizedDescription)", interaction: false, delay: 3)
    }
  }

  // MARK: - Private One-Tap iOS 26 T9 Preset Installer

  @MainActor
  private func applyIOS26T9RimePatchesAndDeploy(grammarEnabled: Bool) async {
    let fm = FileManager.default
    let rimeDir = FileManager.sandboxUserDataDirectory
    let luaDir = rimeDir.appendingPathComponent("lua", isDirectory: true)

    do {
      try fm.createDirectory(at: rimeDir, withIntermediateDirectories: true)
      try fm.createDirectory(at: luaDir, withIntermediateDirectories: true)

      // 1. Install `ios_t9_punct.lua` -> `Rime/lua/ios_t9_punct.lua`
      if let luaSrc = FileManager.smartInputBundledResourceURL(subpath: "RimePatches/ios_t9_punct.lua") {
        let luaDst = luaDir.appendingPathComponent("ios_t9_punct.lua")
        if fm.fileExists(atPath: luaDst.path) {
          try fm.removeItem(at: luaDst)
        }
        try fm.copyItem(at: luaSrc, to: luaDst)
      }

      // 2. Non-destructively install/merge `t9.custom.yaml`, `wanxiang_t9.custom.yaml`, `wanxiang_t9i.custom.yaml`
      let t9Schemas = ["t9", "wanxiang_t9", "wanxiang_t9i"]
      for schemaID in t9Schemas {
        let dstURL = rimeDir.appendingPathComponent("\(schemaID).custom.yaml")
        if let srcURL = FileManager.smartInputBundledResourceURL(subpath: "RimePatches/\(schemaID).custom.yaml"),
           let patchTemplate = try? String(contentsOf: srcURL, encoding: .utf8)
        {
          if fm.fileExists(atPath: dstURL.path),
             let existing = try? String(contentsOf: dstURL, encoding: .utf8)
          {
            // Preserve existing user custom yaml; append T9 Lua & Shift+Delete patch lines if missing
            if !existing.contains("ios_t9_punct") {
              let merged = Self.appendT9PatchLines(fromTemplate: patchTemplate, intoExistingYAML: existing)
              try merged.write(to: dstURL, atomically: true, encoding: .utf8)
            }
          } else {
            try patchTemplate.write(to: dstURL, atomically: true, encoding: .utf8)
          }
        }
        // Only enable `grammar/language` if the optional 366 MB `.gram` file is actually installed
        // (when absent, `enabled: false` still preserves `translator/enable_completion: true` & `enable_sentence: true`
        // while keeping `grammar/language: ""` so RIME deploy produces zero missing-model errors).
        let effectiveGrammarEnabled = grammarEnabled && octagramManager.isInstalled(in: rimeDir)
        try? octagramManager.applyPatch(to: dstURL, enabled: effectiveGrammarEnabled, schemaID: schemaID)
      }

      // 3. Apply recommended Hamster settings for iOS 26 T9 (never clear left-column symbols!)
      let container = HamsterAppDependencyContainer.shared
      container.configuration.keyboard?.enableEmbeddedInputMode = true
      container.applicationConfiguration.keyboard?.enableEmbeddedInputMode = true

      if (container.configuration.keyboard?.symbolsOfChineseNineGridKeyboard ?? []).isEmpty {
        container.configuration.keyboard?.symbolsOfChineseNineGridKeyboard = KeyboardContext.defaultChineseNineGridSymbols
      }
      if (container.applicationConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard ?? []).isEmpty {
        container.applicationConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard = KeyboardContext.defaultChineseNineGridSymbols
      }

      container.configuration.toolbar?.displayCommentOfCandidateWord = false
      container.applicationConfiguration.toolbar?.displayCommentOfCandidateWord = false

      // 4. Deploy RIME so `ios_t9_punct.lua` and `t9.custom.yaml` take effect and sync to App Group
      await rimeViewModel.rimeDeploy()

      // 5. Ensure `t9` schema is active when available among deployed schemas
      let deployed = rimeViewModel.rimeContext.schemas
      if let t9Schema = deployed.first(where: { $0.schemaId == "t9" || $0.schemaId == "wanxiang_t9" || $0.schemaId == "wanxiang_t9i" }) {
        if !rimeViewModel.rimeContext.selectSchemas.contains(t9Schema) {
          rimeViewModel.rimeContext.appendSelectSchema(t9Schema)
        }
        rimeViewModel.rimeContext.setCurrentSchema(t9Schema)
      }
    } catch {
      Logger.statistics.error("applyIOS26T9RimePatchesAndDeploy error: \(error.localizedDescription)")
    }
  }

  /// Appends indented body lines under `patch:` from `template` into `existingYAML` without duplicating `patch:`.
  private static func appendT9PatchLines(fromTemplate template: String, intoExistingYAML existing: String) -> String {
    let tplLines = template.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    guard let tplPatchIdx = tplLines.firstIndex(where: { $0.hasPrefix("patch:") }) else {
      return existing
    }
    let bodyLines = Array(tplLines.dropFirst(tplPatchIdx + 1)).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    guard !bodyLines.isEmpty else { return existing }

    var lines = existing.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }

    if let existingPatchIdx = lines.firstIndex(where: { Self.parseRootPatchLine($0) != nil }),
       let parsed = Self.parseRootPatchLine(lines[existingPatchIdx])
    {
      if parsed.isEmptyInlineMap {
        lines[existingPatchIdx] = parsed.trailingComment.isEmpty ? "patch:" : "patch: \(parsed.trailingComment)"
      }
      var insertIdx = lines.count
      if existingPatchIdx + 1 < lines.count {
        for i in (existingPatchIdx + 1) ..< lines.count {
          let line = lines[i]
          if line.isEmpty || line.hasPrefix(" ") || line.hasPrefix("\t") || line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            continue
          }
          insertIdx = i
          break
        }
      }
      lines.insert(contentsOf: bodyLines, at: insertIdx)
      return lines.joined(separator: "\n") + "\n"
    }

    lines.append("patch:")
    lines.append(contentsOf: bodyLines)
    return lines.joined(separator: "\n") + "\n"
  }

  private struct RootPatchLine {
    let isEmptyInlineMap: Bool
    let trailingComment: String
  }

  /// Matches only column-0 `patch:` (optionally followed by `{}` and/or a `#` comment).
  private static func parseRootPatchLine(_ line: String) -> RootPatchLine? {
    guard line.hasPrefix("patch:") else { return nil }
    let rest = String(line.dropFirst("patch:".count))

    let valuePart: String
    let commentPart: String
    if let hashIdx = rest.firstIndex(of: "#") {
      valuePart = String(rest[..<hashIdx]).trimmingCharacters(in: .whitespaces)
      commentPart = String(rest[hashIdx...]).trimmingCharacters(in: .whitespaces)
    } else {
      valuePart = rest.trimmingCharacters(in: .whitespaces)
      commentPart = ""
    }

    if valuePart.isEmpty {
      return RootPatchLine(isEmptyInlineMap: false, trailingComment: commentPart)
    }
    let compactValue = valuePart.replacingOccurrences(of: " ", with: "")
      .replacingOccurrences(of: "\t", with: "")
    if compactValue == "{}" {
      return RootPatchLine(isEmptyInlineMap: true, trailingComment: commentPart)
    }
    return nil
  }
}

@MainActor
private final class TransferDocumentPickerCoordinator: NSObject, UIDocumentPickerDelegate {
  private let onComplete: (URL?) -> Void

  init(onComplete: @escaping (URL?) -> Void) {
    self.onComplete = onComplete
    super.init()
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    onComplete(urls.first)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    onComplete(nil)
  }
}
