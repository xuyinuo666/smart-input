import Foundation

// MARK: - Cell Types

public enum CSkinCellType: String, Equatable, Hashable, Sendable, CaseIterable {
  case button
  case symbols
  case classifiedSymbols
  case subClassifiedSymbols
  case horizontalSymbols
  case horizontalCandidates
  case verticalCandidates
  case numericSymbols
  case categorySymbols
  case t9Symbols
  case t9HorizontalSymbols
}

// MARK: - Sprite Atlas (resources/<file>.yaml + <file>.png)

public struct CSkinImageReference: Equatable, Hashable, Sendable {
  public var file: String
  public var image: String

  public init(file: String, image: String) {
    self.file = file
    self.image = image
  }
}

public struct CSkinSpriteEntry: Equatable, Hashable, Sendable {
  public var rect: CSkinRect
  public var insets: CSkinInsets

  public init(rect: CSkinRect, insets: CSkinInsets = .zero) {
    self.rect = rect
    self.insets = insets
  }
}

public struct CSkinSpriteAtlas: Equatable, Sendable {
  public var entries: [String: CSkinSpriteEntry]

  public init(entries: [String: CSkinSpriteEntry] = [:]) {
    self.entries = entries
  }

  public subscript(imageName: String) -> CSkinSpriteEntry? {
    entries[imageName]
  }
}

// MARK: - Sub-Style Nodes (`buttonStyleType`)

public struct CSkinGeometryStyle: Equatable, Hashable, Sendable {
  public var insets: CSkinInsets
  public var center: CSkinPoint?
  public var offset: CSkinPoint?

  public var normalColor: CSkinColorValue?
  public var highlightColor: CSkinColorValue?
  public var colorLocation: [Double]?
  public var colorStartPoint: CSkinPoint?
  public var colorEndPoint: CSkinPoint?
  public var colorGradientType: CSkinGradientType

  public var cornerRadius: Double?
  public var borderSize: Double?
  public var normalBorderColor: CSkinColor?
  public var highlightBorderColor: CSkinColor?

  public var normalLowerEdgeColor: CSkinColor?
  public var highlightLowerEdgeColor: CSkinColor?
  /// iOS26-T9 extension: lower edge height in pt (default 1.0).
  public var lowerEdgeHeight: Double

  public var normalShadowColor: CSkinColor?
  public var highlightShadowColor: CSkinColor?
  public var shadowOpacity: Double
  public var shadowRadius: Double
  public var shadowOffset: CSkinPoint

  public init(
    insets: CSkinInsets = .zero,
    center: CSkinPoint? = nil,
    offset: CSkinPoint? = nil,
    normalColor: CSkinColorValue? = nil,
    highlightColor: CSkinColorValue? = nil,
    colorLocation: [Double]? = nil,
    colorStartPoint: CSkinPoint? = nil,
    colorEndPoint: CSkinPoint? = nil,
    colorGradientType: CSkinGradientType = .axial,
    cornerRadius: Double? = nil,
    borderSize: Double? = nil,
    normalBorderColor: CSkinColor? = nil,
    highlightBorderColor: CSkinColor? = nil,
    normalLowerEdgeColor: CSkinColor? = nil,
    highlightLowerEdgeColor: CSkinColor? = nil,
    lowerEdgeHeight: Double = 1.0,
    normalShadowColor: CSkinColor? = nil,
    highlightShadowColor: CSkinColor? = nil,
    shadowOpacity: Double = 1.0,
    shadowRadius: Double = 3.0,
    shadowOffset: CSkinPoint = CSkinPoint(x: 0, y: 3)
  ) {
    self.insets = insets
    self.center = center
    self.offset = offset
    self.normalColor = normalColor
    self.highlightColor = highlightColor
    self.colorLocation = colorLocation
    self.colorStartPoint = colorStartPoint
    self.colorEndPoint = colorEndPoint
    self.colorGradientType = colorGradientType
    self.cornerRadius = cornerRadius
    self.borderSize = borderSize
    self.normalBorderColor = normalBorderColor
    self.highlightBorderColor = highlightBorderColor
    self.normalLowerEdgeColor = normalLowerEdgeColor
    self.highlightLowerEdgeColor = highlightLowerEdgeColor
    self.lowerEdgeHeight = lowerEdgeHeight
    self.normalShadowColor = normalShadowColor
    self.highlightShadowColor = highlightShadowColor
    self.shadowOpacity = shadowOpacity
    self.shadowRadius = shadowRadius
    self.shadowOffset = shadowOffset
  }
}

