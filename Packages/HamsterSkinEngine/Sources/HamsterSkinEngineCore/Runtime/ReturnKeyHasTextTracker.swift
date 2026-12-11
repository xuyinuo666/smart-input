import Foundation

/// Deterministic state tracker bridging iOS `UITextDocumentProxy.hasText` asynchronous XPC lag
/// during text commits, backspaces, inline `markedText` clears, and Return/Send submissions.
///
/// Key guarantees:
/// 1. Strictly treats `UITextDocumentProxy.hasText` as the authoritative host boolean outside
///    short transition windows — never treats newline-only `documentContextBeforeInput` as text.
/// 2. Immediately lights up `发送` (0 ms lag) on text insert/commit, while auto-expiring the
///    optimistic window so it can never get stuck `true`.
/// 3. Immediately clears any insert optimism on backspace/delete/enter, and immediately dims
///    `发送` (0 ms lag) when deleting the final character or clearing empty `markedText`.
public struct ReturnKeyHasTextTracker: Equatable, Sendable {
  public static let defaultTransitionWindow: Double = 0.35

  private var optimisticInsertUntil: Double = 0
  private var optimisticEmptyUntil: Double = 0

  public init() {}

  public mutating func reset() {
    optimisticInsertUntil = 0
    optimisticEmptyUntil = 0
  }

  /// Records that the keyboard just inserted non-empty text into `textDocumentProxy`.
  public mutating func noteTextInserted(now: Double, window: Double = defaultTransitionWindow) {
    optimisticEmptyUntil = 0
    optimisticInsertUntil = now + max(0, window)
  }

  /// Records that the keyboard deleted text, cleared inline `markedText` to empty, or submitted (`enter`).
  ///
  /// - Parameter likelyEmpty: `true` when we know the input box is now empty (e.g. deleting the final
  ///   remaining character or clearing `markedText` when no surrounding text exists). Suppresses stale
  ///   `proxyHasText == true` during the brief XPC flush window.
  public mutating func noteTextDeletedOrSubmitted(
    likelyEmpty: Bool,
    now: Double,
    window: Double = defaultTransitionWindow
  ) {
    optimisticInsertUntil = 0
    if likelyEmpty {
      optimisticEmptyUntil = now + max(0, window)
    } else {
      optimisticEmptyUntil = 0
    }
  }

  /// Records an incoming `UIInputViewController.textDidChange(_:)` callback from the host app.
  ///
  /// - Returns: `true` when the host confirmed the field is genuinely empty (safe to clear predictions).
  @discardableResult
  public mutating func noteHostTextDidChange(proxyHasText: Bool, now: Double) -> Bool {
    if proxyHasText {
      optimisticInsertUntil = 0
      if now >= optimisticEmptyUntil {
        optimisticEmptyUntil = 0
      }
      return false
    } else {
      optimisticEmptyUntil = 0
      if now >= optimisticInsertUntil {
        optimisticInsertUntil = 0
        return true
      }
      // Ignore transient `hasText == false` fired by `setMarkedText("")` 1ms before `insertText(commitText)`.
      return false
    }
  }

  /// Resolves the effective `hasText` value for `CSkinRuntimeContext`.
  public mutating func resolveHasText(proxyHasText: Bool, now: Double) -> Bool {
    if now >= optimisticInsertUntil {
      optimisticInsertUntil = 0
    }
    if now >= optimisticEmptyUntil {
      optimisticEmptyUntil = 0
    }

    if proxyHasText {
      optimisticInsertUntil = 0
      if optimisticEmptyUntil > now {
        return false
      }
      return true
    } else {
      optimisticEmptyUntil = 0
      if optimisticInsertUntil > now {
        return true
      }
      return false
    }
  }
}
