import Foundation

// MARK: - config.yaml (Schema v2)

public struct CSkinDeviceEntry: Equatable, Hashable, Sendable {
  public var portrait: String?
  public var landscape: String?
  public var floating: String?

  public init(portrait: String? = nil, landscape: String? = nil, floating: String? = nil) {
    self.portrait = portrait
    self.landscape = landscape
    self.floating = floating
  }

  public func fileName(for orientation: CSkinOrientation) -> String? {
    switch orientation {
    case .portrait: return portrait
    case .landscape: return landscape
    case .floating: return floating
    }
  }
}

public struct CSkinKeyboardEntry: Equatable, Hashable, Sendable {
  public var phone: CSkinDeviceEntry?
  public var pad: CSkinDeviceEntry?

  public init(phone: CSkinDeviceEntry? = nil, pad: CSkinDeviceEntry? = nil) {
    self.phone = phone
    self.pad = pad
  }

  /// Resolves the keyboard YAML base filename (without `.yaml`) according to Schema v2 fallback rules:
  /// - Missing `pad` falls back to `phone`.
  /// - Floating mode with missing `floating` falls back to `phone.portrait`.
  public func resolveFileName(device: CSkinDeviceIdiom, orientation: CSkinOrientation) -> String? {
    if orientation == .floating {
      if device == .pad, let padFloat = pad?.floating, !padFloat.isEmpty {
        return padFloat
      }
      if let phoneFloat = phone?.floating, !phoneFloat.isEmpty {
        return phoneFloat
      }
      if let phonePortrait = phone?.portrait, !phonePortrait.isEmpty {
        return phonePortrait
      }
      return pad?.portrait
    }

    switch device {
    case .phone:
      return phone?.fileName(for: orientation)
    case .pad:
      if let padEntry = pad {
        return padEntry.fileName(for: orientation)
      }
      return phone?.fileName(for: orientation)
    }
  }
}

public struct CSkinUnicodeRange: Equatable, Hashable, Sendable {
  public var location: Int
  public var length: Int

  public init(location: Int, length: Int) {
    self.location = location
    self.length = length
  }
}

public struct CSkinFontFace: Equatable, Hashable, Sendable {
  public var url: String
  public var name: String
  public var ranges: [CSkinUnicodeRange]

  public init(url: String = "", name: String = "", ranges: [CSkinUnicodeRange] = []) {
    self.url = url
    self.name = name
    self.ranges = ranges
  }
}

public struct CSkinKeySoundAction: Equatable, Hashable, Sendable {
  public var action: CSkinAction
  public var url: String

  public init(action: CSkinAction, url: String) {
    self.action = action
    self.url = url
  }
}

public struct CSkinKeySound: Equatable, Hashable, Sendable {
  public var input: String?
  public var delete: String?
  public var system: String?
  public var actions: [CSkinKeySoundAction]

  public init(
    input: String? = nil,
    delete: String? = nil,
    system: String? = nil,
    actions: [CSkinKeySoundAction] = []
  ) {
    self.input = input
    self.delete = delete
    self.system = system
    self.actions = actions
  }
}

public struct CSkinConfig: Equatable, Sendable {
  public var schemaVersion: Int
  public var name: String?
  public var author: String?
  /// Maps keyboard type name (`pinyin`, `alphabetic`, `numeric`, `symbolic`, `kaomoji`, `abcNumeric`, etc.) -> device mapping.
  public var keyboards: [String: CSkinKeyboardEntry]
  public var fontFace: [CSkinFontFace]
  public var keySound: CSkinKeySound?

  public init(
    schemaVersion: Int,
    name: String? = nil,
    author: String? = nil,
    keyboards: [String: CSkinKeyboardEntry] = [:],
    fontFace: [CSkinFontFace] = [],
    keySound: CSkinKeySound? = nil
  ) {
    self.schemaVersion = schemaVersion
    self.name = name
    self.author = author
    self.keyboards = keyboards
    self.fontFace = fontFace
    self.keySound = keySound
  }

  /// Resolves the YAML base filename for a keyboard type, applying `numberPad` -> `numeric` aliasing.
  public func resolveFileName(
    keyboardType: String,
    device: CSkinDeviceIdiom,
    orientation: CSkinOrientation
  ) -> String? {
    let lookupKey = (keyboardType == "numberPad") ? "numeric" : keyboardType
    guard let entry = keyboards[lookupKey] else { return nil }
    return entry.resolveFileName(device: device, orientation: orientation)
  }

  /// All distinct keyboard YAML base filenames referenced across all keyboard types & orientations.
  public var allReferencedFileNames: Set<String> {
    var result = Set<String>()
    for entry in keyboards.values {
      for dev in [entry.phone, entry.pad].compactMap({ $0 }) {
        if let p = dev.portrait, !p.isEmpty { result.insert(p) }
        if let l = dev.landscape, !l.isEmpty { result.insert(l) }
        if let f = dev.floating, !f.isEmpty { result.insert(f) }
      }
    }
    return result
  }
}
