#if canImport(UIKit)
import UIKit

/// Adaptive Light/Dark & iOS 26 Liquid Glass styling tokens shared across keyboard-embedded panels.
public struct PanelTheme {
  public var isTransparentBackground: Bool

  public init(isTransparentBackground: Bool = false) {
    self.isTransparentBackground = isTransparentBackground
  }

  public var panelBackgroundColor: UIColor {
    if isTransparentBackground {
      return .clear
    }
    return UIColor { traits in
      if traits.userInterfaceStyle == .dark {
        return UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 0.96)
      } else {
        return UIColor(red: 0.82, green: 0.83, blue: 0.86, alpha: 0.96)
      }
    }
  }

  public var cardBackgroundColor: UIColor {
    UIColor { traits in
      if traits.userInterfaceStyle == .dark {
        return UIColor(white: 1.0, alpha: 0.13)
      } else {
        return UIColor(white: 1.0, alpha: 0.86)
      }
    }
  }

  public var highlightedCardColor: UIColor {
    UIColor { traits in
      if traits.userInterfaceStyle == .dark {
        return UIColor(white: 1.0, alpha: 0.22)
      } else {
        return UIColor(white: 0.92, alpha: 0.95)
      }
    }
  }

  public var barBackgroundColor: UIColor {
    if isTransparentBackground {
      return .clear
    }
    return UIColor { traits in
      if traits.userInterfaceStyle == .dark {
        return UIColor(white: 1.0, alpha: 0.07)
      } else {
        return UIColor(white: 1.0, alpha: 0.45)
      }
    }
  }

  public var primaryTextColor: UIColor { .label }
  public var secondaryTextColor: UIColor { .secondaryLabel }
  public var accentColor: UIColor { .systemBlue }
  public var destructiveColor: UIColor { .systemRed }
  public var separatorColor: UIColor { .separator }
}
#endif