public struct CSkinSystemImageStyle: Equatable, Hashable, Sendable {
  public var insets: CSkinInsets
  public var center: CSkinPoint?
  public var offset: CSkinPoint?

  public var systemImageName: CSkinPlatformName
  public var highlightSystemImageName: CSkinPlatformName?
  public var contentMode: CSkinContentMode
  public var fontSize: CSkinFontSize?
  public var fontWeight: CSkinFontWeight?
  public var normalColor: CSkinColor?
  public var highlightColor: CSkinColor?

  public init(
    insets: CSkinInsets = .zero,
    center: CSkinPoint? = nil,
    offset: CSkinPoint? = nil,
    systemImageName: CSkinPlatformName,
    highlightSystemImageName: CSkinPlatformName? = nil,
    contentMode: CSkinContentMode = .center,
    fontSize: CSkinFontSize? = nil,
    fontWeight: CSkinFontWeight? = nil,
    normalColor: CSkinColor? = nil,
    highlightColor: CSkinColor? = nil
  ) {
    self.insets = insets
    self.center = center
    self.offset = offset
    self.systemImageName = systemImageName
    self.highlightSystemImageName = highlightSystemImageName
    self.contentMode = contentMode
    self.fontSize = fontSize
    self.fontWeight = fontWeight
    self.normalColor = normalColor
    self.highlightColor = highlightColor
  }

  public func resolvedImageName(highlighted: Bool) -> String? {
    if highlighted, let hi = highlightSystemImageName?.currentPlatformValue {
      return hi
    }
    return systemImageName.currentPlatformValue
  }
}

public struct CSkinAssetImageStyle: Equatable, Hashable, Sendable {
  public var insets: CSkinInsets
  public var center: CSkinPoint?
  public var offset: CSkinPoint?

  public var assetImageName: String
  public var contentMode: CSkinContentMode
  public var normalColor: CSkinColor?
  public var highlightColor: CSkinColor?

  public init(
    insets: CSkinInsets = .zero,
    center: CSkinPoint? = nil,
    offset: CSkinPoint? = nil,
    assetImageName: String,
    contentMode: CSkinContentMode = .center,
    normalColor: CSkinColor? = nil,
    highlightColor: CSkinColor? = nil
  ) {
    self.insets = insets
    self.center = center
    self.offset = offset
    self.assetImageName = assetImageName
    self.contentMode = contentMode
    self.normalColor = normalColor
    self.highlightColor = highlightColor
  }
}

public struct CSkinFileImageStyle: Equatable, Hashable, Sendable {
  public var insets: CSkinInsets
  public var center: CSkinPoint?
  public var offset: CSkinPoint?

  public var normalImage: CSkinImageReference?
  /// Pressed state reads ONLY `highlightImage` — never falls back to `normalImage`.
  public var highlightImage: CSkinImageReference?
  public var contentMode: CSkinContentMode

  public init(
    insets: CSkinInsets = .zero,
    center: CSkinPoint? = nil,
    offset: CSkinPoint? = nil,
    normalImage: CSkinImageReference? = nil,
    highlightImage: CSkinImageReference? = nil,
    contentMode: CSkinContentMode = .scaleToFill
  ) {
    self.insets = insets
    self.center = center
    self.offset = offset
    self.normalImage = normalImage
    self.highlightImage = highlightImage
    self.contentMode = contentMode
  }

  public func imageReference(highlighted: Bool) -> CSkinImageReference? {
    highlighted ? highlightImage : normalImage
  }
}

public struct CSkinTextStyle: Equatable, Hashable, Sendable {
  public var insets: CSkinInsets
  public var center: CSkinPoint?
  public var offset: CSkinPoint?

  public var text: String?
  public var fontSize: CSkinFontSize?
  public var fontWeight: CSkinFontWeight?
  public var normalColor: CSkinColor?
  public var highlightColor: CSkinColor?

