import Foundation

/// Standard Emoji categories for the keyboard Emoji picker panel.
public enum EmojiCategory: String, CaseIterable, Identifiable, Codable, Equatable, Hashable, Sendable {
  case recent
  case smileys
  case people
  case animals
  case food
  case travel
  case activities
  case objects
  case symbols
  case flags

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .recent: return "最近"
    case .smileys: return "笑脸"
    case .people: return "人物"
    case .animals: return "动物"
    case .food: return "美食"
    case .travel: return "旅行"
    case .activities: return "活动"
    case .objects: return "物品"
    case .symbols: return "符号"
    case .flags: return "旗帜"
    }
  }

  public var systemImageName: String {
    switch self {
    case .recent: return "clock"
    case .smileys: return "face.smiling"
    case .people: return "person.2"
    case .animals: return "pawprint"
    case .food: return "fork.knife"
    case .travel: return "airplane"
    case .activities: return "sportscourt"
    case .objects: return "lightbulb"
    case .symbols: return "heart"
    case .flags: return "flag"
    }
  }
}

/// Lazy-loaded, low-memory categorized Emoji catalog with recent-used persistence.
public final class EmojiCatalog: @unchecked Sendable {
  public static let recentsDefaultsKey = "smartinput.emoji.recents"
  public static let defaultMaxRecents = 32

  public static let shared = EmojiCatalog()

  private let lock = NSLock()
  private let userDefaults: UserDefaults
  private let maxRecents: Int
  private var cachedCategories: [EmojiCategory: [String]] = [:]

  public init(
    userDefaults: UserDefaults = AppGroupResolver.shared.sharedUserDefaults(),
    maxRecents: Int = EmojiCatalog.defaultMaxRecents
  ) {
    self.userDefaults = userDefaults
    self.maxRecents = max(1, maxRecents)
  }

  /// Lazily loads and returns emojis for the requested category.
  public func emojis(for category: EmojiCategory) -> [String] {
    if category == .recent {
      return recentEmojis()
    }

    lock.lock()
    if let cached = cachedCategories[category] {
      lock.unlock()
      return cached
    }
    lock.unlock()

    let built = Self.buildEmojis(for: category)

    lock.lock()
    cachedCategories[category] = built
    lock.unlock()
    return built
  }

