import Foundation

// MARK: - Layout AST (HStack = Row, VStack = Column, Cell = Leaf)

public indirect enum CSkinLayoutNode: Equatable, Hashable, Sendable {
  /// Horizontal row container. Sibling `HStack`s stack vertically and divide height;
  /// children inside an `HStack` flow left-to-right and divide width.
  case hStack(style: String?, subviews: [CSkinLayoutNode])
  /// Vertical column container. Sibling `VStack`s flow horizontally and divide width;
  /// children inside a `VStack` stack top-to-bottom and divide height.
  case vStack(style: String?, subviews: [CSkinLayoutNode])
  /// Leaf cell referencing a root style/button/collection node by name.
  case cell(String)
}

// MARK: - State Predicates (`states[].when`)

public struct CSkinRimeOptionPredicate: Equatable, Hashable, Sendable {
  public var name: String
  public var value: Bool

  public init(name: String, value: Bool = true) {
    self.name = name
    self.value = value
  }
}

public struct CSkinCustomStatePredicate: Equatable, Hashable, Sendable {
  public var key: String
  /// Normalized target values (`nil` represents off/unset/""/"false").
  /// Matches if current normalized state is contained in `expectedValues`.
  public var expectedValues: [String?]

  public init(key: String, expectedValues: [String?] = ["true"]) {
    self.key = key
    self.expectedValues = expectedValues.map { CSkinSetStatePayload.normalizeValue($0) }
  }
}

public struct CSkinStatePredicate: Equatable, Hashable, Sendable {
  public var rimeOption: CSkinRimeOptionPredicate?
  public var rimeSchemas: [String]?
  public var rimeSchemaNames: [String]?
  public var returnKeyTypes: [Int]?
  public var symbolicKeyboardLocked: Bool?
  public var emojiKeyboardLocked: Bool?
  public var lastActions: [CSkinAction]?
  public var skinState: CSkinCustomStatePredicate?
  public var hasText: Bool?
  public var returnKeyEnabled: Bool?

  public init(
    rimeOption: CSkinRimeOptionPredicate? = nil,
    rimeSchemas: [String]? = nil,
    rimeSchemaNames: [String]? = nil,
    returnKeyTypes: [Int]? = nil,
    symbolicKeyboardLocked: Bool? = nil,
    emojiKeyboardLocked: Bool? = nil,
    lastActions: [CSkinAction]? = nil,
    skinState: CSkinCustomStatePredicate? = nil,
    hasText: Bool? = nil,
    returnKeyEnabled: Bool? = nil
  ) {
    self.rimeOption = rimeOption
    self.rimeSchemas = rimeSchemas
    self.rimeSchemaNames = rimeSchemaNames
    self.returnKeyTypes = returnKeyTypes
    self.symbolicKeyboardLocked = symbolicKeyboardLocked
    self.emojiKeyboardLocked = emojiKeyboardLocked
    self.lastActions = lastActions
    self.skinState = skinState
    self.hasText = hasText
    self.returnKeyEnabled = returnKeyEnabled
  }

  /// Empty `when: {}` is invalid and never matches.
  public var isEmpty: Bool {
    rimeOption == nil
      && rimeSchemas == nil
      && rimeSchemaNames == nil
      && returnKeyTypes == nil
      && symbolicKeyboardLocked == nil
      && emojiKeyboardLocked == nil
      && lastActions == nil
      && skinState == nil
      && hasText == nil
      && returnKeyEnabled == nil
  }
}

// MARK: - State Override Block (Shallow Merge + YAML `~` Clear Semantics)

public final class CSkinStateOverrideBox: Equatable, Sendable {
  public let value: CSkinStateOverride

  public init(_ value: CSkinStateOverride) {
    self.value = value
  }

  public static func == (lhs: CSkinStateOverrideBox, rhs: CSkinStateOverrideBox) -> Bool {
    lhs.value == rhs.value
  }
}

public struct CSkinStateOverride: Equatable, Sendable {
  /// Only honored on top-level `split` override.
  public var size: CSkinPatchValue<CSkinSize>
  public var backgroundStyle: CSkinPatchValue<String>
  public var foregroundStyle: CSkinPatchValue<[String]>
  public var swipeUpForegroundStyle: CSkinPatchValue<[String]>
  public var swipeDownForegroundStyle: CSkinPatchValue<[String]>
  public var hintStyle: CSkinPatchValue<String>
  public var hintSymbolsStyle: CSkinPatchValue<String>
  public var hintSymbolsGridStyle: CSkinPatchValue<String>
  public var animation: CSkinPatchValue<[String]>
  public var disabled: CSkinPatchValue<Bool>