  public init(
    insets: CSkinInsets = .zero,
    center: CSkinPoint? = nil,
    offset: CSkinPoint? = nil,
    text: String? = nil,
    fontSize: CSkinFontSize? = nil,
    fontWeight: CSkinFontWeight? = nil,
    normalColor: CSkinColor? = nil,
    highlightColor: CSkinColor? = nil
  ) {
    self.insets = insets
    self.center = center
    self.offset = offset
    self.text = text
    self.fontSize = fontSize
    self.fontWeight = fontWeight
    self.normalColor = normalColor
    self.highlightColor = highlightColor
  }
}

public enum CSkinButtonStyle: Equatable, Hashable, Sendable {
  case geometry(CSkinGeometryStyle)
  case systemImage(CSkinSystemImageStyle)
  case assetImage(CSkinAssetImageStyle)
  case fileImage(CSkinFileImageStyle)
  case text(CSkinTextStyle)

  public var insets: CSkinInsets {
    switch self {
    case .geometry(let s): return s.insets
    case .systemImage(let s): return s.insets
    case .assetImage(let s): return s.insets
    case .fileImage(let s): return s.insets
    case .text(let s): return s.insets
    }
  }

  public var center: CSkinPoint? {
    switch self {
    case .geometry(let s): return s.center
    case .systemImage(let s): return s.center
    case .assetImage(let s): return s.center
    case .fileImage(let s): return s.center
    case .text(let s): return s.center
    }
  }

  public var offset: CSkinPoint? {
    switch self {
    case .geometry(let s): return s.offset
    case .systemImage(let s): return s.offset
    case .assetImage(let s): return s.offset
    case .fileImage(let s): return s.offset
    case .text(let s): return s.offset
    }
  }
}

// MARK: - Region & Preedit Styles

public struct CSkinPreeditForegroundStyle: Equatable, Hashable, Sendable {
  public var fontSize: CSkinFontSize?
  public var fontWeight: CSkinFontWeight?
  public var textColor: CSkinColor?

  public init(
    fontSize: CSkinFontSize? = nil,
    fontWeight: CSkinFontWeight? = nil,
    textColor: CSkinColor? = nil
  ) {
    self.fontSize = fontSize
    self.fontWeight = fontWeight
    self.textColor = textColor
  }
}

public struct CSkinRegionStyle: Equatable, Hashable, Sendable {
  public var backgroundStyle: String?
  public var foregroundStyleNames: [String]
  public var insets: CSkinInsets

  public init(
    backgroundStyle: String? = nil,
    foregroundStyleNames: [String] = [],
    insets: CSkinInsets = .zero
  ) {
    self.backgroundStyle = backgroundStyle
    self.foregroundStyleNames = foregroundStyleNames
    self.insets = insets
  }
}

// MARK: - Hint Popups (Short-Press & Long-Press)

public struct CSkinHintStyle: Equatable, Hashable, Sendable {
  public var size: CSkinSize?
  public var backgroundStyle: String?
  public var foregroundStyleNames: [String]
  public var checkIfOverflowsParentHeight: Bool

  public init(
    size: CSkinSize? = nil,
    backgroundStyle: String? = nil,
    foregroundStyleNames: [String] = [],
    checkIfOverflowsParentHeight: Bool = true
  ) {
    self.size = size
    self.backgroundStyle = backgroundStyle
    self.foregroundStyleNames = foregroundStyleNames
    self.checkIfOverflowsParentHeight = checkIfOverflowsParentHeight
  }
}

public struct CSkinHintSymbolsStyle: Equatable, Hashable, Sendable {
  public var symbolStyles: [String]
  public var size: CSkinSize?
  public var insets: CSkinInsets
  public var backgroundStyle: String?
  public var selectedBackgroundStyle: String?
  public var selectedIndex: Int
  public var checkIfOverflowsParentHeight: Bool

