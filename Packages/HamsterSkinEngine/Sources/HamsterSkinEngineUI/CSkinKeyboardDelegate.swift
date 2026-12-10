#if canImport(UIKit)
import Foundation
import HamsterSkinEngineCore
import UIKit

// MARK: - Candidate & Filter Models

public struct CSkinCandidateItem: Equatable, Hashable, Sendable {
  public var index: Int
  public var text: String
  public var comment: String?
  public var label: String?
  public var isPreferred: Bool
  /// True for post-commit next-word predictions (when RIME is not composing).
  public var isPrediction: Bool

  public init(
    index: Int,
    text: String,
    comment: String? = nil,
    label: String? = nil,
    isPreferred: Bool = false,
    isPrediction: Bool = false
  ) {
    self.index = index
    self.text = text
    self.comment = comment
    self.label = label
    self.isPreferred = isPreferred
    self.isPrediction = isPrediction
  }
}

public enum CSkinCandidateFilterScope: Int, CaseIterable, Sendable {
  case all = 0
  case singleChar = 1
  case emoji = 2

  public var title: String {
    switch self {
    case .all: return "全部"
    case .singleChar: return "单字"
    case .emoji: return "表情"
    }
  }
}

public enum CSkinStrokeCategory: String, CaseIterable, Sendable {
  case horizontal = "一"
  case vertical = "丨"
  case leftFalling = "丿"
  case dot = "丶"
  case turning = "乙"
}

// MARK: - Delegate Protocol for Integrating with HamsterKeyboardKit

@MainActor
public protocol CSkinKeyboardDelegate: AnyObject {
  /// Triggered when a key tap, swipe, or long-press hint cell fires a Schema v2 action.
  /// - Note: `character` actions should route through RIME (except on `alphabetic`),
  ///         `symbol` actions should bypass RIME (committing pending composition first),
  ///         `combine` actions must flush RIME commit text synchronously before running subsequent actions.
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didTriggerAction action: CSkinAction,
    sourceKey: String?
  )

  /// Triggered repeatedly while holding a key that specifies `repeatAction` (e.g. `backspace`).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didTriggerRepeatAction action: CSkinAction,
    sourceKey: String?
  )

  /// User tapped a candidate or post-commit prediction chip in the horizontal bar or filter panel.
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectCandidate item: CSkinCandidateItem
  )

  /// User triggered an entry from `candidateContextMenu` (e.g. `#copy`, `sendKeys: 'Shift+Delete'`).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didInvokeCandidateContextAction action: CSkinAction,
    candidate: CSkinCandidateItem
  )

  /// User tapped a pinyin syllable in the `t9HorizontalSymbols` strip (e.g. `qiu`, `shu`).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectT9PinyinSyllable syllable: String
  )

  /// User tapped an item in `symbols` / `classifiedSymbols` / `subClassifiedSymbols` (e.g. Kaomoji).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSelectSymbol item: CSkinDataSourceItem
  )

  /// User dragged horizontally on a `space` key to move the input cursor.
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didDragSpaceByCharacterOffset offset: Int
  )

  /// Skin requested switching to a keyboard type (including built-in & custom names like `abcNumeric`).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didSwitchKeyboardType keyboardType: String
  )

  /// Skin requested opening the built-in Emoji panel (`keyboardType: emojis` when skin omits `emojis`).
  func skinKeyboardDidRequestBuiltInEmojiPanel(_ rootView: CSkinKeyboardRootView)

  /// Skin requested returning to the primary keyboard (`returnPrimaryKeyboard`).
  func skinKeyboardDidRequestReturnPrimaryKeyboard(_ rootView: CSkinKeyboardRootView)

  /// Skin requested returning to the previous keyboard (`returnLastKeyboard`).
  func skinKeyboardDidRequestReturnLastKeyboard(_ rootView: CSkinKeyboardRootView)

  /// User tapped a `#...` shortcut command that requires host-controller handling
  /// (e.g. `#keyboardMenu`, `#方案切换`, `#showPasteboardView`, `#showPhraseView`, `#中英切换`, `#重输`).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didRequestShortcut command: CSkinShortcutCommand
  )

  /// User tapped the close button on a post-commit prediction strip.
  func skinKeyboardDidDismissPredictions(_ rootView: CSkinKeyboardRootView)

  /// Notifies the host `UIInputViewController` when total required keyboard height changes
  /// (orientation, inline mode toggle, keyboard page switch, or `KeyboardHeightConfig` change).
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didChangePreferredHeight height: CGFloat
  )

  /// Optional feedback hook fired on non-disabled key press for audio/haptic feedback.
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    didPressKeyWithAction action: CSkinAction?
  )

  /// Optional stroke filter matcher for `CSkinCandidateFilterPanelView` when user selects a first-stroke chip.
  func skinKeyboard(
    _ rootView: CSkinKeyboardRootView,
    candidate item: CSkinCandidateItem,
    matchesStroke stroke: CSkinStrokeCategory
  ) -> Bool
}

public extension CSkinKeyboardDelegate {
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didTriggerRepeatAction action: CSkinAction, sourceKey: String?) {
    skinKeyboard(rootView, didTriggerAction: action, sourceKey: sourceKey)
  }

  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didInvokeCandidateContextAction action: CSkinAction, candidate: CSkinCandidateItem) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didSelectT9PinyinSyllable syllable: String) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didSelectSymbol item: CSkinDataSourceItem) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didDragSpaceByCharacterOffset offset: Int) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didSwitchKeyboardType keyboardType: String) {}
  func skinKeyboardDidRequestBuiltInEmojiPanel(_ rootView: CSkinKeyboardRootView) {}
  func skinKeyboardDidRequestReturnPrimaryKeyboard(_ rootView: CSkinKeyboardRootView) {}
  func skinKeyboardDidRequestReturnLastKeyboard(_ rootView: CSkinKeyboardRootView) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didRequestShortcut command: CSkinShortcutCommand) {
    skinKeyboard(rootView, didTriggerAction: .shortcut(command), sourceKey: nil)
  }
  func skinKeyboardDidDismissPredictions(_ rootView: CSkinKeyboardRootView) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didChangePreferredHeight height: CGFloat) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, didPressKeyWithAction action: CSkinAction?) {}
  func skinKeyboard(_ rootView: CSkinKeyboardRootView, candidate item: CSkinCandidateItem, matchesStroke stroke: CSkinStrokeCategory) -> Bool {
    return true
  }
}
#endif
