#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import QuartzCore
import UIKit

// MARK: - Core -> UIKit Type Conversions

public extension CSkinColor {
  var uiColor: UIColor {
    UIColor(
      red: CGFloat(red) / 255.0,
      green: CGFloat(green) / 255.0,
      blue: CGFloat(blue) / 255.0,
      alpha: CGFloat(alpha) / 255.0
    )
  }
}

public extension CSkinFontWeight {
  var uiFontWeight: UIFont.Weight {
    switch self {
    case .ultraLight: return .ultraLight
    case .thin: return .thin
    case .light: return .light
    case .regular: return .regular
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    case .heavy: return .heavy
    case .black: return .black
    }
  }

  var uiSymbolWeight: UIImage.SymbolWeight {
    switch self {
    case .ultraLight: return .ultraLight
    case .thin: return .thin
    case .light: return .light
    case .regular: return .regular
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    case .heavy: return .heavy
    case .black: return .black
    }
  }
}

public extension CSkinContentMode {
  var uiViewContentMode: UIView.ContentMode {
    switch self {
    case .scaleToFill: return .scaleToFill
    case .scaleAspectFit: return .scaleAspectFit
    case .scaleAspectFill: return .scaleAspectFill
    case .center: return .center
    }
  }
}

public extension CSkinGradientType {
  var caGradientLayerType: CAGradientLayerType {
    switch self {
    case .axial: return .axial
    case .conic: return .conic
    case .radial: return .radial
    }
  }
}

public extension CSkinAnimationTiming {
  var caMediaTimingFunction: CAMediaTimingFunction {
    switch self {
    case .linear:
      return CAMediaTimingFunction(name: .linear)
    case .easeIn:
      return CAMediaTimingFunction(name: .easeIn)
    case .easeOut:
      return CAMediaTimingFunction(name: .easeOut)
    case .easeInEaseOut:
      return CAMediaTimingFunction(name: .easeInEaseOut)
    case .default:
      return CAMediaTimingFunction(name: .default)
    case .cubicBezier(let c1x, let c1y, let c2x, let c2y):
      return CAMediaTimingFunction(
        controlPoints: Float(c1x),
        Float(c1y),
        Float(c2x),
        Float(c2y)
      )
    }
  }
}

public extension CSkinRect {
  var cgRect: CGRect {
    CGRect(x: x, y: y, width: width, height: height)
  }

  init(cgRect: CGRect) {
    self.init(
      x: Double(cgRect.origin.x),
      y: Double(cgRect.origin.y),
      width: Double(cgRect.size.width),
      height: Double(cgRect.size.height)
    )
  }
}

public extension CSkinInsets {
  var uiEdgeInsets: UIEdgeInsets {
    UIEdgeInsets(
      top: CGFloat(top),
      left: CGFloat(left),
      bottom: CGFloat(bottom),
      right: CGFloat(right)
    )
  }
}

public extension CSkinPoint {
  var cgPoint: CGPoint {
    CGPoint(x: resolvedX, y: resolvedY)
  }
}

// MARK: - Bounded Image & Sprite Sheet Cache (Keyboard Extension RAM Safe)

/// Memory-bounded cache for `@3x` sprite sheets and cropped sub-images.
/// Caps memory at 4 MB / 48 entries and purges automatically on memory warnings.
@MainActor
public final class CSkinAssetCache {
  private let sheetCache = NSCache<NSString, UIImage>()
  private let spriteCache = NSCache<NSString, UIImage>()
  private var memoryWarningObserver: NSObjectProtocol?

