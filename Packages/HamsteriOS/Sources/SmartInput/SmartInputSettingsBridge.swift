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

/// Main-app bridge connecting `SmartInputSettingsViewController` (`HamsterPanelsUI`)
/// to `CSkinManager` (`HamsterSkinEngineCore`), `OctagramModelManager` (`HamsterPredictionCore`),
/// and Hamster's `RimeViewModel` + `HamsterAppDependencyContainer`.
public final class SmartInputSettingsBridge: SmartInputSettingsDelegate {
  private let rimeViewModel: RimeViewModel
  private let settingsStore: SmartInputSettingsStore
  private let skinManager: CSkinManager
  private let octagramManager: OctagramModelManager
  private var lastGrammarEnabled: Bool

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

  /// Idempotent shared helper called on every app launch so `iOS26-T9.cskin` is always ready in App Group `Skins/`.
  public static func ensureBundledSkinsInstalledShared(
    using manager: CSkinManager = CSkinManager(storageDirectoryURL: AppGroupResolver.shared.skinsDirectoryURL())
  ) {
    applyOneTimeIOS26T9DefaultMigrationIfNeeded()
    guard let archiveURL = FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin") else {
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
