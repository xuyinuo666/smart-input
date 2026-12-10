import HamsterPredictionCore
import UIKit

/// Lightweight horizontal post-commit prediction strip mounted over original Hamster's
/// `KeyboardToolbarView` when `enableCSkinEngine == false` and `enableNextWordPrediction == true`.
/// Hidden whenever empty or while RIME is composing.
@MainActor
final class SmartInputPredictionStripView: UIView {
  var onSelectPrediction: ((PredictionCandidate) -> Void)?
  var onDismiss: (() -> Void)?

  private var predictions: [PredictionCandidate] = []
  private var textColor: UIColor = .label
  private var chipBackgroundColor: UIColor = .secondarySystemFill

  private let scrollView: UIScrollView = {
    let sv = UIScrollView()
    sv.translatesAutoresizingMaskIntoConstraints = false
    sv.showsHorizontalScrollIndicator = false
    sv.alwaysBounceHorizontal = true
    sv.backgroundColor = .clear
    return sv
  }()

  private let stackView: UIStackView = {
    let stack = UIStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 6
    return stack
  }()

  private let closeButton: UIButton = {
    let btn = UIButton(type: .system)
    btn.translatesAutoresizingMaskIntoConstraints = false
    let cfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    btn.setImage(UIImage(systemName: "xmark", withConfiguration: cfg), for: .normal)
    btn.accessibilityLabel = "关闭联想"
    return btn
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    setupViews()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupViews() {
    backgroundColor = .clear
    isHidden = true

    addSubview(scrollView)
    scrollView.addSubview(stackView)
    addSubview(closeButton)

    closeButton.addTarget(self, action: #selector(handleDismissTap), for: .touchUpInside)

    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      scrollView.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),

      stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

      closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      closeButton.widthAnchor.constraint(equalToConstant: 28),
      closeButton.heightAnchor.constraint(equalToConstant: 28),
    ])
  }

  func applyStyle(textColor: UIColor, backgroundColor: UIColor) {
    self.textColor = textColor
    self.chipBackgroundColor = backgroundColor
    closeButton.tintColor = textColor.withAlphaComponent(0.7)
    rebuildChips()
  }

  func updatePredictions(_ items: [PredictionCandidate]) {
    predictions = items
    isHidden = items.isEmpty
    rebuildChips()
    scrollView.setContentOffset(.zero, animated: false)
  }

  private func rebuildChips() {
    for view in stackView.arrangedSubviews {
      stackView.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    for (index, item) in predictions.enumerated() {
      let btn = UIButton(type: .system)
      btn.tag = index
      var cfg = UIButton.Configuration.filled()
      cfg.baseBackgroundColor = chipBackgroundColor
      cfg.baseForegroundColor = textColor
      cfg.cornerStyle = .medium
      cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
      var attr = AttributedString(item.text)
      attr.font = .systemFont(ofSize: 16, weight: .regular)
      cfg.attributedTitle = attr
      btn.configuration = cfg
      btn.addTarget(self, action: #selector(handleChipTap(_:)), for: .touchUpInside)
      stackView.addArrangedSubview(btn)
    }
  }

  @objc private func handleChipTap(_ sender: UIButton) {
    guard predictions.indices.contains(sender.tag) else { return }
    onSelectPrediction?(predictions[sender.tag])
  }

  @objc private func handleDismissTap() {
    updatePredictions([])
    onDismiss?()
  }
}
