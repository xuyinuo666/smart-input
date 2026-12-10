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
