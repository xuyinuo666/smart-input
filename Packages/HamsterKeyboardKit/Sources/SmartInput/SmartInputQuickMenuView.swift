import HamsterKit
import HamsterPanelsCore
import HamsterPanelsUI
import UIKit

/// Lightweight keyboard-embedded menu overlay triggered by `#keyboardMenu` or `#方案切换`.
/// The schema switcher also exposes tools when the idle toolbar is empty.
@MainActor
final class SmartInputQuickMenuView: UIView {
  enum Mode {
    case menu
    case schemaSwitcher
  }

  var onSelectToolbarAction: ((EnhancedToolbarAction) -> Void)?
  var onSelectSchema: ((RimeSchema) -> Void)?
  var onDismiss: (() -> Void)?

  var geometrySummary: String? {
    didSet {
      geometryLabel.text = geometrySummary
      geometryLabel.isHidden = geometrySummary == nil
    }
  }
  private let geometryLabel = UILabel()
  private var mode: Mode
  private let theme: PanelTheme
  private let toolbarItems: [EnhancedToolbarAction]
  private let schemas: [RimeSchema]
  private let currentSchemaId: String?
  private var isPredictionEnabled: Bool

  private let headerBar = UIView()
  private let backButton = UIButton(type: .system)
  private let titleLabel = UILabel()
  private let scrollView = UIScrollView()
  private let contentStack = UIStackView()

