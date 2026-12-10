#if canImport(UIKit)
import Foundation
import HamsterPanelsCore
import UIKit

/// Event-driven, offline-only clipboard monitor for the iOS keyboard extension.
///
/// Never polls in the background: callers invoke `checkClipboardOnAppear()` when the
/// keyboard view appears (or regains focus). Compares `UIPasteboard.general.changeCount`
/// first to avoid redundant reads and iOS pasteboard prompts.
public final class ClipboardMonitor {
  private static let lastChangeCountKey = "smartinput.clipboard.lastChangeCount"

  private let store: ClipboardHistoryStore?
  private let settingsStore: SmartInputSettingsStore
  private let userDefaults: UserDefaults
  private var lastSeenChangeCount: Int
  private var lastCapturedText: String?

  /// Invoked when a new clipboard item or OTP code is captured and `enablePasteBanner` is enabled.
  public var onNewPayload: ((PasteBannerPayload) -> Void)?

  /// The most recently generated banner payload in this session.
  public private(set) var latestPayload: PasteBannerPayload?

  public init(
    store: ClipboardHistoryStore? = try? ClipboardHistoryStore.makeShared(),
    settingsStore: SmartInputSettingsStore = .shared,
    userDefaults: UserDefaults = AppGroupResolver.shared.sharedUserDefaults()
  ) {
    self.store = store
    self.settingsStore = settingsStore
    self.userDefaults = userDefaults
    if userDefaults.object(forKey: Self.lastChangeCountKey) != nil {
      self.lastSeenChangeCount = userDefaults.integer(forKey: Self.lastChangeCountKey)
    } else {
      self.lastSeenChangeCount = -1
    }
  }

  /// Checks `UIPasteboard.general.changeCount` once on keyboard appear (no background polling).
  /// Runs `OTPCodeExtractor`, saves to `ClipboardHistoryStore`, and emits `PasteBannerPayload`.
  @discardableResult
  public func checkClipboardOnAppear() -> PasteBannerPayload? {
    let settings = settingsStore.load()
    guard settings.enableClipboardMonitor else {
      return nil
    }

    let pasteboard = UIPasteboard.general
    let currentChangeCount = pasteboard.changeCount
    guard currentChangeCount != lastSeenChangeCount else {
      return nil
    }

    lastSeenChangeCount = currentChangeCount
    userDefaults.set(currentChangeCount, forKey: Self.lastChangeCountKey)

    guard pasteboard.hasStrings, let rawString = pasteboard.string else {
      return nil
    }

    let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return nil
    }

    // Avoid re-popping the banner if pasteboard changeCount ticked with identical text
    if rawString == lastCapturedText {
      return nil
    }
    lastCapturedText = rawString

    let otpResult = settings.enableOTPExtraction ? OTPCodeExtractor.extract(from: rawString) : nil

    let savedItem: ClipboardItem
    if let store {
      try? store.updateMaxHistory(settings.clipboardMaxHistory)
      if let upserted = try? store.upsert(
        text: rawString,
        createdAt: Date(),
        isOTP: otpResult != nil,
        otpCode: otpResult?.code
      ) {
        savedItem = upserted
      } else {
        savedItem = ClipboardItem(
          id: -1,
          text: ClipboardHistoryStore.truncateUTF8(rawString, maxBytes: ClipboardHistoryStore.maxEntryUTF8Bytes),
          createdAt: Date(),
          isPinned: false,
          isOTP: otpResult != nil,
          otpCode: otpResult?.code
        )
      }
    } else {
      savedItem = ClipboardItem(
        id: -1,
        text: ClipboardHistoryStore.truncateUTF8(rawString, maxBytes: ClipboardHistoryStore.maxEntryUTF8Bytes),
        createdAt: Date(),
        isPinned: false,
        isOTP: otpResult != nil,
        otpCode: otpResult?.code
      )
    }

    let payload = PasteBannerPayload.make(from: savedItem, otpResult: otpResult)
    latestPayload = payload

    if settings.enablePasteBanner {
      if Thread.isMainThread {
        onNewPayload?(payload)
      } else {
        DispatchQueue.main.async { [weak self] in
          self?.onNewPayload?(payload)
        }
      }
    }

    return payload
  }

  /// Resets the tracked `changeCount` so the next `checkClipboardOnAppear()` re-evaluates the pasteboard.
  public func resetTrackedChangeCount() {
    lastSeenChangeCount = -1
    lastCapturedText = nil
    userDefaults.removeObject(forKey: Self.lastChangeCountKey)
  }
}
#endif
