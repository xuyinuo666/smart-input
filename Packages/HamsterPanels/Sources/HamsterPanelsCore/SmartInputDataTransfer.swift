import Foundation

/// Import conflict resolution mode for SmartInput user data transfer.
public enum SmartInputImportMode: String, Codable, Equatable, Sendable {
  case merge
  case replace
}

/// Portable user habit rule (`context -> candidate`) for backup and cross-device transfer.
public struct TransferHabitRule: Codable, Equatable, Hashable, Sendable {
  public var context: String
  public var candidate: String
  public var freq: Int
  public var lastUsed: Int64

  public init(
    context: String,
    candidate: String,
    freq: Int = 4,
    lastUsed: Int64 = Int64(Date().timeIntervalSince1970)
  ) {
    self.context = context
    self.candidate = candidate
    self.freq = freq
    self.lastUsed = lastUsed
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.context = try c.decode(String.self, forKey: .context)
    self.candidate = try c.decode(String.self, forKey: .candidate)
    self.freq = try c.decodeIfPresent(Int.self, forKey: .freq) ?? 4
    self.lastUsed = try c.decodeIfPresent(Int64.self, forKey: .lastUsed) ?? Int64(Date().timeIntervalSince1970)
  }
}

/// Portable user lexicon term entry for backup and cross-device transfer.
public struct TransferLexiconEntry: Codable, Equatable, Hashable, Sendable {
  public var term: String
  public var freq: Int
  public var lastUsed: Int64

  public init(
    term: String,
    freq: Int = 4,
    lastUsed: Int64 = Int64(Date().timeIntervalSince1970)
  ) {
    self.term = term
    self.freq = freq
    self.lastUsed = lastUsed
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.term = try c.decode(String.self, forKey: .term)
    self.freq = try c.decodeIfPresent(Int.self, forKey: .freq) ?? 4
    self.lastUsed = try c.decodeIfPresent(Int64.self, forKey: .lastUsed) ?? Int64(Date().timeIntervalSince1970)
  }
}

/// Portable common phrase entry for backup and cross-device transfer.
public struct TransferPhraseEntry: Codable, Equatable, Hashable, Sendable {
  public var title: String
  public var content: String
  public var category: String
  public var sortOrder: Int

  public init(
    title: String,
    content: String,
    category: String = CommonPhraseStore.defaultCategory,
    sortOrder: Int = 0
  ) {
    self.title = title
    self.content = content
    self.category = category
    self.sortOrder = sortOrder
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    self.content = try c.decode(String.self, forKey: .content)
    self.category = try c.decodeIfPresent(String.self, forKey: .category) ?? CommonPhraseStore.defaultCategory
    self.sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
  }
}

/// Complete SmartInput user data transfer bundle (habits, lexicon, common phrases).
public struct SmartInputTransferBundle: Codable, Equatable, Sendable {
  public var format: String
  public var version: Int
  public var exportedAt: Date
  public var habits: [TransferHabitRule]
  public var lexicon: [TransferLexiconEntry]
  public var commonPhrases: [TransferPhraseEntry]

  public init(
    format: String = "smartinput-transfer-v1",
    version: Int = 1,
    exportedAt: Date = Date(),
    habits: [TransferHabitRule] = [],
    lexicon: [TransferLexiconEntry] = [],
    commonPhrases: [TransferPhraseEntry] = []
  ) {
    self.format = format
    self.version = version
    self.exportedAt = exportedAt
    self.habits = habits
    self.lexicon = lexicon
    self.commonPhrases = commonPhrases
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.format = try c.decodeIfPresent(String.self, forKey: .format) ?? "smartinput-transfer-v1"
    self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
    self.exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
    self.habits = try c.decodeIfPresent([TransferHabitRule].self, forKey: .habits) ?? []
    self.lexicon = try c.decodeIfPresent([TransferLexiconEntry].self, forKey: .lexicon) ?? []
    self.commonPhrases = try c.decodeIfPresent([TransferPhraseEntry].self, forKey: .commonPhrases) ?? []
  }
}

/// Errors raised while parsing or exporting SmartInput transfer payloads.
public enum SmartInputDataTransferError: Error, LocalizedError, Equatable, Sendable {
  case invalidUTF8
  case invalidFormat(String)

  public var errorDescription: String? {
    switch self {
    case .invalidUTF8:
      return "导入文件不是有效的 UTF-8 文本。"
    case .invalidFormat(let message):
      return "导入数据格式无效：\(message)"
    }
  }
}