  public var action: CSkinPatchValue<CSkinAction>
  public var repeatAction: CSkinPatchValue<CSkinAction>
  public var swipeUpAction: CSkinPatchValue<CSkinAction>
  public var swipeDownAction: CSkinPatchValue<CSkinAction>

  /// Nested split override inside a state block or states[] rule.
  public var split: CSkinStateOverrideBox?

  /// Case / preediting blocks allowed inside a `states[]` item (take precedence over outer blocks).
  public var uppercased: CSkinStateOverrideBox?
  public var capsLocked: CSkinStateOverrideBox?
  public var preediting: CSkinStateOverrideBox?

  public init(
    size: CSkinPatchValue<CSkinSize> = .unchanged,
    backgroundStyle: CSkinPatchValue<String> = .unchanged,
    foregroundStyle: CSkinPatchValue<[String]> = .unchanged,
    swipeUpForegroundStyle: CSkinPatchValue<[String]> = .unchanged,
    swipeDownForegroundStyle: CSkinPatchValue<[String]> = .unchanged,
    hintStyle: CSkinPatchValue<String> = .unchanged,
    hintSymbolsStyle: CSkinPatchValue<String> = .unchanged,
    hintSymbolsGridStyle: CSkinPatchValue<String> = .unchanged,
    animation: CSkinPatchValue<[String]> = .unchanged,
    disabled: CSkinPatchValue<Bool> = .unchanged,
    action: CSkinPatchValue<CSkinAction> = .unchanged,
    repeatAction: CSkinPatchValue<CSkinAction> = .unchanged,
    swipeUpAction: CSkinPatchValue<CSkinAction> = .unchanged,
    swipeDownAction: CSkinPatchValue<CSkinAction> = .unchanged,
    split: CSkinStateOverrideBox? = nil,
    uppercased: CSkinStateOverrideBox? = nil,
    capsLocked: CSkinStateOverrideBox? = nil,
    preediting: CSkinStateOverrideBox? = nil
  ) {
    self.size = size
    self.backgroundStyle = backgroundStyle
    self.foregroundStyle = foregroundStyle
    self.swipeUpForegroundStyle = swipeUpForegroundStyle
    self.swipeDownForegroundStyle = swipeDownForegroundStyle
    self.hintStyle = hintStyle
    self.hintSymbolsStyle = hintSymbolsStyle
    self.hintSymbolsGridStyle = hintSymbolsGridStyle
    self.animation = animation
    self.disabled = disabled
    self.action = action
    self.repeatAction = repeatAction
    self.swipeUpAction = swipeUpAction
    self.swipeDownAction = swipeDownAction
    self.split = split
    self.uppercased = uppercased
    self.capsLocked = capsLocked
    self.preediting = preediting
  }

  public var isEmpty: Bool {
    size == .unchanged
      && backgroundStyle == .unchanged
      && foregroundStyle == .unchanged
      && swipeUpForegroundStyle == .unchanged
      && swipeDownForegroundStyle == .unchanged
      && hintStyle == .unchanged
      && hintSymbolsStyle == .unchanged
      && hintSymbolsGridStyle == .unchanged
      && animation == .unchanged
      && disabled == .unchanged
      && action == .unchanged
      && repeatAction == .unchanged
      && swipeUpAction == .unchanged
      && swipeDownAction == .unchanged
      && split == nil
      && uppercased == nil
      && capsLocked == nil
      && preediting == nil
  }
}

public struct CSkinStateRule: Equatable, Sendable {
  public var when: CSkinStatePredicate
  public var override: CSkinStateOverride

  public init(when: CSkinStatePredicate, override: CSkinStateOverride) {
    self.when = when
    self.override = override
  }
}

// MARK: - Button & Collection Nodes

public struct CSkinButtonNode: Equatable, Sendable {
  public var name: String
  public var size: CSkinSize?
  public var bounds: CSkinBounds?
  public var insets: CSkinInsets

  public var backgroundStyle: String?
  public var foregroundStyle: [String]
  public var swipeUpForegroundStyle: [String]
  public var swipeDownForegroundStyle: [String]
  public var hintStyle: String?
  public var hintSymbolsStyle: String?
  public var hintSymbolsGridStyle: String?
  public var animation: [String]
  public var disabled: Bool

