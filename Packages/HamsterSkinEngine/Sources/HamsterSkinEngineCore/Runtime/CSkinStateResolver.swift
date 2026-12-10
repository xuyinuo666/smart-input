import Foundation

// MARK: - Runtime Evaluation Context

public enum CSkinKeyboardCase: String, Equatable, Hashable, Sendable {
  case lowercased
  case uppercased
  case capsLocked

  public var isUppercasedOrCapsLocked: Bool {
    self == .uppercased || self == .capsLocked
  }
}

/// Complete live runtime snapshot used to evaluate Schema v2 `states[].when` predicates,
/// 4-layer overrides, and dynamic text variables (`$rimeSchemaName`, `$returnKeyType`, etc.).
public struct CSkinRuntimeContext: Equatable, Sendable {
  /// Strictly `true` ONLY when RIME has uncommitted composing input (NEVER during post-commit predictions).
  public var isPreediting: Bool
  public var keyboardCase: CSkinKeyboardCase
  public var isSplit: Bool

  /// Active host `UITextDocumentProxy` text state (or internal search/command field).
  /// `true` if `isPreediting` OR host input box has text/selection.
  public var hasText: Bool
  /// Host `UITextInputTraits.enablesReturnKeyAutomatically` (true in WeChat/Search, false in Notes).
  public var enablesReturnKeyAutomatically: Bool
  /// Host `UIReturnKeyType.rawValue` (0=default, 1=go, 2=google, 3=join, 4=next, 5=route, 6=search, 7=send, 8=yahoo, 9=done, 10=emergencyCall, 11=continue).
  public var returnKeyTypeRawValue: Int

  public var rimeSchemaId: String
  public var rimeSchemaName: String
  public var rimeOptions: [String: Bool]
  public var rimePreedit: String
  public var rimeFirstCandidate: String
  public var rimeFirstCandidateComment: String

  public var symbolicKeyboardLocked: Bool
  public var emojiKeyboardLocked: Bool
  public var lastAction: CSkinAction?
  public var skinStates: [String: String]

  public init(
    isPreediting: Bool = false,
    keyboardCase: CSkinKeyboardCase = .lowercased,
    isSplit: Bool = false,
    hasText: Bool = false,
    enablesReturnKeyAutomatically: Bool = false,
    returnKeyTypeRawValue: Int = 0,
    rimeSchemaId: String = "",
    rimeSchemaName: String = "",
    rimeOptions: [String: Bool] = [:],
    rimePreedit: String = "",
    rimeFirstCandidate: String = "",
    rimeFirstCandidateComment: String = "",
    symbolicKeyboardLocked: Bool = false,
    emojiKeyboardLocked: Bool = false,
    lastAction: CSkinAction? = nil,
    skinStates: [String: String] = [:]
  ) {
    self.isPreediting = isPreediting
    self.keyboardCase = keyboardCase
    self.isSplit = isSplit
    self.hasText = hasText
    self.enablesReturnKeyAutomatically = enablesReturnKeyAutomatically
    self.returnKeyTypeRawValue = returnKeyTypeRawValue
    self.rimeSchemaId = rimeSchemaId
    self.rimeSchemaName = rimeSchemaName
    self.rimeOptions = rimeOptions
    self.rimePreedit = rimePreedit
    self.rimeFirstCandidate = rimeFirstCandidate
    self.rimeFirstCandidateComment = rimeFirstCandidateComment
    self.symbolicKeyboardLocked = symbolicKeyboardLocked
    self.emojiKeyboardLocked = emojiKeyboardLocked
    self.lastAction = lastAction
    self.skinStates = skinStates
  }

  /// Effective `hasText` per Schema v2 spec: entering preedit immediately counts as having text.
  public var effectiveHasText: Bool {
    isPreediting || hasText
  }

  /// Schema v2 `returnKeyEnabled` two-in-one predicate: `!enablesReturnKeyAutomatically || effectiveHasText`.
  public var returnKeyEnabled: Bool {
    !enablesReturnKeyAutomatically || effectiveHasText
  }

  /// Localized Chinese return key label for `$returnKeyType`.
  public var localizedReturnKeyLabel: String {
    Self.localizedReturnKeyLabel(for: returnKeyTypeRawValue)
  }