  public init(maxCostBytes: Int = 4 * 1024 * 1024, maxCount: Int = 48) {
    sheetCache.countLimit = 12
    sheetCache.totalCostLimit = maxCostBytes
    spriteCache.countLimit = maxCount
    spriteCache.totalCostLimit = maxCostBytes

    memoryWarningObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.clearAll()
      }
    }
  }

  deinit {
    if let observer = memoryWarningObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  public func clearAll() {
    sheetCache.removeAllObjects()
    spriteCache.removeAllObjects()
  }

  /// Loads a cropped sprite image from `<skin>/<appearance>/resources/<file>.png` + `<file>.yaml`.
  /// Applies 9-patch `resizableImage` if `entry.insets` is non-zero and `contentMode == .scaleToFill`.
  public func spriteImage(
    reference: CSkinImageReference,
    package: CSkinPackage,
    appearance: CSkinAppearance,
    contentMode: CSkinContentMode
  ) -> UIImage? {
    let key = "\(package.metadata.folderName)|\(appearance.rawValue)|\(reference.file)|\(reference.image)|\(contentMode.rawValue)" as NSString
    if let cached = spriteCache.object(forKey: key) {
      return cached
    }

    guard
      let atlas = package.loadSpriteAtlas(file: reference.file, appearance: appearance),
      let entry = atlas[reference.image],
      !entry.rect.isEmpty
    else { return nil }

    let sheetURL = package.spriteImageURL(file: reference.file, appearance: appearance)
    guard let sheet = loadSheetImage(at: sheetURL), let cgSheet = sheet.cgImage else { return nil }

    let cropRect = CGRect(
      x: entry.rect.x,
      y: entry.rect.y,
      width: entry.rect.width,
      height: entry.rect.height
    ).integral

    guard
      cropRect.width > 0,
      cropRect.height > 0,
      let croppedCG = cgSheet.cropping(to: cropRect)
    else { return nil }

    // Yuanshu/Hamster sprite sheets are authored at @3x pixel density.
    let assetScale: CGFloat = 3.0
    var image = UIImage(cgImage: croppedCG, scale: assetScale, orientation: .up)

    if contentMode == .scaleToFill, !entry.insets.isZero {
      let capInsets = UIEdgeInsets(
        top: CGFloat(entry.insets.top) / assetScale,
        left: CGFloat(entry.insets.left) / assetScale,
        bottom: CGFloat(entry.insets.bottom) / assetScale,
        right: CGFloat(entry.insets.right) / assetScale
      )
      image = image.resizableImage(withCapInsets: capInsets, resizingMode: .stretch)
    }

    let cost = Int(cropRect.width * cropRect.height * 4)
    spriteCache.setObject(image, forKey: key, cost: cost)
    return image
  }

  /// Loads a standalone animation frame PNG from `<skin>/<appearance>/resources/<name>`.
  public func resourceImage(
    named imageName: String,
    package: CSkinPackage,
    appearance: CSkinAppearance
  ) -> UIImage? {
    let url = package.animationImageURL(imageName: imageName, appearance: appearance)
    return loadSheetImage(at: url)
  }

  private func loadSheetImage(at url: URL) -> UIImage? {
    let key = url.path as NSString
    if let cached = sheetCache.object(forKey: key) {
      return cached
    }
    guard FileManager.default.fileExists(atPath: url.path),
          let image = UIImage(contentsOfFile: url.path)
    else { return nil }
    let cost: Int
    if let cg = image.cgImage {
      cost = cg.bytesPerRow * cg.height
    } else {
      cost = Int(image.size.width * image.size.height * 4)
    }
    sheetCache.setObject(image, forKey: key, cost: cost)
    return image
  }
}

// MARK: - Geometry Layer View

/// Renders a `CSkinGeometryStyle` with continuous squircle corner curve, lower 3D edge,
/// solid or gradient fill, border, and shadow while preserving exact alpha (including `alpha=01`).
public final class CSkinGeometryLayerView: UIView {
  private let lowerEdgeLayer = CALayer()
  private let lowerEdgeMaskLayer = CAShapeLayer()
  private let fillLayer = CALayer()
  private var gradientLayer: CAGradientLayer?
  private var currentStyle: CSkinGeometryStyle?
  private var isHighlightedState = false