  public init(
    symbolStyles: [String],
    size: CSkinSize? = nil,
    insets: CSkinInsets = .zero,
    backgroundStyle: String? = nil,
    selectedBackgroundStyle: String? = nil,
    selectedIndex: Int = 0,
    checkIfOverflowsParentHeight: Bool = true
  ) {
    self.symbolStyles = symbolStyles
    self.size = size
    self.insets = insets
    self.backgroundStyle = backgroundStyle
    self.selectedBackgroundStyle = selectedBackgroundStyle
    self.selectedIndex = selectedIndex
    self.checkIfOverflowsParentHeight = checkIfOverflowsParentHeight
  }
}

public struct CSkinHintSymbolsGridStyle: Equatable, Hashable, Sendable {
  /// 2D rows of cell style names; `nil` denotes an empty slot (`~` or `""`).
  public var symbolRows: [[String?]]
  public var size: CSkinSize?
  public var spacing: CSkinSpacing
  public var insets: CSkinInsets
  public var offset: CSkinPoint
  public var anchor: CSkinGridCell?
  public var selected: CSkinGridCell?
  public var moveStep: CSkinSpacing?
  public var moveThreshold: Double
  public var backgroundStyle: String?
  public var selectedBackgroundStyle: String?
  public var checkIfOverflowsParentHeight: Bool

  public init(
    symbolRows: [[String?]],
    size: CSkinSize? = nil,
    spacing: CSkinSpacing = .zero,
    insets: CSkinInsets = .zero,
    offset: CSkinPoint = CSkinPoint(x: 0, y: 0),
    anchor: CSkinGridCell? = nil,
    selected: CSkinGridCell? = nil,
    moveStep: CSkinSpacing? = nil,
    moveThreshold: Double = 10,
    backgroundStyle: String? = nil,
    selectedBackgroundStyle: String? = nil,
    checkIfOverflowsParentHeight: Bool = true
  ) {
    self.symbolRows = symbolRows
    self.size = size
    self.spacing = spacing
    self.insets = insets
    self.offset = offset
    self.anchor = anchor
    self.selected = selected
    self.moveStep = moveStep
    self.moveThreshold = moveThreshold
    self.backgroundStyle = backgroundStyle
    self.selectedBackgroundStyle = selectedBackgroundStyle
    self.checkIfOverflowsParentHeight = checkIfOverflowsParentHeight
  }

  public var hasNonEmptyCells: Bool {
    symbolRows.contains { row in row.contains { $0 != nil } }
  }
}

// MARK: - Candidate Bar & Filter Panel Styles

public struct CSkinCandidateStyle: Equatable, Hashable, Sendable {
  /// Shrinks the highlight/preferred background pill (NOT text padding).
  public var insets: CSkinInsets
  public var backgroundCornerRadius: Double?
  public var highlightBackgroundColor: CSkinColor?
  public var preferredBackgroundColor: CSkinColor?
  public var preferredTextColor: CSkinColor?
  public var preferredCommentColor: CSkinColor?
  public var preferredIndexColor: CSkinColor?
  public var textColor: CSkinColor?
  public var commentColor: CSkinColor?
  public var indexColor: CSkinColor?
  public var textFontSize: CSkinFontSize
  public var textFontWeight: CSkinFontWeight?
  public var commentFontSize: CSkinFontSize
  public var commentFontWeight: CSkinFontWeight?
  public var indexFontSize: CSkinFontSize
  public var indexFontWeight: CSkinFontWeight?

  public init(
    insets: CSkinInsets = .zero,
    backgroundCornerRadius: Double? = nil,
    highlightBackgroundColor: CSkinColor? = nil,
    preferredBackgroundColor: CSkinColor? = nil,
    preferredTextColor: CSkinColor? = nil,
    preferredCommentColor: CSkinColor? = nil,
    preferredIndexColor: CSkinColor? = nil,
    textColor: CSkinColor? = nil,
    commentColor: CSkinColor? = nil,
    indexColor: CSkinColor? = nil,
    textFontSize: CSkinFontSize = .points(14),
    textFontWeight: CSkinFontWeight? = nil,
    commentFontSize: CSkinFontSize = .points(12),
    commentFontWeight: CSkinFontWeight? = nil,
    indexFontSize: CSkinFontSize = .points(12),
    indexFontWeight: CSkinFontWeight? = nil
  ) {
    self.insets = insets
    self.backgroundCornerRadius = backgroundCornerRadius
    self.highlightBackgroundColor = highlightBackgroundColor
    self.preferredBackgroundColor = preferredBackgroundColor
    self.preferredTextColor = preferredTextColor
    self.preferredCommentColor = preferredCommentColor
    self.preferredIndexColor = preferredIndexColor
    self.textColor = textColor
    self.commentColor = commentColor
    self.indexColor = indexColor
    self.textFontSize = textFontSize
    self.textFontWeight = textFontWeight
    self.commentFontSize = commentFontSize
    self.commentFontWeight = commentFontWeight
    self.indexFontSize = indexFontSize
    self.indexFontWeight = indexFontWeight
  }
}