  public static func localizedReturnKeyLabel(for rawValue: Int) -> String {
    switch rawValue {
    case 0: return "换行"        // .default
    case 1: return "前往"        // .go
    case 2: return "Google"     // .google
    case 3: return "加入"        // .join
    case 4: return "下一项"      // .next
    case 5: return "路线"        // .route
    case 6: return "搜索"        // .search
    case 7: return "发送"        // .send
    case 8: return "Yahoo"      // .yahoo
    case 9: return "完成"        // .done
    case 10: return "紧急呼叫"    // .emergencyCall
    case 11: return "继续"       // .continue
    default: return "换行"
    }
  }
}

// MARK: - Resolved Effective Button Properties

public struct CSkinResolvedButtonState: Equatable, Sendable {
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

  public init(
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
    swipeDownAction: CSkinAction? = nil
  ) {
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
  }
}

// MARK: - 4-Layer Schema v2 State Resolver

public enum CSkinStateResolver {
  /// Resolves the effective button properties across Schema v2's 4-layer stack:
  /// - Layer 0: Base (+ `split` if iPad split mode)
  /// - Layer 1: Matching `states[]` items in declaration order (sequential shallow merge; later rule wins)
  /// - Layer 3: `preediting` (strict uncommitted composition ONLY; mutually exclusive with Layer 2)
  /// - Layer 2: `uppercased` -> `capsLocked` (when not preediting)
  public static func resolve(
    button: CSkinButtonNode,
    context: CSkinRuntimeContext
  ) -> CSkinResolvedButtonState {
    // Layer 0: Base
    var state = CSkinResolvedButtonState(
      backgroundStyle: button.backgroundStyle,
      foregroundStyle: button.foregroundStyle,
      swipeUpForegroundStyle: button.swipeUpForegroundStyle,
      swipeDownForegroundStyle: button.swipeDownForegroundStyle,
      hintStyle: button.hintStyle,
      hintSymbolsStyle: button.hintSymbolsStyle,
      hintSymbolsGridStyle: button.hintSymbolsGridStyle,
      animation: button.animation,
      disabled: button.disabled,
      action: button.action,
      repeatAction: button.repeatAction,
      swipeUpAction: button.swipeUpAction,
      swipeDownAction: button.swipeDownAction
    )

    var effectivePreediting: CSkinStateOverride? = button.preediting
    var effectiveUppercased: CSkinStateOverride? = button.uppercased
    var effectiveCapsLocked: CSkinStateOverride? = button.capsLocked

    // Apply top-level split override statically when split mode is enabled
    if context.isSplit, let split = button.split {
      apply(override: split, isSplit: false, to: &state)
      if let sp = split.preediting?.value { effectivePreediting = sp }
      if let su = split.uppercased?.value { effectiveUppercased = su }
      if let sc = split.capsLocked?.value { effectiveCapsLocked = sc }
    }

    // Layer 1: Context states (evaluated in declaration order; later matching rule overwrites earlier keys)
    for rule in button.states {
      guard evaluate(predicate: rule.when, context: context) else { continue }
      apply(override: rule.override, isSplit: context.isSplit, to: &state)
      if let rp = rule.override.preediting?.value { effectivePreediting = rp }
      if let ru = rule.override.uppercased?.value { effectiveUppercased = ru }
      if let rc = rule.override.capsLocked?.value { effectiveCapsLocked = rc }
    }

    // Layer 3 (Preediting) vs Layer 2 (Case states) — mutually exclusive on the same key
    if context.isPreediting, let preeditBlock = effectivePreediting, !preeditBlock.isEmpty {
      apply(override: preeditBlock, isSplit: context.isSplit, to: &state)
    } else if context.keyboardCase.isUppercasedOrCapsLocked {
      if let upperBlock = effectiveUppercased, !upperBlock.isEmpty {
        apply(override: upperBlock, isSplit: context.isSplit, to: &state)
      }
      if context.keyboardCase == .capsLocked, let capsBlock = effectiveCapsLocked, !capsBlock.isEmpty {
        apply(override: capsBlock, isSplit: context.isSplit, to: &state)
      }
    }

    return state
  }