  public override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isOpaque = false
    backgroundColor = .clear

    lowerEdgeLayer.cornerCurve = .continuous
    lowerEdgeMaskLayer.fillRule = .evenOdd
    fillLayer.cornerCurve = .continuous
    layer.addSublayer(lowerEdgeLayer)
    layer.addSublayer(fillLayer)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func apply(style: CSkinGeometryStyle, highlighted: Bool) {
    self.currentStyle = style
    self.isHighlightedState = highlighted
    updateLayers()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    updateLayers()
  }

  private func updateLayers() {
    guard let style = currentStyle else { return }

    CATransaction.begin()
    CATransaction.setDisableActions(true)

    let cornerRadius = CGFloat(style.cornerRadius ?? 0)
    let edgeHeight = CGFloat(max(0, style.lowerEdgeHeight))

    // Active fill & opacity check (for translucent dark-mode glass keycaps & topDividerStripBg)
    let activeFill = (isHighlightedState ? style.highlightColor : nil) ?? style.normalColor
    let isFillOpaque: Bool
    switch activeFill {
    case .solid(let color):
      isFillOpaque = (color.alpha == 0xFF)
    case .gradient(let colors) where !colors.isEmpty:
      isFillOpaque = colors.allSatisfy { $0.alpha == 0xFF }
    default:
      isFillOpaque = false
    }

    // Lower 3D edge / bottom hairline divider (skip if nil or fully transparent #00000000).
    // Never bleed full-height edge fill behind translucent glass fills or alpha=01 strips!
    let edgeColor = (isHighlightedState ? style.highlightLowerEdgeColor : nil) ?? style.normalLowerEdgeColor
    if let edgeColor = edgeColor, !edgeColor.isFullyTransparent, edgeHeight > 0, !bounds.isEmpty {
      lowerEdgeLayer.isHidden = false
      lowerEdgeLayer.backgroundColor = edgeColor.uiColor.cgColor
      if cornerRadius <= 0 {
        lowerEdgeLayer.mask = nil
        lowerEdgeLayer.cornerRadius = 0
        lowerEdgeLayer.frame = CGRect(
          x: bounds.origin.x,
          y: bounds.maxY - edgeHeight,
          width: bounds.width,
          height: edgeHeight
        )
      } else {
        lowerEdgeLayer.cornerRadius = cornerRadius
        lowerEdgeLayer.frame = CGRect(
          x: bounds.origin.x,
          y: bounds.origin.y + edgeHeight,
          width: bounds.width,
          height: bounds.height
        )
        if isFillOpaque {
          lowerEdgeLayer.mask = nil
        } else {
          lowerEdgeMaskLayer.frame = lowerEdgeLayer.bounds
          let maskPath = UIBezierPath(rect: lowerEdgeLayer.bounds.insetBy(dx: -1, dy: -1))
          let cutoutRect = CGRect(x: 0, y: -edgeHeight, width: bounds.width, height: bounds.height)
          maskPath.append(UIBezierPath(roundedRect: cutoutRect, cornerRadius: cornerRadius))
          lowerEdgeMaskLayer.path = maskPath.cgPath
          lowerEdgeLayer.mask = lowerEdgeMaskLayer
        }
      }
    } else {
      lowerEdgeLayer.isHidden = true
      lowerEdgeLayer.mask = nil
    }

    // Main cap frame
    fillLayer.frame = bounds
    fillLayer.cornerRadius = cornerRadius

    // Fill: solid or gradient.
    // iOS 26 Liquid Glass sentinel (`alpha == 0x01`, e.g. `#D0D3DB01` / `#1B1B1D01`) renders
    // as literal `.clear` so zero 1-LSB rectangular seam appears over Apple's rounded glass platter.
    switch activeFill {
    case .solid(let color):
      gradientLayer?.removeFromSuperlayer()
      gradientLayer = nil
      if color.isLiquidGlassPassThrough || color.isFullyTransparent {
        fillLayer.backgroundColor = UIColor.clear.cgColor
      } else {
        fillLayer.backgroundColor = color.uiColor.cgColor
      }

    case .gradient(let colors) where !colors.isEmpty:
      fillLayer.backgroundColor = UIColor.clear.cgColor
      let grad = gradientLayer ?? {
        let g = CAGradientLayer()
        g.cornerCurve = .continuous
        fillLayer.addSublayer(g)
        self.gradientLayer = g
        return g
      }()
      grad.frame = fillLayer.bounds
      grad.cornerRadius = cornerRadius
      grad.type = style.colorGradientType.caGradientLayerType
      grad.colors = colors.map { $0.uiColor.cgColor }
      if let locations = style.colorLocation, locations.count == colors.count {
        grad.locations = locations.map { NSNumber(value: $0) }
      } else {
        grad.locations = nil
      }
      if let sp = style.colorStartPoint, let sx = sp.x, let sy = sp.y {
        grad.startPoint = CGPoint(x: sx, y: sy)
      } else {
        grad.startPoint = CGPoint(x: 0.5, y: 0)
      }
      if let ep = style.colorEndPoint, let ex = ep.x, let ey = ep.y {
        grad.endPoint = CGPoint(x: ex, y: ey)
      } else {
        grad.endPoint = CGPoint(x: 0.5, y: 1)
      }

    default:
      gradientLayer?.removeFromSuperlayer()
      gradientLayer = nil
      fillLayer.backgroundColor = UIColor.clear.cgColor
    }

    // Border (only when borderSize > 0 and color present)
    let borderColor = (isHighlightedState ? style.highlightBorderColor : nil) ?? style.normalBorderColor
    if let borderSize = style.borderSize, borderSize > 0, let borderColor = borderColor {
      fillLayer.borderWidth = CGFloat(borderSize)
      fillLayer.borderColor = borderColor.uiColor.cgColor
    } else {
      fillLayer.borderWidth = 0
      fillLayer.borderColor = nil
    }

    // Shadow (only when shadow color is provided & shadowOpacity > 0)
    let shadowColor = (isHighlightedState ? style.highlightShadowColor : nil) ?? style.normalShadowColor
    if let shadowColor = shadowColor, !shadowColor.isFullyTransparent, style.shadowOpacity > 0 {
      fillLayer.shadowColor = shadowColor.uiColor.cgColor
      fillLayer.shadowOpacity = Float(style.shadowOpacity)
      fillLayer.shadowRadius = CGFloat(style.shadowRadius)
      fillLayer.shadowOffset = CGSize(
        width: CGFloat(style.shadowOffset.resolvedX),
        height: CGFloat(style.shadowOffset.resolvedY)
      )
      fillLayer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
    } else {
      fillLayer.shadowOpacity = 0
      fillLayer.shadowPath = nil
    }

    CATransaction.commit()
  }
}