  public var action: CSkinAction?
  public var repeatAction: CSkinAction?
  public var swipeUpAction: CSkinAction?
  public var swipeDownAction: CSkinAction?

  /// Schema v2 4-layer state overrides.
  public var split: CSkinStateOverride?
  public var states: [CSkinStateRule]
  public var uppercased: CSkinStateOverride?
  public var capsLocked: CSkinStateOverride?
  public var preediting: CSkinStateOverride?

  /// Optional subClassifiedSymbols badge styling when button is used as a `cellStyle`.
  public var badgeFontSize: Int?
  public var badgeNormalColor: CSkinColor?
  public var badgeHighlightColor: CSkinColor?

  public init(
    name: String,
    size: CSkinSize? = nil,
    bounds: CSkinBounds? = nil,
    insets: CSkinInsets = .zero,
    backgroundStyle: String? = nil,
    foregroundStyle: [String] = [],
    swipeUpForegroundStyle: [String] = [],
    swipeDownForegroundStyle: [String] = [],
    hintStyle: String? = nil,
    hintSymbolsStyle: String? = nil,
    hintSymbolsGridStyle: String? = nil,
    animation: [String] = [],
    disabled: Bool = false,
    action: CSkinAction? = nil,
    repeatAction: CSkinAction? = nil,
    swipeUpAction: CSkinAction? = nil,
    swipeDownAction: CSkinAction? = nil,
    split: CSkinStateOverride? = nil,
    states: [CSkinStateRule] = [],
    uppercased: CSkinStateOverride? = nil,
    capsLocked: CSkinStateOverride? = nil,
    preediting: CSkinStateOverride? = nil,
    badgeFontSize: Int? = nil,
    badgeNormalColor: CSkinColor? = nil,
    badgeHighlightColor: CSkinColor? = nil
  ) {
    self.name = name
    self.size = size
    self.bounds = bounds
    self.insets = insets
    self.backgroundStyle = backgroundStyle
    self.foregroundStyle = foregroundStyle
    self.swipeUpForegroundStyle = swipeUpForegroundStyle
    self.swipeDownForegroundStyle = swipeDownForegroundStyle
    self.hintStyle = hintStyle
    self.hintSymbolsStyle = hintSymbolsStyle
    self.hintSymbolsGridStyle = hintSymbolsGridStyle
    self.animation = animation
    self.disabled = disabled
    self.action = action
    self.repeatAction = repeatAction
    self.swipeUpAction = swipeUpAction
    self.swipeDownAction = swipeDownAction
    self.split = split
    self.states = states
    self.uppercased = uppercased
    self.capsLocked = capsLocked
    self.preediting = preediting
    self.badgeFontSize = badgeFontSize
    self.badgeNormalColor = badgeNormalColor
    self.badgeHighlightColor = badgeHighlightColor
  }
}

public struct CSkinCollectionNode: Equatable, Sendable {
  public var name: String
  public var type: CSkinCellType
  public var size: CSkinSize?
  public var backgroundStyle: String?
  public var insets: CSkinInsets
  public var cellStyle: String?
  public var dataSource: String?
  public var displaySeparatorLine: Bool
  public var separatorLineColor: CSkinColor?
  public var separatorColor: CSkinColor?
  public var maximumRow: Int?
  public var maximumColumn: Int?
  public var maxColumns: Int?
  public var maxRows: Int?
  public var contentRightToLeft: Bool
  public var interCellSpacing: Double?
  public var candidateStyle: String?

  public init(
    name: String,
    type: CSkinCellType,
    size: CSkinSize? = nil,
    backgroundStyle: String? = nil,
    insets: CSkinInsets = .zero,
    cellStyle: String? = nil,
    dataSource: String? = nil,
    displaySeparatorLine: Bool? = nil,
    separatorLineColor: CSkinColor? = nil,
    separatorColor: CSkinColor? = nil,
    maximumRow: Int? = nil,
    maximumColumn: Int? = nil,
    maxColumns: Int? = nil,
    maxRows: Int? = nil,
    contentRightToLeft: Bool = false,
    interCellSpacing: Double? = nil,
    candidateStyle: String? = nil
  ) {
    self.name = name
    self.type = type
    self.size = size
    self.backgroundStyle = backgroundStyle
    self.insets = insets
    self.cellStyle = cellStyle
    self.dataSource = dataSource
    if let explicit = displaySeparatorLine {
      self.displaySeparatorLine = explicit
    } else {
      switch type {
      case .numericSymbols, .subClassifiedSymbols, .categorySymbols, .t9Symbols:
        self.displaySeparatorLine = true
      default:
        self.displaySeparatorLine = false
      }
    }
    self.separatorLineColor = separatorLineColor
    self.separatorColor = separatorColor
    self.maximumRow = maximumRow
    self.maximumColumn = maximumColumn
    self.maxColumns = maxColumns
    self.maxRows = maxRows
    self.contentRightToLeft = contentRightToLeft
    self.interCellSpacing = interCellSpacing
    self.candidateStyle = candidateStyle
  }
}

