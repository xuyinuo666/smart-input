import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("Emoji & Kaomoji Catalog Tests")
struct CatalogTests {
  @Test("EmojiCatalog populates all categories and persists recents")
  func emojiCatalogCategoriesAndRecentPersistence() {
    let suiteName = "test.smartinput.emoji.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let catalog = EmojiCatalog(userDefaults: defaults, maxRecents: 3)

    #expect(EmojiCategory.allCases.count == 10)
    for category in EmojiCategory.allCases where category != .recent {
      let list = catalog.emojis(for: category)
      #expect(list.count >= 30)
    }

    #expect(catalog.recentEmojis().isEmpty)
    catalog.recordUsage("😀")
    catalog.recordUsage("🔥")
    catalog.recordUsage("❤️")
    catalog.recordUsage("😀")
    #expect(catalog.recentEmojis() == ["😀", "❤️", "🔥"])

    catalog.recordUsage("🎉")
    #expect(catalog.recentEmojis() == ["🎉", "😀", "❤️"])
    #expect(catalog.emojis(for: .recent) == ["🎉", "😀", "❤️"])

    let reloaded = EmojiCatalog(userDefaults: defaults, maxRecents: 3)
    #expect(reloaded.recentEmojis() == ["🎉", "😀", "❤️"])

    reloaded.trimMemoryCache()
    #expect(!reloaded.emojis(for: .smileys).isEmpty)

    reloaded.clearRecents()
    #expect(reloaded.recentEmojis().isEmpty)
  }

  @Test("KaomojiCatalog populates all categories and persists recents")
  func kaomojiCatalogCategoriesAndRecentPersistence() {
    let suiteName = "test.smartinput.kaomoji.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let catalog = KaomojiCatalog(userDefaults: defaults, maxRecents: 3)

    let expectedNames = ["最近", "开心", "害羞", "委屈", "生气", "惊讶", "喜爱", "卖萌", "搞怪", "其他"]
    #expect(KaomojiCategory.allCases.map(\.displayName) == expectedNames)

    for category in KaomojiCategory.allCases where category != .recent {
      let list = catalog.kaomojis(for: category)
      #expect(list.count >= 12)
    }

    catalog.recordUsage("(^▽^)")
    catalog.recordUsage("(*/ω＼*)")
    catalog.recordUsage("(╥﹏╥)")
    catalog.recordUsage("(^▽^)")
    #expect(catalog.recentKaomojis() == ["(^▽^)", "(╥﹏╥)", "(*/ω＼*)"])

    catalog.recordUsage("(≧▽≦)")
    #expect(catalog.recentKaomojis() == ["(≧▽≦)", "(^▽^)", "(╥﹏╥)"])

    let reloaded = KaomojiCatalog(userDefaults: defaults, maxRecents: 3)
    #expect(reloaded.recentKaomojis() == ["(≧▽≦)", "(^▽^)", "(╥﹏╥)"])

    reloaded.trimMemoryCache()
    #expect(!reloaded.kaomojis(for: .cute).isEmpty)

    reloaded.clearRecents()
    #expect(reloaded.recentKaomojis().isEmpty)
  }
}
