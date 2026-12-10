import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("AppGroupResolver Tests")
struct AppGroupResolverTests {
  @Test("Parses application-groups from binary CMS-wrapped embedded.mobileprovision")
  func parseApplicationGroupsFromSyntheticMobileProvisionCMSBlob() {
    let xml = """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>AppIDName</key>
        <string>ESign SmartInput</string>
        <key>Entitlements</key>
        <dict>
          <key>application-identifier</key>
          <string>ABC1234567.com.esign.smartinput</string>
          <key>com.apple.security.application-groups</key>
          <array>
            <string>group.com.esign.smartinput</string>
            <string>group.com.esign.shared.backup</string>
          </array>
        </dict>
      </dict>
      </plist>
      """

    var blob = Data([0x30, 0x82, 0x05, 0xFF, 0x06, 0x09, 0x00, 0xFE])
    blob.append(Data(xml.utf8))
    blob.append(Data([0xA0, 0x82, 0x01, 0x02, 0xFF, 0xEE, 0x00]))

    let groups = AppGroupResolver.parseApplicationGroups(fromMobileProvisionData: blob)
    #expect(groups == ["group.com.esign.smartinput", "group.com.esign.shared.backup"])
  }

  @Test("Handles empty and corrupt mobileprovision blobs safely")
  func parseApplicationGroupsHandlesCorruptOrEmptyDataGracefully() {
    #expect(AppGroupResolver.parseApplicationGroups(fromMobileProvisionData: Data()) == [])
    #expect(AppGroupResolver.parseApplicationGroups(fromMobileProvisionData: Data([0xDE, 0xAD, 0xBE, 0xEF])) == [])
    #expect(
      AppGroupResolver.parseApplicationGroups(fromMobileProvisionData: Data("<plist>not valid xml</plist>".utf8)) == []
    )
  }

  @Test("Derives host app bundle ID when running inside .appex keyboard extension")
  func deriveMainBundleIdentifierStripsExtensionSuffix() {
    let appexURL = URL(fileURLWithPath: "/Applications/Hamster.app/PlugIns/HamsterKeyboard.appex")
    #expect(
      AppGroupResolver.deriveMainBundleIdentifier(
        from: "com.esign.smartinput.HamsterKeyboard",
        bundleURL: appexURL
      ) == "com.esign.smartinput"
    )
    #expect(
      AppGroupResolver.deriveMainBundleIdentifier(
        from: "com.esign.smartinput",
        bundleURL: URL(fileURLWithPath: "/Applications/Hamster.app")
      ) == "com.esign.smartinput"
    )
  }

  @Test("Prefers mobileprovision App Group and falls back safely to local container without crashing")
  func resolvePrefersMobileProvisionThenFallsBackSafelyWithoutCrashing() throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("AppGroupResolverTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let provisionXML = """
      <plist version="1.0">
      <dict>
        <key>Entitlements</key>
        <dict>
          <key>com.apple.security.application-groups</key>
          <array>
            <string>group.com.esign.resigned</string>
          </array>
        </dict>
      </dict>
      </plist>
      """
    let provisionData = Data([0x30, 0x80]) + Data(provisionXML.utf8) + Data([0x00, 0x00])

    let sharedDir = tempRoot.appendingPathComponent("group-shared", isDirectory: true)
    let resolvedShared = AppGroupResolver.resolve(
      mobileProvisionData: provisionData,
      containerURLProvider: { id in
        id == "group.com.esign.resigned" ? sharedDir : nil
      },
      fallbackDirectory: tempRoot.appendingPathComponent("fallback", isDirectory: true)
    )
    #expect(resolvedShared.isSharedAppGroup == true)
    #expect(resolvedShared.groupIdentifier == "group.com.esign.resigned")
    #expect(resolvedShared.source == .embeddedMobileProvision)
    #expect(resolvedShared.containerURL == sharedDir)

    let fallbackDir = tempRoot.appendingPathComponent("local-fallback", isDirectory: true)
    let resolvedFallback = AppGroupResolver.resolve(
      mobileProvisionData: provisionData,
      containerURLProvider: { _ in nil },
      fallbackDirectory: fallbackDir
    )
    #expect(resolvedFallback.isSharedAppGroup == false)
    #expect(resolvedFallback.groupIdentifier == nil)
    #expect(resolvedFallback.source == .localFallback)
    #expect(resolvedFallback.containerURL == fallbackDir)
    #expect(FileManager.default.fileExists(atPath: fallbackDir.path) == true)
  }
}