/// Resolved pairing of `classifiedSymbols` category list and `subClassifiedSymbols` sub-grid (used by `kaomoji`).
public struct CSkinSubClassifiedSymbols: Equatable, Sendable {
  public var categoriesNode: CSkinCollectionNode
  public var subGridNode: CSkinCollectionNode
  public var categories: [CSkinDataSourceItem]
  /// Maps category title -> items dynamically resolved from the keyboard YAML root dictionary (`root[categoryTitle]`).
  public var itemsByCategory: [String: [CSkinDataSourceItem]]

  public init(
    categoriesNode: CSkinCollectionNode,
    subGridNode: CSkinCollectionNode,
    categories: [CSkinDataSourceItem],
    itemsByCategory: [String: [CSkinDataSourceItem]]
  ) {
    self.categoriesNode = categoriesNode
    self.subGridNode = subGridNode
    self.categories = categories
    self.itemsByCategory = itemsByCategory
  }

  public func items(forCategoryIndex index: Int) -> [CSkinDataSourceItem] {
    guard index >= 0, index < categories.count else { return [] }
    let key = categories[index].label
    return itemsByCategory[key] ?? []
  }
}

// MARK: - Complete Parsed Keyboard File (`<light|dark>/<name>.yaml`)

public struct CSkinKeyboardLayout: Equatable, Sendable {
  public var preeditHeight: CSkinLength
  public var toolbarHeight: CSkinLength
  public var keyboardHeight: CSkinLength

  public var preeditStyle: CSkinRegionStyle?
  public var toolbarStyle: CSkinRegionStyle?
  public var toolbarLayout: [CSkinLayoutNode]
  public var keyboardStyle: CSkinRegionStyle?
  public var keyboardLayout: [CSkinLayoutNode]
  public var horizontalCandidatesStyle: CSkinRegionStyle?
  public var horizontalCandidatesLayout: [CSkinLayoutNode]
  public var candidateFilterPanelStyle: CSkinCandidateFilterPanelStyle?
  public var verticalCandidatesStyle: CSkinRegionStyle?
  public var verticalCandidatesLayout: [CSkinLayoutNode]
  public var candidateContextMenu: [CSkinCandidateContextMenuItem]

  public var floatTargetScale: CSkinScale2D
  public var floatKeyboardAlpha: Double
  public var floatKeyboardLockedState: Bool

  // Flat root lookup tables
  public var subStyles: [String: CSkinButtonStyle]
  public var preeditForegroundStyles: [String: CSkinPreeditForegroundStyle]
  public var buttons: [String: CSkinButtonNode]
  public var collections: [String: CSkinCollectionNode]
  public var containerSizes: [String: CSkinSize]
  public var hints: [String: CSkinHintStyle]
  public var hintSymbols: [String: CSkinHintSymbolsStyle]
  public var hintSymbolGrids: [String: CSkinHintSymbolsGridStyle]
  public var animations: [String: CSkinAnimation]
  public var candidateStyles: [String: CSkinCandidateStyle]
  public var dataSources: [String: [CSkinDataSourceItem]]