public struct CSkinFilterStateColors: Equatable, Hashable, Sendable {
  public var textColor: CSkinColor?
  public var backgroundColor: CSkinColor?

  public init(textColor: CSkinColor? = nil, backgroundColor: CSkinColor? = nil) {
    self.textColor = textColor
    self.backgroundColor = backgroundColor
  }
}

public struct CSkinFilterPartStyle: Equatable, Hashable, Sendable {
  public var fontSize: Double?
  public var textColor: CSkinColor?
  public var backgroundColor: CSkinColor?
  public var normal: CSkinFilterStateColors?
  public var selected: CSkinFilterStateColors?
  public var pressed: CSkinFilterStateColors?

  public init(
    fontSize: Double? = nil,
    textColor: CSkinColor? = nil,
    backgroundColor: CSkinColor? = nil,
    normal: CSkinFilterStateColors? = nil,
    selected: CSkinFilterStateColors? = nil,
    pressed: CSkinFilterStateColors? = nil
  ) {
    self.fontSize = fontSize
    self.textColor = textColor
    self.backgroundColor = backgroundColor
    self.normal = normal
    self.selected = selected
    self.pressed = pressed
  }

  public var effectiveNormalTextColor: CSkinColor? {
    normal?.textColor ?? textColor
  }

  public var effectiveNormalBackgroundColor: CSkinColor? {
    normal?.backgroundColor ?? backgroundColor
  }
}

public struct CSkinCandidateFilterPanelStyle: Equatable, Hashable, Sendable {
  /// Panel backdrop color. When `nil` (omitted), panel uses transparent Liquid Glass pass-through.
  public var backgroundColor: CSkinColor?
  public var textColor: CSkinColor?
  public var fontSize: Double?
  public var normal: CSkinFilterStateColors?
  public var selected: CSkinFilterStateColors?
  public var pressed: CSkinFilterStateColors?

  public var candidate: CSkinFilterPartStyle?
  public var stroke: CSkinFilterPartStyle?
  public var tool: CSkinFilterPartStyle?
  public var heading: CSkinFilterPartStyle?

  public init(
    backgroundColor: CSkinColor? = nil,
    textColor: CSkinColor? = nil,
    fontSize: Double? = nil,
    normal: CSkinFilterStateColors? = nil,
    selected: CSkinFilterStateColors? = nil,
    pressed: CSkinFilterStateColors? = nil,
    candidate: CSkinFilterPartStyle? = nil,
    stroke: CSkinFilterPartStyle? = nil,
    tool: CSkinFilterPartStyle? = nil,
    heading: CSkinFilterPartStyle? = nil
  ) {
    self.backgroundColor = backgroundColor
    self.textColor = textColor
    self.fontSize = fontSize
    self.normal = normal
    self.selected = selected
    self.pressed = pressed
    self.candidate = candidate
    self.stroke = stroke
    self.tool = tool
    self.heading = heading
  }

  public func resolvedCandidateStyle() -> CSkinFilterPartStyle {
    let baseNormal = CSkinFilterStateColors(
      textColor: candidate?.normal?.textColor ?? candidate?.textColor ?? normal?.textColor ?? textColor,
      backgroundColor: candidate?.normal?.backgroundColor ?? candidate?.backgroundColor ?? normal?.backgroundColor ?? backgroundColor
    )
    let baseSelected = CSkinFilterStateColors(
      textColor: candidate?.selected?.textColor ?? selected?.textColor ?? baseNormal.textColor,
      backgroundColor: candidate?.selected?.backgroundColor ?? selected?.backgroundColor
    )
    let basePressed = CSkinFilterStateColors(
      textColor: candidate?.pressed?.textColor ?? pressed?.textColor ?? baseNormal.textColor,
      backgroundColor: candidate?.pressed?.backgroundColor ?? pressed?.backgroundColor
    )
    return CSkinFilterPartStyle(
      fontSize: candidate?.fontSize ?? fontSize ?? 17,
      textColor: baseNormal.textColor,
      backgroundColor: baseNormal.backgroundColor,
      normal: baseNormal,
      selected: baseSelected,
      pressed: basePressed
    )
  }

