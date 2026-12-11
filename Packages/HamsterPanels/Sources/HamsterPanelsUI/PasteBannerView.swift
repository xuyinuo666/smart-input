#if canImport(UIKit)
import HamsterPanelsCore
import UIKit

/// Sleek iOS 26 style floating glass pill shown above the keyboard when a new
/// clipboard entry or SMS verification code (OTP) arrives.
public final class PasteBannerView: UIView {
  /// Called when the user taps the banner to insert the OTP code or clipboard text directly.
  public var onInsertText: ((String) -> Void)?
  /// Called when the banner is dismissed manually or via auto-hide timer.
  public var onDismiss: (() -> Void)?

  public private(set) var currentPayload: PasteBannerPayload?

  private var autoHideTimer: Timer?

  private let shadowContainer: UIView = {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .clear
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOpacity = 0.14
    view.layer.shadowRadius = 8
    view.layer.shadowOffset = CGSize(width: 0, height: 2)
    return view
  }()

  private let blurView: UIVisualEffectView = {
    let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    view.translatesAutoresizingMaskIntoConstraints = false
    view.layer.cornerRadius = 18
    view.layer.masksToBounds = true
    view.layer.borderWidth = 0.5
    view.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
    return view
  }()

  private let contentButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.backgroundColor = .clear
    return button
  }()

  private let badgeContainer: UIView = {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.layer.cornerRadius = 9
    view.isUserInteractionEnabled = false
    return view
  }()

  private let badgeLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 11, weight: .semibold)
    label.textColor = .white
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    label.setContentHuggingPriority(.required, for: .horizontal)
    return label
  }()

  private let iconView: UIImageView = {
    let imageView = UIImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.contentMode = .scaleAspectFit
    imageView.tintColor = .systemBlue
    imageView.isUserInteractionEnabled = false
    return imageView
  }()

  private let textLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 14, weight: .medium)
    label.textColor = .label
    label.lineBreakMode = .byTruncatingTail
    label.numberOfLines = 1
    label.isUserInteractionEnabled = false
    return label
  }()

  private let dismissButton: UIButton = {
    let button = UIButton(type: .system)
    button.translatesAutoresizingMaskIntoConstraints = false
    let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
    button.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: config), for: .normal)
    button.tintColor = .tertiaryLabel
    button.accessibilityLabel = "关闭粘贴提示"
    return button
  }()

  private let rowStack: UIStackView = {
    let stack = UIStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 6
    stack.isUserInteractionEnabled = false
    return stack
  }()

  public override init(frame: CGRect) {
    super.init(frame: frame)
    setupViews()
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupViews()
  }

  deinit {
    autoHideTimer?.invalidate()
  }

  public override func removeFromSuperview() {
    invalidateAutoHideTimer()
    super.removeFromSuperview()
  }

  public override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: 38)
  }

  // MARK: - Public API

  /// Displays the floating pill for `payload` and schedules automatic dismissal after `autoHideAfter` seconds.
  public func show(payload: PasteBannerPayload, autoHideAfter: TimeInterval = 8.0) {
    invalidateAutoHideTimer()
    layer.removeAllAnimations()
    currentPayload = payload

    if payload.isOTP {
      badgeContainer.isHidden = false
      badgeContainer.backgroundColor = .systemBlue
      badgeLabel.text = payload.otpLabel ?? "验证码"
      iconView.isHidden = true
      textLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
      textLabel.text = payload.insertText
    } else if let sourceBadge = payload.sourceBadge, !sourceBadge.isEmpty {
      badgeContainer.isHidden = false
      badgeContainer.backgroundColor = .systemTeal
      badgeLabel.text = sourceBadge
      iconView.isHidden = true
      textLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
      textLabel.text = payload.displayText
    } else {
      badgeContainer.isHidden = true
      iconView.isHidden = false
      let iconConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
      iconView.image = UIImage(systemName: "doc.on.clipboard.fill", withConfiguration: iconConfig)
      textLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
      textLabel.text = payload.displayText
    }

    isHidden = false
    alpha = 0
    transform = CGAffineTransform(translationX: 0, y: 6)

    UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
      self.alpha = 1
      self.transform = .identity
    }

    if autoHideAfter > 0 {
      let timer = Timer(timeInterval: autoHideAfter, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.dismiss(animated: true)
        }
      }
      RunLoop.main.add(timer, forMode: .common)
      autoHideTimer = timer
    }
  }

  /// Hides the banner and cancels any pending auto-hide timer.
  public func dismiss(animated: Bool = true) {
    invalidateAutoHideTimer()
    guard !isHidden else { return }

    let finish: () -> Void = { [weak self] in
      guard let self else { return }
      self.isHidden = true
      self.alpha = 1
      self.transform = .identity
      self.currentPayload = nil
      self.onDismiss?()
    }

    if animated {
      UIView.animate(
        withDuration: 0.18,
        delay: 0,
        options: [.curveEaseIn],
        animations: {
          self.alpha = 0
          self.transform = CGAffineTransform(translationX: 0, y: 4)
        },
        completion: { finished in
          guard finished else { return }
          finish()
        }
      )
    } else {
      finish()
    }
  }

  // MARK: - Setup & Actions

  private func setupViews() {
    backgroundColor = .clear
    isHidden = true

    addSubview(shadowContainer)
    shadowContainer.addSubview(blurView)

    badgeContainer.addSubview(badgeLabel)
    rowStack.addArrangedSubview(badgeContainer)
    rowStack.addArrangedSubview(iconView)
    rowStack.addArrangedSubview(textLabel)

    blurView.contentView.addSubview(contentButton)
    blurView.contentView.addSubview(rowStack)
    blurView.contentView.addSubview(dismissButton)

    contentButton.addTarget(self, action: #selector(handleTapInsert), for: .touchUpInside)
    dismissButton.addTarget(self, action: #selector(handleTapDismiss), for: .touchUpInside)

    NSLayoutConstraint.activate([
      shadowContainer.topAnchor.constraint(equalTo: topAnchor, constant: 1),
      shadowContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
      shadowContainer.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
      shadowContainer.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
      shadowContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
      shadowContainer.heightAnchor.constraint(equalToConstant: 36),

      blurView.topAnchor.constraint(equalTo: shadowContainer.topAnchor),
      blurView.bottomAnchor.constraint(equalTo: shadowContainer.bottomAnchor),
      blurView.leadingAnchor.constraint(equalTo: shadowContainer.leadingAnchor),
      blurView.trailingAnchor.constraint(equalTo: shadowContainer.trailingAnchor),

      badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
      badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2),
      badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
      badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -7),

      iconView.widthAnchor.constraint(equalToConstant: 16),
      iconView.heightAnchor.constraint(equalToConstant: 16),

      rowStack.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 12),
      rowStack.centerYAnchor.constraint(equalTo: blurView.contentView.centerYAnchor),
      rowStack.trailingAnchor.constraint(equalTo: dismissButton.leadingAnchor, constant: -6),

      contentButton.topAnchor.constraint(equalTo: blurView.contentView.topAnchor),
      contentButton.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor),
      contentButton.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor),
      contentButton.trailingAnchor.constraint(equalTo: dismissButton.leadingAnchor),

      dismissButton.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -6),
      dismissButton.centerYAnchor.constraint(equalTo: blurView.contentView.centerYAnchor),
      dismissButton.widthAnchor.constraint(equalToConstant: 28),
      dismissButton.heightAnchor.constraint(equalToConstant: 28),
    ])
  }

  private func invalidateAutoHideTimer() {
    autoHideTimer?.invalidate()
    autoHideTimer = nil
  }

  @objc private func handleTapInsert() {
    guard let payload = currentPayload else { return }
    let feedback = UIImpactFeedbackGenerator(style: .light)
    feedback.impactOccurred()
    let textToInsert = payload.insertText
    dismiss(animated: true)
    onInsertText?(textToInsert)
  }

  @objc private func handleTapDismiss() {
    dismiss(animated: true)
  }
}
#endif
