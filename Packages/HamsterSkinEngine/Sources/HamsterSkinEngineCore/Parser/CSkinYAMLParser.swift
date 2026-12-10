import Foundation
import Yams

public enum CSkinParseError: Error, LocalizedError, Equatable, Sendable {
  case invalidYAML(file: String, reason: String)
  case expectedMapping(file: String)
  case missingRequiredField(file: String, field: String)
  case unsupportedSchemaVersion(Int)
  case forbiddenV1DeviceKey(keyboardType: String, deviceKey: String)
  case invalidLayoutStructure(file: String, path: String, reason: String)

  public var errorDescription: String? {
    switch self {
    case .invalidYAML(let file, let reason):
      return "YAML syntax error in \(file): \(reason)"
    case .expectedMapping(let file):
      return "Expected root YAML mapping in \(file)"
    case .missingRequiredField(let file, let field):
      return "Missing required field '\(field)' in \(file)"
    case .unsupportedSchemaVersion(let version):
      return "Unsupported skin schemaVersion: \(version) (Schema v2 required)"
    case .forbiddenV1DeviceKey(let kb, let key):
      return "Schema v2 forbids v1 device key '\(key)' in config.yaml/\(kb)"
    case .invalidLayoutStructure(let file, let path, let reason):
      return "Invalid layout in \(file) at \(path): \(reason)"
    }
  }
}

/// Pure-Swift Schema v2 YAML parser built directly on `Yams.compose(yaml:)` AST nodes.
/// Accurately preserves:
/// - YAML anchors & `<<` merge keys (while enforcing the 12 non-merge keys)
/// - Explicit YAML null (`~`/`null`) vs omitted keys for state override clearing
/// - Single/double-quoted empty strings `''` vs unquoted `~`
/// - Unicode hair spaces (`\u200A`) in T9 key labels
public enum CSkinYAMLParser {
  /// Keys that MUST NOT inherit through YAML merge key `<<` per Schema v2 spec.
  public static let nonMergeKeys: Set<String> = [
    "maxColumns",
    "maxRows",
    "contentRightToLeft",
    "colorLocation",
    "colorStartPoint",
    "colorEndPoint",
    "colorGradientType",
    "shadowOpacity",
    "type",
    "floatKeyboardAlpha",
    "floatKeyboardLockedState",
    "floatTargetScale",
  ]

  public static let configMetaKeys: Set<String> = [
    "schemaVersion", "name", "author", "fontFace", "keySound",
  ]

  public static let structuralRootKeys: Set<String> = [
    "preeditHeight",
    "toolbarHeight",
    "keyboardHeight",
    "preeditStyle",
    "toolbarStyle",
    "toolbarLayout",
    "keyboardStyle",
    "keyboardLayout",
    "horizontalCandidatesStyle",
    "horizontalCandidatesLayout",
    "candidateFilterPanelStyle",
    "verticalCandidatesStyle",
    "verticalCandidatesLayout",
    "candidateContextMenu",
    "floatTargetScale",
    "floatKeyboardAlpha",
    "floatKeyboardLockedState",
  ]

  // MARK: - Public Entry Points

  public static func parseConfig(yaml: String, fileName: String = "config.yaml") throws -> CSkinConfig {
    let root = try composeRootMapping(yaml: yaml, fileName: fileName)

    guard let versionNode = lookup("schemaVersion", in: root), let version = asInt(versionNode) else {
      throw CSkinParseError.missingRequiredField(file: fileName, field: "schemaVersion")
    }
    guard version >= 2 else {
      throw CSkinParseError.unsupportedSchemaVersion(version)
    }

    let name = lookup("name", in: root).flatMap(asString)
    let author = lookup("author", in: root).flatMap(asString)

    var keyboards: [String: CSkinKeyboardEntry] = [:]
    for (kNode, vNode) in flattenedPairs(of: root) {
      guard let key = asString(kNode), !configMetaKeys.contains(key) else { continue }
      guard case .mapping(let kbMap) = vNode else { continue }

      if lookup("iPhone", in: kbMap) != nil {
        throw CSkinParseError.forbiddenV1DeviceKey(keyboardType: key, deviceKey: "iPhone")
      }
      if lookup("iPad", in: kbMap) != nil {
        throw CSkinParseError.forbiddenV1DeviceKey(keyboardType: key, deviceKey: "iPad")
      }

      let phone = lookup("phone", in: kbMap).flatMap(parseDeviceEntry)
      let pad = lookup("pad", in: kbMap).flatMap(parseDeviceEntry)
      keyboards[key] = CSkinKeyboardEntry(phone: phone, pad: pad)
    }

    var fontFaces: [CSkinFontFace] = []
    if let ffNode = lookup("fontFace", in: root), case .sequence(let seq) = ffNode {
      for item in seq {
        guard case .mapping(let map) = item else { continue }
        let url = lookup("url", in: map).flatMap(asString) ?? ""
        let fontName = lookup("name", in: map).flatMap(asString) ?? ""
        var ranges: [CSkinUnicodeRange] = []
        if let rNode = lookup("ranges", in: map), case .sequence(let rSeq) = rNode {
          for rItem in rSeq {
            if case .mapping(let rMap) = rItem,
               let loc = lookup("location", in: rMap).flatMap(asInt),
               let len = lookup("length", in: rMap).flatMap(asInt)
            {
              ranges.append(CSkinUnicodeRange(location: loc, length: len))
            }
          }
        }
        if !url.isEmpty || !fontName.isEmpty {
          fontFaces.append(CSkinFontFace(url: url, name: fontName, ranges: ranges))
        }
      }
    }

    var keySound: CSkinKeySound?
    if let ksNode = lookup("keySound", in: root), case .mapping(let ksMap) = ksNode {
      let input = lookup("input", in: ksMap).flatMap(asString)
      let delete = lookup("delete", in: ksMap).flatMap(asString)
      let system = lookup("system", in: ksMap).flatMap(asString)
      var soundActions: [CSkinKeySoundAction] = []
      if let actNode = lookup("actions", in: ksMap), case .sequence(let aSeq) = actNode {
        for item in aSeq {
          guard case .mapping(let aMap) = item,
                let rawAct = lookup("action", in: aMap),
                let action = parseAction(rawAct),
                let url = lookup("url", in: aMap).flatMap(asString), !url.isEmpty
          else { continue }
          soundActions.append(CSkinKeySoundAction(action: action, url: url))
        }
      }
      keySound = CSkinKeySound(input: input, delete: delete, system: system, actions: soundActions)
    }

    return CSkinConfig(
      schemaVersion: version,
      name: name,
      author: author,
      keyboards: keyboards,
      fontFace: fontFaces,
      keySound: keySound
    )
  }

  public static func parseSpriteAtlas(yaml: String, fileName: String = "atlas.yaml") throws -> CSkinSpriteAtlas {
    let root = try composeRootMapping(yaml: yaml, fileName: fileName)
    var entries: [String: CSkinSpriteEntry] = [:]
    for (kNode, vNode) in flattenedPairs(of: root) {
      guard let name = asString(kNode), case .mapping(let map) = vNode else { continue }
      guard let rectNode = lookup("rect", in: map), let rect = parseRect(rectNode) else { continue }
      let insets = lookup("insets", in: map).flatMap(parseInsets) ?? .zero
      entries[name] = CSkinSpriteEntry(rect: rect, insets: insets)
    }
    return CSkinSpriteAtlas(entries: entries)
  }