  /// Evaluates a `states[].when` predicate dictionary (all specified conditions are ANDed).
  public static func evaluate(
    predicate: CSkinStatePredicate,
    context: CSkinRuntimeContext
  ) -> Bool {
    guard !predicate.isEmpty else { return false }

    if let ro = predicate.rimeOption {
      let current = context.rimeOptions[ro.name] ?? false
      if current != ro.value { return false }
    }
    if let schemas = predicate.rimeSchemas {
      if !schemas.contains(context.rimeSchemaId) { return false }
    }
    if let schemaNames = predicate.rimeSchemaNames {
      if !schemaNames.contains(context.rimeSchemaName) { return false }
    }
    if let returnTypes = predicate.returnKeyTypes {
      if !returnTypes.contains(context.returnKeyTypeRawValue) { return false }
    }
    if let symLock = predicate.symbolicKeyboardLocked {
      if context.symbolicKeyboardLocked != symLock { return false }
    }
    if let emojiLock = predicate.emojiKeyboardLocked {
      if context.emojiKeyboardLocked != emojiLock { return false }
    }
    if let actions = predicate.lastActions {
      guard let last = context.lastAction, actions.contains(last) else { return false }
    }
    if let skinPred = predicate.skinState {
      let current = CSkinSetStatePayload.normalizeValue(context.skinStates[skinPred.key])
      if !skinPred.expectedValues.contains(current) { return false }
    }
    if let expectedHasText = predicate.hasText {
      if context.effectiveHasText != expectedHasText { return false }
    }
    if let expectedReturnEnabled = predicate.returnKeyEnabled {
      if context.returnKeyEnabled != expectedReturnEnabled { return false }
    }

    return true
  }

  /// Exact-only Schema v2 text variable substitution.
  /// **Critical**: Only expands the 5 defined variables; literal `"$"` (such as on symbolic keyboards)
  /// and Unicode hair spaces (`\u200A`) are preserved untouched!
  public static func resolveText(_ rawText: String, context: CSkinRuntimeContext) -> String {
    switch rawText {
    case "$rimeSchemaName":
      return context.rimeSchemaName
    case "$returnKeyType":
      return context.localizedReturnKeyLabel
    case "$rimePreedit":
      return context.rimePreedit
    case "$rimeCandidate":
      return context.rimeFirstCandidate
    case "$rimeCandidateComment":
      return context.rimeFirstCandidateComment
    case "\n":
      return "\n"
    case "\t":
      return "\t"
    default:
      return rawText
    }
  }

  /// Applies a `setSkinState` or `toggleSkinState` action to a mutable skin state dictionary.
  public static func applySkinStateAction(
    _ action: CSkinAction,
    to states: inout [String: String]
  ) -> Bool {
    switch action {
    case .setSkinState(let payload):
      if let value = payload.value {
        states[payload.key] = value
      } else {
        states.removeValue(forKey: payload.key)
      }
      return true

    case .toggleSkinState(let payload):
      let current = CSkinSetStatePayload.normalizeValue(states[payload.key])
      if let values = payload.values, values.count >= 2 {
        let nextIndex: Int
        if let idx = values.firstIndex(of: current) {
          nextIndex = (idx + 1) % values.count
        } else {
          nextIndex = 0
        }
        if let nextVal = values[nextIndex] {
          states[payload.key] = nextVal
        } else {
          states.removeValue(forKey: payload.key)
        }
      } else {
        if current == nil {
          states[payload.key] = "true"
        } else {
          states.removeValue(forKey: payload.key)
        }
      }
      return true

    default:
      return false
    }
  }

  // MARK: - Private Shallow Merge

  private static func apply(
    override: CSkinStateOverride,
    isSplit: Bool,
    to state: inout CSkinResolvedButtonState
  ) {
    state.backgroundStyle = override.backgroundStyle.applying(to: state.backgroundStyle)
    state.foregroundStyle = override.foregroundStyle.applying(to: state.foregroundStyle, clearedDefault: [])
    state.swipeUpForegroundStyle = override.swipeUpForegroundStyle.applying(to: state.swipeUpForegroundStyle, clearedDefault: [])
    state.swipeDownForegroundStyle = override.swipeDownForegroundStyle.applying(to: state.swipeDownForegroundStyle, clearedDefault: [])
    state.hintStyle = override.hintStyle.applying(to: state.hintStyle)
    state.hintSymbolsStyle = override.hintSymbolsStyle.applying(to: state.hintSymbolsStyle)
    state.hintSymbolsGridStyle = override.hintSymbolsGridStyle.applying(to: state.hintSymbolsGridStyle)
    state.animation = override.animation.applying(to: state.animation, clearedDefault: [])
    state.disabled = override.disabled.applying(to: state.disabled, clearedDefault: false)

    state.action = override.action.applying(to: state.action)
    state.repeatAction = override.repeatAction.applying(to: state.repeatAction)
    state.swipeUpAction = override.swipeUpAction.applying(to: state.swipeUpAction)
    state.swipeDownAction = override.swipeDownAction.applying(to: state.swipeDownAction)

    if isSplit, let nestedSplit = override.split?.value {
      apply(override: nestedSplit, isSplit: false, to: &state)
    }
  }
}
