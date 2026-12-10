import Foundation

// MARK: - Animation Timing & Scales

public enum CSkinAnimationTrigger: String, Equatable, Hashable, Sendable {
  case press
  case release
  case both
}

public enum CSkinPositionUnit: String, Equatable, Hashable, Sendable {
  case point
  case layer
  case button
}

public enum CSkinAnimationTiming: Equatable, Hashable, Sendable {
  case linear
  case easeIn
  case easeOut
  case easeInEaseOut
  case `default`
  case cubicBezier(c1x: Double, c1y: Double, c2x: Double, c2y: Double)

  public static func parseScalar(_ raw: String) -> CSkinAnimationTiming? {
    switch raw {
    case "linear": return .linear
    case "easeIn": return .easeIn
    case "easeOut": return .easeOut
    case "easeInEaseOut": return .easeInEaseOut
    case "default": return .default
    default: return nil
    }
  }
}

public struct CSkinScale2D: Equatable, Hashable, Sendable {
  public var x: Double
  public var y: Double

  public init(uniform: Double) {
    self.x = uniform
    self.y = uniform
  }

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  public static let identity = CSkinScale2D(uniform: 1.0)
}

public enum CSkinCartoonZPosition: String, Equatable, Hashable, Sendable {
  case above
  case below
}

// MARK: - Animation Types

public struct CSkinScaleAnimation: Equatable, Hashable, Sendable {
  public var scale: Double
  /// Milliseconds.
  public var pressDuration: Double
  /// Milliseconds.
  public var releaseDuration: Double
  public var isAutoReverse: Bool

  public init(
    scale: Double = 0.95,
    pressDuration: Double = 60,
    releaseDuration: Double = 100,
    isAutoReverse: Bool = false
  ) {
    self.scale = scale
    self.pressDuration = pressDuration
    self.releaseDuration = releaseDuration
    self.isAutoReverse = isAutoReverse
  }
}

public struct CSkinCartoonAnimation: Equatable, Hashable, Sendable {
  public var images: [String]
  public var fps: Int
  public var targetScale: Double?
  public var center: CSkinPoint?
  public var zPosition: CSkinCartoonZPosition

  public init(
    images: [String] = [],
    fps: Int = 30,
    targetScale: Double? = nil,
    center: CSkinPoint? = nil,
    zPosition: CSkinCartoonZPosition = .above
  ) {
    self.images = images
    self.fps = fps
    self.targetScale = targetScale
    self.center = center
    self.zPosition = zPosition
  }
}

public struct CSkinPhysicsAnimation: Equatable, Hashable, Sendable {
  public var images: [String]
  public var targetScale: Double?
  /// Milliseconds.
  public var duration: Double
  public var randomImage: Bool
  public var startPosition: CSkinPoint
  public var endPosition: CSkinPoint
  public var startRandomPosition: CSkinPoint?
  public var endRandomPosition: CSkinPoint?
  public var useOpacity: Bool
  public var startOpacity: Double
  public var endOpacity: Double
  public var useRotation: Bool
  public var startAngle: Double
  public var endAngle: Double
  public var randomAngle: Double

  public init(
    images: [String] = [],
    targetScale: Double? = nil,
    duration: Double = 200,
    randomImage: Bool = false,
    startPosition: CSkinPoint = CSkinPoint(x: 0, y: 0),
    endPosition: CSkinPoint = CSkinPoint(x: 0, y: 0),
    startRandomPosition: CSkinPoint? = nil,
    endRandomPosition: CSkinPoint? = nil,
    useOpacity: Bool = false,
    startOpacity: Double = 1.0,
    endOpacity: Double = 0.8,
    useRotation: Bool = false,
    startAngle: Double = 0,
    endAngle: Double = 0,
    randomAngle: Double = 0
  ) {
    self.images = images
    self.targetScale = targetScale
    self.duration = duration
    self.randomImage = randomImage
    self.startPosition = startPosition
    self.endPosition = endPosition
    self.startRandomPosition = startRandomPosition
    self.endRandomPosition = endRandomPosition
    self.useOpacity = useOpacity
    self.startOpacity = startOpacity
    self.endOpacity = endOpacity
    self.useRotation = useRotation
    self.startAngle = startAngle
    self.endAngle = endAngle
    self.randomAngle = randomAngle
  }
}