// MARK: - Sublayer Builder Helper

@MainActor
public enum CSkinSubStyleViewFactory {
  /// Renders a `CSkinButtonStyle` into a newly configured non-interactive `UIView`.
  public static func makeView(
    style: CSkinButtonStyle,
    highlighted: Bool,
    context: CSkinRuntimeContext,
    package: CSkinPackage?,
    appearance: CSkinAppearance,
    assetCache: CSkinAssetCache,
    overrideText: String? = nil
  ) -> UIView? {
    switch style {
    case .geometry(let geo):
      let view = CSkinGeometryLayerView(frame: .zero)
      view.apply(style: geo, highlighted: highlighted)
      return view

    case .text(let textStyle):
      let label = UILabel(frame: .zero)
      label.isUserInteractionEnabled = false
      label.textAlignment = .center
      label.numberOfLines = 1
      label.adjustsFontSizeToFitWidth = true
      label.minimumScaleFactor = 0.65
      let raw = overrideText ?? textStyle.text ?? ""
      label.text = CSkinStateResolver.resolveText(raw, context: context)
      let size = CGFloat(textStyle.fontSize?.resolve() ?? 16.0)
      let weight = textStyle.fontWeight?.uiFontWeight ?? .regular
      label.font = UIFont.systemFont(ofSize: size, weight: weight)
      let color = (highlighted ? textStyle.highlightColor : nil) ?? textStyle.normalColor
      label.textColor = color?.uiColor ?? .label
      return label

    case .systemImage(let imgStyle):
      guard let symbolName = imgStyle.resolvedImageName(highlighted: highlighted) else { return nil }
      let pointSize = CGFloat(imgStyle.fontSize?.resolve() ?? 18.0)
      let weight = imgStyle.fontWeight?.uiSymbolWeight ?? .regular
      let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
      guard var image = UIImage(systemName: symbolName, withConfiguration: config) else { return nil }
      let color = (highlighted ? imgStyle.highlightColor : nil) ?? imgStyle.normalColor
      if let tint = color?.uiColor {
        image = image.withTintColor(tint, renderingMode: .alwaysOriginal)
      }
      let iv = UIImageView(image: image)
      iv.isUserInteractionEnabled = false
      iv.contentMode = imgStyle.contentMode.uiViewContentMode
      iv.clipsToBounds = (imgStyle.contentMode == .scaleAspectFill || imgStyle.contentMode == .center)
      return iv

    case .assetImage(let assetStyle):
      guard var image = UIImage(named: assetStyle.assetImageName) else { return nil }
      let color = (highlighted ? assetStyle.highlightColor : nil) ?? assetStyle.normalColor
      if let tint = color?.uiColor {
        image = image.withTintColor(tint, renderingMode: .alwaysOriginal)
      }
      let iv = UIImageView(image: image)
      iv.isUserInteractionEnabled = false
      iv.contentMode = assetStyle.contentMode.uiViewContentMode
      iv.clipsToBounds = (assetStyle.contentMode == .scaleAspectFill || assetStyle.contentMode == .center)
      return iv

    case .fileImage(let fileStyle):
      guard let package = package,
            let ref = fileStyle.imageReference(highlighted: highlighted),
            let image = assetCache.spriteImage(
              reference: ref,
              package: package,
              appearance: appearance,
              contentMode: fileStyle.contentMode
            )
      else { return nil }
      let iv = UIImageView(image: image)
      iv.isUserInteractionEnabled = false
      iv.contentMode = fileStyle.contentMode.uiViewContentMode
      iv.clipsToBounds = (fileStyle.contentMode == .scaleAspectFill || fileStyle.contentMode == .center)
      return iv
    }
  }
}

