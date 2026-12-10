import Foundation

/// Controls what text appears inline inside the host app's marked text / preedit strip while typing.
public enum PreeditDisplayMode: String, Codable, CaseIterable, Hashable, Sendable {
  /// Hamster original default: displays raw/formatted Rime preedit (e.g. `"wo'xiang"` or `"96'94264"`).
  case rawPreedit
  /// iOS 26 / 元书 style: displays the top candidate text inline (e.g. `"我想"`) while typing.
  case firstCandidate
}

/// Configuration for inline preedit presentation and candidate bar deduplication.
public struct InlinePreeditConfiguration: Equatable, Hashable, Codable, Sendable {
  /// Determines whether inline marked text shows raw Rime preedit or the top candidate.
  public var preeditDisplayMode: PreeditDisplayMode
  /// When `true`, omits index `0` from the candidate bar so the first candidate isn't duplicated
  /// when already displayed inline in `.firstCandidate` mode (or rendered separately by a skin).
  /// Callers normally pair `hideFirstCandidateInBar == true` with `preeditDisplayMode == .firstCandidate`
  /// (`.ios26InlineRecommended`).
  public var hideFirstCandidateInBar: Bool
  /// When `true` (default), keeps the sole candidate visible if `candidates.count == 1` so the
  /// candidate bar never goes completely blank while typing. Set `false` to strictly hide index 0
  /// even for a single candidate when `preeditDisplayMode == .firstCandidate`.
  public var keepSingleCandidateVisible: Bool

  public static let hamsterDefault = InlinePreeditConfiguration(
    preeditDisplayMode: .rawPreedit,
    hideFirstCandidateInBar: false,
    keepSingleCandidateVisible: true
  )

  public static let ios26InlineRecommended = InlinePreeditConfiguration(
    preeditDisplayMode: .firstCandidate,
    hideFirstCandidateInBar: true,
    keepSingleCandidateVisible: true
  )

  public init(
    preeditDisplayMode: PreeditDisplayMode = .rawPreedit,
    hideFirstCandidateInBar: Bool = false,
    keepSingleCandidateVisible: Bool = true
  ) {
    self.preeditDisplayMode = preeditDisplayMode
    self.hideFirstCandidateInBar = hideFirstCandidateInBar
    self.keepSingleCandidateVisible = keepSingleCandidateVisible
  }
}

/// Result of processing Rime's current preedit and candidate list for display & tap-index translation.
public struct ProcessedPreeditState<Candidate>: Equatable where Candidate: Equatable {
  /// Text to show inline via `setMarkedText` or inside the skin's preedit strip.
  public let inlinePreeditText: String
  /// Candidates to render in the candidate bar (may omit Rime index `0` when `isFirstCandidateHidden`).
  public let displayedCandidates: [Candidate]
  /// Total number of underlying Rime candidates before optional index-0 hiding.
  public let totalRimeCandidateCount: Int
  /// `true` iff Rime candidate index `0` was omitted from `displayedCandidates`.
  public let isFirstCandidateHidden: Bool

  /// Translates a tapped bar index (`0 ..< displayedCandidates.count`) back into the exact Rime candidate index.
  /// Returns `nil` when `displayIndex` is out of bounds.
  public func rimeCandidateIndex(forDisplayIndex displayIndex: Int) -> Int? {
    guard displayIndex >= 0, displayIndex < displayedCandidates.count else {
      return nil
    }
    let mapped = isFirstCandidateHidden ? (displayIndex + 1) : displayIndex
    guard mapped >= 0, mapped < totalRimeCandidateCount else {
      return nil
    }
    return mapped
  }

  /// Translates an underlying Rime candidate index back into its bar display index (`nil` if hidden or out of bounds).
  public func displayIndex(forRimeCandidateIndex rimeIndex: Int) -> Int? {
    guard rimeIndex >= 0, rimeIndex < totalRimeCandidateCount else {
      return nil
    }
    if isFirstCandidateHidden {
      guard rimeIndex > 0 else { return nil }
      let idx = rimeIndex - 1
      return idx < displayedCandidates.count ? idx : nil
    }
    return rimeIndex < displayedCandidates.count ? rimeIndex : nil
  }
}