public struct CSkinTransformAnimation: Equatable, Hashable, Sendable {
  public var target: String?
  public var trigger: CSkinAnimationTrigger
  public var holdUntilRelease: Bool
  /// iOS26-T9 extension: when `true`, a rapid tap completes the press leg before running the release leg.
  public var completePressOnTap: Bool
  /// Milliseconds.
  public var duration: Double
  /// Milliseconds (defaults to `duration` when nil).
  public var releaseDuration: Double?
  /// Milliseconds.
  public var delay: Double
  public var timing: CSkinAnimationTiming
  /// iOS26-T9 extension: optional distinct timing function for the release leg (e.g. `[0.22, 1.12, 0.36, 1]`).
  public var releaseTiming: CSkinAnimationTiming?
  public var repeatCount: Int
  public var autoreverses: Bool
  public var restoreOnFinish: Bool
  public var anchorPoint: CSkinPoint
  public var positionUnit: CSkinPositionUnit
  public var startPosition: CSkinPoint
  public var endPosition: CSkinPoint
  public var startScale: CSkinScale2D
  public var endScale: CSkinScale2D
  public var useRotation: Bool
  public var startAngle: Double
  public var endAngle: Double
  public var useOpacity: Bool
  public var startOpacity: Double
  public var endOpacity: Double
  public var detached: Bool

  public init(
    target: String? = nil,
    trigger: CSkinAnimationTrigger = .press,
    holdUntilRelease: Bool = false,
    completePressOnTap: Bool = false,
    duration: Double = 200,
    releaseDuration: Double? = nil,
    delay: Double = 0,
    timing: CSkinAnimationTiming = .easeInEaseOut,
    releaseTiming: CSkinAnimationTiming? = nil,
    repeatCount: Int = 1,
    autoreverses: Bool = false,
    restoreOnFinish: Bool = true,
    anchorPoint: CSkinPoint = CSkinPoint(x: 0.5, y: 0.5),
    positionUnit: CSkinPositionUnit = .point,
    startPosition: CSkinPoint = CSkinPoint(x: 0, y: 0),
    endPosition: CSkinPoint = CSkinPoint(x: 0, y: 0),
    startScale: CSkinScale2D = .identity,
    endScale: CSkinScale2D = .identity,
    useRotation: Bool = false,
    startAngle: Double = 0,
    endAngle: Double = 0,
    useOpacity: Bool = false,
    startOpacity: Double = 1.0,
    endOpacity: Double = 1.0,
    detached: Bool = false
  ) {
    self.target = target
    self.trigger = trigger
    self.holdUntilRelease = holdUntilRelease
    self.completePressOnTap = completePressOnTap
    self.duration = duration
    self.releaseDuration = releaseDuration
    self.delay = delay
    self.timing = timing
    self.releaseTiming = releaseTiming
    self.repeatCount = max(1, repeatCount)
    self.autoreverses = autoreverses
    self.restoreOnFinish = restoreOnFinish
    self.anchorPoint = anchorPoint
    self.positionUnit = positionUnit
    self.startPosition = startPosition
    self.endPosition = endPosition
    self.startScale = startScale
    self.endScale = endScale
    self.useRotation = useRotation
    self.startAngle = startAngle
    self.endAngle = endAngle
    self.useOpacity = useOpacity
    self.startOpacity = startOpacity
    self.endOpacity = endOpacity
    self.detached = detached
  }

  public var effectiveReleaseDuration: Double {
    releaseDuration ?? duration
  }

  public var effectiveReleaseTiming: CSkinAnimationTiming {
    releaseTiming ?? timing
  }
}

public enum CSkinAnimation: Equatable, Hashable, Sendable {
  case scale(CSkinScaleAnimation)
  case cartoon(CSkinCartoonAnimation)
  case physics(CSkinPhysicsAnimation)
  case transform(CSkinTransformAnimation)
}