  init(
    mode: Mode,
    theme: PanelTheme,
    toolbarItems: [EnhancedToolbarAction],
    schemas: [RimeSchema],
    currentSchemaId: String?,
    isPredictionEnabled: Bool
  ) {
    self.mode = mode
    self.theme = theme
    self.toolbarItems = toolbarItems.filter { $0 != .keyboardHeight }
    self.schemas = schemas
    self.currentSchemaId = currentSchemaId
    self.isPredictionEnabled = isPredictionEnabled
    super.init(frame: .zero)
    setupViews()
    rebuildContent()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupViews() {
    backgroundColor = theme.panelBackgroundColor

    headerBar.translatesAutoresizingMaskIntoConstraints = false
    headerBar.backgroundColor = theme.barBackgroundColor
    addSubview(headerBar)

    let backCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    backButton.translatesAutoresizingMaskIntoConstraints = false
    backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: backCfg), for: .normal)
    backButton.setTitle(" 返回", for: .normal)
    backButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
    backButton.tintColor = theme.accentColor
    backButton.addTarget(self, action: #selector(handleDismiss), for: .touchUpInside)
    headerBar.addSubview(backButton)

    if case .schemaSwitcher = mode {
      let tools = UIButton(type: .system)
      tools.translatesAutoresizingMaskIntoConstraints = false
      tools.setTitle("工具", for: .normal)
      tools.accessibilityIdentifier = "smartinput.schema.tools"
      tools.tintColor = theme.accentColor
      tools.addAction(UIAction { [weak self] _ in
        self?.onSelectToolbarAction?(.menu)
      }, for: .touchUpInside)
      headerBar.addSubview(tools)
      NSLayoutConstraint.activate([
        tools.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
        tools.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
        tools.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
        tools.heightAnchor.constraint(equalTo: headerBar.heightAnchor),
      ])
    }

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
    titleLabel.textColor = theme.primaryTextColor
    titleLabel.textAlignment = .center
    headerBar.addSubview(titleLabel)

    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.backgroundColor = .clear
    scrollView.showsVerticalScrollIndicator = false
    addSubview(scrollView)

    contentStack.translatesAutoresizingMaskIntoConstraints = false
    contentStack.axis = .vertical
    contentStack.spacing = 10
    scrollView.addSubview(contentStack)

    NSLayoutConstraint.activate([
      headerBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
      headerBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      headerBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      headerBar.heightAnchor.constraint(equalToConstant: 40),

      backButton.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
      backButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

      titleLabel.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
      titleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

      scrollView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),

      contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
      contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -10),
      contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 10),
      contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -10),
      contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -20),
    ])
  }

  private func rebuildContent() {
    for sub in contentStack.arrangedSubviews {
      contentStack.removeArrangedSubview(sub)
      sub.removeFromSuperview()
    }

    switch mode {
    case .menu:
      titleLabel.text = "SmartInput 工具"
      buildActionGrid()
      if !schemas.isEmpty {
        buildSchemaSection()
      }

    case .schemaSwitcher:
      titleLabel.text = "切换输入方案"
      geometryLabel.textColor = theme.secondaryTextColor
      geometryLabel.font = .systemFont(ofSize: 12)
      geometryLabel.adjustsFontSizeToFitWidth = true
      geometryLabel.isHidden = geometrySummary == nil
      contentStack.addArrangedSubview(geometryLabel)
      buildSchemaSection()
    }
  }

  private func buildActionGrid() {
    let items = toolbarItems.isEmpty ? EnhancedToolbarAction.defaultItems : toolbarItems
    let columns = 4
    var rowIndex = 0
    while rowIndex < items.count {
      let rowStack = UIStackView()
      rowStack.axis = .horizontal
      rowStack.distribution = .fillEqually
      rowStack.spacing = 8

      for col in 0 ..< columns {
        let idx = rowIndex + col
        if idx < items.count {
          let action = items[idx]
          rowStack.addArrangedSubview(makeActionTile(action))
        } else {
          let spacer = UIView()
          spacer.backgroundColor = .clear
          rowStack.addArrangedSubview(spacer)
        }
      }
      contentStack.addArrangedSubview(rowStack)
      rowIndex += columns
    }
  }

  private func makeActionTile(_ action: EnhancedToolbarAction) -> UIButton {
    let btn = UIButton(type: .system)
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = theme.cardBackgroundColor
    config.baseForegroundColor = theme.primaryTextColor
    config.cornerStyle = .medium
    config.imagePlacement = .top
    config.imagePadding = 4
    config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4)

    let symCfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    config.image = UIImage(systemName: action.systemImageName, withConfiguration: symCfg)

    var titleText = action.displayName
    if action == .predictionToggle {
      titleText = isPredictionEnabled ? "联想:开" : "联想:关"
      if isPredictionEnabled {
        config.baseForegroundColor = theme.accentColor
      }
    }
    var attr = AttributedString(titleText)
    attr.font = .systemFont(ofSize: 11.5, weight: .medium)
    config.attributedTitle = attr
    btn.configuration = config

    btn.addAction(UIAction { [weak self] _ in
      self?.onSelectToolbarAction?(action)
    }, for: .touchUpInside)
    return btn
  }

  private func buildSchemaSection() {
    let sectionLabel = UILabel()
    sectionLabel.text = schemas.isEmpty ? "暂无可切换方案（请在主 App 中勾选多个方案）" : "输入方案"
    sectionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    sectionLabel.textColor = theme.secondaryTextColor
    contentStack.addArrangedSubview(sectionLabel)

    let listStack = UIStackView()
    listStack.axis = .vertical
    listStack.spacing = 6

    for schema in schemas {
      let isActive = schema.schemaId == currentSchemaId
      let btn = UIButton(type: .system)
      var config = UIButton.Configuration.filled()
      config.baseBackgroundColor = isActive ? theme.accentColor.withAlphaComponent(0.18) : theme.cardBackgroundColor
      config.baseForegroundColor = isActive ? theme.accentColor : theme.primaryTextColor
      config.cornerStyle = .medium
      config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
      let prefix = isActive ? "✓ " : ""
      config.title = "\(prefix)\(schema.schemaName) (\(schema.schemaId))"
      btn.contentHorizontalAlignment = .leading
      btn.configuration = config
      btn.addAction(UIAction { [weak self] _ in
        self?.onSelectSchema?(schema)
      }, for: .touchUpInside)
      listStack.addArrangedSubview(btn)
    }

    contentStack.addArrangedSubview(listStack)
  }

  @objc private func handleDismiss() {
    onDismiss?()
  }
}