/// Pure Swift processor for inline preedit display mode and candidate-bar first-item hiding/index mapping.
public struct InlinePreeditProcessor: Equatable, Hashable, Sendable {
  public var configuration: InlinePreeditConfiguration

  public init(configuration: InlinePreeditConfiguration = .hamsterDefault) {
    self.configuration = configuration
  }

  public init(
    preeditDisplayMode: PreeditDisplayMode,
    hideFirstCandidateInBar: Bool,
    keepSingleCandidateVisible: Bool = true
  ) {
    self.configuration = InlinePreeditConfiguration(
      preeditDisplayMode: preeditDisplayMode,
      hideFirstCandidateInBar: hideFirstCandidateInBar,
      keepSingleCandidateVisible: keepSingleCandidateVisible
    )
  }

  /// Computes inline preedit text and displayed candidates for any generic candidate model.
  ///
  /// - Parameters:
  ///   - rawPreedit: Raw or formatted preedit string from Rime (e.g. `context.composition.preedit`).
  ///   - candidates: Ordered list of Rime candidates (index `0` is Rime's primary candidate).
  ///   - textProvider: Extracts the display text of a candidate (used when `preeditDisplayMode == .firstCandidate`).
  public func process<Candidate: Equatable>(
    rawPreedit: String,
    candidates: [Candidate],
    textProvider: (Candidate) -> String
  ) -> ProcessedPreeditState<Candidate> {
    guard !candidates.isEmpty else {
      return ProcessedPreeditState(
        inlinePreeditText: rawPreedit,
        displayedCandidates: [],
        totalRimeCandidateCount: 0,
        isFirstCandidateHidden: false
      )
    }

    let topCandidateText = textProvider(candidates[0])
    let inlineText: String
    switch configuration.preeditDisplayMode {
    case .rawPreedit:
      inlineText = rawPreedit
    case .firstCandidate:
      inlineText = topCandidateText.isEmpty ? rawPreedit : topCandidateText
    }

    let shouldHideFirst: Bool
    if !configuration.hideFirstCandidateInBar {
      shouldHideFirst = false
    } else if candidates.count > 1 {
      shouldHideFirst = true
    } else {
      // Single candidate edge case: hide only if caller explicitly opted out of keeping it visible
      // AND the candidate is actually shown inline via `.firstCandidate`.
      shouldHideFirst = !configuration.keepSingleCandidateVisible
        && configuration.preeditDisplayMode == .firstCandidate
        && !topCandidateText.isEmpty
    }

    let displayed = shouldHideFirst ? Array(candidates.dropFirst()) : candidates
    return ProcessedPreeditState(
      inlinePreeditText: inlineText,
      displayedCandidates: displayed,
      totalRimeCandidateCount: candidates.count,
      isFirstCandidateHidden: shouldHideFirst
    )
  }

  /// Convenience overload for `[String]` candidate lists.
  public func process(
    rawPreedit: String,
    candidates: [String]
  ) -> ProcessedPreeditState<String> {
    process(rawPreedit: rawPreedit, candidates: candidates) { $0 }
  }

  /// Direct index translation helper when callers do not retain a `ProcessedPreeditState`.
  public func rimeCandidateIndex(
    forDisplayIndex displayIndex: Int,
    totalRimeCandidateCount: Int,
    firstCandidateText: String? = nil
  ) -> Int? {
    guard totalRimeCandidateCount > 0, displayIndex >= 0 else { return nil }
    let hidden: Bool
    if !configuration.hideFirstCandidateInBar {
      hidden = false
    } else if totalRimeCandidateCount > 1 {
      hidden = true
    } else {
      let hasInlineTop = !(firstCandidateText ?? "").isEmpty
      hidden = !configuration.keepSingleCandidateVisible
        && configuration.preeditDisplayMode == .firstCandidate
        && hasInlineTop
    }

    let displayedCount = hidden ? (totalRimeCandidateCount - 1) : totalRimeCandidateCount
    guard displayIndex < displayedCount else { return nil }
    return hidden ? (displayIndex + 1) : displayIndex
  }
}
