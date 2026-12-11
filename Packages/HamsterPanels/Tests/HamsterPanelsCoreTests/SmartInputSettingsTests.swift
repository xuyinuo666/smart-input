import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("SmartInputSettings Tests")
struct SmartInputSettingsTests {
  private func makeIsolatedStore(
    mirrorFileURL: URL? = nil
  ) -> (suiteName: String, defaults: UserDefaults, store: SmartInputSettingsStore) {
    let suiteName = "test.smartinput.settings.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return (suiteName, defaults, SmartInputSettingsStore(userDefaults: defaults, mirrorFileURL: mirrorFileURL))
  }

  @Test("Default values enable iOS26-T9 CSkin, whole-word threshold 4, and disabled cloud sync")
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
    #expect(settings.wholeWordPromotionThreshold == 4)
    #expect(settings.enableClipboardMonitor == true)
    #expect(settings.enablePasteBanner == true)
    #expect(settings.enableOTPExtraction == true)
    #expect(settings.clipboardMaxHistory == 100)
    #expect(settings.enableCloudClipboardSync == false)
    #expect(settings.cloudClipboardServerURL == "")
    #expect(settings.cloudClipboardAuthToken == "")
    #expect(settings.cloudClipboardSecretKey == "")
    #expect(settings.cloudClipboardDeviceName == "")
    #expect(settings.cloudClipboardAutoPull == true)
    #expect(settings.cloudClipboardAutoPush == true)
    #expect(settings.cloudClipboardTrustSelfSignedTLS == false)
    #expect(settings.enhancedToolbarItems == EnhancedToolbarAction.defaultItems)
  }

  @Test("Persistence roundtrip, cloud sync fields, and smartinput.* key isolation")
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
      wholeWordPromotionThreshold: 6,
      enableClipboardMonitor: false,
      enablePasteBanner: false,
      enableOTPExtraction: false,
      clipboardMaxHistory: 250,
      enableCloudClipboardSync: true,
      cloudClipboardServerURL: "  https://sync.example.com/smartinput-sync  ",
      cloudClipboardAuthToken: "  token-abc-123  ",
      cloudClipboardSecretKey: "  secret-xyz-789  ",
      cloudClipboardDeviceName: "  iPhone 16 Pro  ",
      cloudClipboardAutoPull: false,
      cloudClipboardAutoPush: false,
      cloudClipboardTrustSelfSignedTLS: true,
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

    let loaded = store.load()
    #expect(loaded == custom)
    #expect(loaded.wholeWordPromotionThreshold == 6)
    #expect(loaded.enableCloudClipboardSync == true)
    #expect(loaded.cloudClipboardServerURL == "https://sync.example.com/smartinput-sync")
    #expect(loaded.cloudClipboardAuthToken == "token-abc-123")
    #expect(loaded.cloudClipboardSecretKey == "secret-xyz-789")
    #expect(loaded.cloudClipboardDeviceName == "iPhone 16 Pro")
    #expect(loaded.cloudClipboardAutoPull == false)
    #expect(loaded.cloudClipboardAutoPush == false)
    #expect(loaded.cloudClipboardTrustSelfSignedTLS == true)

    // Verify all keys use smartinput.* prefix
    for key in SmartInputSettingsStore.Keys.allKeys {
      #expect(key.hasPrefix("smartinput."))
    }
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.wholeWordPromotionThreshold))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.enableCloudClipboardSync))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardServerURL))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardAuthToken))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardSecretKey))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardDeviceName))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardAutoPull))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardAutoPush))
    #expect(SmartInputSettingsStore.Keys.allKeys.contains(SmartInputSettingsStore.Keys.cloudClipboardTrustSelfSignedTLS))

    // Resetting SmartInput settings must NEVER disturb existing Hamster keys
    store.resetToDefaults()
    #expect(defaults.string(forKey: "hamster.existing.schema") == "wanxiang")
    #expect(store.load() == SmartInputSettings())
  }

  @Test("JSON mirror file survives UserDefaults domain loss and reset deletes mirror")
  func jsonMirrorSurvivesUserDefaultsLoss() {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("SettingsMirrorTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let mirrorURL = tempDir.appendingPathComponent("settings.json")

    let (suiteName, defaults, store) = makeIsolatedStore(mirrorFileURL: mirrorURL)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let custom = SmartInputSettings(
      selectedSkinName: "GlassCustom",
      wholeWordPromotionThreshold: 7,
      enableCloudClipboardSync: true,
      cloudClipboardServerURL: "https://clip.example.org",
      cloudClipboardAuthToken: "bearer-token",
      cloudClipboardSecretKey: "my-e2ee-key",
      cloudClipboardDeviceName: "MyPhone",
      cloudClipboardTrustSelfSignedTLS: true
    )

    store.save(custom)
    #expect(FileManager.default.fileExists(atPath: mirrorURL.path) == true)

    // Wipe UserDefaults completely to simulate cfprefsd failure/reset
    defaults.removePersistentDomain(forName: suiteName)
    let recovered = store.load()
    #expect(recovered == custom)

    store.resetToDefaults()
    #expect(FileManager.default.fileExists(atPath: mirrorURL.path) == false)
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
      wholeWordPromotionThreshold: 99,
      clipboardMaxHistory: 2
    )
    #expect(unclamped.selectedSkinName == "iOS26-T9")
    #expect(unclamped.keyboardHeightPortraitOffset == 120)
    #expect(unclamped.keyboardHeightLandscapeOffset == -40)
    #expect(unclamped.predictionMaxCandidates == 20)
    #expect(unclamped.wholeWordPromotionThreshold == 10)
    #expect(unclamped.clipboardMaxHistory == 10)

    let lowThreshold = SmartInputSettings(wholeWordPromotionThreshold: 0)
    #expect(lowThreshold.wholeWordPromotionThreshold == 2)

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

    let partialJSON = Data(#"{"enableCSkinEngine": false, "clipboardMaxHistory": 150, "wholeWordPromotionThreshold": 5}"#.utf8)
    let partial = try JSONDecoder().decode(SmartInputSettings.self, from: partialJSON)
    #expect(partial.enableCSkinEngine == false)
    #expect(partial.clipboardMaxHistory == 150)
    #expect(partial.wholeWordPromotionThreshold == 5)
    #expect(partial.selectedSkinName == "iOS26-T9")
    #expect(partial.inlinePreeditShowFirstCandidate == true)
    #expect(partial.hideFirstCandidateInBar == true)
    #expect(partial.enableOTPExtraction == true)
    #expect(partial.enableCloudClipboardSync == false)
  }
}
