import Foundation

/// Categorized Kaomoji (颜文字) groups.
public enum KaomojiCategory: String, CaseIterable, Identifiable, Codable, Equatable, Hashable, Sendable {
  case recent
  case happy
  case shy
  case aggrieved
  case angry
  case surprised
  case love
  case cute
  case funny
  case other

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .recent: return "最近"
    case .happy: return "开心"
    case .shy: return "害羞"
    case .aggrieved: return "委屈"
    case .angry: return "生气"
    case .surprised: return "惊讶"
    case .love: return "喜爱"
    case .cute: return "卖萌"
    case .funny: return "搞怪"
    case .other: return "其他"
    }
  }
}

/// Lazy-loaded, low-memory categorized Kaomoji (颜文字) catalog with recent-used persistence.
public final class KaomojiCatalog: @unchecked Sendable {
  public static let recentsDefaultsKey = "smartinput.kaomoji.recents"
  public static let defaultMaxRecents = 24

  public static let shared = KaomojiCatalog()

  private let lock = NSLock()
  private let userDefaults: UserDefaults
  private let maxRecents: Int
  private var cachedCategories: [KaomojiCategory: [String]] = [:]

  public init(
    userDefaults: UserDefaults = AppGroupResolver.shared.sharedUserDefaults(),
    maxRecents: Int = KaomojiCatalog.defaultMaxRecents
  ) {
    self.userDefaults = userDefaults
    self.maxRecents = max(1, maxRecents)
  }

  /// Lazily loads and returns kaomojis for the requested category.
  public func kaomojis(for category: KaomojiCategory) -> [String] {
    if category == .recent {
      return recentKaomojis()
    }

    lock.lock()
    if let cached = cachedCategories[category] {
      lock.unlock()
      return cached
    }
    lock.unlock()

    let built = Self.buildKaomojis(for: category)

    lock.lock()
    cachedCategories[category] = built
    lock.unlock()
    return built
  }

