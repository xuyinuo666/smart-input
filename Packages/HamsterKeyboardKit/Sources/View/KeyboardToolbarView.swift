//
//  KeyboardToolbarView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import HamsterPanelsCore
import HamsterPredictionCore
import HamsterUIKit
import UIKit

/**
 键盘工具栏

 用于显示：
 1. 候选文字，包含横向部分文字显示及下拉显示全部文字
 2. 常用功能视图
 */
class KeyboardToolbarView: NibLessView {
  private let appearance: KeyboardAppearance
  private let actionHandler: KeyboardActionHandler
  private let keyboardContext: KeyboardContext
  private var rimeContext: RimeContext
  private weak var smartInputCoordinator: SmartInputKeyboardCoordinator?
  private var style: CandidateBarStyle
  private var userInterfaceStyle: UIUserInterfaceStyle
  private var oldBounds: CGRect = .zero
  private var subscriptions = Set<AnyCancellable>()

  /// 常用功能项: 仓输入法App
  lazy var iconButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(UIImage(systemName: "r.circle"), for: .normal)
    button.setPreferredSymbolConfiguration(.init(font: .systemFont(ofSize: 18), scale: .default), forImageIn: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(openHamsterAppTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(openHamsterAppTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)

    return button
  }()

  /// 解散键盘 Button
  lazy var dismissKeyboardButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(UIImage(systemName: "chevron.down.circle"), for: .normal)
    button.setPreferredSymbolConfiguration(.init(font: .systemFont(ofSize: 18), scale: .default), forImageIn: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(dismissKeyboardTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(dismissKeyboardTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  // TODO: 常用功能栏
  lazy var commonFunctionBar: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  // 增强工具栏快速按钮条（剪贴板、常用语、表情、颜文字、皮肤、高度）
  private lazy var enhancedToolbarStack: UIStackView = {
    let stack = UIStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.distribution = .fillEqually
    stack.spacing = 12
    return stack
  }()

  /// 上屏后离线联想词条（仅在非组字状态且有联想结果时显示）
  private lazy var predictionStripView: SmartInputPredictionStripView = {
    let strip = SmartInputPredictionStripView(frame: .zero)
    strip.translatesAutoresizingMaskIntoConstraints = false
    strip.onSelectPrediction = { [weak self] candidate in
      self?.smartInputCoordinator?.handleSelectPrediction(candidate)
    }
    strip.onDismiss = { [weak self] in
      self?.smartInputCoordinator?.clearPredictions()
    }
    return strip
  }()

  /// 候选文字视图
  lazy var candidateBarView: CandidateBarView = {
    let view = CandidateBarView(
      style: style,
      actionHandler: actionHandler,
      keyboardContext: keyboardContext,
      rimeContext: rimeContext
    )
    return view
  }()

  init(
    appearance: KeyboardAppearance,
    actionHandler: KeyboardActionHandler,
    keyboardContext: KeyboardContext,
    rimeContext: RimeContext,
    smartInputCoordinator: SmartInputKeyboardCoordinator? = nil
  ) {
    self.appearance = appearance
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    self.smartInputCoordinator = smartInputCoordinator
    // KeyboardToolbarView 为 candidateBarStyle 样式根节点, 这里生成一次，减少计算次数
    self.style = appearance.candidateBarStyle
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    isOpaque = false
    backgroundColor = .clear
    commonFunctionBar.isOpaque = false
    commonFunctionBar.backgroundColor = .clear

    setupSubview()

    combine()
  }

  func setupSubview() {
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    let latestStyle = appearance.candidateBarStyle
    if userInterfaceStyle != keyboardContext.colorScheme || latestStyle != self.style {
      userInterfaceStyle = keyboardContext.colorScheme
      setupAppearance()
      candidateBarView.setStyle(self.style)
    }
  }

  override func constructViewHierarchy() {
    addSubview(commonFunctionBar)
    if keyboardContext.displayAppIconButton {
      commonFunctionBar.addSubview(iconButton)
    }
    if smartInputCoordinator != nil {
      commonFunctionBar.addSubview(enhancedToolbarStack)
    }
    if keyboardContext.displayKeyboardDismissButton {
      commonFunctionBar.addSubview(dismissKeyboardButton)
    }
    if smartInputCoordinator != nil {
      addSubview(predictionStripView)
    }
  }

  override func activateViewConstraints() {
    var constraints: [NSLayoutConstraint] = [
      commonFunctionBar.topAnchor.constraint(equalTo: topAnchor),
      commonFunctionBar.bottomAnchor.constraint(equalTo: bottomAnchor),
      commonFunctionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
      commonFunctionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
    ]

    if keyboardContext.displayAppIconButton {
      constraints.append(contentsOf: [
        iconButton.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor),
        iconButton.heightAnchor.constraint(equalTo: iconButton.widthAnchor),
        iconButton.topAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.topAnchor),
        commonFunctionBar.bottomAnchor.constraint(greaterThanOrEqualTo: iconButton.bottomAnchor),
        iconButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      ])
    }

    if keyboardContext.displayKeyboardDismissButton {
      constraints.append(contentsOf: [
        dismissKeyboardButton.heightAnchor.constraint(equalTo: dismissKeyboardButton.widthAnchor),
        dismissKeyboardButton.trailingAnchor.constraint(equalTo: commonFunctionBar.trailingAnchor),
        dismissKeyboardButton.topAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.topAnchor),
        commonFunctionBar.bottomAnchor.constraint(greaterThanOrEqualTo: dismissKeyboardButton.bottomAnchor),
        dismissKeyboardButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      ])
    }

    if smartInputCoordinator != nil {
      let leadingAnchorRef = keyboardContext.displayAppIconButton
        ? iconButton.trailingAnchor
        : commonFunctionBar.leadingAnchor
      let trailingAnchorRef = keyboardContext.displayKeyboardDismissButton
        ? dismissKeyboardButton.leadingAnchor
        : commonFunctionBar.trailingAnchor
      constraints.append(contentsOf: [
        enhancedToolbarStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchorRef, constant: 8),
        enhancedToolbarStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchorRef, constant: -8),
        enhancedToolbarStack.topAnchor.constraint(greaterThanOrEqualTo: commonFunctionBar.topAnchor, constant: 4),
        enhancedToolbarStack.bottomAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.bottomAnchor, constant: -4),
        enhancedToolbarStack.centerXAnchor.constraint(equalTo: commonFunctionBar.centerXAnchor),
        enhancedToolbarStack.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),

        predictionStripView.topAnchor.constraint(equalTo: topAnchor),
        predictionStripView.bottomAnchor.constraint(equalTo: bottomAnchor),
        predictionStripView.leadingAnchor.constraint(equalTo: leadingAnchor),
        predictionStripView.trailingAnchor.constraint(equalTo: trailingAnchor),
      ])
    }

    NSLayoutConstraint.activate(constraints)
  }

  override func setupAppearance() {
    self.style = appearance.candidateBarStyle
    if keyboardContext.displayAppIconButton {
      iconButton.tintColor = style.toolbarButtonFrontColor
    }
    if keyboardContext.displayKeyboardDismissButton {
      dismissKeyboardButton.tintColor = style.toolbarButtonFrontColor
    }
    rebuildEnhancedToolbarButtons()
    predictionStripView.applyStyle(
      textColor: style.candidateTextColor,
      backgroundColor: style.toolbarButtonBackgroundColor.withAlphaComponent(0.25)
    )
  }

  private func rebuildEnhancedToolbarButtons() {
    guard let coordinator = smartInputCoordinator else { return }
    for sub in enhancedToolbarStack.arrangedSubviews {
      enhancedToolbarStack.removeArrangedSubview(sub)
      sub.removeFromSuperview()
    }
    let actions = coordinator.settings.enhancedToolbarItems.filter { $0 != .dismiss }.prefix(6)
    let symCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular, scale: .medium)
    for action in actions {
      let btn = UIButton(type: .system)
      var cfg = UIButton.Configuration.plain()
      cfg.image = UIImage(systemName: action.systemImageName)
      cfg.preferredSymbolConfigurationForImage = symCfg
      cfg.baseForegroundColor = style.toolbarButtonFrontColor
      cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
      btn.configuration = cfg
      btn.accessibilityLabel = action.displayName
      btn.widthAnchor.constraint(equalToConstant: 36).isActive = true
      btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
      btn.addAction(UIAction { [weak self] _ in
        self?.smartInputCoordinator?.handleEnhancedToolbarAction(action)
      }, for: .touchUpInside)
      enhancedToolbarStack.addArrangedSubview(btn)
    }
  }

  func combine() {
    smartInputCoordinator?.onOriginalModePredictionsChanged = { [weak self] predictions in
      guard let self = self else { return }
      let showPred = self.rimeContext.userInputKey.isEmpty && !predictions.isEmpty
      self.predictionStripView.updatePredictions(showPred ? predictions : [])
      if self.rimeContext.userInputKey.isEmpty {
        self.commonFunctionBar.isHidden = showPred
      }
    }

    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in
        guard let self = self else { return }
        let isEmpty = $0.isEmpty
        if !isEmpty {
          self.predictionStripView.updatePredictions([])
        }
        self.commonFunctionBar.isHidden = !isEmpty || !self.predictionStripView.isHidden
        self.candidateBarView.isHidden = isEmpty

        if self.candidateBarView.superview == nil {
          candidateBarView.setStyle(self.style)
          addSubview(candidateBarView)
          candidateBarView.fillSuperview()
        }

        // 检测是否启用内嵌编码
        guard !keyboardContext.enableEmbeddedInputMode else { return }
        if self.keyboardContext.keyboardType.isChineseNineGrid {
          let t9Text = self.rimeContext.t9UserInputKey
          candidateBarView.phoneticLabel.text = t9Text.isEmpty ? $0 : t9Text
        } else {
          candidateBarView.phoneticLabel.text = $0
        }
      }
      .store(in: &subscriptions)
  }

  @objc func dismissKeyboardTouchDownAction() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func dismissKeyboardTouchUpAction() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    actionHandler.handle(.release, on: .dismissKeyboard)
  }

  @objc func openHamsterAppTouchDownAction() {
    iconButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func openHamsterAppTouchUpAction() {
    iconButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
    actionHandler.handle(.release, on: .url(URL(string: "hamster://dev.fuxiao.app.hamster/main"), id: "openHamster"))
  }

  @objc func touchCancel() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    iconButton.backgroundColor = style.toolbarButtonBackgroundColor
  }
}