  public static func parseKeyboardLayout(yaml: String, fileName: String = "keyboard.yaml") throws -> CSkinKeyboardLayout {
    let root = try composeRootMapping(yaml: yaml, fileName: fileName)

    guard let preeditHeight = lookup("preeditHeight", in: root).flatMap(parseLength) else {
      throw CSkinParseError.missingRequiredField(file: fileName, field: "preeditHeight")
    }
    guard let toolbarHeight = lookup("toolbarHeight", in: root).flatMap(parseLength) else {
      throw CSkinParseError.missingRequiredField(file: fileName, field: "toolbarHeight")
    }
    guard let keyboardHeight = lookup("keyboardHeight", in: root).flatMap(parseLength) else {
      throw CSkinParseError.missingRequiredField(file: fileName, field: "keyboardHeight")
    }

    let preeditStyle = lookup("preeditStyle", in: root).flatMap(parseRegionStyle)
    let toolbarStyle = lookup("toolbarStyle", in: root).flatMap(parseRegionStyle)
    let keyboardStyle = lookup("keyboardStyle", in: root).flatMap(parseRegionStyle)
    let horizontalCandidatesStyle = lookup("horizontalCandidatesStyle", in: root).flatMap(parseRegionStyle)
    let verticalCandidatesStyle = lookup("verticalCandidatesStyle", in: root).flatMap(parseRegionStyle)

    let toolbarLayout = try parseLayout(lookup("toolbarLayout", in: root), fileName: fileName, path: "toolbarLayout")
    let keyboardLayout = try parseLayout(lookup("keyboardLayout", in: root), fileName: fileName, path: "keyboardLayout")
    let horizontalCandidatesLayout = try parseLayout(
      lookup("horizontalCandidatesLayout", in: root),
      fileName: fileName,
      path: "horizontalCandidatesLayout"
    )
    let verticalCandidatesLayout = try parseLayout(
      lookup("verticalCandidatesLayout", in: root),
      fileName: fileName,
      path: "verticalCandidatesLayout"
    )

    let candidateFilterPanelStyle = lookup("candidateFilterPanelStyle", in: root).flatMap(parseCandidateFilterPanelStyle)
    let candidateContextMenu = parseCandidateContextMenu(lookup("candidateContextMenu", in: root))

    let floatTargetScale = lookup("floatTargetScale", in: root).flatMap(parseScale2D) ?? CSkinScale2D(uniform: 0.8)
    let floatKeyboardAlpha = lookup("floatKeyboardAlpha", in: root).flatMap(asDouble) ?? 0.95
    let floatKeyboardLockedState = lookup("floatKeyboardLockedState", in: root).flatMap(asBool) ?? false

    // Identify names explicitly referenced as preedit foregrounds or candidate styles
    let preeditFgNames = Set(preeditStyle?.foregroundStyleNames ?? [])

    var subStyles: [String: CSkinButtonStyle] = [:]
    var preeditForegroundStyles: [String: CSkinPreeditForegroundStyle] = [:]
    var buttons: [String: CSkinButtonNode] = [:]
    var collections: [String: CSkinCollectionNode] = [:]
    var containerSizes: [String: CSkinSize] = [:]
    var hints: [String: CSkinHintStyle] = [:]
    var hintSymbols: [String: CSkinHintSymbolsStyle] = [:]
    var hintSymbolGrids: [String: CSkinHintSymbolsGridStyle] = [:]
    var animations: [String: CSkinAnimation] = [:]
    var candidateStyles: [String: CSkinCandidateStyle] = [:]
    var dataSources: [String: [CSkinDataSourceItem]] = [:]

    // First pass: gather sequences as dataSources & map nodes into typed tables
    var referencedHintNames = Set<String>()
    var referencedCandidateStyleNames = Set<String>()

    let rootEntries = flattenedPairs(of: root)

    // Pre-scan for candidateStyle / hintStyle references so we can classify nodes accurately
    for (kNode, vNode) in rootEntries {
      guard let name = asString(kNode), !structuralRootKeys.contains(name), !name.hasPrefix("_") else { continue }
      guard case .mapping(let map) = vNode else { continue }
      if let cs = lookup("candidateStyle", in: map).flatMap(asString) {
        referencedCandidateStyleNames.insert(cs)
      }
      if let hs = lookup("hintStyle", in: map).flatMap(asString) {
        referencedHintNames.insert(hs)
      }
    }

    for (kNode, vNode) in rootEntries {
      guard let name = asString(kNode), !structuralRootKeys.contains(name), !name.hasPrefix("_") else { continue }

      if case .sequence(let seq) = vNode {
        dataSources[name] = parseDataSourceArray(seq)
        continue
      }

      guard case .mapping(let map) = vNode else { continue }

      // Always record size if present (container styles like colLeftStyle / topStripRowStyle)
      if let sz = lookup("size", in: map).flatMap(parseSize) {
        containerSizes[name] = sz
      }

      // 1. Preedit foreground style (special node using `textColor` instead of `normalColor`)
      if preeditFgNames.contains(name) || lookup("textColor", in: map) != nil {
        let fg = CSkinPreeditForegroundStyle(
          fontSize: lookup("fontSize", in: map).flatMap(parseFontSize),
          fontWeight: lookup("fontWeight", in: map).flatMap(asString).flatMap(CSkinFontWeight.init(rawValue:)),
          textColor: lookup("textColor", in: map).flatMap(parseColor) ?? lookup("normalColor", in: map).flatMap(parseColor)
        )
        preeditForegroundStyles[name] = fg
      }

      // 2. Animation node
      if let anim = parseAnimation(map) {
        animations[name] = anim
        continue
      }

      // 3. Sub-style node (`buttonStyleType`)
      if let subStyle = parseSubStyle(map) {
        subStyles[name] = subStyle
        continue
      }

      // 4. Candidate cell style
      if referencedCandidateStyleNames.contains(name)
        || lookup("preferredBackgroundColor", in: map) != nil
        || lookup("textFontSize", in: map) != nil
      {
        candidateStyles[name] = parseCandidateStyle(map)
        continue
      }

      // 5. Hint symbols grid
      if lookup("symbolRows", in: map) != nil {
        if let grid = parseHintSymbolsGridStyle(map) {
          hintSymbolGrids[name] = grid
        }
        continue
      }

      // 6. Hint symbols single row
      if lookup("symbolStyles", in: map) != nil {
        if let row = parseHintSymbolsStyle(map) {
          hintSymbols[name] = row
        }
        continue
      }

      // 7. Short-press hint bubble
      if referencedHintNames.contains(name) {
        hints[name] = CSkinHintStyle(
          size: lookup("size", in: map).flatMap(parseSize),
          backgroundStyle: lookup("backgroundStyle", in: map).flatMap(asString),
          foregroundStyleNames: parseStringOrArray(lookup("foregroundStyle", in: map)),
          checkIfOverflowsParentHeight: lookup("checkIfOverflowsParentHeight", in: map).flatMap(asBool) ?? true
        )
        // Also store as button if referenced directly
      }

      // 8. Collection view node (`type` != `button`)
      if let rawType = lookup("type", in: map).flatMap(asString),
         let cellType = CSkinCellType(rawValue: rawType),
         cellType != .button
      {
        collections[name] = parseCollectionNode(name: name, type: cellType, map: map)
        continue
      }

      // 9. Button node (`type: button` or omitted)
      buttons[name] = parseButtonNode(name: name, map: map)
    }

    return CSkinKeyboardLayout(
      preeditHeight: preeditHeight,
      toolbarHeight: toolbarHeight,
      keyboardHeight: keyboardHeight,
      preeditStyle: preeditStyle,
      toolbarStyle: toolbarStyle,
      toolbarLayout: toolbarLayout,
      keyboardStyle: keyboardStyle,
      keyboardLayout: keyboardLayout,
      horizontalCandidatesStyle: horizontalCandidatesStyle,
      horizontalCandidatesLayout: horizontalCandidatesLayout,
      candidateFilterPanelStyle: candidateFilterPanelStyle,
      verticalCandidatesStyle: verticalCandidatesStyle,
      verticalCandidatesLayout: verticalCandidatesLayout,
      candidateContextMenu: candidateContextMenu,
      floatTargetScale: floatTargetScale,
      floatKeyboardAlpha: floatKeyboardAlpha,
      floatKeyboardLockedState: floatKeyboardLockedState,
      subStyles: subStyles,
      preeditForegroundStyles: preeditForegroundStyles,
      buttons: buttons,
      collections: collections,
      containerSizes: containerSizes,
      hints: hints,
      hintSymbols: hintSymbols,
      hintSymbolGrids: hintSymbolGrids,
      animations: animations,
      candidateStyles: candidateStyles,
      dataSources: dataSources
    )
  }

  // MARK: - Core YAML AST Helpers

