import Testing
@testable import HamsterSkinEngineCore

@Suite("CSkin Color & Primitives Tests")
struct CSkinColorAndPrimitivesTests {
  @Test("Hex color parsing preserves RGBA and iOS 26 alpha=01 Liquid Glass")
  func hexColorParsingRGBAAndAlpha01() throws {
    // 6-digit #RRGGBB -> alpha 0xFF
    let blue = CSkinColor(hexString: "#007AFF")
    #expect(blue == CSkinColor(red: 0x00, green: 0x7A, blue: 0xFF, alpha: 0xFF))
    #expect(blue?.alpha == 255)

    // Without leading '#'
    let noHash = CSkinColor(hexString: "1B1B1D01")
    #expect(noHash == CSkinColor(red: 0x1B, green: 0x1B, blue: 0x1D, alpha: 0x01))
    #expect(noHash?.isLiquidGlassPassThrough == true)
    #expect(noHash?.isFullyTransparent == false)

    // Light Liquid Glass alpha=01 exact preservation
    let lightGlass = try #require(CSkinColor(hexString: "#D0D3DB01"))
    #expect(lightGlass.red == 0xD0)
    #expect(lightGlass.green == 0xD3)
    #expect(lightGlass.blue == 0xDB)
    #expect(lightGlass.alpha == 0x01)
    #expect(abs(lightGlass.alphaNormalized - (1.0 / 255.0)) < 1e-6)

    // Fully transparent #00000000
    let clear = CSkinColor(hexString: "#00000000")
    #expect(clear?.isFullyTransparent == true)
    #expect(clear?.isLiquidGlassPassThrough == false)

    // Invalid formats fail cleanly to nil
    #expect(CSkinColor(hexString: "red") == nil)
    #expect(CSkinColor(hexString: "#FFF") == nil)
    #expect(CSkinColor(hexString: "rgb(0,0,0)") == nil)
    #expect(CSkinColor(hexString: "#12345") == nil)
    #expect(CSkinColor(hexString: "#1234567") == nil)
    #expect(CSkinColor(hexString: "#GGGGGG") == nil)
  }

  @Test("Length, size dimension, and font size parsing")
  func lengthSizeAndFontSizeParsing() {
    #expect(CSkinLength.parse("220")?.resolve(screenHeight: 932) == 220)
    #expect(CSkinLength.parse("10vh")?.resolve(screenHeight: 900) == 90)
    #expect(CSkinLength.parse("220px") == nil)

    #expect(CSkinSizeDimension.parseString("1/5")?.resolve(parentSpan: 440) == 88)
    #expect(CSkinSizeDimension.parseString("32/84")?.resolve(parentSpan: 84) == 32)
    #expect(CSkinSizeDimension.parseString("42")?.resolve(parentSpan: 440) == 42)
    #expect(CSkinSizeDimension.parseString("1/0") == nil)

    #expect(CSkinFontSize.parseString("20")?.resolve() == 20)
    #expect(CSkinFontSize.parseString("1.5em")?.resolve(baseFontSize: 16) == 24)
  }

  @Test("KeyboardHeightConfig offsets, scale, clamping, and reset")
  func keyboardHeightConfigOffsetsScaleAndReset() {
    var cfg = KeyboardHeightConfig(portraitOffset: 20, landscapeOffset: -10, portraitScale: 1.1, landscapeScale: 0.9)
    #expect(!cfg.isDefault)
    #expect(abs(cfg.effectiveKeyboardHeight(baseHeight: 220, orientation: .portrait) - (220 * 1.1 + 20)) < 0.01)
    #expect(abs(cfg.effectiveKeyboardHeight(baseHeight: 162, orientation: .landscape) - (162 * 0.9 - 10)) < 0.01)

    // Clamping bounds
    let extreme = KeyboardHeightConfig(portraitOffset: 999, portraitScale: 5.0)
    #expect(extreme.portraitOffset == KeyboardHeightConfig.maxOffset)
    #expect(extreme.portraitScale == KeyboardHeightConfig.maxScale)
    #expect(extreme.effectiveKeyboardHeight(baseHeight: 220, orientation: .portrait) <= KeyboardHeightConfig.maxKeyboardHeight)

    cfg.reset()
    #expect(cfg.isDefault)
    #expect(cfg.effectiveKeyboardHeight(baseHeight: 220, orientation: .portrait) == 220)
  }
}