// MARK: - Key Strike / Scale / Transform Animation Runner

@MainActor
public final class CSkinAnimationRunner {
  private var pressStartTime: CFTimeInterval = 0
  private var pendingReleaseWorkItems: [DispatchWorkItem] = []

  public init() {}

  deinit {
    for item in pendingReleaseWorkItems {
      item.cancel()
    }
  }

  public func triggerPress(
    animations: [CSkinAnimation],
    buttonLayer: CALayer,
    namedSublayers: [String: CALayer]
  ) {
    for item in pendingReleaseWorkItems {
      item.cancel()
    }
    pendingReleaseWorkItems.removeAll(keepingCapacity: true)
    pressStartTime = CACurrentMediaTime()

    for anim in animations {
      switch anim {
      case .scale(let scaleAnim):
        let target = buttonLayer
        let end = CATransform3DMakeScale(CGFloat(scaleAnim.scale), CGFloat(scaleAnim.scale), 1)
        let ca = CABasicAnimation(keyPath: "transform")
        ca.fromValue = target.presentation()?.transform ?? target.transform
        ca.toValue = end
        ca.duration = scaleAnim.pressDuration / 1000.0
        ca.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ca.autoreverses = scaleAnim.isAutoReverse
        ca.fillMode = .forwards
        ca.isRemovedOnCompletion = scaleAnim.isAutoReverse
        target.add(ca, forKey: "cskin.scale")
        if !scaleAnim.isAutoReverse {
          target.transform = end
        }

      case .transform(let tAnim):
        guard tAnim.holdUntilRelease || tAnim.trigger == .press || tAnim.trigger == .both else { continue }
        guard let target = resolveTargetLayer(name: tAnim.target, buttonLayer: buttonLayer, namedSublayers: namedSublayers) else {
          continue
        }
        applyTransformAnimation(tAnim, to: target, buttonBounds: buttonLayer.bounds, isReleaseLeg: false)

      case .cartoon, .physics:
        break
      }
    }
  }