  /// Returns the user's recently used emojis (most recent first).
  public func recentEmojis() -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return userDefaults.stringArray(forKey: Self.recentsDefaultsKey) ?? []
  }

  /// Records usage of an emoji, bumping it to the front of recents and capping at `maxRecents`.
  public func recordUsage(_ emoji: String) {
    let trimmed = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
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

  /// Clears recent emoji history.
  public func clearRecents() {
    lock.lock()
    userDefaults.removeObject(forKey: Self.recentsDefaultsKey)
    lock.unlock()
  }

  /// Releases lazily cached category arrays to reclaim memory when the Emoji panel closes.
  public func trimMemoryCache() {
    lock.lock()
    cachedCategories.removeAll(keepingCapacity: false)
    lock.unlock()
  }

  // MARK: - Compact Lazy Static Data

  private static func buildEmojis(for category: EmojiCategory) -> [String] {
    switch category {
    case .recent:
      return []
    case .smileys:
      return [
        "😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂",
        "🙂", "🙃", "😉", "😊", "😇", "🥰", "😍", "🤩",
        "😘", "😗", "😚", "😙", "🥲", "😋", "😛", "😜",
        "🤪", "😝", "🤑", "🤗", "🤭", "🤫", "🤔", "🤐",
        "🤨", "😐", "😑", "😶", "😏", "😒", "🙄", "😬",
        "😌", "😔", "😪", "🤤", "😴", "😷", "🤒", "🤕",
        "🤢", "🤮", "🤧", "🥵", "🥶", "🥴", "😵", "🤯",
        "🤠", "🥳", "🥸", "😎", "🤓", "🧐", "😕", "😟",
        "🙁", "😮", "😯", "😲", "😳", "🥺", "😦", "😧",
        "😨", "😰", "😥", "😢", "😭", "😱", "😖", "😣",
        "😞", "😓", "😩", "😫", "🥱", "😤", "😡", "😠",
        "🤬", "😈", "👿", "💀", "💩", "🤡", "👻", "👽",
      ]
    case .people:
      return [
        "👋", "🤚", "✋", "🖖", "👌", "🤌", "🤏", "✌️",
        "🤞", "🤟", "🤘", "🤙", "👈", "👉", "👆", "👇",
        "☝️", "👍", "👎", "✊", "👊", "🤛", "🤜", "👏",
        "🙌", "👐", "🤲", "🤝", "🙏", "✍️", "💅", "💪",
        "👀", "👁️", "🧠", "👶", "👧", "🧒", "👦", "👩",
        "🧑", "👨", "👵", "🧓", "👴", "👮", "🕵️", "👩‍💻",
        "👨‍💻", "👩‍🎓", "👨‍🎓", "👩‍🍳", "👨‍🍳", "🙇", "💁", "🙅",
        "🙆", "🙋", "🤦", "🤷", "💃", "🕺", "👫", "👨‍👩‍👧",
      ]
    case .animals:
      return [
        "🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼",
        "🐨", "🐯", "🦁", "🐮", "🐷", "🐸", "🐵", "🙈",
        "🙉", "🙊", "🐔", "🐧", "🐦", "🐤", "🦆", "🦅",
        "🦉", "🦇", "🐺", "🐴", "🦄", "🐝", "🦋", "🐌",
        "🐞", "🐢", "🐍", "🦖", "🐙", "🦑", "🦐", "🦀",
        "🐡", "🐠", "🐟", "🐬", "🐳", "🐋", "🦈", "🐊",
        "🐘", "🦒", "🦘", "🐕", "🐈", "🌸", "🌺", "🌻",
        "🌹", "🌷", "🌱", "🌲", "🌳", "🍀", "🍁", "🍂",
      ]
    case .food:
      return [
        "🍏", "🍎", "🍐", "🍊", "🍋", "🍌", "🍉", "🍇",
        "🍓", "🫐", "🍈", "🍒", "🍑", "🥭", "🍍", "🥥",
        "🥝", "🍅", "🥑", "🥦", "🌽", "🥕", "🥔", "🍞",
        "🥐", "🥖", "🧀", "🥚", "🍳", "🥞", "🥓", "🥩",
        "🍗", "🍖", "🌭", "🍔", "🍟", "🍕", "🥪", "🌮",
        "🍜", "🍝", "🍲", "🍛", "🍣", "🍱", "🥟", "🍤",
        "🍙", "🍚", "🍘", "🍧", "🍨", "🍦", "🍰", "🎂",
        "🧁", "🍫", "🍬", "🍭", "☕️", "🧋", "🍵", "🍺",
      ]
    case .travel:
      return [
        "🚗", "🚕", "🚙", "🚌", "🚎", "🏎️", "🚓", "🚑",
        "🚒", "🚚", "🚲", "🛵", "🏍️", "🚄", "🚅", "🚆",
        "🚇", "✈️", "🛫", "🛬", "🚀", "🛸", "🚁", "⛵️",
        "🚢", "🗺️", "🧭", "🏔️", "⛰️", "🌋", "🏕️", "🏖️",
        "🏝️", "🏟️", "🏛️", "🏠", "🏡", "🏢", "🏥", "🏦",
        "🏨", "🏪", "🏫", "🗼", "🗽", "🎡", "🎢", "🌅",
        "🌄", "🌃", "🌉", "☀️", "🌤️", "⛅️", "🌧️", "⛈️",
        "🌩️", "❄️", "🌈", "⭐️", "🌟", "✨", "🌙", "🔥",
      ]
    case .activities:
      return [
        "⚽️", "🏀", "🏈", "⚾️", "🥎", "🎾", "🏐", "🏉",
        "🎱", "🏓", "🏸", "🏒", "🥊", "🥋", "⛳️", "⛸️",
        "🎣", "🤿", "🎽", "🎿", "🛷", "🎯", "🎳", "🎮",
        "🕹️", "🎰", "🎲", "🧩", "♟️", "🎭", "🎨", "🎬",
        "🎤", "🎧", "🎼", "🎹", "🥁", "🎷", "🎸", "🎻",
        "🏆", "🥇", "🥈", "🥉", "🏅", "🎖️", "🎪", "🎫",
        "🎉", "🎊", "🎈", "🎁", "🎀", "🧨", "🧧", "🎆",
      ]
    case .objects:
      return [
        "⌚️", "📱", "💻", "⌨️", "🖥️", "🖨️", "🖱️", "💾",
        "💿", "📷", "📸", "📹", "🎥", "📞", "☎️", "📺",
        "📻", "⏰", "⏱️", "⏳", "🔋", "🔌", "💡", "🔦",
        "🕯️", "💸", "💵", "💴", "💰", "💳", "💎", "⚖️",
        "🔧", "🔨", "⚙️", "🔗", "🧲", "💊", "🩹", "🩺",
        "🔑", "🗝️", "🚪", "🛋️", "🛏️", "🧸", "🛍️", "📦",
        "✉️", "📩", "📨", "📬", "📝", "📄", "📅", "📆",
        "📌", "📍", "📎", "✂️", "🔒", "🔓", "🔎", "📚",
      ]
    case .symbols:
      return [
        "❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍",
        "🤎", "💔", "❣️", "💕", "💞", "💓", "💗", "💖",
        "💘", "💝", "💟", "☮️", "✝️", "☯️", "♾️", "💯",
        "💢", "💥", "💫", "💦", "💨", "💬", "💭", "💤",
        "✅", "☑️", "✔️", "❌", "❎", "➕", "➖", "➗",
        "✖️", "‼️", "⁉️", "❓", "❔", "❗️", "❕", "⚠️",
        "🚫", "🔞", "⬆️", "⬇️", "⬅️", "➡️", "↗️", "↘️",
        "🔄", "🎵", "🎶", "🔴", "🟠", "🟡", "🟢", "🔵",
      ]
    case .flags:
      return [
        "🇨🇳", "🇭🇰", "🇲🇴", "🇹🇼", "🇯🇵", "🇰🇷", "🇸🇬", "🇺🇸",
        "🇬🇧", "🇫🇷", "🇩🇪", "🇮🇹", "🇪🇸", "🇨🇦", "🇦🇺", "🇳🇿",
        "🇷🇺", "🇧🇷", "🇮🇳", "🇹🇭", "🇻🇳", "🇲🇾", "🇮🇩", "🇵🇭",
        "🇨🇭", "🇸🇪", "🇳🇴", "🇳🇱", "🇧🇪", "🇦🇹", "🇮🇪", "🇵🇹",
        "🇲🇽", "🇦🇷", "🇿🇦", "🇦🇪", "🇸🇦", "🇹🇷", "🏁", "🚩",
      ]
    }
  }
}
