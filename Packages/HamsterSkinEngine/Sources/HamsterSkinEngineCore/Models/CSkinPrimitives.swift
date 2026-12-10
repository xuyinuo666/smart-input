import Foundation

// MARK: - Patch Value (distinguishes omitted vs YAML `~`/null vs value)

/// Represents a field in a Schema v2 state override block (`split`, `states[]`, `uppercased`,
/// `capsLocked`, `preediting`), distinguishing omitted keys (inherit) from explicit YAML `~`/`null`
/// (clear inherited value).
public enum CSkinPatchValue<Value: Equatable & Sendable>: Equatable, Sendable {
  case unchanged
  case cleared
  case value(Value)

  public func applying(to base: Value?) -> Value? {
    switch self {
    case .unchanged:
      return base
    case .cleared:
      return nil
    case .value(let newValue):
      return newValue
    }
  }

  public func applying(to base: Value, clearedDefault: Value) -> Value {
    switch self {
    case .unchanged:
      return base
    case .cleared:
      return clearedDefault
    case .value(let newValue):
      return newValue
    }
  }
}

// MARK: - RGBA Color (#RRGGBB / #RRGGBBAA)

/// Strictly parsed `#RRGGBB` or `#RRGGBBAA` color in **RGBA** channel order.
/// Preserves exact alpha down to `0x01` (`1 / 255.0`) for iOS 26 Liquid Glass pass-through.
public struct CSkinColor: Equatable, Hashable, Sendable, Codable {
  public let red: UInt8
  public let green: UInt8
  public let blue: UInt8
  public let alpha: UInt8

  public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 0xFF) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  /// Parses `#RRGGBB`, `RRGGBB`, `#RRGGBBAA`, or `RRGGBBAA`.
  /// Returns `nil` for invalid formats (`red`, `rgb()`, 3-digit shorthand, etc.).
  public init?(hexString: String) {
    let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
    let raw = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
    guard raw.count == 6 || raw.count == 8 else { return nil }
    guard raw.allSatisfy({ $0.isHexDigit }) else { return nil }

    let rStart = raw.startIndex
    let gStart = raw.index(rStart, offsetBy: 2)
    let bStart = raw.index(gStart, offsetBy: 2)
    let aStart = raw.index(bStart, offsetBy: 2)

    guard
      let r = UInt8(raw[rStart..<gStart], radix: 16),
      let g = UInt8(raw[gStart..<bStart], radix: 16),
      let b = UInt8(raw[bStart..<aStart], radix: 16)
    else { return nil }

    let a: UInt8
    if raw.count == 8 {
      guard let parsedA = UInt8(raw[aStart..<raw.endIndex], radix: 16) else { return nil }
      a = parsedA
    } else {
      a = 0xFF
    }

    self.red = r
    self.green = g
    self.blue = b
    self.alpha = a
  }

  public var redNormalized: Double { Double(red) / 255.0 }
  public var greenNormalized: Double { Double(green) / 255.0 }
  public var blueNormalized: Double { Double(blue) / 255.0 }
  public var alphaNormalized: Double { Double(alpha) / 255.0 }

  /// True when alpha is `0x00` (fully transparent).
  public var isFullyTransparent: Bool { alpha == 0 }

  /// True when alpha is `0x01` (iOS 26 Liquid Glass pass-through sentinel: hit-testable yet visually transparent).
  public var isLiquidGlassPassThrough: Bool { alpha == 1 }

  public var hexString: String {
    String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
  }

  public static let clear = CSkinColor(red: 0, green: 0, blue: 0, alpha: 0)
  public static let black = CSkinColor(red: 0, green: 0, blue: 0, alpha: 0xFF)
  public static let white = CSkinColor(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0xFF)
}

/// Solid color or multi-stop gradient color list.
public enum CSkinColorValue: Equatable, Hashable, Sendable {
  case solid(CSkinColor)
  case gradient([CSkinColor])

  public var primaryColor: CSkinColor? {
    switch self {
    case .solid(let color): return color
    case .gradient(let colors): return colors.first
    }
  }

  public var allColors: [CSkinColor] {
    switch self {
    case .solid(let color): return [color]
    case .gradient(let colors): return colors
    }
  }
}

// MARK: - Geometry & Sizing Primitives

public enum CSkinLength: Equatable, Hashable, Sendable {
  case points(Double)
  /// Percentage of physical screen height (`'10vh'` -> `10.0`).
  case viewportHeightPercent(Double)

  public func resolve(screenHeight: Double) -> Double {
    switch self {
    case .points(let pt):
      return pt
    case .viewportHeightPercent(let pct):
      return screenHeight * (pct / 100.0)
    }
  }

  public static func parse(_ raw: String) -> CSkinLength? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased().hasSuffix("vh") {
      let numPart = String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespaces)
      guard let value = Double(numPart) else { return nil }
      return .viewportHeightPercent(value)
    }
    guard let value = Double(trimmed) else { return nil }
    return .points(value)
  }
}

public enum CSkinSizeDimension: Equatable, Hashable, Sendable {
  case points(Double)
  /// Fraction or percentage of parent container span (`0.0...1.0+`).
  case percentage(Double)

  public func resolve(parentSpan: Double) -> Double {
    switch self {
    case .points(let pt):
      return pt
    case .percentage(let ratio):
      return parentSpan * ratio
    }
  }

