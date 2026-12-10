import Foundation

/// Extracted SMS / clipboard verification code result.
public struct OTPExtractionResult: Equatable, Sendable {
  /// The extracted verification code (4–8 digits or alphanumeric code).
  public let code: String
  /// Display-friendly label (e.g. `"验证码"`, `"取件码"`, `"动态码"`, `"OTP"`, `"Code"`).
  public let label: String
  /// Confidence score in `0.0...1.0`.
  public let confidence: Double
  /// The exact keyword substring that anchored this extraction.
  public let matchedKeyword: String

  public init(code: String, label: String, confidence: Double, matchedKeyword: String) {
    self.code = code
    self.label = label
    self.confidence = confidence
    self.matchedKeyword = matchedKeyword
  }
}

/// High-precision offline Chinese + English verification code (OTP) extractor.
///
/// Supports `验证码`, `校验码`, `动态码`, `确认码`, `取件码`, `安全码`, `认证码`,
/// `verification code`, `OTP`, `passcode`, `PIN`, `【...】` sender-tagged SMS,
/// prefix/suffix orderings, `G-123456` style prefixes, and 4–8 char numeric or
/// alphanumeric codes while rejecting dates, years, phone numbers, currency
/// amounts, bank card tails, order IDs, and non-OTP `"code"` phrases.
public enum OTPCodeExtractor {
  private static let maxInspectLength = 1000

  private struct KeywordMatch {
    let range: Range<String.Index>
    let text: String
    let label: String
    let strength: Double // 1.0 = strong, 0.72 = generic ("code", "pin")
  }

  private struct CandidateMatch {
    let fullRange: Range<String.Index>
    let code: String
    let isPureDigits: Bool
    let hasPrefixDash: Bool
  }

  // MARK: - Precompiled Regular Expressions

  private static let chineseKeywordRegex = try! NSRegularExpression(
    pattern: "(验证码|校验码|动态码|动态密码|确认码|取件码|提货码|核销码|安全码|认证码|登录码|短信码|激活码|授权码|随机码|口令码|一次性密码|临时密码)",
    options: []
  )

  private static let englishStrongKeywordRegex = try! NSRegularExpression(
    pattern: "\\b(verification\\s+code|verify\\s+code|security\\s+code|authentication\\s+code|auth\\s+code|confirmation\\s+code|login\\s+code|sign[- ]?in\\s+code|access\\s+code|one[- ]?time\\s+(?:code|passcode|password|pin)|passcode|otp|2fa\\s+code|pin\\s+code)\\b",
    options: [.caseInsensitive]
  )

  private static let englishGenericKeywordRegex = try! NSRegularExpression(
    pattern: "\\b(code|pin)\\b",
    options: [.caseInsensitive]
  )

  /// Matches standalone 4–8 char alphanumeric tokens (optionally preceded by a single letter + `-`, e.g. `G-482910`).
  private static let candidateTokenRegex = try! NSRegularExpression(
    pattern: "(?<![A-Za-z0-9])(?:([A-Za-z])-)?([A-Za-z0-9]{4,8})(?![A-Za-z0-9])",
    options: []
  )

  private static let nonOTPCodePrefixRegex = try! NSRegularExpression(
    pattern: "\\b(?:zip|postal|post|area|country|dial|error|status|http|exit|return|source|promo|promotion|coupon|discount|voucher|referral|invite|invitation|gift|qr|bar|color|hex|ascii|unicode|product|item|sku|dress|cheat|bowling|hair|map|safety)\\s*$",
    options: [.caseInsensitive]
  )

  private static let negativeImmediatePrefixRegex = try! NSRegularExpression(
    pattern: "(?:[¥￥$€£]|人民币|总额|金额|消费|付款|实付|余额|价格|尾号|卡号|账号|订单号?|运单号?|单号|编号|邮编|邮政编码|电话|热线|客服|致电|拨打|联系|手机|座机|传真|会议室|房间|\\b(?:price|total|amount|usd|rmb|cny|order|tracking|invoice|tel|phone|call|hotline|support|room|ext|line|version|v))\\s*[#：:\\-]?\\s*$",
    options: [.caseInsensitive]
  )

  private static let negativeImmediateSuffixRegex = try! NSRegularExpression(
    pattern: "^\\s*(?:年|月|日|号|元|块|角|分|分钟|小时|秒|天|周|个|件|次|倍|%|％|(?:USD|RMB|CNY|HKD|EUR|GBP|mins?|minutes?|secs?|seconds?|hours?|days?)\\b)",
    options: [.caseInsensitive]
  )

