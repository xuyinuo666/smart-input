import Foundation
import HamsterKit
import HamsterPanelsCore
import HamsterPredictionCore
import OSLog
import ProgressHUD
import UIKit

/// Native UIKit view controller for managing the optional `librime-octagram` sentence-grammar
/// language model (`wanxiang-lts-zh-hans.gram`, ~366 MB, CC-BY-4.0).
///
/// Downloads stream directly to disk via `OctagramModelManager` (zero 366 MB heap buffering)
/// with live progress and Swift `Task` cancellation, install atomically, mirror to App Group,
/// update RIME `*.custom.yaml` patches non-destructively, and trigger RIME redeploy.
@MainActor
public final class SmartInputOctagramModelViewController: UITableViewController {
  private enum Section: Int, CaseIterable {
    case status
    case actions
  }

  private let manager: OctagramModelManager
  private let rimeViewModel: RimeViewModel
  private let settingsStore: SmartInputSettingsStore
  private let taskBox = OctagramDownloadTaskBox()
  private var isDownloading = false
  private var downloadFraction: Float = 0
  private var downloadStatusText: String = ""

  private let progressView: UIProgressView = {
    let pv = UIProgressView(progressViewStyle: .default)
    pv.translatesAutoresizingMaskIntoConstraints = false
    return pv
  }()

  private let progressDetailLabel: UILabel = {
    let lbl = UILabel()
    lbl.translatesAutoresizingMaskIntoConstraints = false
    lbl.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    lbl.textColor = .secondaryLabel
    return lbl
  }()

  public init(
    manager: OctagramModelManager = OctagramModelManager(),
    rimeViewModel: RimeViewModel,
    settingsStore: SmartInputSettingsStore = .shared
  ) {
    self.manager = manager
    self.rimeViewModel = rimeViewModel
    self.settingsStore = settingsStore
    super.init(style: .insetGrouped)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    taskBox.cancel()
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "整句语法模型 (.gram)"
  }

