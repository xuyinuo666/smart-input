import Foundation
import HamsterPanelsCore
import HamsterPredictionCore
import UIKit

/// Manages learned context habits (`user_predictions`) and whole-word lexicon entries (`user_lexicon`)
/// stored in the shared `user_predict.sqlite` database.
@MainActor
public final class SmartInputUserHabitsViewController: UITableViewController, UISearchResultsUpdating {
  private enum Segment: Int, CaseIterable {
    case habits = 0
    case lexicon = 1
  }

  private static let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter
  }()

  public var onRequestImportExport: ((UIViewController) -> Void)?

  private let store: UserHabitStore?
  private let settingsStore: SmartInputSettingsStore
  private var activeSegment: Segment = .habits
  private var habits: [UserHabitRecord] = []
  private var lexicon: [UserLexiconRecord] = []
  private var currentQuery: String?

  private let searchController = UISearchController(searchResultsController: nil)
  private let segmentedControl = UISegmentedControl(items: [
    "上下文习惯 (aaa → bbb)",
    "自学习词条 (aaabbbb)",
  ])

  public init(
    store: UserHabitStore? = try? UserHabitStore(
      databaseURL: AppGroupResolver.shared.databaseURL(filename: UserHabitStore.defaultFilename)
    ),
    settingsStore: SmartInputSettingsStore = .shared
  ) {
    self.store = store
    self.settingsStore = settingsStore
    super.init(style: .insetGrouped)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    title = "个人习惯词库"

    searchController.searchResultsUpdater = self
    searchController.obscuresBackgroundDuringPresentation = false
    searchController.hidesNavigationBarDuringPresentation = false
    searchController.searchBar.placeholder = "搜索上下文、联想词或自学习词条"
    navigationItem.searchController = searchController
    navigationItem.hidesSearchBarWhenScrolling = false
    definesPresentationContext = true

    setupHeaderSegmentedControl()
    setupNavigationItems()
    reloadData()
  }

  public override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    reloadData()
  }

  // MARK: - Public Reload

  public func reloadData() {
    let query = currentQuery
    switch activeSegment {
    case .habits:
      habits = (try? store?.fetchHabits(searchQuery: query, limit: 1_000)) ?? []
    case .lexicon:
      lexicon = (try? store?.fetchLexicon(searchQuery: query, limit: 1_000)) ?? []
    }
    tableView.reloadData()
  }

  // MARK: - UISearchResultsUpdating

  public func updateSearchResults(for searchController: UISearchController) {
    currentQuery = searchController.searchBar.text
    reloadData()
  }

  // MARK: - UITableViewDataSource & UITableViewDelegate

  public override func numberOfSections(in tableView: UITableView) -> Int {
    1
  }

  public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    switch activeSegment {
    case .habits:
      return max(1, habits.count)
    case .lexicon:
      return max(1, lexicon.count)
    }
  }

  public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    let threshold = max(2, settingsStore.load().wholeWordPromotionThreshold)
    switch activeSegment {
    case .habits:
      return "记录中英混输与上屏习惯（如 aaa → bbb）。左滑可遗忘单条记录，长按键盘联想候选词也可直接遗忘。"
    case .lexicon:
      return "自学习词条达到阈值（\(threshold) 次）后，输入前缀（如 aaa）将优先提示补全后缀（如 bbbb）。"
    }
  }

  public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    switch activeSegment {
    case .habits:
      if habits.isEmpty {
        return makeEmptyCell(text: "暂无上下文习惯记录，点击右上角 + 添加")
      }
      let item = habits[indexPath.row]
      let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
      cell.selectionStyle = .none
      cell.textLabel?.text = "\(item.context) → \(item.candidate)"
      cell.textLabel?.font = .systemFont(ofSize: 16, weight: .medium)
      let timeText = Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.lastUsed)))
      cell.detailTextLabel?.text = "频次 \(item.freq) · \(timeText)"
      cell.detailTextLabel?.textColor = .secondaryLabel
      return cell

    case .lexicon:
      if lexicon.isEmpty {
        return makeEmptyCell(text: "暂无自学习词条，点击右上角 + 添加")
      }
      let item = lexicon[indexPath.row]
      let threshold = max(2, settingsStore.load().wholeWordPromotionThreshold)
      let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
      cell.selectionStyle = .none
      cell.textLabel?.text = item.term
      cell.textLabel?.font = .systemFont(ofSize: 16, weight: .medium)
      let status = item.freq >= threshold ? "高优切分" : "待提升(\(item.freq)/\(threshold))"
      let timeText = Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.lastUsed)))
      cell.detailTextLabel?.text = "频次 \(item.freq) · \(status) · \(timeText)"
      cell.detailTextLabel?.textColor = item.freq >= threshold ? .systemBlue : .secondaryLabel
      return cell
    }
  }

  public override func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    switch activeSegment {
    case .habits:
      guard habits.indices.contains(indexPath.row) else { return nil }
      let item = habits[indexPath.row]
      let deleteAction = UIContextualAction(style: .destructive, title: "遗忘") { [weak self] _, _, done in
        try? self?.store?.deleteHabit(context: item.context, candidate: item.candidate)
        self?.reloadData()
        done(true)
      }
      return UISwipeActionsConfiguration(actions: [deleteAction])

    case .lexicon:
      guard lexicon.indices.contains(indexPath.row) else { return nil }
      let item = lexicon[indexPath.row]
      let deleteAction = UIContextualAction(style: .destructive, title: "遗忘") { [weak self] _, _, done in
        try? self?.store?.deleteLexicon(term: item.term)
        self?.reloadData()
        done(true)
      }
      return UISwipeActionsConfiguration(actions: [deleteAction])
    }
  }

  // MARK: - Private Setup & Actions

  private func setupHeaderSegmentedControl() {
    let container = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 52))
    container.autoresizingMask = [.flexibleWidth]
    segmentedControl.translatesAutoresizingMaskIntoConstraints = false
    segmentedControl.selectedSegmentIndex = 0
    segmentedControl.addTarget(self, action: #selector(handleSegmentChanged), for: .valueChanged)
    container.addSubview(segmentedControl)
    NSLayoutConstraint.activate([
      segmentedControl.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
      segmentedControl.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
      segmentedControl.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
      segmentedControl.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
    ])
    tableView.tableHeaderView = container
  }

  private func setupNavigationItems() {
    let addButton = UIBarButtonItem(
      barButtonSystemItem: .add,
      target: self,
      action: #selector(handleAddTap)
    )
    let menu = UIMenu(children: [
      UIAction(
        title: "导入 / 导出",
        image: UIImage(systemName: "arrow.up.arrow.down.circle")
      ) { [weak self] _ in
        guard let self else { return }
        self.onRequestImportExport?(self)
      },
      UIAction(
        title: "清空全部习惯词库",
        image: UIImage(systemName: "trash"),
        attributes: .destructive
      ) { [weak self] _ in
        self?.confirmClearAll()
      },
    ])
    let moreButton = UIBarButtonItem(
      image: UIImage(systemName: "ellipsis.circle"),
      menu: menu
    )
    navigationItem.rightBarButtonItems = [addButton, moreButton]
  }

  private func makeEmptyCell(text: String) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.textLabel?.text = text
    cell.textLabel?.textColor = .secondaryLabel
    cell.textLabel?.numberOfLines = 0
    cell.selectionStyle = .none
    return cell
  }

  @objc private func handleSegmentChanged() {
    activeSegment = Segment(rawValue: segmentedControl.selectedSegmentIndex) ?? .habits
    reloadData()
  }

  @objc private func handleAddTap() {
    let targetFreq = max(4, settingsStore.load().wholeWordPromotionThreshold)
    switch activeSegment {
    case .habits:
      let alert = UIAlertController(
        title: "添加上下文习惯",
        message: "设置输入上文后优先联想的候选词（初始频次 \(targetFreq)）。",
        preferredStyle: .alert
      )
      alert.addTextField { tf in
        tf.placeholder = "上文（如：aaa 或 我想）"
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
      }
      alert.addTextField { tf in
        tf.placeholder = "联想词（如：bbb 或 喝奶茶）"
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
      }
      alert.addAction(UIAlertAction(title: "取消", style: .cancel))
      alert.addAction(UIAlertAction(title: "添加", style: .default) { [weak self] _ in
        guard let self else { return }
        let ctx = alert.textFields?[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cand = alert.textFields?[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ctx.isEmpty, !cand.isEmpty else { return }
        try? self.store?.upsertHabit(context: ctx, candidate: cand, freq: targetFreq, merge: true)
        self.reloadData()
      })
      present(alert, animated: true)

    case .lexicon:
      let alert = UIAlertController(
        title: "添加自学习词条",
        message: "添加整词后（频次 \(targetFreq)），输入前缀即可触发后缀补全联想。",
        preferredStyle: .alert
      )
      alert.addTextField { tf in
        tf.placeholder = "整词（至少 3 个字符，如：aaabbbb）"
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
      }
      alert.addAction(UIAlertAction(title: "取消", style: .cancel))
      alert.addAction(UIAlertAction(title: "添加", style: .default) { [weak self] _ in
        guard let self else { return }
        let term = alert.textFields?[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard term.count >= 3 else {
          self.presentSimpleAlert(title: "词条过短", message: "自学习词条至少需要 3 个字符。")
          return
        }
        try? self.store?.upsertLexicon(term: term, freq: targetFreq, merge: true)
        self.reloadData()
      })
      present(alert, animated: true)
    }
  }

  private func confirmClearAll() {
    let alert = UIAlertController(
      title: "清空全部习惯词库",
      message: "将删除所有已学习的上下文习惯和自学习词条，且不可恢复。",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
      try? self?.store?.clearAll()
      self?.reloadData()
    })
    present(alert, animated: true)
  }

  private func presentSimpleAlert(title: String, message: String) {
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "好", style: .default))
    present(alert, animated: true)
  }
}