  public init(
    preeditHeight: CSkinLength,
    toolbarHeight: CSkinLength,
    keyboardHeight: CSkinLength,
    preeditStyle: CSkinRegionStyle? = nil,
    toolbarStyle: CSkinRegionStyle? = nil,
    toolbarLayout: [CSkinLayoutNode] = [],
    keyboardStyle: CSkinRegionStyle? = nil,
    keyboardLayout: [CSkinLayoutNode] = [],
    horizontalCandidatesStyle: CSkinRegionStyle? = nil,
    horizontalCandidatesLayout: [CSkinLayoutNode] = [],
    candidateFilterPanelStyle: CSkinCandidateFilterPanelStyle? = nil,
    verticalCandidatesStyle: CSkinRegionStyle? = nil,
    verticalCandidatesLayout: [CSkinLayoutNode] = [],
    candidateContextMenu: [CSkinCandidateContextMenuItem] = [],
    floatTargetScale: CSkinScale2D = CSkinScale2D(uniform: 0.8),
    floatKeyboardAlpha: Double = 0.95,
    floatKeyboardLockedState: Bool = false,
    subStyles: [String: CSkinButtonStyle] = [:],
    preeditForegroundStyles: [String: CSkinPreeditForegroundStyle] = [:],
    buttons: [String: CSkinButtonNode] = [:],
    collections: [String: CSkinCollectionNode] = [:],
    containerSizes: [String: CSkinSize] = [:],
    hints: [String: CSkinHintStyle] = [:],
    hintSymbols: [String: CSkinHintSymbolsStyle] = [:],
    hintSymbolGrids: [String: CSkinHintSymbolsGridStyle] = [:],
    animations: [String: CSkinAnimation] = [:],
    candidateStyles: [String: CSkinCandidateStyle] = [:],
    dataSources: [String: [CSkinDataSourceItem]] = [:]
  ) {
    self.preeditHeight = preeditHeight
    self.toolbarHeight = toolbarHeight
    self.keyboardHeight = keyboardHeight
    self.preeditStyle = preeditStyle
    self.toolbarStyle = toolbarStyle
    self.toolbarLayout = toolbarLayout
    self.keyboardStyle = keyboardStyle
    self.keyboardLayout = keyboardLayout
    self.horizontalCandidatesStyle = horizontalCandidatesStyle
    self.horizontalCandidatesLayout = horizontalCandidatesLayout
    self.candidateFilterPanelStyle = candidateFilterPanelStyle
    self.verticalCandidatesStyle = verticalCandidatesStyle
    self.verticalCandidatesLayout = verticalCandidatesLayout
    self.candidateContextMenu = candidateContextMenu
    self.floatTargetScale = floatTargetScale
    self.floatKeyboardAlpha = floatKeyboardAlpha
    self.floatKeyboardLockedState = floatKeyboardLockedState
    self.subStyles = subStyles
    self.preeditForegroundStyles = preeditForegroundStyles
    self.buttons = buttons
    self.collections = collections
    self.containerSizes = containerSizes
    self.hints = hints
    self.hintSymbols = hintSymbols
    self.hintSymbolGrids = hintSymbolGrids
    self.animations = animations
    self.candidateStyles = candidateStyles
    self.dataSources = dataSources
  }

  /// Resolves the paired `classifiedSymbols` + `subClassifiedSymbols` data (e.g. `kaomoji`)
  /// by matching `subGrid` with the keyboard's `classifiedSymbols` list and dynamically looking up
  /// `dataSources[category.label]` for every category.
  public func resolveSubClassifiedSymbols() -> CSkinSubClassifiedSymbols? {
    guard
      let categoriesNode = collections.values.first(where: { $0.type == .classifiedSymbols }),
      let subGridNode = collections.values.first(where: { $0.type == .subClassifiedSymbols })
    else { return nil }

    let categories: [CSkinDataSourceItem]
    if let dsName = categoriesNode.dataSource {
      categories = dataSources[dsName] ?? []
    } else {
      categories = []
    }

    var map: [String: [CSkinDataSourceItem]] = [:]
    for cat in categories {
      if let explicitDS = subGridNode.dataSource, let items = dataSources[explicitDS] {
        map[cat.label] = items
      } else if let dynamicItems = dataSources[cat.label] {
        map[cat.label] = dynamicItems
      }
    }

    return CSkinSubClassifiedSymbols(
      categoriesNode: categoriesNode,
      subGridNode: subGridNode,
      categories: categories,
      itemsByCategory: map
    )
  }

  /// Looks up the convention-named `predictCloseButton` if provided by the skin.
  public var predictCloseButton: CSkinButtonNode? {
    buttons["predictCloseButton"]
  }

  /// Resolves the effective `CSkinPreeditForegroundStyle` (last entry in `preeditStyle.foregroundStyleNames`).
  public var resolvedPreeditForegroundStyle: CSkinPreeditForegroundStyle? {
    guard let lastName = preeditStyle?.foregroundStyleNames.last else { return nil }
    return preeditForegroundStyles[lastName]
  }

  /// Resolves the `CSkinCandidateStyle` of the primary `horizontalCandidates` collection node.
  public var resolvedHorizontalCandidateStyle: CSkinCandidateStyle? {
    guard
      let node = collections.values.first(where: { $0.type == .horizontalCandidates }),
      let styleName = node.candidateStyle
    else { return nil }
    return candidateStyles[styleName]
  }
}
