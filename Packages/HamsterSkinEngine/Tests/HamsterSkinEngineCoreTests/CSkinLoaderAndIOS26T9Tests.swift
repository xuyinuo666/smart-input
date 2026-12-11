import Foundation
import Testing
@testable import HamsterSkinEngineCore

@Suite("CSkin Loader & Bundled iOS26-T9 End-to-End Tests")
struct CSkinLoaderAndIOS26T9Tests {
  private func withTempDirectory<T>(_ body: (URL) throws -> T) throws -> T {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("cskin-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    return try body(dir)
  }

  private func bundledIOS26T9ArchiveURL() throws -> URL {
    // Navigate from Packages/HamsterSkinEngine/Tests/HamsterSkinEngineCoreTests/ -> repo root
    let testFile = URL(fileURLWithPath: #filePath)
    let repoRoot = testFile
      .deletingLastPathComponent() // HamsterSkinEngineCoreTests
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // HamsterSkinEngine
      .deletingLastPathComponent() // Packages
      .deletingLastPathComponent() // repo root
    let archiveURL = repoRoot
      .appendingPathComponent("Resources")
      .appendingPathComponent("SmartInput")
      .appendingPathComponent("Skins")
      .appendingPathComponent("iOS26-T9.cskin")
    #expect(FileManager.default.fileExists(atPath: archiveURL.path), "Expected bundled skin at \(archiveURL.path)")
    return archiveURL
  }

  @Test("Load and validate real bundled iOS26-T9.cskin across all 32 light/dark layouts")
  func loadAndValidateRealIOS26T9ArchiveAcrossAll32Files() throws {
    try withTempDirectory { tempStorageURL in
      let archiveURL = try bundledIOS26T9ArchiveURL()
      let manager = CSkinManager(storageDirectoryURL: tempStorageURL)

      let installed = try manager.installBundledSkinIfNeeded(archiveURL: archiveURL, overwrite: true)
      #expect(installed.metadata.folderName == "iOS原生九键")
      #expect(installed.metadata.displayName == "iOS原生九键")
      #expect(installed.metadata.author == "zyu0090")
      #expect(installed.config.schemaVersion == 2)
      #expect(installed.metadata.demoImageURL != nil)
      #expect(installed.metadata.readmeURL != nil)

      // Verify lookup by both display name and `"iOS26-T9"` alias
      let byAlias = try manager.loadSkin(named: "iOS26-T9")
      #expect(byAlias.metadata.folderName == "iOS原生九键")

      let allTypes = [
        "pinyin", "alphabetic", "numeric", "symbolic",
        "kaomoji", "abcNumeric", "abcSymbolic", "cnSymbolic",
      ]

      // Every keyboard type x phone portrait & landscape x light & dark MUST parse cleanly
      for kbType in allTypes {
        for appearance in CSkinAppearance.allCases {
          for orientation in [CSkinOrientation.portrait, .landscape] {
            let layout = try installed.loadKeyboardLayout(
              keyboardType: kbType,
              device: .phone,
              orientation: orientation,
              appearance: appearance
            )
            #expect(layout != nil, "Missing layout for \(kbType)/\(appearance)/\(orientation)")
          }
        }
      }

      // `emojis` is omitted -> returns nil so engine opens built-in Emoji panel
      let emojiLayout = try installed.loadKeyboardLayout(
        keyboardType: "emojis",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      )
      #expect(emojiLayout == nil)

      // `numberPad` aliases to `numeric`
      let numPadLayout = try installed.loadKeyboardLayout(
        keyboardType: "numberPad",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      )
      #expect(numPadLayout != nil)
    }
  }

  @Test("iOS26-T9 pinyin: alpha=01 Liquid Glass, 4-layer t9Key1, hair spaces, strike anim, sprites, states, layout")
  func ios26T9PinyinFeaturesLiquidGlassMultiLayerTextAndStates() throws {
    try withTempDirectory { tempStorageURL in
      let archiveURL = try bundledIOS26T9ArchiveURL()
      let pkg = try CSkinLoader.extractArchive(at: archiveURL, into: tempStorageURL)

      let lightPinyin = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "pinyin",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      ))
      let darkPinyin = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "pinyin",
        device: .phone,
        orientation: .portrait,
        appearance: .dark
      ))