  public override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    if isMovingFromParent {
      taskBox.cancel()
    }
  }

  // MARK: - UITableViewDataSource

  public override func numberOfSections(in tableView: UITableView) -> Int {
    Section.allCases.count
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    guard let sec = Section(rawValue: section) else { return 0 }
    switch sec {
    case .status:
      return isDownloading ? 2 : 1
    case .actions:
      return isInstalled ? 3 : 2
    }
  }

  public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    guard let sec = Section(rawValue: section) else { return nil }
    switch sec {
    case .status: return "模型状态"
    case .actions: return "操作"
    }
  }

  public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    guard let sec = Section(rawValue: section) else { return nil }
    switch sec {
    case .status:
      return "模型来源：amzxyz/RIME-LMDG (wanxiang-lts-zh-hans.gram，CC-BY-4.0，约 366 MB)。librime-octagram 使用只读 mmap 加载，不占用键盘扩展脏内存；未下载时输入法亦可正常运行。"
    case .actions:
      return "下载完成后会自动写入 Rime/*.custom.yaml 语法补丁并重新部署，以启用打字中补全与整句预测。"
    }
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    guard let sec = Section(rawValue: indexPath.section) else { return UITableViewCell() }

    switch sec {
    case .status:
      if indexPath.row == 0 {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        switch currentStatus {
        case .installed(_, let bytes):
          let mb = Double(bytes) / (1024.0 * 1024.0)
          cell.textLabel?.text = "已安装 wanxiang-lts-zh-hans.gram"
          cell.detailTextLabel?.text = String(format: "大小：%.1f MB · 已通过 Rime::Grammar 头校验", mb)
          cell.imageView?.image = UIImage(systemName: "checkmark.circle.fill")
          cell.imageView?.tintColor = .systemGreen
        case .corrupted(_, let reason):
          cell.textLabel?.text = "模型文件异常（需重新下载）"
          cell.detailTextLabel?.text = reason
          cell.imageView?.image = UIImage(systemName: "exclamationmark.triangle.fill")
          cell.imageView?.tintColor = .systemOrange
        case .notInstalled:
          cell.textLabel?.text = "尚未下载语法模型"
          cell.detailTextLabel?.text = "可选下载（约 366 MB），下载后显著提升长句与九宫格整句准确率"
          cell.imageView?.image = UIImage(systemName: "arrow.down.circle")
          cell.imageView?.tintColor = .secondaryLabel
        }
        cell.detailTextLabel?.numberOfLines = 0
        cell.detailTextLabel?.textColor = .secondaryLabel
        return cell
      } else {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        if progressView.superview !== cell.contentView {
          progressView.removeFromSuperview()
          progressDetailLabel.removeFromSuperview()
          cell.contentView.addSubview(progressView)
          cell.contentView.addSubview(progressDetailLabel)
          NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            progressView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
            progressView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            progressDetailLabel.topAnchor.constraint(equalTo: progressView.bottomAnchor, constant: 8),
            progressDetailLabel.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
            progressDetailLabel.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            progressDetailLabel.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
          ])
        }
        progressView.progress = downloadFraction
        progressDetailLabel.text = downloadStatusText.isEmpty ? "正在连接 GitHub Releases…" : downloadStatusText
        return cell
      }

    case .actions:
      if indexPath.row == 0 {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        if isDownloading {
          cell.textLabel?.text = "取消下载"
          cell.textLabel?.textColor = .systemRed
        } else {
          cell.textLabel?.text = isInstalled ? "重新下载并校验 (.gram)" : "下载整句语法模型 (~366 MB)"
          cell.textLabel?.textColor = .systemBlue
        }
        cell.textLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        return cell
      } else if indexPath.row == 1 {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = "应用语法补丁并重新部署 RIME"
        cell.textLabel?.textColor = .systemBlue
        return cell
      } else {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = "删除语法模型（释放约 366 MB 空间）"
        cell.textLabel?.textColor = .systemRed
        return cell
      }
    }
  }

  public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard Section(rawValue: indexPath.section) == .actions else { return }

    switch indexPath.row {
    case 0:
      if isDownloading {
        taskBox.cancel()
      } else {
        startDownloadFlow()
      }
    case 1:
      applyPatchAndRedeploy()
    case 2:
      confirmDeleteModel()
    default:
      break
    }
  }

  // MARK: - Helpers

  private var currentStatus: OctagramModelStatus {
    manager.status(in: FileManager.sandboxUserDataDirectory)
  }

  private var isInstalled: Bool {
    currentStatus.isInstalled
  }

  private func startDownloadFlow() {
    guard !isDownloading else { return }
    isDownloading = true
    downloadFraction = 0
    downloadStatusText = "正在连接 GitHub Releases…"
    tableView.reloadData()

    let rimeDir = FileManager.sandboxUserDataDirectory
    let task = Task { [weak self] in
      guard let self = self else { return }
      do {
        let installedURL = try await self.manager.download(into: rimeDir) { [weak self] progress in
          Task { @MainActor [weak self] in
            guard let self = self, self.isDownloading else { return }
            self.downloadFraction = Float(progress.fractionCompleted)
            let writtenMB = Double(progress.bytesWritten) / (1024.0 * 1024.0)
            if progress.totalBytesExpected > 0 {
              let totalMB = Double(progress.totalBytesExpected) / (1024.0 * 1024.0)
              let pct = Int((progress.fractionCompleted * 100.0).rounded())
              self.downloadStatusText = String(format: "已下载 %.1f / %.1f MB (%d%%)", writtenMB, totalMB, pct)
            } else {
              self.downloadStatusText = String(format: "已下载 %.1f MB…", writtenMB)
            }
            self.progressView.setProgress(self.downloadFraction, animated: true)
            self.progressDetailLabel.text = self.downloadStatusText
          }
        }

        // Mirror to App Group Rime directory as well so keyboard extension has immediate access
        let appGroupDest = self.manager.modelFileURL(in: FileManager.appGroupUserDataDirectoryURL)
        try? FileManager.default.createDirectory(
          at: FileManager.appGroupUserDataDirectoryURL,
          withIntermediateDirectories: true
        )
        if installedURL.standardizedFileURL != appGroupDest.standardizedFileURL {
          try? FileManager.default.removeItem(at: appGroupDest)
          try? FileManager.default.copyItem(at: installedURL, to: appGroupDest)
        }

        _ = self.settingsStore.update { $0.enableSentenceGrammarPrediction = true }
        try? self.manager.applyPatchToSchemas(
          in: rimeDir,
          schemaIDs: ["t9", "wanxiang", "wanxiang_t9", "wanxiang_t9i"],
          enabled: true
        )

        self.isDownloading = false
        self.taskBox.setTask(nil)
        self.tableView.reloadData()

        await self.rimeViewModel.rimeDeploy()
      } catch {
        self.isDownloading = false
        self.taskBox.setTask(nil)
        self.tableView.reloadData()
        if case OctagramModelError.downloadCancelled = error {
          ProgressHUD.banner("已取消下载", "未保留不完整模型文件。", delay: 2)
        } else {
          Logger.statistics.error("Octagram download error: \(error.localizedDescription)")
          let alert = UIAlertController(
            title: "模型下载失败",
            message: error.localizedDescription,
            preferredStyle: .alert
          )
          alert.addAction(UIAlertAction(title: "好", style: .default))
          self.present(alert, animated: true)
        }
      }
    }
    taskBox.setTask(task)
  }

  private func applyPatchAndRedeploy() {
    let rimeDir = FileManager.sandboxUserDataDirectory
    let effectiveEnabled = settingsStore.load().enableSentenceGrammarPrediction && manager.isInstalled(in: rimeDir)
    do {
      try manager.applyPatchToSchemas(
        in: rimeDir,
        schemaIDs: ["t9", "wanxiang", "wanxiang_t9", "wanxiang_t9i"],
        enabled: effectiveEnabled
      )
      Task {
        await rimeViewModel.rimeDeploy()
        self.tableView.reloadData()
      }
    } catch {
      let alert = UIAlertController(
        title: "应用补丁失败",
        message: error.localizedDescription,
        preferredStyle: .alert
      )
      alert.addAction(UIAlertAction(title: "好", style: .default))
      present(alert, animated: true)
    }
  }

  private func confirmDeleteModel() {
    let alert = UIAlertController(
      title: "删除整句语法模型",
      message: "将从本机与 App Group 共享目录移除 wanxiang-lts-zh-hans.gram，并关闭语法补丁。",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
      guard let self = self else { return }
      try? self.manager.deleteModel(in: FileManager.sandboxUserDataDirectory)
      try? self.manager.deleteModel(in: FileManager.appGroupUserDataDirectoryURL)
      try? self.manager.applyPatchToSchemas(
        in: FileManager.sandboxUserDataDirectory,
        schemaIDs: ["t9", "wanxiang", "wanxiang_t9", "wanxiang_t9i"],
        enabled: false
      )
      _ = self.settingsStore.update { $0.enableSentenceGrammarPrediction = false }
      self.tableView.reloadData()
      Task {
        await self.rimeViewModel.rimeDeploy()
      }
    })
    present(alert, animated: true)
  }
}

private final class OctagramDownloadTaskBox: @unchecked Sendable {
  private let lock = NSLock()
  private var task: Task<Void, Never>?

  func setTask(_ task: Task<Void, Never>?) {
    lock.lock()
    self.task = task
    lock.unlock()
  }

  func cancel() {
    lock.lock()
    let current = task
    task = nil
    lock.unlock()
    current?.cancel()
  }
}