  public static func parseString(_ raw: String) -> CSkinSizeDimension? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains("/") {
      let parts = trimmed.split(separator: "/", maxSplits: 1)
      guard
        parts.count == 2,
        let num = Double(parts[0].trimmingCharacters(in: .whitespaces)),
        let den = Double(parts[1].trimmingCharacters(in: .whitespaces)),
        den != 0
      else { return nil }
      return .percentage(num / den)
    }
    guard let value = Double(trimmed) else { return nil }
    return .points(value)
  }
}

public struct CSkinSize: Equatable, Hashable, Sendable {
  public var width: CSkinSizeDimension?
  public var height: CSkinSizeDimension?

  public init(width: CSkinSizeDimension? = nil, height: CSkinSizeDimension? = nil) {
    self.width = width
    self.height = height
  }
}

public enum CSkinFontSize: Equatable, Hashable, Sendable {
  case points(Double)
  /// Multiplier relative to system default font size (16pt).
  case em(Double)

  public func resolve(baseFontSize: Double = 16.0) -> Double {
    switch self {
    case .points(let pt): return pt
    case .em(let mult): return baseFontSize * mult
    }
  }

  public static func parseString(_ raw: String) -> CSkinFontSize? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased().hasSuffix("em") {
      let numPart = String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespaces)
      guard let value = Double(numPart) else { return nil }
      return .em(value)
    }
    guard let value = Double(trimmed) else { return nil }
    return .points(value)
  }
}

public enum CSkinFontWeight: String, Equatable, Hashable, Sendable, CaseIterable {
  case ultraLight
  case thin
  case light
  case regular
  case medium
  case semibold
  case bold
  case heavy
  case black
}

public struct CSkinInsets: Equatable, Hashable, Sendable, Codable {
  public var top: Double
  public var left: Double
  public var bottom: Double
  public var right: Double

  public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
    self.top = top
    self.left = left
    self.bottom = bottom
    self.right = right
  }

  public static let zero = CSkinInsets()

  public var isZero: Bool {
    top == 0 && left == 0 && bottom == 0 && right == 0
  }
}

public struct CSkinPoint: Equatable, Hashable, Sendable, Codable {
  public var x: Double?
  public var y: Double?

  public init(x: Double? = nil, y: Double? = nil) {
    self.x = x
    self.y = y
  }

  public var resolvedX: Double { x ?? 0 }
  public var resolvedY: Double { y ?? 0 }
}

public struct CSkinRect: Equatable, Hashable, Sendable, Codable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public static let zero = CSkinRect()

  public var minX: Double { x }
  public var minY: Double { y }
  public var midX: Double { x + width / 2.0 }
  public var midY: Double { y + height / 2.0 }
  public var maxX: Double { x + width }
  public var maxY: Double { y + height }
  public var isEmpty: Bool { width <= 0 || height <= 0 }

  public func inset(by insets: CSkinInsets) -> CSkinRect {
    CSkinRect(
      x: x + insets.left,
      y: y + insets.top,
      width: max(0, width - insets.left - insets.right),
      height: max(0, height - insets.top - insets.bottom)
    )
  }
}

public struct CSkinSpacing: Equatable, Hashable, Sendable {
  public var horizontal: Double
  public var vertical: Double

  public init(horizontal: Double = 0, vertical: Double = 0) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public static let zero = CSkinSpacing()
}

public struct CSkinGridCell: Equatable, Hashable, Sendable {
  public var row: Int
  public var col: Int

  public init(row: Int, col: Int) {
    self.row = row
    self.col = col
  }
}

public enum CSkinAlignment: String, Equatable, Hashable, Sendable, CaseIterable {
  case leftTop
  case left
  case leftBottom
  case centerTop
  case center
  case centerBottom
  case rightTop
  case right
  case rightBottom
}

public struct CSkinBounds: Equatable, Hashable, Sendable {
  public var alignment: CSkinAlignment
  public var width: CSkinSizeDimension?
  public var height: CSkinSizeDimension?

  public init(
    alignment: CSkinAlignment = .center,
    width: CSkinSizeDimension? = nil,
    height: CSkinSizeDimension? = nil
  ) {
    self.alignment = alignment
    self.width = width
    self.height = height
  }
}

public enum CSkinContentMode: String, Equatable, Hashable, Sendable, CaseIterable {
  case scaleToFill
  case scaleAspectFit
  case scaleAspectFill
  case center
}

public enum CSkinGradientType: String, Equatable, Hashable, Sendable, CaseIterable {
  case axial
  case conic
  case radial
}

public enum CSkinAppearance: String, Equatable, Hashable, Sendable, CaseIterable {
  case light
  case dark
}

public enum CSkinDeviceIdiom: String, Equatable, Hashable, Sendable, CaseIterable {
  case phone
  case pad
}

public enum CSkinOrientation: String, Equatable, Hashable, Sendable, CaseIterable {
  case portrait
  case landscape
  case floating
}

/// Supports both scalar string (`delete.left`) and platform mapping (`{ ios: delete.left, android: backspace }`).
public struct CSkinPlatformName: Equatable, Hashable, Sendable {
  public var ios: String?
  public var android: String?

  public init(ios: String? = nil, android: String? = nil) {
    self.ios = ios
    self.android = android
  }

  public init(scalar: String) {
    self.ios = scalar
    self.android = scalar
  }

  /// Active platform name (iOS on Apple platforms).
  public var currentPlatformValue: String? {
    guard let value = ios, !value.isEmpty else { return nil }
    return value
  }
}
