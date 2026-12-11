import Foundation

/// Provenance of a post-commit next-word prediction candidate.
public enum PredictionSource: String, Codable, Hashable, Sendable {
  /// Candidate was boosted or learned from the user's writable App Group frequency table.
  case userAdapted
  /// Candidate matched an exact multi-char (or direct single-char) context in the bundled corpus DB.
  case corpus
  /// Candidate came from a 1-char tail fallback after multi-char context lookups found too few hits.
  case fallback
}

/// A single ranked next-word prediction item displayed in the candidate bar after commit.
public struct PredictionCandidate: Hashable, Codable, Sendable {
  /// Text inserted when the user taps this prediction chip.
  public let text: String
  /// Ranking origin (`.userAdapted`, `.corpus`, or `.fallback`).
  public let source: PredictionSource
  /// Unified integer ranking score (higher ranks first).
  public let score: Int
  /// The context slice that produced this hit (e.g. `"我想"`, `"猫"`).
  public let matchedContext: String

  public init(
    text: String,
    source: PredictionSource,
    score: Int,
    matchedContext: String = ""
  ) {
    self.text = text
    self.source = source
    self.score = score
    self.matchedContext = matchedContext
  }
}

/// Metadata stored inside the bundled `predict.sqlite` database.
public struct PredictionDatabaseMetadata: Equatable, Hashable, Sendable {
  public let schemaVersion: String
  public let builtAtUTC: String
  public let license: String
  public let sources: String
  public let contextCount: Int
  public let rowCount: Int

  public init(
    schemaVersion: String,
    builtAtUTC: String,
    license: String,
    sources: String,
    contextCount: Int,
    rowCount: Int
  ) {
    self.schemaVersion = schemaVersion
    self.builtAtUTC = builtAtUTC
    self.license = license
    self.sources = sources
    self.contextCount = contextCount
    self.rowCount = rowCount
  }
}

/// A learned `(context -> candidate)` next-word habit stored in `user_predict.sqlite`.
public struct UserHabitRecord: Equatable, Hashable, Codable, Sendable {
  public let context: String
  public let candidate: String
  public let freq: Int
  public let lastUsed: Int64

  public init(context: String, candidate: String, freq: Int, lastUsed: Int64) {
    self.context = context
    self.candidate = candidate
    self.freq = freq
    self.lastUsed = lastUsed
  }
}

/// A learned whole word or mixed-script phrase stored in `user_predict.sqlite` (`user_lexicon`).
public struct UserLexiconRecord: Equatable, Hashable, Codable, Sendable {
  public let term: String
  public let freq: Int
  public let lastUsed: Int64

  public init(term: String, freq: Int, lastUsed: Int64) {
    self.term = term
    self.freq = freq
    self.lastUsed = lastUsed
  }
}

/// Extracted mixed-script (CJK + English + digits + connectors) tail context before the cursor.
public struct MixedContextInfo: Equatable, Sendable {
  /// Contiguous token immediately before the cursor (`""` if cursor follows whitespace).
  public let contiguousTail: String
  /// Token immediately before the cursor after stripping trailing horizontal spaces.
  public let strippedSpaceTail: String
  /// `true` when at least one horizontal space sits between the tail token and the cursor.
  public let hadTrailingSpace: Bool

  public init(contiguousTail: String, strippedSpaceTail: String, hadTrailingSpace: Bool) {
    self.contiguousTail = contiguousTail
    self.strippedSpaceTail = strippedSpaceTail
    self.hadTrailingSpace = hadTrailingSpace
  }
}

/// Errors thrown by `NextWordPredictor` when opening or mutating SQLite stores.
public enum PredictionError: Error, LocalizedError, Equatable, Sendable {
  case databaseNotFound(String)
  case sqliteOpenFailed(path: String, code: Int32, message: String)
  case sqliteExecutionFailed(code: Int32, message: String)

  public var errorDescription: String? {
    switch self {
    case .databaseNotFound(let path):
      return "Prediction SQLite database not found at path: \(path)"
    case .sqliteOpenFailed(let path, let code, let message):
      return "Failed to open SQLite database at \(path) (code \(code)): \(message)"
    case .sqliteExecutionFailed(let code, let message):
      return "SQLite execution failed (code \(code)): \(message)"
    }
  }
}