  public func triggerRelease(
    animations: [CSkinAnimation],
    buttonLayer: CALayer,
    namedSublayers: [String: CALayer]
  ) {
    let elapsedMs = (CACurrentMediaTime() - pressStartTime) * 1000.0

    for anim in animations {
      switch anim {
      case .scale(let scaleAnim):
        guard !scaleAnim.isAutoReverse else { continue }
        let target = buttonLayer
        let ca = CABasicAnimation(keyPath: "transform")
        ca.fromValue = target.presentation()?.transform ?? target.transform
        ca.toValue = CATransform3DIdentity
        ca.duration = scaleAnim.releaseDuration / 1000.0
        ca.timingFunction = CAMediaTimingFunction(name: .easeOut)
        target.transform = CATransform3DIdentity
        target.add(ca, forKey: "cskin.scale")

      case .transform(let tAnim):
        guard tAnim.holdUntilRelease || tAnim.trigger == .release || tAnim.trigger == .both else { continue }
        guard let target = resolveTargetLayer(name: tAnim.target, buttonLayer: buttonLayer, namedSublayers: namedSublayers) else {
          continue
        }

        if tAnim.holdUntilRelease && tAnim.completePressOnTap && elapsedMs < tAnim.duration {
          let waitSec = max(0, (tAnim.duration - elapsedMs) / 1000.0)
          let work = DispatchWorkItem { [weak self, weak target, weak buttonLayer] in
            MainActor.assumeIsolated {
              guard let self = self, let target = target, let buttonLayer = buttonLayer else { return }
              self.applyTransformAnimation(tAnim, to: target, buttonBounds: buttonLayer.bounds, isReleaseLeg: true)
            }
          }
          pendingReleaseWorkItems.append(work)
          DispatchQueue.main.asyncAfter(deadline: .now() + waitSec, execute: work)
        } else {
          applyTransformAnimation(tAnim, to: target, buttonBounds: buttonLayer.bounds, isReleaseLeg: tAnim.holdUntilRelease)
        }

      case .cartoon, .physics:
        break
      }
    }
  }

  public func cancelAll(buttonLayer: CALayer, namedSublayers: [String: CALayer]) {
    for item in pendingReleaseWorkItems {
      item.cancel()
    }
    pendingReleaseWorkItems.removeAll(keepingCapacity: true)
    buttonLayer.removeAnimation(forKey: "cskin.scale")
    buttonLayer.removeAnimation(forKey: "cskin.transform")
    buttonLayer.transform = CATransform3DIdentity
    for layer in namedSublayers.values {
      layer.removeAnimation(forKey: "cskin.transform")
      layer.transform = CATransform3DIdentity
    }
  }

  private func resolveTargetLayer(
    name: String?,
    buttonLayer: CALayer,
    namedSublayers: [String: CALayer]
  ) -> CALayer? {
    if let name = name {
      return namedSublayers[name]
    }
    return buttonLayer
  }