  public func resolvedStrokeStyle() -> CSkinFilterPartStyle {
    let cand = resolvedCandidateStyle()
    let norm = CSkinFilterStateColors(
      textColor: stroke?.normal?.textColor ?? stroke?.textColor ?? cand.normal?.textColor,
      backgroundColor: stroke?.normal?.backgroundColor ?? stroke?.backgroundColor ?? cand.normal?.backgroundColor
    )
    let sel = CSkinFilterStateColors(
      textColor: stroke?.selected?.textColor ?? cand.selected?.textColor,
      backgroundColor: stroke?.selected?.backgroundColor ?? cand.selected?.backgroundColor
    )
    let prs = CSkinFilterStateColors(
      textColor: stroke?.pressed?.textColor ?? cand.pressed?.textColor,
      backgroundColor: stroke?.pressed?.backgroundColor ?? cand.pressed?.backgroundColor
    )
    return CSkinFilterPartStyle(
      fontSize: stroke?.fontSize ?? fontSize ?? 17,
      textColor: norm.textColor,
      backgroundColor: norm.backgroundColor,
      normal: norm,
      selected: sel,
      pressed: prs
    )
  }

  public func resolvedToolStyle() -> CSkinFilterPartStyle {
    let norm = CSkinFilterStateColors(
      textColor: tool?.normal?.textColor ?? tool?.textColor ?? normal?.textColor ?? textColor,
      backgroundColor: tool?.normal?.backgroundColor ?? tool?.backgroundColor ?? normal?.backgroundColor
    )
    let sel = CSkinFilterStateColors(
      textColor: tool?.selected?.textColor ?? selected?.textColor ?? norm.textColor,
      backgroundColor: tool?.selected?.backgroundColor ?? selected?.backgroundColor
    )
    let prs = CSkinFilterStateColors(
      textColor: tool?.pressed?.textColor ?? pressed?.textColor ?? norm.textColor,
      backgroundColor: tool?.pressed?.backgroundColor ?? pressed?.backgroundColor
    )
    return CSkinFilterPartStyle(
      fontSize: tool?.fontSize ?? fontSize ?? 15,
      textColor: norm.textColor,
      backgroundColor: norm.backgroundColor,
      normal: norm,
      selected: sel,
      pressed: prs
    )
  }

  public func resolvedHeadingStyle() -> CSkinFilterPartStyle {
    let norm = CSkinFilterStateColors(
      textColor: heading?.normal?.textColor ?? heading?.textColor ?? normal?.textColor ?? textColor,
      backgroundColor: heading?.normal?.backgroundColor ?? heading?.backgroundColor ?? normal?.backgroundColor
    )
    return CSkinFilterPartStyle(
      fontSize: heading?.fontSize ?? fontSize ?? 13,
      textColor: norm.textColor,
      backgroundColor: norm.backgroundColor,
      normal: norm,
      selected: nil,
      pressed: nil
    )
  }
}

public struct CSkinCandidateContextMenuItem: Equatable, Hashable, Sendable {
  public var name: String
  public var action: CSkinAction

  public init(name: String, action: CSkinAction) {
    self.name = name
    self.action = action
  }
}

// MARK: - Data Source Items

public enum CSkinDataSourceItem: Equatable, Hashable, Sendable {
  case text(label: String, value: String, styleName: String?)
  case action(label: String, action: CSkinAction, styleName: String?)

  public var label: String {
    switch self {
    case .text(let label, _, _): return label
    case .action(let label, _, _): return label
    }
  }

  public var styleName: String? {
    switch self {
    case .text(_, _, let s): return s
    case .action(_, _, let s): return s
    }
  }
}