  private static func composeRootMapping(yaml: String, fileName: String) throws -> Node.Mapping {
    let composed: Node?
    do {
      composed = try Yams.compose(yaml: yaml)
    } catch {
      throw CSkinParseError.invalidYAML(file: fileName, reason: error.localizedDescription)
    }
    guard let node = composed, case .mapping(let map) = node else {
      throw CSkinParseError.expectedMapping(file: fileName)
    }
    return map
  }

  /// Resolves a key in a YAML mapping, honoring `<<` merge keys except for the 12 `nonMergeKeys`.
  private static func lookup(_ key: String, in map: Node.Mapping) -> Node? {
    for (k, v) in map {
      if asString(k) == key {
        return v
      }
    }
    guard !nonMergeKeys.contains(key) else { return nil }
    for (k, v) in map {
      if asString(k) == "<<" {
        if let found = lookupInMergeNode(key, mergeNode: v) {
          return found
        }
      }
    }
    return nil
  }

  private static func lookupInMergeNode(_ key: String, mergeNode: Node) -> Node? {
    switch mergeNode {
    case .mapping(let mergedMap):
      return lookup(key, in: mergedMap)
    case .sequence(let seq):
      for item in seq {
        if case .mapping(let mergedMap) = item, let found = lookup(key, in: mergedMap) {
          return found
        }
      }
      return nil
    default:
      return nil
    }
  }

  /// Returns all key/value pairs in a mapping (including merged keys from `<<`, with own keys winning).
  private static func flattenedPairs(of map: Node.Mapping) -> [(Node, Node)] {
    var result: [(Node, Node)] = []
    var seen = Set<String>()

    for (k, v) in map {
      guard let ks = asString(k), ks != "<<" else { continue }
      if !seen.contains(ks) {
        seen.insert(ks)
        result.append((k, v))
      }
    }
    for (k, v) in map where asString(k) == "<<" {
      let mergeMaps: [Node.Mapping]
      switch v {
      case .mapping(let m): mergeMaps = [m]
      case .sequence(let seq):
        mergeMaps = seq.compactMap {
          if case .mapping(let m) = $0 { return m }
          return nil
        }
      default: mergeMaps = []
      }
      for m in mergeMaps {
        for (mk, mv) in flattenedPairs(of: m) {
          if let mks = asString(mk), !nonMergeKeys.contains(mks), !seen.contains(mks) {
            seen.insert(mks)
            result.append((mk, mv))
          }
        }
      }
    }
    return result
  }

  /// True if a YAML node is an explicit YAML null (`~`, `null`, `Null`, `NULL`, or empty plain scalar).
  private static func isYAMLNull(_ node: Node) -> Bool {
    guard case .scalar(let s) = node else { return false }
    if s.tag == Tag(.null) { return true }
    if s.style == .plain {
      let raw = s.string
      return raw.isEmpty || raw == "~" || raw == "null" || raw == "Null" || raw == "NULL"
    }
    return false
  }

  private static func asString(_ node: Node) -> String? {
    guard case .scalar(let s) = node else { return nil }
    if isYAMLNull(node) { return nil }
    return s.string
  }

  private static func asDouble(_ node: Node) -> Double? {
    guard let s = asString(node) else { return nil }
    return Double(s.trimmingCharacters(in: .whitespaces))
  }

  private static func asInt(_ node: Node) -> Int? {
    guard let s = asString(node) else { return nil }
    return Int(s.trimmingCharacters(in: .whitespaces))
  }

  private static func asBool(_ node: Node) -> Bool? {
    guard case .scalar(let s) = node else { return nil }
    if isYAMLNull(node) { return nil }
    switch s.string.lowercased() {
    case "true", "yes": return true
    case "false", "no": return false
    default: return nil
    }
  }

  // MARK: - Primitive Parsers