  private static let negativeGapVerbRegex = try! NSRegularExpression(
    pattern: "(?:过期|失效|失败|错误|重发|重新获取|expired|invalid|failed|error|incorrect)",
    options: [.caseInsensitive]
  )

  private static let afterTightConnectorRegex = try! NSRegularExpression(
    pattern: "^[\\s:：是为|｜\\-—~～【\\[「『\\(（\"'“‘`]*?(?:(?:is|is:|are|be|as)?[\\s:：\\-—【\\[「『\\(（\"'“‘`]*)?$",
    options: [.caseInsensitive]
  )

  private static let beforeConnectorRegex = try! NSRegularExpression(
    pattern: "^[\\s】\\]」』\\)）\"'”’`]*?(?:是您的|为您的|是你的|为你的|是您|为您|是你|为你|是|为|is\\s+your|is\\s+the|as\\s+your|as\\s+the|for\\s+your)?[\\s\\p{Han}A-Za-z0-9\\-]{0,26}$",
    options: [.caseInsensitive]
  )

  private static let knownNonOTPTokensRegex = try! NSRegularExpression(
    pattern: "^(?:ios|ipados|macos|http|https|utf|mp|sha|md|aes|rsa|tls|ssl|ipv|2fa|3fa|v)\\d+$",
    options: [.caseInsensitive]
  )

  // MARK: - Public API

  /// Extracts the highest-confidence verification code from `text`, or returns `nil` if none is found.
  public static func extract(from rawText: String) -> OTPExtractionResult? {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.count <= maxInspectLength else {
      return nil
    }

    let keywords = findKeywords(in: text)
    guard !keywords.isEmpty else {
      return nil
    }

    let candidates = findCandidates(in: text)
    guard !candidates.isEmpty else {
      return nil
    }

    var bestResult: OTPExtractionResult?

    for keyword in keywords {
      for candidate in candidates {
        // Candidate must not overlap keyword itself
        if keyword.range.overlaps(candidate.fullRange) {
          continue
        }

        guard let score = scorePair(keyword: keyword, candidate: candidate, in: text) else {
          continue
        }

        if bestResult == nil || score > bestResult!.confidence {
          bestResult = OTPExtractionResult(
            code: candidate.code,
            label: keyword.label,
            confidence: min(max(score, 0.0), 1.0),
            matchedKeyword: keyword.text
          )
        }
      }
    }

    guard let result = bestResult, result.confidence >= 0.55 else {
      return nil
    }
    return result
  }

  /// Convenience helper returning just the extracted code string, if any.
  public static func extractCode(from text: String) -> String? {
    extract(from: text)?.code
  }

  // MARK: - Keyword Detection

  private static func findKeywords(in text: String) -> [KeywordMatch] {
    let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
    var matches: [KeywordMatch] = []

    for m in chineseKeywordRegex.matches(in: text, range: nsRange) {
      guard let range = Range(m.range, in: text) else { continue }
      let word = String(text[range])
      matches.append(KeywordMatch(
        range: range,
        text: word,
        label: normalizeLabel(for: word),
        strength: 1.0
      ))
    }

    for m in englishStrongKeywordRegex.matches(in: text, range: nsRange) {
      guard let range = Range(m.range, in: text) else { continue }
      let word = String(text[range])
      matches.append(KeywordMatch(
        range: range,
        text: word,
        label: normalizeLabel(for: word),
        strength: 1.0
      ))
    }

    for m in englishGenericKeywordRegex.matches(in: text, range: nsRange) {
      guard let range = Range(m.range, in: text) else { continue }
      // Skip if already covered by a strong keyword
      if matches.contains(where: { $0.range.overlaps(range) }) {
        continue
      }
      // Reject non-OTP phrases like "zip code", "error code", "promo code", "source code"
      let prefixStart = text.index(range.lowerBound, offsetBy: -22, limitedBy: text.startIndex) ?? text.startIndex
      let prefix = String(text[prefixStart..<range.lowerBound])
      let prefixNSRange = NSRange(prefix.startIndex..<prefix.endIndex, in: prefix)
      if nonOTPCodePrefixRegex.firstMatch(in: prefix, range: prefixNSRange) != nil {
        continue
      }

      let word = String(text[range])
      matches.append(KeywordMatch(
        range: range,
        text: word,
        label: normalizeLabel(for: word),
        strength: 0.72
      ))
    }

    return matches
  }

