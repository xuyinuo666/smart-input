import Foundation
import Testing
@testable import HamsterPanelsCore

@Suite("ClipboardSyncCrypto & Client Tests")
struct ClipboardSyncCryptoTests {
  @Test("AES-256-GCM encrypt and decrypt roundtrip for ASCII, CJK, emoji, and multiline text")
  func encryptDecryptRoundtrip() throws {
    let secret = "smartinput-e2ee-passphrase-2026"
    let samples = [
      "Hello, world!",
      "【招商银行】您的验证码是 839201，5分钟内有效 🎉",
      "第一行：https://example.com/path?a=1&b=2\n第二行：测试缩进\t结束",
    ]

    for text in samples {
      let encrypted = try ClipboardSyncCrypto.encrypt(text: text, secretKey: secret)
      let decrypted = try ClipboardSyncCrypto.decrypt(payloadBase64: encrypted, secretKey: secret)
      #expect(decrypted == text)
    }
  }

  @Test("Rejects wrong secret key, tampered payload, and invalid base64")
  func rejectsWrongSecretAndTampering() throws {
    let secret = "correct-secret-key"
    let plaintext = "Top secret clipboard item"
    let encrypted = try ClipboardSyncCrypto.encrypt(text: plaintext, secretKey: secret)

    #expect(throws: ClipboardSyncError.self) {
      _ = try ClipboardSyncCrypto.decrypt(payloadBase64: encrypted, secretKey: "wrong-secret-key")
    }

    #expect(throws: ClipboardSyncError.self) {
      _ = try ClipboardSyncCrypto.decrypt(payloadBase64: "not-valid-base64!!!", secretKey: secret)
    }

    var raw = Data(base64Encoded: encrypted)!
    raw[raw.count - 1] ^= 0xFF
    let tampered = raw.base64EncodedString()
    #expect(throws: ClipboardSyncError.self) {
      _ = try ClipboardSyncCrypto.decrypt(payloadBase64: tampered, secretKey: secret)
    }
  }

  @Test("Matches fixed cross-language NIST AES-256-GCM and HMAC-SHA256 vector")
  func fixedCrossLanguageVector() throws {
    let secret = "smartinput-test-secret-2026"
    let text = "Hello 智能输入法 123456"
    let nonce = Data([0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b])

    let expectedHash = "c0fa4beed9ab772551bb48773a43a28492386698daa361797412d9db8b45c2fd"
    let expectedPayloadBase64 =
      "AAECAwQFBgcICQoLc3FiWGHNgq4ZbFEEv4rgm/87pefvEtnkgQYyTrueb+rSXs8gzi8qih4kwe3SjOvd3UO41mGk8Q=="

    let actualHash = ClipboardSyncCrypto.contentHash(for: text, secretKey: secret)
    #expect(actualHash == expectedHash)

    let actualPayload = try ClipboardSyncCrypto.encrypt(text: text, secretKey: secret, nonceData: nonce)
    #expect(actualPayload == expectedPayloadBase64)

    let decrypted = try ClipboardSyncCrypto.decrypt(payloadBase64: expectedPayloadBase64, secretKey: secret)
    #expect(decrypted == text)
  }

  @Test("Random secret generator and ClipboardSyncConfig construction")
  func randomSecretAndConfigHelpers() {
    let s1 = ClipboardSyncCrypto.generateRandomSecret(length: 24)
    let s2 = ClipboardSyncCrypto.generateRandomSecret(length: 24)
    #expect(s1.count == 24)
    #expect(s2.count == 24)
    #expect(s1 != s2)

    let settings = SmartInputSettings(
      enableCloudClipboardSync: true,
      cloudClipboardServerURL: "https://sync.example.com",
      cloudClipboardAuthToken: "token-123",
      cloudClipboardSecretKey: "secret-456",
      cloudClipboardDeviceName: ""
    )
    let config = ClipboardSyncConfig(settings: settings, fallbackDeviceName: "TestDevice")
    #expect(config.isConfigured == true)
    #expect(config.deviceName == "TestDevice")

    let incomplete = ClipboardSyncConfig(serverURL: "https://sync.example.com", authToken: "", secretKey: "abc")
    #expect(incomplete.isConfigured == false)
  }

  @Test("Changing clipboard server or credentials isolates the cursor and drops old replies")
  func syncScopeChanges() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("state.json")
    let client = ClipboardSyncClient(stateFileURL: file)
    let device = client.deviceId()
    var config = ClipboardSyncConfig(serverURL: "https://one.example", authToken: "first-token", secretKey: "test-key")
    let first = client.syncState(for: config)
    #expect(client.recordPullSuccess(id: 123, contentHash: "previous", scope: first.scope))
    config.deviceName = "Renamed"
    #expect(ClipboardSyncClient(stateFileURL: file).syncState(for: config).lastPulledId == 123)

    config.serverURL = "https://two.example"
    let second = client.syncState(for: config)
    #expect(second.deviceId == device)
    #expect(second.lastPulledId == 0)
    #expect(second.lastPulledContentHash == nil)
    #expect(!client.recordPullSuccess(id: 124, contentHash: "stale", scope: first.scope))
    #expect(client.recordPullSuccess(id: 1, contentHash: "new", scope: second.scope))
    #expect(client.syncState(for: config).lastPulledId == 1)

    config.authToken = "second-token"
    let third = client.syncState(for: config)
    #expect(third.lastPulledId == 0)
    config.secretKey = "replacement-key"
    #expect(client.syncState(for: config).scope != third.scope)
    let saved = try String(contentsOf: file, encoding: .utf8)
    #expect(!saved.contains("second-token"))
    #expect(!saved.contains("replacement-key"))
  }

  @Test("ClipboardSyncClient persists deviceId and resets sync cursor cleanly")
  func clientStatePersistenceAndCursorReset() {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ClipboardSyncStateTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let stateURL = tempDir.appendingPathComponent("state.json")

    let client1 = ClipboardSyncClient(stateFileURL: stateURL)
    let devId1 = client1.deviceId()
    #expect(!devId1.isEmpty)
    #expect(client1.shouldSkipAutoPush(for: "   ", secretKey: "key") == true)
    #expect(client1.shouldSkipAutoPush(for: "hello", secretKey: "key") == false)

    let client2 = ClipboardSyncClient(stateFileURL: stateURL)
    #expect(client2.deviceId() == devId1)

    client2.resetSyncCursor()
    #expect(client2.deviceId() == devId1)
  }
}