  private func applyTransformAnimation(
    _ anim: CSkinTransformAnimation,
    to target: CALayer,
    buttonBounds: CGRect,
    isReleaseLeg: Bool
  ) {
    let refBounds: CGRect
    switch anim.positionUnit {
    case .point: refBounds = CGRect(x: 0, y: 0, width: 1, height: 1)
    case .layer: refBounds = target.bounds
    case .button: refBounds = buttonBounds
    }

    let startTransform = makeMatrix(
      position: anim.startPosition,
      scale: anim.startScale,
      angleDeg: anim.useRotation ? anim.startAngle : 0,
      anchor: anim.anchorPoint,
      targetBounds: target.bounds,
      positionScaleBounds: refBounds
    )
    let endTransform = makeMatrix(
      position: anim.endPosition,
      scale: anim.endScale,
      angleDeg: anim.useRotation ? anim.endAngle : 0,
      anchor: anim.anchorPoint,
      targetBounds: target.bounds,
      positionScaleBounds: refBounds
    )

    let fromT = isReleaseLeg ? (target.presentation()?.transform ?? endTransform) : startTransform
    let toT = isReleaseLeg ? startTransform : endTransform

    var groupAnims: [CAAnimation] = []

    let transformAnim = CABasicAnimation(keyPath: "transform")
    transformAnim.fromValue = fromT
    transformAnim.toValue = toT
    groupAnims.append(transformAnim)

    if anim.useOpacity {
      let opAnim = CABasicAnimation(keyPath: "opacity")
      opAnim.fromValue = isReleaseLeg ? Float(anim.endOpacity) : Float(anim.startOpacity)
      opAnim.toValue = isReleaseLeg ? Float(anim.startOpacity) : Float(anim.endOpacity)
      groupAnims.append(opAnim)
    }

    let group = CAAnimationGroup()
    group.animations = groupAnims
    group.duration = (isReleaseLeg ? anim.effectiveReleaseDuration : anim.duration) / 1000.0
    group.timingFunction = (isReleaseLeg ? anim.effectiveReleaseTiming : anim.timing).caMediaTimingFunction
    if !isReleaseLeg && anim.delay > 0 {
      group.beginTime = CACurrentMediaTime() + anim.delay / 1000.0
    }
    if !anim.holdUntilRelease {
      group.repeatCount = Float(anim.repeatCount)
      group.autoreverses = anim.autoreverses
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if isReleaseLeg {
      target.transform = CATransform3DIdentity
      if anim.useOpacity { target.opacity = Float(anim.startOpacity) }
    } else if anim.holdUntilRelease || !anim.restoreOnFinish {
      target.transform = endTransform
      if anim.useOpacity { target.opacity = Float(anim.endOpacity) }
    }
    CATransaction.commit()

    target.add(group, forKey: "cskin.transform")
  }

  private func makeMatrix(
    position: CSkinPoint,
    scale: CSkinScale2D,
    angleDeg: Double,
    anchor: CSkinPoint,
    targetBounds: CGRect,
    positionScaleBounds: CGRect
  ) -> CATransform3D {
    let dx = CGFloat(position.resolvedX) * positionScaleBounds.width
    let dy = CGFloat(position.resolvedY) * positionScaleBounds.height
    let ax = (CGFloat(anchor.x ?? 0.5) - 0.5) * targetBounds.width
    let ay = (CGFloat(anchor.y ?? 0.5) - 0.5) * targetBounds.height

    var t = CATransform3DIdentity
    t = CATransform3DTranslate(t, dx + ax, dy + ay, 0)
    if angleDeg != 0 {
      t = CATransform3DRotate(t, CGFloat(angleDeg * .pi / 180.0), 0, 0, 1)
    }
    t = CATransform3DScale(t, CGFloat(scale.x), CGFloat(scale.y), 1)
    t = CATransform3DTranslate(t, -ax, -ay, 0)
    return t
  }
}
#endif