  private static func normalizeLabel(for keyword: String) -> String {
    let lower = keyword.lowercased()
    if lower.contains("取件") || lower.contains("提货") || lower.contains("核销") {
      return keyword
    }
    if lower.contains("动态") {
      return "动态码"
    }
    if lower.contains("校验") {
      return "校验码"
    }
    if lower.contains("确认") {
      return "确认码"
    }
    if lower.contains("otp") {
      return "OTP"
    }
    if lower.contains("pin") {
      return "PIN"
    }
    if lower.contains("passcode") {
      return "Passcode"
    }
    if lower.contains("code") {
      return "验证码"
    }
    return keyword
  }

  // MARK: - Candidate Token Extraction & Negative Filtering

  private static func findCandidates(in text: String) -> [CandidateMatch] {
    let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
    var results: [CandidateMatch] = []

    for m in candidateTokenRegex.matches(in: text, range: nsRange) {
      guard let fullRange = Range(m.range, in: text),
            let codeRange = Range(m.range(at: 2), in: text) else {
        continue
      }

      let hasPrefixDash = m.range(at: 1).location != NSNotFound
      let code = String(text[codeRange])

      // Must contain at least one digit
      guard code.contains(where: { $0.isNumber }) else { continue }

      let isPureDigits = code.allSatisfy { $0.isNumber }

      // For alphanumeric codes, reject known tech tokens (iOS26, UTF8, HTTP2, 2FA, etc.)
      if !isPureDigits {
        let codeNSRange = NSRange(code.startIndex..<code.endIndex, in: code)
        if knownNonOTPTokensRegex.firstMatch(in: code, range: codeNSRange) != nil {
          continue
        }
        // Reject mostly-lowercase mixed tokens like "item2024" or "code123"
        let hasLowercase = code.contains(where: { $0.isLowercase })
        let hasUppercase = code.contains(where: { $0.isUppercase })
        if hasLowercase && !hasUppercase {
          continue
        }
        // Reject tokens starting with common tracking/order prefixes like SF123456 or YT123456
        if code.count >= 7, let first = code.first, first.isLetter,
           code.dropFirst().prefix(1).allSatisfy(\.isLetter),
           code.dropFirst(2).allSatisfy(\.isNumber) {
          // Only allow 2-letter + 5-6 digits if not looking like a courier ID; handled below with negative prefix too
          if code.hasPrefix("SF") || code.hasPrefix("YT") || code.hasPrefix("ZT") || code.hasPrefix("JD") {
            continue
          }
        }
      }

      // Boundary checks for dates, decimals, times, and hyphenated phone numbers
      if isEmbeddedInDateTimePhoneOrDecimal(fullRange: fullRange, in: text) {
        continue
      }

      // Immediate negative prefix check (currency, tail number, phone, order, room, etc.)
      let prefixStart = text.index(fullRange.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
      let prefixSlice = String(text[prefixStart..<fullRange.lowerBound])
      let prefixNSRange = NSRange(prefixSlice.startIndex..<prefixSlice.endIndex, in: prefixSlice)
      if negativeImmediatePrefixRegex.firstMatch(in: prefixSlice, range: prefixNSRange) != nil {
        continue
      }

      // Immediate negative suffix check (years, dates, currency units, duration units)
      let suffixEnd = text.index(fullRange.upperBound, offsetBy: 14, limitedBy: text.endIndex) ?? text.endIndex
      let suffixSlice = String(text[fullRange.upperBound..<suffixEnd])
      let suffixNSRange = NSRange(suffixSlice.startIndex..<suffixSlice.endIndex, in: suffixSlice)
      if negativeImmediateSuffixRegex.firstMatch(in: suffixSlice, range: suffixNSRange) != nil {
        continue
      }

      results.append(CandidateMatch(
        fullRange: fullRange,
        code: code,
        isPureDigits: isPureDigits,
        hasPrefixDash: hasPrefixDash
      ))
    }

    return results
  }

  private static func isEmbeddedInDateTimePhoneOrDecimal(
    fullRange: Range<String.Index>,
    in text: String
  ) -> Bool {
    // Character immediately before fullRange
    if fullRange.lowerBound > text.startIndex {
      let prevIdx = text.index(before: fullRange.lowerBound)
      let prevChar = text[prevIdx]
      if prevChar == "." {
        // Decimal number or version (e.g. 128.5000, v1.2048)
        return true
      }
      if prevChar == "-" || prevChar == "/" || prevChar == ":" {
        if prevIdx > text.startIndex {
          let beforeSep = text[text.index(before: prevIdx)]
          if beforeSep.isNumber {
            // Part of date (2025-03-15), time (14:30:00), or phone (138-1234-5678)
            return true
          }
        }
      }
    }

    // Character immediately after fullRange
    if fullRange.upperBound < text.endIndex {
      let nextChar = text[fullRange.upperBound]
      if nextChar == "." || nextChar == "-" || nextChar == "/" || nextChar == ":" {
        let afterSepIdx = text.index(after: fullRange.upperBound)
        if afterSepIdx < text.endIndex, text[afterSepIdx].isNumber {
          return true
        }
      }
    }

    return false
  }

  // MARK: - Scoring

  private static func scorePair(
    keyword: KeywordMatch,
    candidate: CandidateMatch,
    in text: String
  ) -> Double? {
    let isAfterKeyword = candidate.fullRange.lowerBound >= keyword.range.upperBound
    let gapRange = isAfterKeyword
      ? keyword.range.upperBound..<candidate.fullRange.lowerBound
      : candidate.fullRange.upperBound..<keyword.range.lowerBound

    let gap = String(text[gapRange])
    let gapLength = gap.count

    // Must be within reasonable proximity
    let maxDistance = isAfterKeyword ? 28 : 30
    guard gapLength <= maxDistance else { return nil }

    // Never cross a hard sentence boundary
    if containsSentenceBoundary(gap) {
      return nil
    }

    // Reject if gap contains invalidation verbs ("验证码已失效", "code expired", etc.)
    let gapNSRange = NSRange(gap.startIndex..<gap.endIndex, in: gap)
    if negativeGapVerbRegex.firstMatch(in: gap, range: gapNSRange) != nil {
      return nil
    }

    let crossesComma = gap.contains("，") || gap.contains(",")
    if crossesComma && gapLength > 12 {
      return nil
    }

    var score = 0.50 * keyword.strength

    if isAfterKeyword {
      let isTightConnector = afterTightConnectorRegex.firstMatch(in: gap, range: gapNSRange) != nil
      if isTightConnector {
        score += 0.34
      } else if !crossesComma {
        // Short intervening phrase like "为您的手机" or "is"
        score += max(0.08, 0.24 - Double(gapLength) * 0.008)
      } else {
        score += 0.04
      }
    } else {
      // Candidate appears BEFORE keyword, e.g. "482910 is your verification code" or "123456为您的验证码"
      if crossesComma {
        return nil
      }
      let matchesLeadIn = beforeConnectorRegex.firstMatch(in: gap, range: gapNSRange) != nil
      guard matchesLeadIn else { return nil }
      score += max(0.12, 0.30 - Double(gapLength) * 0.006)
    }

    // Format quality bonus
    if candidate.isPureDigits {
      if candidate.code.count == 6 {
        score += 0.16
      } else if candidate.code.count == 4 || candidate.code.count == 5 {
        score += 0.11
      } else {
        score += 0.09
      }
    } else {
      // Alphanumeric OTP requires strong keyword or tight connector
      if keyword.strength < 0.9 && gapLength > 8 {
        return nil
      }
      score += 0.05
    }

    if candidate.hasPrefixDash {
      score += 0.05
    }

    // Mild penalty for bare 4-digit year-like numbers (1990..2039) unless tightly bound
    if candidate.isPureDigits,
       candidate.code.count == 4,
       let num = Int(candidate.code),
       (1990...2039).contains(num),
       gapLength > 6 {
      score -= 0.22
    }

    // Proximity tie-breaker
    score -= Double(gapLength) * 0.002

    return score
  }

  private static func containsSentenceBoundary(_ gap: String) -> Bool {
    if gap.contains(where: { $0 == "。" || $0 == "！" || $0 == "!" || $0 == "？" || $0 == "?" || $0 == ";" || $0 == "；" || $0 == "\n" }) {
      return true
    }
    // ASCII period followed by whitespace or at end of gap acts as a sentence break
    var idx = gap.startIndex
    while idx < gap.endIndex {
      if gap[idx] == "." {
        let next = gap.index(after: idx)
        if next == gap.endIndex || gap[next].isWhitespace {
          return true
        }
      }
      idx = gap.index(after: idx)
    }
    return false
  }
}