  /// Returns recently used kaomojis (most recent first).
  public func recentKaomojis() -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return userDefaults.stringArray(forKey: Self.recentsDefaultsKey) ?? []
  }

  /// Records usage of a kaomoji, bumping it to the front of recents and capping at `maxRecents`.
  public func recordUsage(_ kaomoji: String) {
    let trimmed = kaomoji.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    lock.lock()
    var recents = userDefaults.stringArray(forKey: Self.recentsDefaultsKey) ?? []
    recents.removeAll { $0 == trimmed }
    recents.insert(trimmed, at: 0)
    if recents.count > maxRecents {
      recents = Array(recents.prefix(maxRecents))
    }
    userDefaults.set(recents, forKey: Self.recentsDefaultsKey)
    lock.unlock()
  }

  /// Clears recent kaomoji history.
  public func clearRecents() {
    lock.lock()
    userDefaults.removeObject(forKey: Self.recentsDefaultsKey)
    lock.unlock()
  }

  /// Releases lazily cached category arrays when the Kaomoji panel closes.
  public func trimMemoryCache() {
    lock.lock()
    cachedCategories.removeAll(keepingCapacity: false)
    lock.unlock()
  }

  // MARK: - Curated Kaomoji Sets

  private static func buildKaomojis(for category: KaomojiCategory) -> [String] {
    switch category {
    case .recent:
      return []
    case .happy:
      return [
        "(^▽^)", "(●'◡'●)", "(≧▽≦)", "(*^▽^*)", "(^o^)/", "ヾ(≧▽≦*)o",
        "o(*￣▽￣*)ブ", "(☆▽☆)", "(●ˇ∀ˇ●)", "ヽ(✿ﾟ▽ﾟ)ノ", "(^∀^)", "(*^ω^*)",
        "٩(ˊᗜˋ*)و", "ヽ(○´∀`)ﾉ♪", "(´▽`ʃ♡ƪ)", "✧*｡٩(ˊᗜˋ*)و✧*｡",
      ]
    case .shy:
      return [
        "(*/ω＼*)", "(〃∀〃)", "(*/▽＼*)", "(⁄ ⁄•⁄ω⁄•⁄ ⁄)", "(/▽＼)", "(//∇//)",
        "(´///ω///`)", "(つω`｡)", "(*/∀＼*)", "(｡•́︿•̀｡)", "(●´ω｀●)", "(*ﾉωﾉ)",
        "(〃'▽'〃)", "(*/-＼*)", "( ⁄•⁄ω⁄•⁄ )", "(´,,•ω•,,)♡",
      ]
    case .aggrieved:
      return [
        "(´；ω；`)", "(╥﹏╥)", "(っ˘̩╭╮˘̩)っ", "(；д；)", "(´•̥ ̯ •̥`)", "o(╥﹏╥)o",
        "(｡•́︿•̀｡)", "(｡ŏ_ŏ)", "(ಥ﹏ಥ)", "(ノへ￣、)", "QAQ", "T_T",
        "(っ´;ω;`с )", "(´;︵;`)", "(｡í _ ì｡)", "呜呜(；′⌒`)",
      ]
    case .angry:
      return [
        "(╬▔皿▔)╯", "(╯°□°）╯︵ ┻━┻", "(#`O′)", "(`へ´*)", "(￣^￣)", "ヽ(`Д´)ﾉ",
        "(╬•̀皿•́)", "(｀へ´)", "凸(艹皿艹 )", "(ノ｀Д´)ノ", "(メ｀[]´)/", "(`皿´)",
        "(▼皿▼#)", "Σ(▼□▼メ)", "(-`ェ´-╬)", "(｡•ˇ‸ˇ•｡)",
      ]
    case .surprised:
      return [
        "Σ( ° △ °|||)", "(⊙_⊙)？", "Σ(っ °Д °;)っ", "(°□°；)", "w(ﾟДﾟ)w", "∑(O_O；)",
        "(ΩДΩ)", "(○´･д･)ﾉ", "Σ(ﾟдﾟlll)", "(⊙o⊙)", "∑(っ°Д°;)っ", "(・o・)",
        "(ﾟДﾟ≡ﾟДﾟ)", "Σ(⊙▽⊙\"a", "∑(ﾟДﾟ)", "ヽ(ﾟДﾟ)ﾉ",
      ]
    case .love:
      return [
        "(｡♥‿♥｡)", "(づ￣ ³￣)づ", "(*˘︶˘*).｡.:*♡", "(◍•ᴗ•◍)❤", "(♡˙︶˙♡)", "(*╯3╰)",
        "(づ｡◕‿‿◕｡)づ", "(♥ω♥*)", "♡(ŐωŐ人)", "(´ε｀ )♡", "(ʃƪ ˘ ³˘)", "(｡･ω･｡)ﾉ♡",
        "(*˘ ³˘)♥", "(๑′ᴗ‵๑)Ｉ Lᵒᵛᵉᵧₒᵤ❤", "(♡´艸`)", "ღ( ´･ᴗ･` )比心",
      ]
    case .cute:
      return [
        "(｡･ω･｡)", "(•̀ω•́)✧", "(｡・ω・｡)", "(ฅ´ω`ฅ)", "(=^･ω･^=)", "(๑•̀ㅂ•́)و✧",
        "(๑>ᴗ<๑)", "(●´∀｀●)", "(づ ●─● )づ", "ʕ •ᴥ•ʔ", "(´･ω･`)", "(｡･∀･)ﾉﾞ",
        "(✿◡‿◡)", "(⁎⁍̴̛ᴗ⁍̴̛⁎)", "(๑•ᴗ•๑)", "ฅ^•ﻌ•^ฅ",
      ]
    case .funny:
      return [
        "(￣y▽,￣)╭", "( ͡° ͜ʖ ͡°)", "╮(╯▽╰)╭", "┐(´д`)┌", "(¬‿¬)", "¯\\_(ツ)_/¯",
        "(￣_,￣ )", "ヘ(￣ω￣ヘ)", "┌(。Д。)┐", "ԅ(¯﹃¯ԅ)", "(ಡωಡ)hiahiahia", "ヽ(￣▽￣)ﾉ",
        "(๑‾ ꇴ ‾๑)", "( ˘•ω•˘ )", "( ﾟ∀ﾟ)o彡ﾟ", "ε=ε=ε=┏(゜ロ゜;)┛",
      ]
    case .other:
      return [
        "(´-ω-`)", "(￣o￣) . z Z", "m(_ _)m", "(￣▽￣)ノ", "ヾ(￣▽￣)Bye~Bye~", "(￣ー￣)",
        "(・_・;)", "(´_ゝ`)", "╮(￣▽￣)╭", "(=_=)", "( •_•)", "(°ー°〃)",
        "(｡-_-｡)", "(¬_¬)", "┬─┬ノ( º _ ºノ)", "(o_ _)ﾉ彡☆",
      ]
    }
  }
}
