import Foundation

// MARK: - Skin State Actions

public struct CSkinSetStatePayload: Equatable, Hashable, Sendable {
  public var key: String
  /// `nil`, `""`, or `"false"` all represent the off/cleared state.
  public var value: String?

  public init(key: String, value: String?) {
    self.key = key
    self.value = CSkinSetStatePayload.normalizeValue(value)
  }

  public static func normalizeValue(_ raw: String?) -> String? {
    guard let raw = raw, !raw.isEmpty, raw != "false" else { return nil }
    return raw
  }
}

public struct CSkinToggleStatePayload: Equatable, Hashable, Sendable {
  public var key: String
  /// If `nil`, toggles between off (`nil`) and `"true"`. If non-empty (>= 2 entries), cycles through `values`.
  public var values: [String?]?

  public init(key: String, values: [String?]? = nil) {
    self.key = key
    self.values = values?.map { CSkinSetStatePayload.normalizeValue($0) }
  }
}

public enum CSkinAdjacentKeyCorrectionMode: String, Equatable, Hashable, Sendable {
  case toggle
  case on
  case off
}

// MARK: - Schema v2 Shortcut Commands (all 47 documented shortcuts + legacy aliases)

public enum CSkinShortcutCommand: String, Equatable, Hashable, Sendable, CaseIterable {
  case simplifiedTraditionalSwitch = "#简繁切换"
  case chineseEnglishSwitch = "#中英切换"
  case rimeSwitcher = "#RimeSwitcher"
  case selectSecondary = "#次选上屏"
  case selectTertiary = "#三选上屏"
  case switchSchema = "#方案切换"
  case beginOfLine = "#行首"
  case endOfLine = "#行尾"
  case newLine = "#换行"
  case enter = "#Enter"
  case clearPreedit = "#重输"
  case oneHandLeft = "#左手模式"
  case oneHandRight = "#右手模式"
  case cut = "#cut"
  case copy = "#copy"
  case paste = "#paste"
  case selectText = "#selectText"
  case deleteText = "#deleteText"
  case deleteTextBeforeCursor = "#deleteTextBeforeCursor"
  case deleteTextAfterCursor = "#deleteTextAfterCursor"
  case undo = "#undo"
  case redo = "#redo"
  case subCollectionPageUp = "#subCollectionPageUp"
  case subCollectionPageDown = "#subCollectionPageDown"
  case verticalCandidatesPageUp = "#verticalCandidatesPageUp"
  case verticalCandidatesPageDown = "#verticalCandidatesPageDown"
  case showPhraseView = "#showPhraseView"
  case showPhraseSearchView = "#showPhraseSearchView"
  case showPasteboardView = "#showPasteboardView"
  case showPasteboardSearchView = "#showPasteboardSearchView"
  case showAIChatView = "#showAIChatView"
  case showEmojiSearchView = "#showEmojiSearchView"
  case toggleScriptView = "#toggleScriptView"
  case toggleCommandView = "#toggleCommandView"
  case toggleSymbolBar = "#toggleSymbolBar"
  case candidatesBarStateToggle = "#candidatesBarStateToggle"
  case candidateFilterPanelToggle = "#candidateFilterPanelToggle"
  case rimePreviousPage = "#rimePreviousPage"
  case rimeNextPage = "#rimeNextPage"
  case toggleInlineMode = "#toggleInlineMode"
  case toggleEmbeddedInputMode = "#toggleEmbeddedInputMode"
  case keyboardPerformance = "#keyboardPerformance"
  case keyboardMenu = "#keyboardMenu"
  case clearSystemPasteboard = "#clearSystemPasteboard"
  case readSystemPasteboard = "#readSystemPasteboard"
  case toggleSplitState = "#toggleSplitState"
  case rimeDeploy = "#rimeDeploy"
  case rimeSync = "#rimeSync"

  public init?(alias raw: String) {
    if let exact = CSkinShortcutCommand(rawValue: raw) {
      self = exact
      return
    }
    switch raw {
    case "#繁简切换": self = .simplifiedTraditionalSwitch
    case "#剪切": self = .cut
    case "#复制": self = .copy
    case "#粘贴": self = .paste
    default: return nil
    }
  }
}

// MARK: - CSkinAction (All 23 Scalars + All 24 Object Actions)

public indirect enum CSkinAction: Equatable, Hashable, Sendable {
  // Scalar actions (23)
  case backspace
  case deleteForward
  case command
  case control
  case dictation
  case dismissKeyboard
  case escape
  case function
  case moveCursorBackward
  case moveCursorForward
  case nextKeyboard
  case option
  case settings
  case space
  case systemSettings
  case tab
  case shift
  case enter
  case returnPrimaryKeyboard
  case returnLastKeyboard
  case symbolicKeyboardLockStateToggle
  case emojiKeyboardLockStateToggle
  case none

  // Object actions (24)
  case combine([CSkinAction])
  case setSkinState(CSkinSetStatePayload)
  case toggleSkinState(CSkinToggleStatePayload)
  /// Routed through RIME engine (unless on alphabetic keyboard or rejected by RIME).
  case character(String)
  /// Inserted directly, bypassing RIME (commits pending composition first if composing).
  case symbol(String)
  case shortcut(CSkinShortcutCommand)
  case unknownShortcut(String)
  case floatKeyboardType(String)
  case sendKeys(String)
  case sendKeyEvent(String)
  case rimeOption(String)
  case adjacentKeyCorrection(CSkinAdjacentKeyCorrectionMode)
  case delay(Int)
  case openURL(String)
  case runScript(String)
  case runScriptSilently(String)
  case openScript(String)
  case phrase(String)
  case snippet(String)
  case ai(String)
  case userNotification(String)
  case keyboardType(String)
  case switchRimeSchema(String)
  case switchInputMethod(String)

  public static func parseScalar(_ raw: String) -> CSkinAction? {
    switch raw {
    case "backspace": return .backspace
    case "deleteForward": return .deleteForward
    case "command": return .command
    case "control": return .control
    case "dictation": return .dictation
    case "dismissKeyboard": return .dismissKeyboard
    case "escape": return .escape
    case "function": return .function
    case "moveCursorBackward": return .moveCursorBackward
    case "moveCursorForward": return .moveCursorForward
    case "nextKeyboard": return .nextKeyboard
    case "option": return .option
    case "settings": return .settings
    case "space": return .space
    case "systemSettings": return .systemSettings
    case "tab": return .tab
    case "shift": return .shift
    case "enter": return .enter
    case "returnPrimaryKeyboard": return .returnPrimaryKeyboard
    case "returnLastKeyboard": return .returnLastKeyboard
    case "symbolicKeyboardLockStateToggle": return .symbolicKeyboardLockStateToggle
    case "emojiKeyboardLockStateToggle": return .emojiKeyboardLockStateToggle
    case "none": return CSkinAction.none
    default: return nil
    }
  }
}