      // 1. iOS 26 Alpha=01 Liquid Glass pass-through colors
      if case .geometry(let lightArea) = lightPinyin.subStyles["areaBg"] {
        #expect(lightArea.normalColor == .solid(CSkinColor(red: 0xD0, green: 0xD3, blue: 0xDB, alpha: 0x01)))
        #expect(lightArea.normalColor?.primaryColor?.isLiquidGlassPassThrough == true)
      } else {
        Issue.record("Expected geometry areaBg in light pinyin")
      }

      if case .geometry(let darkArea) = darkPinyin.subStyles["areaBg"] {
        #expect(darkArea.normalColor == .solid(CSkinColor(red: 0x1B, green: 0x1B, blue: 0x1D, alpha: 0x01)))
        #expect(darkArea.normalColor?.primaryColor?.isLiquidGlassPassThrough == true)
      } else {
        Issue.record("Expected geometry areaBg in dark pinyin")
      }

      // 2. candidateFilterPanelStyle omits top-level backgroundColor (for Liquid Glass)
      let filterStyle = try #require(lightPinyin.candidateFilterPanelStyle)
      #expect(filterStyle.backgroundColor == nil)
      #expect(filterStyle.candidate?.fontSize == 20)

      // 3. t9Key1 4-layer centered punctuation text foregrounds & 11-item hint grid
      let t9Key1 = try #require(lightPinyin.buttons["t9Key1"])
      #expect(t9Key1.action == .character("1"))
      #expect(t9Key1.swipeUpAction == .symbol("1"))
      #expect(
        t9Key1.foregroundStyle
          == ["t9Key1FgComma", "t9Key1FgPeriod", "t9Key1FgQuestion", "t9Key1FgExclam"]
      )
      if case .text(let commaFg) = lightPinyin.subStyles["t9Key1FgComma"] {
        #expect(commaFg.text == "，")
        #expect(commaFg.center?.x == 0.37)
        #expect(commaFg.center?.y == 0.5)
      } else {
        Issue.record("Expected text style for t9Key1FgComma")
      }
      let grid1 = try #require(lightPinyin.hintSymbolGrids["t9Key1Grid"])
      #expect(grid1.symbolRows.flatMap { $0 }.compactMap { $0 }.count == 11)

      // 4. t9Key2 preserves Unicode hair space U+200A
      if case .text(let key2Fg) = lightPinyin.subStyles["t9Key2Label"] {
        #expect(key2Fg.text == "A\u{200A}B\u{200A}C")
      } else {
        Issue.record("Expected text style for t9Key2Label")
      }

      // 5. keyStrikeAnim parses iOS26-T9 extension keys (completePressOnTap & releaseTiming)
      if case .transform(let strike) = lightPinyin.animations["keyStrikeAnim"] {
        #expect(strike.holdUntilRelease)
        #expect(strike.completePressOnTap)
        #expect(strike.duration == 24)
        #expect(strike.releaseDuration == 55)
        #expect(strike.timing == .easeOut)
        #expect(strike.releaseTiming == .cubicBezier(c1x: 0.22, c1y: 1.12, c2x: 0.36, c2y: 1.0))
        #expect(strike.endPosition.resolvedY == 1.8)
        #expect(strike.endScale == CSkinScale2D(uniform: 0.97))
      } else {
        Issue.record("Expected transform animation keyStrikeAnim")
      }

      // 6. charKeyBg lowerEdgeHeight == 1 and cornerRadius == 8
      if case .geometry(let charBg) = lightPinyin.subStyles["charKeyBg"] {
        #expect(charBg.cornerRadius == 8)
        #expect(charBg.lowerEdgeHeight == 1.0)
      } else {
        Issue.record("Expected geometry charKeyBg")
      }

      // 7. Platform-dict systemImageName on backspaceIcon
      if case .systemImage(let bsIcon) = lightPinyin.subStyles["backspaceIcon"] {
        #expect(bsIcon.resolvedImageName(highlighted: false) == "delete.left")
        #expect(bsIcon.resolvedImageName(highlighted: true) == "delete.left.fill")
      } else {
        Issue.record("Expected systemImage backspaceIcon")
      }

      // 8. @3x sprite sheet icons.yaml & icons.png for kaomojiSplitButton
      let atlas = try #require(pkg.loadSpriteAtlas(file: "icons", appearance: .light))
      let kaoSprite = try #require(atlas["kaomojiIcon"])
      #expect(kaoSprite.rect == CSkinRect(x: 0, y: 0, width: 51, height: 45))
      #expect(FileManager.default.fileExists(atPath: pkg.spriteImageURL(file: "icons", appearance: .light).path))
      #expect(FileManager.default.fileExists(atPath: pkg.spriteImageURL(file: "icons", appearance: .dark).path))

      // 9. Dynamic preediting states on kaomojiSplitButton, keySelectPinyin, enterButton
      let kaoBtn = try #require(lightPinyin.buttons["kaomojiSplitButton"])
      let kaoIdle = CSkinStateResolver.resolve(button: kaoBtn, context: CSkinRuntimeContext(isPreediting: false))
      #expect(kaoIdle.action == .keyboardType("emojis"))
      #expect(kaoIdle.swipeUpAction == .keyboardType("kaomoji"))
      #expect(kaoIdle.foregroundStyle == ["kaomojiIconFg"])

      let kaoPreedit = CSkinStateResolver.resolve(button: kaoBtn, context: CSkinRuntimeContext(isPreediting: true))
      #expect(kaoPreedit.action == .character("'"))
      #expect(kaoPreedit.foregroundStyle == ["splitLabel"])

      let selectPyBtn = try #require(lightPinyin.buttons["keySelectPinyin"])
      #expect(CSkinStateResolver.resolve(button: selectPyBtn, context: CSkinRuntimeContext(isPreediting: false)).action == CSkinAction.none)
      #expect(CSkinStateResolver.resolve(button: selectPyBtn, context: CSkinRuntimeContext(isPreediting: true)).action == .sendKeys("Tab"))

      // 10. Real T9 VStack -> HStack layout calculation at 440pt width
      let cells = CSkinLayoutCalculator.calculateCells(
        nodes: lightPinyin.keyboardLayout,
        in: CSkinRect(x: 0, y: 0, width: 440, height: 220),
        layout: lightPinyin
      )
      let byName = Dictionary(uniqueKeysWithValues: cells.map { ($0.name, $0) })
      #expect(abs((byName["key123"]?.touchRect.width ?? 0) - 88) < 0.5)
      #expect(abs((byName["keyABC"]?.touchRect.height ?? 0) - 110) < 0.5)
      #expect(abs((byName["enterButton"]?.touchRect.height ?? 0) - 110) < 0.5)
      #expect(abs((byName["spaceButton"]?.touchRect.width ?? 0) - 176) < 0.5)
      #expect(abs((byName["t9Key5"]?.touchRect.width ?? 0) - 88) < 0.5)
    }
  }

  @Test("iOS26-T9 kaomoji dynamic subClassifiedSymbols lookup, numeric combine, and literal $ key")
  func ios26T9KaomojiDynamicSubClassifiedLookupAndNumericCombine() throws {
    try withTempDirectory { tempStorageURL in
      let archiveURL = try bundledIOS26T9ArchiveURL()
      let pkg = try CSkinLoader.extractArchive(at: archiveURL, into: tempStorageURL)

      // Kaomoji dynamic category lookup (`kaoCategories` -> `常用`, `开心`, `卖萌`, `无奈`, `委屈`, `动作`)
      let kaomoji = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "kaomoji",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      ))
      let paired = try #require(kaomoji.resolveSubClassifiedSymbols())
      #expect(paired.categories.map(\.label) == ["常用", "开心", "卖萌", "无奈", "委屈", "动作"])
      #expect(paired.items(forCategoryIndex: 0).first?.label == "^_^")
      #expect(paired.items(forCategoryIndex: 1).count >= 9)
      #expect(paired.subGridNode.maximumRow == 4)
      #expect(paired.subGridNode.maximumColumn == 3)

      // Numeric keyboard: numKey1 uses combine [space, { symbol: '1' }] when preediting; keyNumPunct uses character '.'
      let numeric = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "numeric",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      ))
      let num1 = try #require(numeric.buttons["numKey1"])
      #expect(CSkinStateResolver.resolve(button: num1, context: CSkinRuntimeContext(isPreediting: false)).action == .symbol("1"))
      #expect(
        CSkinStateResolver.resolve(button: num1, context: CSkinRuntimeContext(isPreediting: true)).action
          == .combine([.space, .symbol("1")])
      )
      let punctBtn = try #require(numeric.buttons["keyNumPunct"])
      #expect(punctBtn.action == .character("."))
      #expect(punctBtn.swipeUpAction == .symbol(","))
      #expect(punctBtn.swipeDownAction == .symbol(":"))

      // Symbolic keyboard: literal '$' key stays literal '$'
      let symbolic = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "symbolic",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      ))
      if case .text(let dollarFg) = symbolic.subStyles["symR2_6Fg"] {
        #expect(dollarFg.text == "$")
        #expect(CSkinStateResolver.resolveText(try #require(dollarFg.text), context: CSkinRuntimeContext()) == "$")
      } else {
        Issue.record("Expected literal '$' key style symR2_6Fg")
      }
    }
  }

  @Test("Rejects Schema v1 and forbidden v1 device keys")
  func rejectsV1SchemaAndV1DeviceKeys() {
    let v1Config = """
    schemaVersion: 1
    pinyin:
      phone:
        portrait: pinyinPortrait
    """
    #expect(throws: CSkinParseError.unsupportedSchemaVersion(1)) {
      _ = try CSkinYAMLParser.parseConfig(yaml: v1Config)
    }

    let v1DeviceKey = """
    schemaVersion: 2
    pinyin:
      iPhone:
        portrait: pinyinPortrait
    """
    #expect(throws: CSkinParseError.forbiddenV1DeviceKey(keyboardType: "pinyin", deviceKey: "iPhone")) {
      _ = try CSkinYAMLParser.parseConfig(yaml: v1DeviceKey)
    }
  }

  @Test("iOS26-T9 alphabetic shift/caps states, zip-slip guard, and missing dark/ pair validation")
  func ios26T9AlphabeticShiftCaseAndSecurityChecks() throws {
    try withTempDirectory { tempStorageURL in
      let archiveURL = try bundledIOS26T9ArchiveURL()
      let pkg = try CSkinLoader.extractArchive(at: archiveURL, into: tempStorageURL)

      let alpha = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "alphabetic",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      ))

      let shiftBtn = try #require(alpha.buttons["shiftButton"])
      #expect(CSkinStateResolver.resolve(button: shiftBtn, context: CSkinRuntimeContext(keyboardCase: .lowercased)).foregroundStyle == ["shiftIcon"])
      #expect(CSkinStateResolver.resolve(button: shiftBtn, context: CSkinRuntimeContext(keyboardCase: .uppercased)).foregroundStyle == ["shiftFillIcon"])
      #expect(CSkinStateResolver.resolve(button: shiftBtn, context: CSkinRuntimeContext(keyboardCase: .capsLocked)).foregroundStyle == ["capsLockIcon"])

      let aBtn = try #require(alpha.buttons["aButton"])
      #expect(aBtn.bounds?.alignment == .right)
      #expect(CSkinStateResolver.resolve(button: aBtn, context: CSkinRuntimeContext(keyboardCase: .lowercased)).action == .symbol("a"))
      #expect(CSkinStateResolver.resolve(button: aBtn, context: CSkinRuntimeContext(keyboardCase: .uppercased)).action == .symbol("A"))

      // Zip-slip path containment check
      let base = URL(fileURLWithPath: "/tmp/skins")
      #expect(CSkinLoader.isContained(base.appendingPathComponent("iOS26-T9/config.yaml"), in: base))
      #expect(!CSkinLoader.isContained(base.appendingPathComponent("../escape.yaml"), in: base))

      // Missing dark/ appearance pair must fail validation
      let brokenDir = tempStorageURL.appendingPathComponent("BrokenSkin", isDirectory: true)
      try FileManager.default.createDirectory(at: brokenDir.appendingPathComponent("light"), withIntermediateDirectories: true)
      try """
      schemaVersion: 2
      pinyin:
        phone:
          portrait: pinyinPortrait
      """.write(to: brokenDir.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
      try "preeditHeight: 24\ntoolbarHeight: 44\nkeyboardHeight: 220\n".write(
        to: brokenDir.appendingPathComponent("light/pinyinPortrait.yaml"),
        atomically: true,
        encoding: .utf8
      )
      #expect(throws: CSkinLoaderError.missingAppearancePair(fileName: "pinyinPortrait", missingAppearance: .dark)) {
        _ = try CSkinLoader.loadDirectory(at: brokenDir, validateAllPairs: true)
      }
    }
  }

  @Test("Read-only .appex bundle archive extraction + fallback storage + all iOS26-T9 cells non-blank")
  func readOnlyAppexArchiveFallbackAndAllCellsValid() throws {
    try withTempDirectory { tempDir in
      let archiveURL = try bundledIOS26T9ArchiveURL()
      let fm = FileManager.default

      // Simulate read-only Hamster.app/SmartInput/Skins/ bundle + read-only App Group storage
      let readOnlyBundleDir = tempDir.appendingPathComponent("ReadOnlyBundle", isDirectory: true)
      let readOnlyAppGroupDir = tempDir.appendingPathComponent("ReadOnlyAppGroup", isDirectory: true)
      let writableFallbackDir = tempDir.appendingPathComponent("WritableCaches", isDirectory: true)
      try fm.createDirectory(at: readOnlyBundleDir, withIntermediateDirectories: true)
      try fm.createDirectory(at: readOnlyAppGroupDir, withIntermediateDirectories: true)

      let readOnlyArchive = readOnlyBundleDir.appendingPathComponent("iOS26-T9.cskin")
      try fm.copyItem(at: archiveURL, to: readOnlyArchive)

      try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: readOnlyArchive.path)
      try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyBundleDir.path)
      try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyAppGroupDir.path)
      defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyBundleDir.path)
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: readOnlyArchive.path)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyAppGroupDir.path)
      }

      let manager = CSkinManager(storageDirectoryURL: readOnlyAppGroupDir)
      let pkg = try manager.loadOrInstallSkin(
        named: "iOS26-T9",
        bundledArchiveURL: readOnlyArchive,
        fallbackStorageDirectoryURL: writableFallbackDir
      )
      #expect(pkg.metadata.folderName == "iOS原生九键")

      // Verify iOS26-T9 pinyin left column is 3 non-blank buttons: 123, #@¥, ABC (no empty symbol box)
      let pinyin = try #require(try pkg.loadKeyboardLayout(
        keyboardType: "pinyin",
        device: .phone,
        orientation: .portrait,
        appearance: .light
      ))
      for (btnName, expectedLabel) in [("key123", "123"), ("keySymbolic", "#@¥"), ("keyABC", "ABC")] {
        let btn = try #require(pinyin.buttons[btnName])
        let fgName = try #require(btn.foregroundStyle.first)
        if case .text(let ts) = pinyin.subStyles[fgName] {
          #expect(ts.text == expectedLabel)
        } else {
          Issue.record("Expected text foreground for \(btnName)")
        }
      }

      // Verify every cell referenced in keyboardLayout across all 8 keyboards resolves to a button or collection
      let allTypes = [
        "pinyin", "alphabetic", "numeric", "symbolic",
        "kaomoji", "abcNumeric", "abcSymbolic", "cnSymbolic",
      ]
      func collectCells(_ nodes: [CSkinLayoutNode]) -> [String] {
        nodes.flatMap { node -> [String] in
          switch node {
          case .cell(let n): return [n]
          case .hStack(_, let subs), .vStack(_, let subs): return collectCells(subs)
          }
        }
      }
      for kbType in allTypes {
        let layout = try #require(try pkg.loadKeyboardLayout(
          keyboardType: kbType,
          device: .phone,
          orientation: .portrait,
          appearance: .light
        ))
        for cellName in collectCells(layout.keyboardLayout) {
          let isButton = layout.buttons[cellName] != nil
          let isCollection = layout.collections[cellName] != nil
          #expect(isButton || isCollection, "Unresolved cell \(cellName) in \(kbType)")
        }
      }
    }
  }
}
