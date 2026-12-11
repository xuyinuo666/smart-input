import Foundation
import HamsterPanelsCore

/// Cross-platform namespace metadata so `HamsterPanelsUI` builds cleanly on both iOS and macOS CI.
public enum HamsterPanelsUIInfo {
  public static let moduleName = "HamsterPanelsUI"
  #if canImport(UIKit)
  public static let isUIKitAvailable = true
  #else
  public static let isUIKitAvailable = false
  #endif
}

/// Payload emitted when a new clipboard entry or extracted OTP should be offered in `PasteBannerView`.
public struct PasteBannerPayload: Equatable, Sendable {
  public let item: ClipboardItem
  /// User-facing preview text (e.g. `"验证码: 123456"` or single-line truncated clipboard snippet).
  public let displayText: String
  /// Exact text inserted into the active input field on 1-tap.
  public let insertText: String
  /// Whether this payload represents an extracted verification code (OTP).
  public let isOTP: Bool
  /// Optional OTP badge label (e.g. `"验证码"`, `"取件码"`, `"OTP"`).
  public let otpLabel: String?
  /// Optional source badge label for remote/synced clipboard items (e.g. `"云同步"` or device name).
  public let sourceBadge: String?

  public init(
    item: ClipboardItem,
    displayText: String,
    insertText: String,
    isOTP: Bool,
    otpLabel: String?,
    sourceBadge: String? = nil
  ) {
    self.item = item
    self.displayText = displayText
    self.insertText = insertText
    self.isOTP = isOTP
    self.otpLabel = otpLabel
    self.sourceBadge = sourceBadge
  }

  /// Creates a banner payload from a `ClipboardItem` and optional `OTPExtractionResult`.
  public static func make(
    from item: ClipboardItem,
    otpResult: OTPExtractionResult? = nil,
    maxPreviewLength: Int = 42,
    sourceBadge: String? = nil
  ) -> PasteBannerPayload {
    if item.isOTP, let code = item.otpCode, !code.isEmpty {
      let label = otpResult?.label ?? "验证码"
      return PasteBannerPayload(
        item: item,
        displayText: "\(label): \(code)",
        insertText: code,
        isOTP: true,
        otpLabel: label,
        sourceBadge: sourceBadge
      )
    }

    let preview = singleLinePreview(of: item.text, maxLength: maxPreviewLength)
    return PasteBannerPayload(
      item: item,
      displayText: preview,
      insertText: item.text,
      isOTP: false,
      otpLabel: nil,
      sourceBadge: sourceBadge
    )
  }

  public static func singleLinePreview(of text: String, maxLength: Int = 42) -> String {
    let collapsed = text
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    guard collapsed.count > maxLength else { return collapsed }
    return String(collapsed.prefix(max(1, maxLength - 1))) + "…"
  }
}
