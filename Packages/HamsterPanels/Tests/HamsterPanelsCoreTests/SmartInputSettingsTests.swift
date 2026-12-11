import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("SmartInputSettings Tests")
struct SmartInputSettingsTests {
  private func makeIsolatedStore() -> (suiteName: String, defaults: UserDefaults, store: SmartInputSettingsStore) {
    let suiteName = "test.smartinput.settings.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return (suiteName, defaults, SmartInputSettingsStore(userDefaults: defaults))
  }

  @Test("Default values enable iOS26-T9 CSkin and inline preedit out of the box")
  func defaultValuesEnableIOS26T9OutOfTheBox() {
    let (suiteName, defaults, store) = makeIsolatedStore()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = store.load()
    #expect(settings.enableCSkinEngine == true)
    #expect(settings.selectedSkinName == "iOS26-T9")
    #expect(settings.importedSkinNames == [])
    #expect(settings.keyboardHeightPortraitOffset == 0)
    #expect(settings.keyboardHeightLandscapeOffset == 0)
    #expect(settings.enableLiquidGlassTransparentBackground == true)
    #expect(settings.enableNextWordPrediction == true)
    #expect(settings.predictionMaxCandidates == 8)
    #expect(settings.enableSentenceGrammarPrediction == true)
    #expect(settings.inlinePreeditShowFirstCandidate == true)
    #expect(settings.hideFirstCandidateInBar == true)
    #expect(settings.enableClipboardMonitor == true)
    #expect(settings.enablePasteBanner == true)
    #expect(settings.enableOTPExtraction == true)
    #expect(settings.clipboardMaxHistory == 100)
    #expect(settings.enhancedToolbarItems == EnhancedToolbarAction.defaultItems)
  }

  @Test("Persistence roundtrip and smartinput.* key isolation")
  func persistenceRoundtripAndKeyPrefixIsolation() {
    let (suiteName, defaults, store) = makeIsolatedStore()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // Seed an unrelated upstream Hamster key
    defaults.set("wanxiang", forKey: "hamster.existing.schema")

    let custom = SmartInputSettings(
      enableCSkinEngine: false,
      selectedSkinName: "MyCustomSkin",
      importedSkinNames: ["MyCustomSkin", "NightGlass"],
      keyboardHeightPortraitOffset: 24,
      keyboardHeightLandscapeOffset: -12,
      enableLiquidGlassTransparentBackground: false,
      enableNextWordPrediction: false,
      predictionMaxCandidates: 12,
      enableSentenceGrammarPrediction: false,
      inlinePreeditShowFirstCandidate: false,
      hideFirstCandidateInBar: false,
      enableClipboardMonitor: false,
      enablePasteBanner: false,
      enableOTPExtraction: false,
      clipboardMaxHistory: 250,
      enhancedToolbarItems: [.clipboard, .emoji, .dismiss]
    )

    var receivedNotification = false
    let token = NotificationCenter.default.addObserver(
      forName: .smartInputSettingsDidChange,
      object: store,
      queue: nil
    ) { _ in
      receivedNotification = true
    }
    defer { NotificationCenter.default.removeObserver(token) }

    store.save(custom)
    #expect(receivedNotification == true)
    #expect(store.load() == custom)

    // Verify all keys use smartinput.* prefix
    for key in SmartInputSettingsStore.Keys.allKeys {
      #expect(key.hasPrefix("smartinput."))
    }

    // Resetting SmartInput settings must NEVER disturb existing Hamster keys
    store.resetToDefaults()
    #expect(defaults.string(forKey: "hamster.existing.schema") == "wanxiang")
    #expect(store.load() == SmartInputSettings())
  }

  @Test("Clamping bounds and iOS 26 T9 preset preserve imported skins")
  func clampingAndRecommendedPresetPreservesImportedSkins() {
    let unclamped = SmartInputSettings(
      selectedSkinName: "",
      importedSkinNames: ["UserTheme"],
      keyboardHeightPortraitOffset: 999,
      keyboardHeightLandscapeOffset: -999,
      predictionMaxCandidates: 100,
      clipboardMaxHistory: 2
    )
    #expect(unclamped.selectedSkinName == "iOS26-T9")
    #expect(unclamped.keyboardHeightPortraitOffset == 120)
    #expect(unclamped.keyboardHeightLandscapeOffset == -40)
    #expect(unclamped.predictionMaxCandidates == 20)
    #expect(unclamped.clipboardMaxHistory == 10)

    var presetTarget = unclamped
    presetTarget.enableCSkinEngine = false
    presetTarget.inlinePreeditShowFirstCandidate = false
    presetTarget.hideFirstCandidateInBar = false
    presetTarget.applyIOS26T9RecommendedPreset()
    #expect(presetTarget.enableCSkinEngine == true)
    #expect(presetTarget.selectedSkinName == "iOS26-T9")
    #expect(presetTarget.importedSkinNames == ["UserTheme"])
    #expect(presetTarget.enableLiquidGlassTransparentBackground == true)
    #expect(presetTarget.inlinePreeditShowFirstCandidate == true)
    #expect(presetTarget.hideFirstCandidateInBar == true)
    #expect(presetTarget.keyboardHeightPortraitOffset == 0)
    #expect(presetTarget.clipboardMaxHistory == 100)
  }

  @Test("Codable roundtrip and partial JSON decoding")
  func codableRoundtripAndPartialJSONDecoding() throws {
    let original = SmartInputSettings.ios26T9RecommendedPreset
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(SmartInputSettings.self, from: data)
    #expect(decoded == original)

    let partialJSON = Data(#"{"enableCSkinEngine": false, "clipboardMaxHistory": 150}"#.utf8)
    let partial = try JSONDecoder().decode(SmartInputSettings.self, from: partialJSON)
    #expect(partial.enableCSkinEngine == false)
    #expect(partial.clipboardMaxHistory == 150)
    #expect(partial.selectedSkinName == "iOS26-T9")
    #expect(partial.inlinePreeditShowFirstCandidate == true)
    #expect(partial.hideFirstCandidateInBar == true)
    #expect(partial.enableOTPExtraction == true)
  }
}