  private static func parseDeviceEntry(_ node: Node) -> CSkinDeviceEntry? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinDeviceEntry(
      portrait: lookup("portrait", in: map).flatMap(asString),
      landscape: lookup("landscape", in: map).flatMap(asString),
      floating: lookup("floating", in: map).flatMap(asString)
    )
  }

  private static func parseColor(_ node: Node) -> CSkinColor? {
    guard let raw = asString(node) else { return nil }
    return CSkinColor(hexString: raw)
  }

  private static func parseColorValue(_ node: Node) -> CSkinColorValue? {
    switch node {
    case .scalar:
      return parseColor(node).map { .solid($0) }
    case .sequence(let seq):
      let colors = seq.compactMap(parseColor)
      return colors.isEmpty ? nil : .gradient(colors)
    default:
      return nil
    }
  }

  private static func parseLength(_ node: Node) -> CSkinLength? {
    guard let raw = asString(node) else { return nil }
    return CSkinLength.parse(raw)
  }

  private static func parseSizeDimension(_ node: Node) -> CSkinSizeDimension? {
    switch node {
    case .scalar:
      guard let raw = asString(node) else { return nil }
      return CSkinSizeDimension.parseString(raw)
    case .mapping(let map):
      guard let pctNode = lookup("percentage", in: map) else { return nil }
      if let raw = asString(pctNode) {
        if raw.contains("/") {
          return CSkinSizeDimension.parseString(raw)
        }
        if let value = Double(raw.trimmingCharacters(in: .whitespaces)) {
          return .percentage(value)
        }
      }
      return nil
    default:
      return nil
    }
  }

  private static func parseSize(_ node: Node) -> CSkinSize? {
    guard case .mapping(let map) = node else { return nil }
    let w = lookup("width", in: map).flatMap(parseSizeDimension)
    let h = lookup("height", in: map).flatMap(parseSizeDimension)
    return CSkinSize(width: w, height: h)
  }

  private static func parseBounds(_ node: Node) -> CSkinBounds? {
    guard case .mapping(let map) = node else { return nil }
    let alignment = lookup("alignment", in: map)
      .flatMap(asString)
      .flatMap(CSkinAlignment.init(rawValue:)) ?? .center
    let width = lookup("width", in: map).flatMap(parseSizeDimension)
    let height = lookup("height", in: map).flatMap(parseSizeDimension)
    return CSkinBounds(alignment: alignment, width: width, height: height)
  }

  private static func parseFontSize(_ node: Node) -> CSkinFontSize? {
    guard let raw = asString(node) else { return nil }
    return CSkinFontSize.parseString(raw)
  }

  private static func parseInsets(_ node: Node) -> CSkinInsets? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinInsets(
      top: lookup("top", in: map).flatMap(asDouble) ?? 0,
      left: lookup("left", in: map).flatMap(asDouble) ?? 0,
      bottom: lookup("bottom", in: map).flatMap(asDouble) ?? 0,
      right: lookup("right", in: map).flatMap(asDouble) ?? 0
    )
  }

  private static func parsePoint(_ node: Node) -> CSkinPoint? {
    guard case .mapping(let map) = node else { return nil }
    let x = lookup("x", in: map).flatMap(asDouble)
    let y = lookup("y", in: map).flatMap(asDouble)
    guard x != nil || y != nil else { return nil }
    return CSkinPoint(x: x, y: y)
  }

  private static func parseRect(_ node: Node) -> CSkinRect? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinRect(
      x: lookup("x", in: map).flatMap(asDouble) ?? 0,
      y: lookup("y", in: map).flatMap(asDouble) ?? 0,
      width: lookup("width", in: map).flatMap(asDouble) ?? 0,
      height: lookup("height", in: map).flatMap(asDouble) ?? 0
    )
  }

  private static func parseSpacing(_ node: Node) -> CSkinSpacing? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinSpacing(
      horizontal: lookup("horizontal", in: map).flatMap(asDouble) ?? 0,
      vertical: lookup("vertical", in: map).flatMap(asDouble) ?? 0
    )
  }

  private static func parseGridCell(_ node: Node) -> CSkinGridCell? {
    guard case .mapping(let map) = node,
          let row = lookup("row", in: map).flatMap(asInt),
          let col = lookup("col", in: map).flatMap(asInt)
    else { return nil }
    return CSkinGridCell(row: row, col: col)
  }

  private static func parsePlatformName(_ node: Node) -> CSkinPlatformName? {
    switch node {
    case .scalar:
      guard let s = asString(node), !s.isEmpty else { return nil }
      return CSkinPlatformName(scalar: s)
    case .mapping(let map):
      let ios = lookup("ios", in: map).flatMap(asString)
      let android = lookup("android", in: map).flatMap(asString)
      guard ios != nil || android != nil else { return nil }
      return CSkinPlatformName(ios: ios, android: android)
    default:
      return nil
    }
  }

  private static func parseImageRef(_ node: Node) -> CSkinImageReference? {
    guard case .mapping(let map) = node,
          let file = lookup("file", in: map).flatMap(asString), !file.isEmpty,
          let image = lookup("image", in: map).flatMap(asString), !image.isEmpty
    else { return nil }
    return CSkinImageReference(file: file, image: image)
  }

  private static func parseStringOrArray(_ node: Node?) -> [String] {
    guard let node = node else { return [] }
    switch node {
    case .scalar:
      return asString(node).map { [$0] } ?? []
    case .sequence(let seq):
      return seq.compactMap(asString)
    default:
      return []
    }
  }

  private static func parseScale2D(_ node: Node) -> CSkinScale2D? {
    switch node {
    case .scalar:
      guard let v = asDouble(node), v > 0 else { return nil }
      return CSkinScale2D(uniform: v)
    case .mapping(let map):
      let x = lookup("x", in: map).flatMap(asDouble) ?? 1.0
      let y = lookup("y", in: map).flatMap(asDouble) ?? 1.0
      guard x > 0, y > 0 else { return nil }
      return CSkinScale2D(x: x, y: y)
    default:
      return nil
    }
  }

  // MARK: - Layout & Region Parsers

  private static func parseRegionStyle(_ node: Node) -> CSkinRegionStyle? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinRegionStyle(
      backgroundStyle: lookup("backgroundStyle", in: map).flatMap(asString),
      foregroundStyleNames: parseStringOrArray(lookup("foregroundStyle", in: map)),
      insets: lookup("insets", in: map).flatMap(parseInsets) ?? .zero
    )
  }

  private static func parseLayout(
    _ node: Node?,
    fileName: String,
    path: String
  ) throws -> [CSkinLayoutNode] {
    guard let node = node, !isYAMLNull(node) else { return [] }
    if case .mapping(let map) = node, map.isEmpty {
      return [] // `toolbarLayout: {}` is explicitly allowed by Schema v2
    }
    guard case .sequence(let seq) = node else {
      throw CSkinParseError.invalidLayoutStructure(file: fileName, path: path, reason: "Layout must be an array")
    }
    return try walkLayoutSequence(seq, isRoot: true, fileName: fileName, path: path)
  }

  private static func walkLayoutSequence(
    _ seq: Node.Sequence,
    isRoot: Bool,
    fileName: String,
    path: String
  ) throws -> [CSkinLayoutNode] {
    var hasH = false
    var hasV = false
    var hasCell = false
    var nodes: [CSkinLayoutNode] = []

    for (idx, item) in seq.enumerated() {
      guard case .mapping(let map) = item else {
        throw CSkinParseError.invalidLayoutStructure(
          file: fileName,
          path: "\(path)[\(idx)]",
          reason: "Layout item must be a mapping"
        )
      }
      if let hNode = lookup("HStack", in: map) {
        hasH = true
        guard case .mapping(let hMap) = hNode else {
          throw CSkinParseError.invalidLayoutStructure(
            file: fileName,
            path: "\(path)[\(idx)]/HStack",
            reason: "HStack must be a mapping"
          )
        }
        let style = lookup("style", in: hMap).flatMap(asString)
        let subviews: [CSkinLayoutNode]
        if let sv = lookup("subviews", in: hMap), case .sequence(let subSeq) = sv {
          subviews = try walkLayoutSequence(subSeq, isRoot: false, fileName: fileName, path: "\(path)[\(idx)]/HStack/subviews")
        } else {
          subviews = []
        }
        nodes.append(.hStack(style: style, subviews: subviews))
      } else if let vNode = lookup("VStack", in: map) {
        hasV = true
        guard case .mapping(let vMap) = vNode else {
          throw CSkinParseError.invalidLayoutStructure(
            file: fileName,
            path: "\(path)[\(idx)]/VStack",
            reason: "VStack must be a mapping"
          )
        }
        let style = lookup("style", in: vMap).flatMap(asString)
        let subviews: [CSkinLayoutNode]
        if let sv = lookup("subviews", in: vMap), case .sequence(let subSeq) = sv {
          subviews = try walkLayoutSequence(subSeq, isRoot: false, fileName: fileName, path: "\(path)[\(idx)]/VStack/subviews")
        } else {
          subviews = []
        }
        nodes.append(.vStack(style: style, subviews: subviews))
      } else if let cNode = lookup("Cell", in: map) {
        hasCell = true
        guard let cellName = asString(cNode), !cellName.isEmpty else {
          throw CSkinParseError.invalidLayoutStructure(
            file: fileName,
            path: "\(path)[\(idx)]/Cell",
            reason: "Cell must be a non-empty style name string"
          )
        }
        nodes.append(.cell(cellName))
      }
    }

    let kindCount = (hasH ? 1 : 0) + (hasV ? 1 : 0) + (hasCell ? 1 : 0)
    if kindCount > 1 {
      throw CSkinParseError.invalidLayoutStructure(
        file: fileName,
        path: path,
        reason: "Sibling nodes cannot mix HStack, VStack, and Cell"
      )
    }
    if isRoot && hasCell {
      throw CSkinParseError.invalidLayoutStructure(
        file: fileName,
        path: path,
        reason: "Cell cannot appear directly at layout root"
      )
    }
    return nodes
  }

  // MARK: - Action Parser (Matches Object Keys in Schema v2 Spec Order)

  public static func parseAction(_ node: Node) -> CSkinAction? {
    switch node {
    case .scalar:
      guard let raw = asString(node) else { return nil }
      return CSkinAction.parseScalar(raw)

    case .mapping(let map):
      if let combineNode = lookup("combine", in: map), case .sequence(let seq) = combineNode {
        let subActions = seq.compactMap(parseAction)
        return subActions.isEmpty ? nil : .combine(subActions)
      }
      if let ssNode = lookup("setSkinState", in: map), case .mapping(let ssMap) = ssNode,
         let key = lookup("key", in: ssMap).flatMap(asString), !key.isEmpty
      {
        let rawVal = lookup("value", in: ssMap).flatMap(asString)
        return .setSkinState(CSkinSetStatePayload(key: key, value: rawVal))
      }
      if let tsNode = lookup("toggleSkinState", in: map) {
        switch tsNode {
        case .scalar:
          if let key = asString(tsNode), !key.isEmpty {
            return .toggleSkinState(CSkinToggleStatePayload(key: key, values: nil))
          }
        case .mapping(let tsMap):
          if let key = lookup("key", in: tsMap).flatMap(asString), !key.isEmpty {
            let vals: [String?]?
            if let vNode = lookup("values", in: tsMap), case .sequence(let seq) = vNode {
              vals = seq.map { isYAMLNull($0) ? nil : asString($0) }
            } else {
              vals = nil
            }
            return .toggleSkinState(CSkinToggleStatePayload(key: key, values: vals))
          }
        default:
          break
        }
      }
      if let ch = lookup("character", in: map).flatMap(asString) {
        return .character(ch)
      }
      if let sym = lookup("symbol", in: map).flatMap(asString) {
        return .symbol(sym)
      }
      if let sc = lookup("shortcutCommand", in: map).flatMap(asString)
        ?? lookup("shortcut", in: map).flatMap(asString)
      {
        if let known = CSkinShortcutCommand(alias: sc) {
          return .shortcut(known)
        }
        return .unknownShortcut(sc)
      }
      if let ft = lookup("floatKeyboardType", in: map).flatMap(asString) {
        return .floatKeyboardType(ft)
      }
      if let sk = lookup("sendKeys", in: map).flatMap(asString) {
        return .sendKeys(sk)
      }
      if let ske = lookup("sendKeyEvent", in: map).flatMap(asString) {
        return .sendKeyEvent(ske)
      }
      if let ro = lookup("rimeOption", in: map).flatMap(asString) {
        return .rimeOption(ro)
      }
      if let akc = lookup("adjacentKeyCorrection", in: map).flatMap(asString),
         let mode = CSkinAdjacentKeyCorrectionMode(rawValue: akc)
      {
        return .adjacentKeyCorrection(mode)
      }
      if let d = lookup("delay", in: map).flatMap(asInt) {
        return .delay(d)
      }
      if let url = lookup("openURL", in: map).flatMap(asString) {
        return .openURL(url)
      }
      if let rs = lookup("runScript", in: map).flatMap(asString) {
        return .runScript(rs)
      }
      if let rss = lookup("runScriptSilently", in: map).flatMap(asString) {
        return .runScriptSilently(rss)
      }
      if let os = lookup("openScript", in: map).flatMap(asString) {
        return .openScript(os)
      }
      if let ph = lookup("phrase", in: map).flatMap(asString) {
        return .phrase(ph)
      }
      if let sn = lookup("snippet", in: map).flatMap(asString) {
        return .snippet(sn)
      }
      if let ai = lookup("ai", in: map).flatMap(asString) {
        return .ai(ai)
      }
      if let un = lookup("userNotification", in: map).flatMap(asString) {
        return .userNotification(un)
      }
      if let kt = lookup("keyboardType", in: map).flatMap(asString) {
        return .keyboardType(kt)
      }
      if let srs = lookup("switchRimeSchema", in: map).flatMap(asString) {
        return .switchRimeSchema(srs)
      }
      if let sim = lookup("switchInputMethod", in: map).flatMap(asString) {
        return .switchInputMethod(sim)
      }
      return nil

    default:
      return nil
    }
  }

  // MARK: - Sub-Style Parser (`buttonStyleType`)

  private static func parseSubStyle(_ map: Node.Mapping) -> CSkinButtonStyle? {
    guard let rawType = lookup("buttonStyleType", in: map).flatMap(asString) else { return nil }
    let insets = lookup("insets", in: map).flatMap(parseInsets) ?? .zero
    let center = lookup("center", in: map).flatMap(parsePoint)
    let offset = lookup("offset", in: map).flatMap(parsePoint)

    switch rawType {
    case "geometry":
      let colorLocations: [Double]?
      if let clNode = lookup("colorLocation", in: map), case .sequence(let seq) = clNode {
        colorLocations = seq.compactMap(asDouble)
      } else {
        colorLocations = nil
      }
      let gradType = lookup("colorGradientType", in: map)
        .flatMap(asString)
        .flatMap(CSkinGradientType.init(rawValue:)) ?? .axial
      return .geometry(
        CSkinGeometryStyle(
          insets: insets,
          center: center,
          offset: offset,
          normalColor: lookup("normalColor", in: map).flatMap(parseColorValue),
          highlightColor: lookup("highlightColor", in: map).flatMap(parseColorValue),
          colorLocation: colorLocations,
          colorStartPoint: lookup("colorStartPoint", in: map).flatMap(parsePoint),
          colorEndPoint: lookup("colorEndPoint", in: map).flatMap(parsePoint),
          colorGradientType: gradType,
          cornerRadius: lookup("cornerRadius", in: map).flatMap(asDouble),
          borderSize: lookup("borderSize", in: map).flatMap(asDouble),
          normalBorderColor: lookup("normalBorderColor", in: map).flatMap(parseColor),
          highlightBorderColor: lookup("highlightBorderColor", in: map).flatMap(parseColor),
          normalLowerEdgeColor: lookup("normalLowerEdgeColor", in: map).flatMap(parseColor),
          highlightLowerEdgeColor: lookup("highlightLowerEdgeColor", in: map).flatMap(parseColor),
          lowerEdgeHeight: lookup("lowerEdgeHeight", in: map).flatMap(asDouble) ?? 1.0,
          normalShadowColor: lookup("normalShadowColor", in: map).flatMap(parseColor),
          highlightShadowColor: lookup("highlightShadowColor", in: map).flatMap(parseColor),
          shadowOpacity: lookup("shadowOpacity", in: map).flatMap(asDouble) ?? 1.0,
          shadowRadius: lookup("shadowRadius", in: map).flatMap(asDouble) ?? 3.0,
          shadowOffset: lookup("shadowOffset", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0, y: 3)
        )
      )

    case "systemImage":
      guard let sysName = lookup("systemImageName", in: map).flatMap(parsePlatformName) else { return nil }
      let contentMode = lookup("contentMode", in: map)
        .flatMap(asString)
        .flatMap(CSkinContentMode.init(rawValue:)) ?? .center
      return .systemImage(
        CSkinSystemImageStyle(
          insets: insets,
          center: center,
          offset: offset,
          systemImageName: sysName,
          highlightSystemImageName: lookup("highlightSystemImageName", in: map).flatMap(parsePlatformName),
          contentMode: contentMode,
          fontSize: lookup("fontSize", in: map).flatMap(parseFontSize),
          fontWeight: lookup("fontWeight", in: map).flatMap(asString).flatMap(CSkinFontWeight.init(rawValue:)),
          normalColor: lookup("normalColor", in: map).flatMap(parseColor),
          highlightColor: lookup("highlightColor", in: map).flatMap(parseColor)
        )
      )

    case "assetImage":
      guard let assetName = lookup("assetImageName", in: map).flatMap(asString), !assetName.isEmpty else { return nil }
      let contentMode = lookup("contentMode", in: map)
        .flatMap(asString)
        .flatMap(CSkinContentMode.init(rawValue:)) ?? .center
      return .assetImage(
        CSkinAssetImageStyle(
          insets: insets,
          center: center,
          offset: offset,
          assetImageName: assetName,
          contentMode: contentMode,
          normalColor: lookup("normalColor", in: map).flatMap(parseColor),
          highlightColor: lookup("highlightColor", in: map).flatMap(parseColor)
        )
      )

    case "fileImage":
      let contentMode = lookup("contentMode", in: map)
        .flatMap(asString)
        .flatMap(CSkinContentMode.init(rawValue:)) ?? .scaleToFill
      return .fileImage(
        CSkinFileImageStyle(
          insets: insets,
          center: center,
          offset: offset,
          normalImage: lookup("normalImage", in: map).flatMap(parseImageRef),
          highlightImage: lookup("highlightImage", in: map).flatMap(parseImageRef),
          contentMode: contentMode
        )
      )

    case "text":
      // Preserve exact string including '' (single-quoted empty) and U+200A hair spaces!
      let rawText: String?
      if let tNode = lookup("text", in: map), !isYAMLNull(tNode), case .scalar(let s) = tNode {
        rawText = s.string
      } else {
        rawText = nil
      }
      return .text(
        CSkinTextStyle(
          insets: insets,
          center: center,
          offset: offset,
          text: rawText,
          fontSize: lookup("fontSize", in: map).flatMap(parseFontSize),
          fontWeight: lookup("fontWeight", in: map).flatMap(asString).flatMap(CSkinFontWeight.init(rawValue:)),
          normalColor: lookup("normalColor", in: map).flatMap(parseColor),
          highlightColor: lookup("highlightColor", in: map).flatMap(parseColor)
        )
      )

    default:
      return nil
    }
  }

  // MARK: - Animation Parser

  private static func parseAnimation(_ map: Node.Mapping) -> CSkinAnimation? {
    guard let rawType = lookup("animationType", in: map).flatMap(asString) else { return nil }
    switch rawType {
    case "scale":
      return .scale(
        CSkinScaleAnimation(
          scale: lookup("scale", in: map).flatMap(asDouble) ?? 0.95,
          pressDuration: lookup("pressDuration", in: map).flatMap(asDouble) ?? 60,
          releaseDuration: lookup("releaseDuration", in: map).flatMap(asDouble) ?? 100,
          isAutoReverse: lookup("isAutoReverse", in: map).flatMap(asBool) ?? false
        )
      )

    case "cartoon":
      let images = parseStringOrArray(lookup("images", in: map))
      let zPos = lookup("zPosition", in: map)
        .flatMap(asString)
        .flatMap(CSkinCartoonZPosition.init(rawValue:)) ?? .above
      return .cartoon(
        CSkinCartoonAnimation(
          images: images,
          fps: lookup("fps", in: map).flatMap(asInt) ?? 30,
          targetScale: lookup("targetScale", in: map).flatMap(asDouble),
          center: lookup("center", in: map).flatMap(parsePoint),
          zPosition: zPos
        )
      )

    case "physics":
      let images = parseStringOrArray(lookup("images", in: map))
      return .physics(
        CSkinPhysicsAnimation(
          images: images,
          targetScale: lookup("targetScale", in: map).flatMap(asDouble),
          duration: lookup("duration", in: map).flatMap(asDouble) ?? 200,
          randomImage: lookup("randomImage", in: map).flatMap(asBool) ?? false,
          startPosition: lookup("startPosition", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0, y: 0),
          endPosition: lookup("endPosition", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0, y: 0),
          startRandomPosition: lookup("startRandomPosition", in: map).flatMap(parsePoint),
          endRandomPosition: lookup("endRandomPosition", in: map).flatMap(parsePoint),
          useOpacity: lookup("useOpacity", in: map).flatMap(asBool) ?? false,
          startOpacity: lookup("startOpacity", in: map).flatMap(asDouble) ?? 1.0,
          endOpacity: lookup("endOpacity", in: map).flatMap(asDouble) ?? 0.8,
          useRotation: lookup("useRotation", in: map).flatMap(asBool) ?? false,
          startAngle: lookup("startAngle", in: map).flatMap(asDouble) ?? 0,
          endAngle: lookup("endAngle", in: map).flatMap(asDouble) ?? 0,
          randomAngle: lookup("randomAngle", in: map).flatMap(asDouble) ?? 0
        )
      )

    case "transform":
      let trigger = lookup("trigger", in: map)
        .flatMap(asString)
        .flatMap(CSkinAnimationTrigger.init(rawValue:)) ?? .press
      let posUnit = lookup("positionUnit", in: map)
        .flatMap(asString)
        .flatMap(CSkinPositionUnit.init(rawValue:)) ?? .point
      let timing = lookup("timing", in: map).flatMap(parseTiming) ?? .easeInEaseOut
      let releaseTiming = lookup("releaseTiming", in: map).flatMap(parseTiming)
      return .transform(
        CSkinTransformAnimation(
          target: lookup("target", in: map).flatMap(asString),
          trigger: trigger,
          holdUntilRelease: lookup("holdUntilRelease", in: map).flatMap(asBool) ?? false,
          completePressOnTap: lookup("completePressOnTap", in: map).flatMap(asBool) ?? false,
          duration: lookup("duration", in: map).flatMap(asDouble) ?? 200,
          releaseDuration: lookup("releaseDuration", in: map).flatMap(asDouble),
          delay: lookup("delay", in: map).flatMap(asDouble) ?? 0,
          timing: timing,
          releaseTiming: releaseTiming,
          repeatCount: lookup("repeatCount", in: map).flatMap(asInt) ?? 1,
          autoreverses: lookup("autoreverses", in: map).flatMap(asBool) ?? false,
          restoreOnFinish: lookup("restoreOnFinish", in: map).flatMap(asBool) ?? true,
          anchorPoint: lookup("anchorPoint", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0.5, y: 0.5),
          positionUnit: posUnit,
          startPosition: lookup("startPosition", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0, y: 0),
          endPosition: lookup("endPosition", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0, y: 0),
          startScale: lookup("startScale", in: map).flatMap(parseScale2D) ?? .identity,
          endScale: lookup("endScale", in: map).flatMap(parseScale2D) ?? .identity,
          useRotation: lookup("useRotation", in: map).flatMap(asBool) ?? false,
          startAngle: lookup("startAngle", in: map).flatMap(asDouble) ?? 0,
          endAngle: lookup("endAngle", in: map).flatMap(asDouble) ?? 0,
          useOpacity: lookup("useOpacity", in: map).flatMap(asBool) ?? false,
          startOpacity: lookup("startOpacity", in: map).flatMap(asDouble) ?? 1.0,
          endOpacity: lookup("endOpacity", in: map).flatMap(asDouble) ?? 1.0,
          detached: lookup("detached", in: map).flatMap(asBool) ?? false
        )
      )

    default:
      return nil
    }
  }

  private static func parseTiming(_ node: Node) -> CSkinAnimationTiming? {
    switch node {
    case .scalar:
      return asString(node).flatMap(CSkinAnimationTiming.parseScalar)
    case .sequence(let seq):
      let vals = seq.compactMap(asDouble)
      guard vals.count == 4 else { return nil }
      return .cubicBezier(c1x: vals[0], c1y: vals[1], c2x: vals[2], c2y: vals[3])
    default:
      return nil
    }
  }

  // MARK: - Button, States & Collection Parsers

  private static func parseButtonNode(name: String, map: Node.Mapping) -> CSkinButtonNode {
    var states: [CSkinStateRule] = []
    if let statesNode = lookup("states", in: map), case .sequence(let seq) = statesNode {
      for item in seq {
        guard case .mapping(let sMap) = item,
              let whenNode = lookup("when", in: sMap),
              case .mapping(let wMap) = whenNode
        else { continue }
        let predicate = parseStatePredicate(wMap)
        guard !predicate.isEmpty else { continue }
        let override = parseStateOverride(sMap, allowNestedCaseBlocks: true, allowSize: false)
        states.append(CSkinStateRule(when: predicate, override: override))
      }
    }

    let splitOverride: CSkinStateOverride?
    if let spNode = lookup("split", in: map), !isYAMLNull(spNode), case .mapping(let spMap) = spNode {
      splitOverride = parseStateOverride(spMap, allowNestedCaseBlocks: true, allowSize: true)
    } else {
      splitOverride = nil
    }

    let uppercasedOverride = parseOptionalOverrideBlock("uppercased", in: map)
    let capsLockedOverride = parseOptionalOverrideBlock("capsLocked", in: map)
    let preeditingOverride = parseOptionalOverrideBlock("preediting", in: map)

    return CSkinButtonNode(
      name: name,
      size: lookup("size", in: map).flatMap(parseSize),
      bounds: lookup("bounds", in: map).flatMap(parseBounds),
      insets: lookup("insets", in: map).flatMap(parseInsets) ?? .zero,
      backgroundStyle: lookup("backgroundStyle", in: map).flatMap(asString),
      foregroundStyle: parseStringOrArray(lookup("foregroundStyle", in: map)),
      swipeUpForegroundStyle: parseStringOrArray(lookup("swipeUpForegroundStyle", in: map)),
      swipeDownForegroundStyle: parseStringOrArray(lookup("swipeDownForegroundStyle", in: map)),
      hintStyle: lookup("hintStyle", in: map).flatMap(asString),
      hintSymbolsStyle: lookup("hintSymbolsStyle", in: map).flatMap(asString),
      hintSymbolsGridStyle: lookup("hintSymbolsGridStyle", in: map).flatMap(asString),
      animation: parseAnimationArray(lookup("animation", in: map)),
      disabled: lookup("disabled", in: map).flatMap(asBool) ?? false,
      action: lookup("action", in: map).flatMap(parseAction),
      repeatAction: lookup("repeatAction", in: map).flatMap(parseAction),
      swipeUpAction: lookup("swipeUpAction", in: map).flatMap(parseAction),
      swipeDownAction: lookup("swipeDownAction", in: map).flatMap(parseAction),
      split: splitOverride,
      states: states,
      uppercased: uppercasedOverride,
      capsLocked: capsLockedOverride,
      preediting: preeditingOverride,
      badgeFontSize: lookup("badgeFontSize", in: map).flatMap(asInt),
      badgeNormalColor: lookup("badgeNormalColor", in: map).flatMap(parseColor),
      badgeHighlightColor: lookup("badgeHighlightColor", in: map).flatMap(parseColor)
    )
  }

  private static func parseAnimationArray(_ node: Node?) -> [String] {
    guard let node = node, case .sequence(let seq) = node else { return [] }
    return seq.compactMap(asString)
  }

  private static func parseOptionalOverrideBlock(_ key: String, in map: Node.Mapping) -> CSkinStateOverride? {
    guard let node = lookup(key, in: map), !isYAMLNull(node), case .mapping(let bMap) = node else {
      return nil
    }
    let ov = parseStateOverride(bMap, allowNestedCaseBlocks: false, allowSize: false)
    return ov.isEmpty ? nil : ov
  }

  private static func parseStateOverride(
    _ map: Node.Mapping,
    allowNestedCaseBlocks: Bool,
    allowSize: Bool
  ) -> CSkinStateOverride {
    func patch<T: Equatable & Sendable>(_ key: String, _ transform: (Node) -> T?) -> CSkinPatchValue<T> {
      guard let node = lookup(key, in: map) else { return .unchanged }
      if isYAMLNull(node) { return .cleared }
      guard let val = transform(node) else { return .unchanged }
      return .value(val)
    }

    func patchStringList(_ key: String) -> CSkinPatchValue<[String]> {
      guard let node = lookup(key, in: map) else { return .unchanged }
      if isYAMLNull(node) { return .cleared }
      let list = parseStringOrArray(node)
      return .value(list)
    }

    func patchAnimationList(_ key: String) -> CSkinPatchValue<[String]> {
      guard let node = lookup(key, in: map) else { return .unchanged }
      if isYAMLNull(node) { return .cleared }
      guard case .sequence(let seq) = node else { return .unchanged }
      return .value(seq.compactMap(asString))
    }

    let nestedSplit: CSkinStateOverrideBox?
    if let spNode = lookup("split", in: map), !isYAMLNull(spNode), case .mapping(let spMap) = spNode {
      nestedSplit = CSkinStateOverrideBox(parseStateOverride(spMap, allowNestedCaseBlocks: false, allowSize: false))
    } else {
      nestedSplit = nil
    }

    let nestedUpper = allowNestedCaseBlocks ? parseOptionalOverrideBlock("uppercased", in: map).map(CSkinStateOverrideBox.init) : nil
    let nestedCaps = allowNestedCaseBlocks ? parseOptionalOverrideBlock("capsLocked", in: map).map(CSkinStateOverrideBox.init) : nil
    let nestedPreedit = allowNestedCaseBlocks ? parseOptionalOverrideBlock("preediting", in: map).map(CSkinStateOverrideBox.init) : nil

    return CSkinStateOverride(
      size: allowSize ? patch("size", parseSize) : .unchanged,
      backgroundStyle: patch("backgroundStyle", asString),
      foregroundStyle: patchStringList("foregroundStyle"),
      swipeUpForegroundStyle: patchStringList("swipeUpForegroundStyle"),
      swipeDownForegroundStyle: patchStringList("swipeDownForegroundStyle"),
      hintStyle: patch("hintStyle", asString),
      hintSymbolsStyle: patch("hintSymbolsStyle", asString),
      hintSymbolsGridStyle: patch("hintSymbolsGridStyle", asString),
      animation: patchAnimationList("animation"),
      disabled: patch("disabled", asBool),
      action: patch("action", parseAction),
      repeatAction: patch("repeatAction", parseAction),
      swipeUpAction: patch("swipeUpAction", parseAction),
      swipeDownAction: patch("swipeDownAction", parseAction),
      split: nestedSplit,
      uppercased: nestedUpper,
      capsLocked: nestedCaps,
      preediting: nestedPreedit
    )
  }

  private static func parseStatePredicate(_ map: Node.Mapping) -> CSkinStatePredicate {
    var rimeOption: CSkinRimeOptionPredicate?
    if let roNode = lookup("rimeOption", in: map) {
      switch roNode {
      case .scalar:
        if let name = asString(roNode), !name.isEmpty {
          let val = lookup("rimeOptionValue", in: map).flatMap(asBool)
            ?? lookup("value", in: map).flatMap(asBool)
            ?? true
          rimeOption = CSkinRimeOptionPredicate(name: name, value: val)
        }
      case .mapping(let roMap):
        if let name = (lookup("name", in: roMap) ?? lookup("option", in: roMap)).flatMap(asString), !name.isEmpty {
          let val = lookup("value", in: roMap).flatMap(asBool) ?? true
          rimeOption = CSkinRimeOptionPredicate(name: name, value: val)
        }
      default:
        break
      }
    }

    let rimeSchemas = lookup("rimeSchema", in: map).map { parseStringOrArray($0) }.flatMap { $0.isEmpty ? nil : $0 }
    let rimeSchemaNames = lookup("rimeSchemaName", in: map).map { parseStringOrArray($0) }.flatMap { $0.isEmpty ? nil : $0 }

    var returnKeyTypes: [Int]?
    if let rktNode = lookup("returnKeyType", in: map) {
      switch rktNode {
      case .scalar:
        if let v = asInt(rktNode) { returnKeyTypes = [v] }
      case .sequence(let seq):
        let ints = seq.compactMap(asInt)
        if !ints.isEmpty { returnKeyTypes = ints }
      default:
        break
      }
    }

    var lastActions: [CSkinAction]?
    if let laNode = lookup("lastAction", in: map) {
      switch laNode {
      case .sequence(let seq):
        let acts = seq.compactMap(parseAction)
        if !acts.isEmpty { lastActions = acts }
      default:
        if let act = parseAction(laNode) { lastActions = [act] }
      }
    }

    var skinState: CSkinCustomStatePredicate?
    if let ssNode = lookup("skinState", in: map) {
      switch ssNode {
      case .scalar:
        if let key = asString(ssNode), !key.isEmpty {
          let valNode = lookup("skinStateValue", in: map) ?? lookup("value", in: map)
          let expected = parseSkinStateExpectedValues(valNode)
          skinState = CSkinCustomStatePredicate(key: key, expectedValues: expected)
        }
      case .mapping(let ssMap):
        if let key = (lookup("key", in: ssMap) ?? lookup("name", in: ssMap)).flatMap(asString), !key.isEmpty {
          let valNode = lookup("value", in: ssMap)
          let expected = parseSkinStateExpectedValues(valNode)
          skinState = CSkinCustomStatePredicate(key: key, expectedValues: expected)
        }
      default:
        break
      }
    }

    return CSkinStatePredicate(
      rimeOption: rimeOption,
      rimeSchemas: rimeSchemas,
      rimeSchemaNames: rimeSchemaNames,
      returnKeyTypes: returnKeyTypes,
      symbolicKeyboardLocked: lookup("symbolicKeyboardLocked", in: map).flatMap(asBool),
      emojiKeyboardLocked: lookup("emojiKeyboardLocked", in: map).flatMap(asBool),
      lastActions: lastActions,
      skinState: skinState,
      hasText: lookup("hasText", in: map).flatMap(asBool),
      returnKeyEnabled: lookup("returnKeyEnabled", in: map).flatMap(asBool)
    )
  }

  private static func parseSkinStateExpectedValues(_ node: Node?) -> [String?] {
    guard let node = node else { return ["true"] }
    if isYAMLNull(node) { return [nil] }
    switch node {
    case .scalar(let s):
      return [CSkinSetStatePayload.normalizeValue(s.string)]
    case .sequence(let seq):
      return seq.map { isYAMLNull($0) ? nil : CSkinSetStatePayload.normalizeValue(asString($0)) }
    default:
      return ["true"]
    }
  }

  private static func parseCollectionNode(
    name: String,
    type: CSkinCellType,
    map: Node.Mapping
  ) -> CSkinCollectionNode {
    CSkinCollectionNode(
      name: name,
      type: type,
      size: lookup("size", in: map).flatMap(parseSize),
      backgroundStyle: lookup("backgroundStyle", in: map).flatMap(asString),
      insets: lookup("insets", in: map).flatMap(parseInsets) ?? .zero,
      cellStyle: lookup("cellStyle", in: map).flatMap(asString),
      dataSource: lookup("dataSource", in: map).flatMap(asString),
      displaySeparatorLine: lookup("displaySeparatorLine", in: map).flatMap(asBool),
      separatorLineColor: lookup("separatorLineColor", in: map).flatMap(parseColor),
      separatorColor: lookup("separatorColor", in: map).flatMap(parseColor),
      maximumRow: lookup("maximumRow", in: map).flatMap(asInt),
      maximumColumn: lookup("maximumColumn", in: map).flatMap(asInt),
      maxColumns: lookup("maxColumns", in: map).flatMap(asInt),
      maxRows: lookup("maxRows", in: map).flatMap(asInt),
      contentRightToLeft: lookup("contentRightToLeft", in: map).flatMap(asBool) ?? false,
      interCellSpacing: lookup("interCellSpacing", in: map).flatMap(asDouble),
      candidateStyle: lookup("candidateStyle", in: map).flatMap(asString)
    )
  }

  // MARK: - Hint Symbols, Candidates & Data Source Parsers

  private static func parseHintSymbolsStyle(_ map: Node.Mapping) -> CSkinHintSymbolsStyle? {
    let styles = parseStringOrArray(lookup("symbolStyles", in: map))
    guard !styles.isEmpty else { return nil }
    return CSkinHintSymbolsStyle(
      symbolStyles: styles,
      size: lookup("size", in: map).flatMap(parseSize),
      insets: lookup("insets", in: map).flatMap(parseInsets) ?? .zero,
      backgroundStyle: lookup("backgroundStyle", in: map).flatMap(asString),
      selectedBackgroundStyle: lookup("selectedBackgroundStyle", in: map).flatMap(asString),
      selectedIndex: lookup("selectedIndex", in: map).flatMap(asInt) ?? 0,
      checkIfOverflowsParentHeight: lookup("checkIfOverflowsParentHeight", in: map).flatMap(asBool) ?? true
    )
  }

  private static func parseHintSymbolsGridStyle(_ map: Node.Mapping) -> CSkinHintSymbolsGridStyle? {
    guard let rowsNode = lookup("symbolRows", in: map), case .sequence(let rowSeq) = rowsNode else { return nil }
    var rows: [[String?]] = []
    for rowItem in rowSeq {
      guard case .sequence(let cellSeq) = rowItem else { continue }
      let cells: [String?] = cellSeq.map { cellNode in
        if isYAMLNull(cellNode) { return nil }
        guard let s = asString(cellNode), !s.isEmpty else { return nil }
        return s
      }
      rows.append(cells)
    }
    return CSkinHintSymbolsGridStyle(
      symbolRows: rows,
      size: lookup("size", in: map).flatMap(parseSize),
      spacing: lookup("spacing", in: map).flatMap(parseSpacing) ?? .zero,
      insets: lookup("insets", in: map).flatMap(parseInsets) ?? .zero,
      offset: lookup("offset", in: map).flatMap(parsePoint) ?? CSkinPoint(x: 0, y: 0),
      anchor: lookup("anchor", in: map).flatMap(parseGridCell),
      selected: lookup("selected", in: map).flatMap(parseGridCell),
      moveStep: lookup("moveStep", in: map).flatMap(parseSpacing),
      moveThreshold: lookup("moveThreshold", in: map).flatMap(asDouble) ?? 10,
      backgroundStyle: lookup("backgroundStyle", in: map).flatMap(asString),
      selectedBackgroundStyle: lookup("selectedBackgroundStyle", in: map).flatMap(asString),
      checkIfOverflowsParentHeight: lookup("checkIfOverflowsParentHeight", in: map).flatMap(asBool) ?? true
    )
  }

  private static func parseCandidateStyle(_ map: Node.Mapping) -> CSkinCandidateStyle {
    CSkinCandidateStyle(
      insets: lookup("insets", in: map).flatMap(parseInsets) ?? .zero,
      backgroundCornerRadius: lookup("backgroundCornerRadius", in: map).flatMap(asDouble),
      highlightBackgroundColor: lookup("highlightBackgroundColor", in: map).flatMap(parseColor),
      preferredBackgroundColor: lookup("preferredBackgroundColor", in: map).flatMap(parseColor),
      preferredTextColor: lookup("preferredTextColor", in: map).flatMap(parseColor),
      preferredCommentColor: lookup("preferredCommentColor", in: map).flatMap(parseColor),
      preferredIndexColor: lookup("preferredIndexColor", in: map).flatMap(parseColor),
      textColor: lookup("textColor", in: map).flatMap(parseColor),
      commentColor: lookup("commentColor", in: map).flatMap(parseColor),
      indexColor: lookup("indexColor", in: map).flatMap(parseColor),
      textFontSize: lookup("textFontSize", in: map).flatMap(parseFontSize) ?? .points(14),
      textFontWeight: lookup("textFontWeight", in: map).flatMap(asString).flatMap(CSkinFontWeight.init(rawValue:)),
      commentFontSize: lookup("commentFontSize", in: map).flatMap(parseFontSize) ?? .points(12),
      commentFontWeight: lookup("commentFontWeight", in: map).flatMap(asString).flatMap(CSkinFontWeight.init(rawValue:)),
      indexFontSize: lookup("indexFontSize", in: map).flatMap(parseFontSize) ?? .points(12),
      indexFontWeight: lookup("indexFontWeight", in: map).flatMap(asString).flatMap(CSkinFontWeight.init(rawValue:))
    )
  }

  private static func parseFilterStateColors(_ node: Node) -> CSkinFilterStateColors? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinFilterStateColors(
      textColor: lookup("textColor", in: map).flatMap(parseColor),
      backgroundColor: lookup("backgroundColor", in: map).flatMap(parseColor)
    )
  }

  private static func parseFilterPartStyle(_ node: Node) -> CSkinFilterPartStyle? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinFilterPartStyle(
      fontSize: lookup("fontSize", in: map).flatMap(asDouble),
      textColor: lookup("textColor", in: map).flatMap(parseColor),
      backgroundColor: lookup("backgroundColor", in: map).flatMap(parseColor),
      normal: lookup("normal", in: map).flatMap(parseFilterStateColors),
      selected: lookup("selected", in: map).flatMap(parseFilterStateColors),
      pressed: lookup("pressed", in: map).flatMap(parseFilterStateColors)
    )
  }

  private static func parseCandidateFilterPanelStyle(_ node: Node) -> CSkinCandidateFilterPanelStyle? {
    guard case .mapping(let map) = node else { return nil }
    return CSkinCandidateFilterPanelStyle(
      backgroundColor: lookup("backgroundColor", in: map).flatMap(parseColor),
      textColor: lookup("textColor", in: map).flatMap(parseColor),
      fontSize: lookup("fontSize", in: map).flatMap(asDouble),
      normal: lookup("normal", in: map).flatMap(parseFilterStateColors),
      selected: lookup("selected", in: map).flatMap(parseFilterStateColors),
      pressed: lookup("pressed", in: map).flatMap(parseFilterStateColors),
      candidate: lookup("candidate", in: map).flatMap(parseFilterPartStyle),
      stroke: lookup("stroke", in: map).flatMap(parseFilterPartStyle),
      tool: lookup("tool", in: map).flatMap(parseFilterPartStyle),
      heading: lookup("heading", in: map).flatMap(parseFilterPartStyle)
    )
  }

  private static func parseCandidateContextMenu(_ node: Node?) -> [CSkinCandidateContextMenuItem] {
    guard let node = node, case .sequence(let seq) = node else { return [] }
    var items: [CSkinCandidateContextMenuItem] = []
    for entry in seq {
      guard case .mapping(let map) = entry,
            let title = (lookup("name", in: map) ?? lookup("text", in: map)).flatMap(asString),
            let actNode = lookup("action", in: map),
            let action = parseAction(actNode)
      else { continue }
      items.append(CSkinCandidateContextMenuItem(name: title, action: action))
    }
    return items
  }

  private static func parseDataSourceArray(_ seq: Node.Sequence) -> [CSkinDataSourceItem] {
    var items: [CSkinDataSourceItem] = []
    for entry in seq {
      switch entry {
      case .scalar:
        if let str = asString(entry) {
          items.append(.text(label: str, value: str, styleName: nil))
        }
      case .mapping(let map):
        guard let label = lookup("label", in: map).flatMap(asString) else { continue }
        let styleName = lookup("styleName", in: map).flatMap(asString)
        if let actNode = lookup("action", in: map), let action = parseAction(actNode) {
          items.append(.action(label: label, action: action, styleName: styleName))
        } else if let value = lookup("value", in: map).flatMap(asString) {
          items.append(.text(label: label, value: value, styleName: styleName))
        }
      default:
        continue
      }
    }
    return items
  }
}
