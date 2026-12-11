import Foundation

/// User-adjustable keyboard height configuration layered cleanly on top of a skin's
/// calibrated `preeditHeight`, `toolbarHeight`, and `keyboardHeight`.
public struct KeyboardHeightConfig: Equatable, Hashable, Codable, Sendable {
  /// Additive point offset applied to `keyboardHeight` in portrait orientation (e.g. `-40...80`).
  public var portraitOffset: Double
  /// Additive point offset applied to `keyboardHeight` in landscape orientation (e.g. `-30...60`).
  public var landscapeOffset: Double
  /// Multiplicative scale applied to `keyboardHeight` in portrait orientation (default `1.0`, clamped `0.75...1.35`).
  public var portraitScale: Double
  /// Multiplicative scale applied to `keyboardHeight` in landscape orientation (default `1.0`, clamped `0.75...1.35`).
  public var landscapeScale: Double
  /// Additive point offset applied to the T9 top strip (`topStripRowStyle`, default `0`, clamped `-32...30`).
  public var topStripOffset: Double

  public static let defaultPortraitOffset: Double = 0
  public static let defaultLandscapeOffset: Double = 0
  public static let defaultScale: Double = 1.0
  public static let defaultTopStripOffset: Double = 0

  public static let minKeyboardHeight: Double = 120
  public static let maxKeyboardHeight: Double = 420
  public static let minOffset: Double = -80
  public static let maxOffset: Double = 120
  public static let minScale: Double = 0.75
  public static let maxScale: Double = 1.35
  public static let minTopStripOffset: Double = -32
  public static let maxTopStripOffset: Double = 30
  public static let minTopStripHeight: Double = 0
  public static let maxTopStripHeight: Double = 80

  public init(
    portraitOffset: Double = 0,
    landscapeOffset: Double = 0,
    portraitScale: Double = 1.0,
    landscapeScale: Double = 1.0,
    topStripOffset: Double = 0
  ) {
    self.portraitOffset = Self.clamp(portraitOffset, min: Self.minOffset, max: Self.maxOffset)
    self.landscapeOffset = Self.clamp(landscapeOffset, min: Self.minOffset, max: Self.maxOffset)
    self.portraitScale = Self.clamp(portraitScale, min: Self.minScale, max: Self.maxScale)
    self.landscapeScale = Self.clamp(landscapeScale, min: Self.minScale, max: Self.maxScale)
    self.topStripOffset = Self.clamp(topStripOffset, min: Self.minTopStripOffset, max: Self.maxTopStripOffset)
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      portraitOffset: try c.decodeIfPresent(Double.self, forKey: .portraitOffset) ?? Self.defaultPortraitOffset,
      landscapeOffset: try c.decodeIfPresent(Double.self, forKey: .landscapeOffset) ?? Self.defaultLandscapeOffset,
      portraitScale: try c.decodeIfPresent(Double.self, forKey: .portraitScale) ?? Self.defaultScale,
      landscapeScale: try c.decodeIfPresent(Double.self, forKey: .landscapeScale) ?? Self.defaultScale,
      topStripOffset: try c.decodeIfPresent(Double.self, forKey: .topStripOffset) ?? Self.defaultTopStripOffset
    )
  }

  public static let `default` = KeyboardHeightConfig()

  /// Resets all offsets and scales back to calibrated skin defaults.
  public mutating func reset() {
    portraitOffset = Self.defaultPortraitOffset
    landscapeOffset = Self.defaultLandscapeOffset
    portraitScale = Self.defaultScale
    landscapeScale = Self.defaultScale
    topStripOffset = Self.defaultTopStripOffset
  }

  /// True when all values are at skin-native defaults (no user override).
  public var isDefault: Bool {
    portraitOffset == 0
      && landscapeOffset == 0
      && portraitScale == 1.0
      && landscapeScale == 1.0
      && topStripOffset == 0
  }

  /// Computes effective top-strip height (e.g. T9 pinyin/spacer bar) from its base height.
  public func effectiveTopStripHeight(baseHeight: Double) -> Double {
    Self.clamp(baseHeight + topStripOffset, min: Self.minTopStripHeight, max: Self.maxTopStripHeight)
  }

  /// Computes effective key-area height for the given orientation from the skin's base `keyboardHeight`.
  public func effectiveKeyboardHeight(
    baseHeight: Double,
    orientation: CSkinOrientation
  ) -> Double {
    let isLandscape = (orientation == .landscape)
    let scale = isLandscape ? landscapeScale : portraitScale
    let offset = isLandscape ? landscapeOffset : portraitOffset
    let scaled = baseHeight * Self.clamp(scale, min: Self.minScale, max: Self.maxScale) + offset
    return Self.clamp(scaled, min: Self.minKeyboardHeight, max: Self.maxKeyboardHeight)
  }

  private static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
    Swift.min(Swift.max(value, lower), upper)
  }
}