/// JSON and plain-text serializer/parser for SmartInput user habits, lexicon, and common phrases.
public enum SmartInputDataTransfer {
  private enum PlainTextSection {
    case auto
    case habits
    case lexicon
    case phrases
  }

  private static let arrowSeparators = [" -> ", " → ", " => ", "->", "→", "=>"]

  /// Encodes `bundle` as pretty-printed, sorted-key ISO-8601 JSON data.
  public static func exportJSON(_ bundle: SmartInputTransferBundle) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(bundle)
  }

  /// Exports `bundle` as UTF-8 plain text with `[habits]`, `[lexicon]`, and `[phrases]` sections.
  public static func exportPlainText(_ bundle: SmartInputTransferBundle) -> String {
    var sections: [String] = []

    if !bundle.habits.isEmpty {
      var lines = ["[habits]"]
      for habit in bundle.habits {
        let context = escapeField(habit.context)
        let candidate = escapeField(habit.candidate)
        lines.append("\(context) -> \(candidate)\t\(habit.freq)")
      }
      sections.append(lines.joined(separator: "\n"))
    }

    if !bundle.lexicon.isEmpty {
      var lines = ["[lexicon]"]
      for entry in bundle.lexicon {
        let term = escapeField(entry.term)
        lines.append("\(term)\t\(entry.freq)")
      }
      sections.append(lines.joined(separator: "\n"))
    }

    if !bundle.commonPhrases.isEmpty {
      var lines = ["[phrases]"]
      for phrase in bundle.commonPhrases {
        let category = escapeField(phrase.category)
        let title = escapeField(phrase.title)
        let content = escapeField(phrase.content)
        lines.append("\(category)\t\(title)\t\(content)")
      }
      sections.append(lines.joined(separator: "\n"))
    }

    return sections.joined(separator: "\n\n")
  }

  /// Parses JSON (auto-detected when starting with `{`) or plain-text habit/lexicon/phrase data.
  public static func parse(
    _ data: Data,
    defaultFreq: Int = 4,
    nowTimestamp: Int64 = Int64(Date().timeIntervalSince1970)
  ) throws -> SmartInputTransferBundle {
    guard var text = String(data: data, encoding: .utf8) else {
      throw SmartInputDataTransferError.invalidUTF8
    }

    if text.hasPrefix("\u{FEFF}") {
      text.removeFirst()
    }

    let leadingTrimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if leadingTrimmed.hasPrefix("{") {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      do {
        return try decoder.decode(SmartInputTransferBundle.self, from: Data(leadingTrimmed.utf8))
      } catch {
        throw SmartInputDataTransferError.invalidFormat(error.localizedDescription)
      }
    }

    let normalizedFreq = max(1, defaultFreq)
    let normalizedText = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")

    var section: PlainTextSection = .auto
    var habits: [TransferHabitRule] = []
    var lexicon: [TransferLexiconEntry] = []
    var phrases: [TransferPhraseEntry] = []

    for rawLine in normalizedText.components(separatedBy: "\n") {
      let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty || trimmed.hasPrefix("#") {
        continue
      }

      switch trimmed.lowercased() {
      case "[habits]", "[habit]":
        section = .habits
        continue
      case "[lexicon]", "[words]":
        section = .lexicon
        continue
      case "[phrases]", "[common_phrases]", "[commonphrases]":
        section = .phrases
        continue
      default:
        break
      }

      switch section {
      case .habits:
        if let habit = parseHabitLine(trimmed, defaultFreq: normalizedFreq, nowTimestamp: nowTimestamp) {
          habits.append(habit)
        }

      case .lexicon:
        if let entry = parseLexiconLine(trimmed, defaultFreq: normalizedFreq, nowTimestamp: nowTimestamp) {
          lexicon.append(entry)
        }

      case .phrases:
        if let phrase = parsePhraseLine(trimmed, sortOrder: phrases.count) {
          phrases.append(phrase)
        }

      case .auto:
        if let habit = parseHabitLine(trimmed, defaultFreq: normalizedFreq, nowTimestamp: nowTimestamp) {
          habits.append(habit)
        } else {
          let term = unescapeField(trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
          if !term.isEmpty {
            lexicon.append(TransferLexiconEntry(term: term, freq: normalizedFreq, lastUsed: nowTimestamp))
          }
        }
      }
    }

    return SmartInputTransferBundle(
      exportedAt: Date(timeIntervalSince1970: TimeInterval(nowTimestamp)),
      habits: habits,
      lexicon: lexicon,
      commonPhrases: phrases
    )
  }

  // MARK: - Line Parsers & Escaping

  private static func parseHabitLine(
    _ line: String,
    defaultFreq: Int,
    nowTimestamp: Int64
  ) -> TransferHabitRule? {
    let tabParts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    if let firstPart = tabParts.first,
       let pair = splitArrowPair(firstPart)
    {
      let context = unescapeField(pair.lhs).trimmingCharacters(in: .whitespacesAndNewlines)
      let candidate = unescapeField(pair.rhs).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !context.isEmpty, !candidate.isEmpty else { return nil }

      var freq = defaultFreq
      if tabParts.count >= 2,
         let parsed = Int(tabParts[1].trimmingCharacters(in: .whitespacesAndNewlines))
      {
        freq = max(1, parsed)
      }
      return TransferHabitRule(context: context, candidate: candidate, freq: freq, lastUsed: nowTimestamp)
    }

    if tabParts.count >= 2 {
      let context = unescapeField(tabParts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
      let candidate = unescapeField(tabParts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !context.isEmpty, !candidate.isEmpty else { return nil }

      var freq = defaultFreq
      if tabParts.count >= 3,
         let parsed = Int(tabParts[2].trimmingCharacters(in: .whitespacesAndNewlines))
      {
        freq = max(1, parsed)
      }
      return TransferHabitRule(context: context, candidate: candidate, freq: freq, lastUsed: nowTimestamp)
    }

    return nil
  }

  private static func parseLexiconLine(
    _ line: String,
    defaultFreq: Int,
    nowTimestamp: Int64
  ) -> TransferLexiconEntry? {
    let tabParts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    let term = unescapeField(tabParts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return nil }

    var freq = defaultFreq
    if tabParts.count >= 2,
       let parsed = Int(tabParts[1].trimmingCharacters(in: .whitespacesAndNewlines))
    {
      freq = max(1, parsed)
    }
    return TransferLexiconEntry(term: term, freq: freq, lastUsed: nowTimestamp)
  }

  private static func parsePhraseLine(_ line: String, sortOrder: Int) -> TransferPhraseEntry? {
    let tabParts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    if tabParts.count >= 3 {
      let rawCategory = unescapeField(tabParts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
      let rawTitle = unescapeField(tabParts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
      let rawContent = unescapeField(tabParts[2...].joined(separator: "\t"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !rawContent.isEmpty else { return nil }
      let category = rawCategory.isEmpty ? CommonPhraseStore.defaultCategory : rawCategory
      let title = rawTitle.isEmpty ? String(rawContent.prefix(16)) : rawTitle
      return TransferPhraseEntry(title: title, content: rawContent, category: category, sortOrder: sortOrder)
    }

    if tabParts.count == 2 {
      let rawTitle = unescapeField(tabParts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
      let rawContent = unescapeField(tabParts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !rawContent.isEmpty else { return nil }
      let title = rawTitle.isEmpty ? String(rawContent.prefix(16)) : rawTitle
      return TransferPhraseEntry(
        title: title,
        content: rawContent,
        category: CommonPhraseStore.defaultCategory,
        sortOrder: sortOrder
      )
    }

    let rawContent = unescapeField(line).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rawContent.isEmpty else { return nil }
    return TransferPhraseEntry(
      title: String(rawContent.prefix(16)),
      content: rawContent,
      category: CommonPhraseStore.defaultCategory,
      sortOrder: sortOrder
    )
  }

  private static func splitArrowPair(_ text: String) -> (lhs: String, rhs: String)? {
    for separator in arrowSeparators {
      if let range = text.range(of: separator) {
        let lhs = String(text[..<range.lowerBound])
        let rhs = String(text[range.upperBound...])
        return (lhs, rhs)
      }
    }
    return nil
  }

  public static func escapeField(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\r", with: "\\r")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: "\t", with: "\\t")
  }

  public static func unescapeField(_ value: String) -> String {
    var result = ""
    result.reserveCapacity(value.count)
    var iterator = value.makeIterator()
    while let ch = iterator.next() {
      if ch == "\\", let next = iterator.next() {
        switch next {
        case "n": result.append("\n")
        case "r": result.append("\r")
        case "t": result.append("\t")
        case "\\": result.append("\\")
        default:
          result.append("\\")
          result.append(next)
        }
      } else {
        result.append(ch)
      }
    }
    return result
  }
}
