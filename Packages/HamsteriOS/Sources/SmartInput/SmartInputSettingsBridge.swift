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
    guard let archiveURL = FileManager.smartInputBundledResourceURL(subpath: "Skins/iOS26-T9.cskin") else {
      return
    }
    if (try? skinManager.loadSkin(named: "iOS26-T9")) == nil {
      _ = try? skinManager.installBundledSkinIfNeeded(archiveURL: archiveURL, overwrite: false)
    }
  }

  // MARK: - SmartInputSettingsDelegate

  public func smartInputSettingsDidChange(_ settings: SmartInputSettings) {
    if settings.enableCSkinEngine {
      ensureBundledSkinsInstalled()
    }
    if settings.enableSentenceGrammarPrediction != lastGrammarEnabled {
      lastGrammarEnabled = settings.enableSentenceGrammarPrediction
      try? octagramManager.applyPatchToSchemas(
        in: FileManager.sandboxUserDataDirectory,
        schemaIDs: ["t9", "wanxiang", "wanxiang_t9", "wanxiang_t9i"],
        enabled: settings.enableSentenceGrammarPrediction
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
        // Merge managed Octagram grammar block cleanly under the single `patch:` root
        try? octagramManager.applyPatch(to: dstURL, enabled: grammarEnabled, schemaID: schemaID)
      }

      // 3. Apply recommended Hamster settings for iOS 26 T9
      let container = HamsterAppDependencyContainer.shared
      container.configuration.keyboard?.enableEmbeddedInputMode = true
      container.applicationConfiguration.keyboard?.enableEmbeddedInputMode = true

      container.configuration.keyboard?.symbolsOfChineseNineGridKeyboard = []
      container.applicationConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard = []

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

    if let existingPatchIdx = lines.firstIndex(where: { $0.hasPrefix("patch:") }) {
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
}
