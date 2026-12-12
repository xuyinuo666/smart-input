import CryptoKit
import Foundation

/// Errors raised by `ClipboardSyncCrypto` and `ClipboardSyncClient`.
public enum ClipboardSyncError: Error, LocalizedError, Equatable, Sendable {
  case syncDisabled
  case invalidConfiguration(String)
  case invalidServerURL(String)
  case unauthorized
  case cryptoError(String)
  case serverError(statusCode: Int, message: String)
  case networkError(String)

  public var errorDescription: String? {
    switch self {
    case .syncDisabled:
      return "多端云剪贴板同步未开启。"
    case .invalidConfiguration(let message):
      return "同步配置不完整：\(message)"
    case .invalidServerURL(let message):
      return "服务器地址无效：\(message)"
    case .unauthorized:
      return "服务器鉴权失败（Bearer Token 无效或无权限）。"
    case .cryptoError(let message):
      return "端到端加解密失败：\(message)"
    case .serverError(let statusCode, let message):
      return "服务器返回错误 (\(statusCode))：\(message)"
    case .networkError(let message):
      return "网络请求失败：\(message)"
    }
  }
}

/// Configuration snapshot for connecting to a user-hosted E2EE cloud clipboard server.
public struct ClipboardSyncConfig: Equatable, Sendable {
  public var serverURL: String
  public var authToken: String
  public var secretKey: String
  public var deviceName: String
  public var trustSelfSignedTLS: Bool

  public init(
    serverURL: String,
    authToken: String,
    secretKey: String,
    deviceName: String = "iPhone",
    trustSelfSignedTLS: Bool = false
  ) {
    self.serverURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
    self.authToken = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
    self.secretKey = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedDevice = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.deviceName = trimmedDevice.isEmpty ? "iPhone" : trimmedDevice
    self.trustSelfSignedTLS = trustSelfSignedTLS
  }

  public init(settings: SmartInputSettings, fallbackDeviceName: String = "iPhone") {
    let trimmedDevice = settings.cloudClipboardDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
    let fallback = fallbackDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.init(
      serverURL: settings.cloudClipboardServerURL,
      authToken: settings.cloudClipboardAuthToken,
      secretKey: settings.cloudClipboardSecretKey,
      deviceName: trimmedDevice.isEmpty ? (fallback.isEmpty ? "iPhone" : fallback) : trimmedDevice,
      trustSelfSignedTLS: settings.cloudClipboardTrustSelfSignedTLS
    )
  }

  public var isConfigured: Bool {
    !serverURL.isEmpty && !authToken.isEmpty && !secretKey.isEmpty
  }
}

/// Result returned by `/api/v1/ping`.
public struct ClipboardSyncPingResult: Equatable, Sendable {
  public let latencyMs: Int
  public let itemCount: Int
  public let serverTime: Int64

  public init(latencyMs: Int, itemCount: Int, serverTime: Int64) {
    self.latencyMs = latencyMs
    self.itemCount = itemCount
    self.serverTime = serverTime
  }
}

/// Decrypted remote clipboard record pulled from `/api/v1/clipboard/latest`.
public struct DecryptedRemoteClipboardItem: Equatable, Sendable {
  public let id: Int64
  public let text: String
  public let deviceId: String
  public let deviceName: String
  public let contentHash: String
  public let createdAt: Date

  public init(
    id: Int64,
    text: String,
    deviceId: String,
    deviceName: String,
    contentHash: String,
    createdAt: Date
  ) {
    self.id = id
    self.text = text
    self.deviceId = deviceId
    self.deviceName = deviceName
    self.contentHash = contentHash
    self.createdAt = createdAt
  }
}

/// AES-256-GCM + HMAC-SHA256 E2EE cryptographic primitives for SmartInput cloud clipboard sync.
public enum ClipboardSyncCrypto {
  public static let aadString = "smartinput-clipboard-v1"
  private static let aadData = Data(aadString.utf8)
  private static let secretAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")

  private struct InnerClipboardPayload: Codable {
    let text: String
  }

  /// Derives the 32-byte symmetric key `SHA256(UTF8(secretKey))`.
  private static func symmetricKey(for secretKey: String) throws -> SymmetricKey {
    guard !secretKey.isEmpty else {
      throw ClipboardSyncError.cryptoError("加密密钥不能为空。")
    }
    let digest = SHA256.hash(data: Data(secretKey.utf8))
    return SymmetricKey(data: Data(digest))
  }

  /// Computes lowercase hex `HMAC-SHA256(key: SHA256(secretKey), data: UTF8(text))`.
  public static func contentHash(for text: String, secretKey: String) -> String {
    let digest = SHA256.hash(data: Data(secretKey.utf8))
    let key = SymmetricKey(data: Data(digest))
    let code = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)
    return code.map { String(format: "%02x", $0) }.joined()
  }

  /// Encrypts `{"text": text}` using AES-256-GCM with AAD `"smartinput-clipboard-v1"` and returns Base64(nonce || ciphertext || tag).
  public static func encrypt(text: String, secretKey: String, nonceData: Data? = nil) throws -> String {
    let key = try symmetricKey(for: secretKey)
    let innerData: Data
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.withoutEscapingSlashes]
      innerData = try encoder.encode(InnerClipboardPayload(text: text))
    } catch {
      throw ClipboardSyncError.cryptoError("编码明文失败：\(error.localizedDescription)")
    }

    do {
      let nonce: AES.GCM.Nonce
      if let nonceData {
        nonce = try AES.GCM.Nonce(data: nonceData)
      } else {
        nonce = AES.GCM.Nonce()
      }
      let sealed = try AES.GCM.seal(innerData, using: key, nonce: nonce, authenticating: aadData)
      guard let combined = sealed.combined else {
        throw ClipboardSyncError.cryptoError("生成 AES-GCM 密文载荷失败。")
      }
      return combined.base64EncodedString()
    } catch let error as ClipboardSyncError {
      throw error
    } catch {
      throw ClipboardSyncError.cryptoError(error.localizedDescription)
    }
  }

  /// Decrypts a Base64(nonce || ciphertext || tag) AES-256-GCM payload and returns the plaintext string.
  public static func decrypt(payloadBase64: String, secretKey: String) throws -> String {
    let key = try symmetricKey(for: secretKey)
    guard let combined = Data(base64Encoded: payloadBase64) else {
      throw ClipboardSyncError.cryptoError("密文不是有效的 Base64 数据。")
    }

    do {
      let sealedBox = try AES.GCM.SealedBox(combined: combined)
      let plaintext = try AES.GCM.open(sealedBox, using: key, authenticating: aadData)
      let decoded = try JSONDecoder().decode(InnerClipboardPayload.self, from: plaintext)
      return decoded.text
    } catch let error as ClipboardSyncError {
      throw error
    } catch {
      throw ClipboardSyncError.cryptoError(error.localizedDescription)
    }
  }

  /// Generates a random alphanumeric passphrase suitable for sharing across devices.
  public static func generateRandomSecret(length: Int = 24) -> String {
    let targetLength = max(8, length)
    var rng = SystemRandomNumberGenerator()
    var chars: [Character] = []
    chars.reserveCapacity(targetLength)
    for _ in 0..<targetLength {
      let idx = Int.random(in: 0..<secretAlphabet.count, using: &rng)
      chars.append(secretAlphabet[idx])
    }
    return String(chars)
  }
}

/// Stateful, thread-safe HTTP/HTTPS client for E2EE multi-device clipboard synchronization.
public final class ClipboardSyncClient: @unchecked Sendable {
  public static let shared = ClipboardSyncClient()

  private struct PersistedState: Codable {
    var deviceId: String
    var syncScope: String?
    var lastPulledId: Int64
    var lastPulledContentHash: String?
    var lastPushedContentHash: String?

    init(
      deviceId: String = UUID().uuidString.lowercased(),
      lastPulledId: Int64 = 0,
      lastPulledContentHash: String? = nil,
      lastPushedContentHash: String? = nil
    ) {
      self.deviceId = deviceId
      self.lastPulledId = lastPulledId
      self.lastPulledContentHash = lastPulledContentHash
      self.lastPushedContentHash = lastPushedContentHash
    }
  }

  private struct PingResponse: Decodable {
    let ok: Bool?
    let itemCount: Int?
    let count: Int?
    let serverTime: Int64?
    let timestamp: Int64?
  }

  private struct PushRequestBody: Encodable {
    let deviceId: String
    let deviceName: String
    let contentHash: String
    let payload: String
    let createdAt: Int64
  }

  private struct PushResponse: Decodable {
    let ok: Bool?
    let id: Int64?
  }

  private struct LatestResponse: Decodable {
    let ok: Bool?
    let hasNew: Bool?
    let item: RemoteItemDTO?
  }

  private struct RemoteItemDTO: Decodable {
    let id: Int64
    let deviceId: String?
    let deviceName: String?
    let contentHash: String?
    let payload: String
    let createdAt: Int64?
  }

  private struct ErrorResponse: Decodable {
    let error: String?
    let message: String?
  }

  private final class SelfSignedTLSDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let trustSelfSignedTLS: Bool

    init(trustSelfSignedTLS: Bool) {
      self.trustSelfSignedTLS = trustSelfSignedTLS
    }

    func urlSession(
      _ session: URLSession,
      didReceive challenge: URLAuthenticationChallenge,
      completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
      if trustSelfSignedTLS,
         challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
         let serverTrust = challenge.protectionSpace.serverTrust
      {
        completionHandler(.useCredential, URLCredential(trust: serverTrust))
        return
      }
      completionHandler(.performDefaultHandling, nil)
    }
  }

  private let lock = NSLock()
  private let stateFileURL: URL

  public init(
    stateFileURL: URL = AppGroupResolver.shared.smartInputDirectoryURL()
      .appendingPathComponent("clipboard_sync_state.json", isDirectory: false)
  ) {
    self.stateFileURL = stateFileURL
  }

  /// Returns a stable per-install device identifier shared via App Group state.
  public func deviceId() -> String {
    lock.lock()
    defer { lock.unlock() }
    var state = loadStateLocked()
    if state.deviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      state.deviceId = UUID().uuidString.lowercased()
      saveStateLocked(state)
    }
    return state.deviceId
  }

  /// Checks server reachability and Bearer token validity via `GET <base>/api/v1/ping`.
  public func ping(config: ClipboardSyncConfig) async throws -> ClipboardSyncPingResult {
    let baseURL = try validatedBaseURL(from: config.serverURL)
    guard !config.authToken.isEmpty else {
      throw ClipboardSyncError.invalidConfiguration("请填写 Bearer Auth Token。")
    }

    let endpoint = baseURL.appendingPathComponent("api/v1/ping")
    var request = URLRequest(url: endpoint)
    request.httpMethod = "GET"
    request.setValue("Bearer \(config.authToken)", forHTTPHeaderField: "Authorization")
    request.timeoutInterval = 10

    let startNs = DispatchTime.now().uptimeNanoseconds
    let data = try await performRequest(request, trustSelfSignedTLS: config.trustSelfSignedTLS)
    let elapsedMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))

    let decoded = (try? JSONDecoder().decode(PingResponse.self, from: data))
    let itemCount = decoded?.itemCount ?? decoded?.count ?? 0
    let serverTime = decoded?.serverTime ?? decoded?.timestamp ?? Int64(Date().timeIntervalSince1970)
    return ClipboardSyncPingResult(latencyMs: elapsedMs, itemCount: itemCount, serverTime: serverTime)
  }

  /// Encrypts and uploads `text` to `POST <base>/api/v1/clipboard`, returning the server item ID if pushed.
  @discardableResult
  public func push(
    text: String,
    config: ClipboardSyncConfig,
    skipIfEchoOrDuplicate: Bool = true
  ) async throws -> Int64? {
    try validateFullConfig(config)
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }

    let state = syncState(for: config)
    let hash = ClipboardSyncCrypto.contentHash(for: text, secretKey: config.secretKey)
    if skipIfEchoOrDuplicate, state.lastPushedContentHash == hash || state.lastPulledContentHash == hash {
      return nil
    }

    let payload = try ClipboardSyncCrypto.encrypt(text: text, secretKey: config.secretKey)
    let body = PushRequestBody(
      deviceId: state.deviceId,
      deviceName: config.deviceName,
      contentHash: hash,
      payload: payload,
      createdAt: Int64(Date().timeIntervalSince1970)
    )

    let baseURL = try validatedBaseURL(from: config.serverURL)
    let endpoint = baseURL.appendingPathComponent("api/v1/clipboard")
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer \(config.authToken)", forHTTPHeaderField: "Authorization")
    request.timeoutInterval = 10
    request.httpBody = try JSONEncoder().encode(body)

    let data = try await performRequest(request, trustSelfSignedTLS: config.trustSelfSignedTLS)
    let decoded = try? JSONDecoder().decode(PushResponse.self, from: data)

    recordPushSuccess(contentHash: hash, scope: state.scope)

    return decoded?.id
  }

  /// Polls `GET <base>/api/v1/clipboard/latest`, decrypts any new item, and advances the local sync cursor.
  public func pullLatest(
    config: ClipboardSyncConfig,
    ignoreCursor: Bool = false
  ) async throws -> DecryptedRemoteClipboardItem? {
    try validateFullConfig(config)
    let baseURL = try validatedBaseURL(from: config.serverURL)

    let currentState = syncState(for: config)

    let latestURL = baseURL.appendingPathComponent("api/v1/clipboard/latest")
    guard var components = URLComponents(url: latestURL, resolvingAgainstBaseURL: false) else {
      throw ClipboardSyncError.invalidServerURL(config.serverURL)
    }

    let sinceID = ignoreCursor ? 0 : currentState.lastPulledId
    var queryItems = [URLQueryItem(name: "since", value: String(sinceID))]
    if !ignoreCursor {
      queryItems.append(URLQueryItem(name: "excludeDevice", value: currentState.deviceId))
    }
    components.queryItems = queryItems

    guard let requestURL = components.url else {
      throw ClipboardSyncError.invalidServerURL(config.serverURL)
    }

    var request = URLRequest(url: requestURL)
    request.httpMethod = "GET"
    request.setValue("Bearer \(config.authToken)", forHTTPHeaderField: "Authorization")
    request.timeoutInterval = 10

    let data = try await performRequest(request, trustSelfSignedTLS: config.trustSelfSignedTLS)
    let decoded: LatestResponse
    do {
      decoded = try JSONDecoder().decode(LatestResponse.self, from: data)
    } catch {
      throw ClipboardSyncError.serverError(statusCode: 200, message: "响应 JSON 解析失败：\(error.localizedDescription)")
    }

    guard decoded.hasNew != false, let item = decoded.item else {
      return nil
    }

    let plaintext = try ClipboardSyncCrypto.decrypt(payloadBase64: item.payload, secretKey: config.secretKey)
    let computedHash = ClipboardSyncCrypto.contentHash(for: plaintext, secretKey: config.secretKey)
    if let remoteHash = item.contentHash?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
       !remoteHash.isEmpty,
       remoteHash != computedHash
    {
      throw ClipboardSyncError.cryptoError("内容校验失败（HMAC 不匹配）。")
    }

    let rawTimestamp = item.createdAt ?? Int64(Date().timeIntervalSince1970)
    let seconds = rawTimestamp > 10_000_000_000 ? TimeInterval(rawTimestamp) / 1000.0 : TimeInterval(rawTimestamp)
    let createdAt = Date(timeIntervalSince1970: seconds)

    guard recordPullSuccess(id: item.id, contentHash: computedHash, scope: currentState.scope) else { return nil }

    let remoteDeviceName = item.deviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
    return DecryptedRemoteClipboardItem(
      id: item.id,
      text: plaintext,
      deviceId: item.deviceId ?? "",
      deviceName: (remoteDeviceName?.isEmpty == false) ? remoteDeviceName! : "云端设备",
      contentHash: computedHash,
      createdAt: createdAt
    )
  }

  /// Returns `true` when `text` matches the last pushed or pulled item (prevents infinite echo loops).
  public func shouldSkipAutoPush(for text: String, secretKey: String) -> Bool {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !secretKey.isEmpty else {
      return true
    }
    let hash = ClipboardSyncCrypto.contentHash(for: text, secretKey: secretKey)
    return shouldSkipAutoPush(contentHash: hash)
  }

  /// Clears the stored sync cursor and echo hashes while preserving `deviceId`.
  public func resetSyncCursor() {
    lock.lock()
    var state = loadStateLocked()
    state.lastPulledId = 0
    state.lastPulledContentHash = nil
    state.lastPushedContentHash = nil
    saveStateLocked(state)
    lock.unlock()
  }

  // MARK: - Private Helpers

  /// Keep the installation ID, but never reuse a cursor or duplicate hashes
  /// across servers, accounts or encryption keys. Persist only the fingerprint.
  func syncState(for config: ClipboardSyncConfig) -> (
    deviceId: String, scope: String, lastPulledId: Int64,
    lastPulledContentHash: String?, lastPushedContentHash: String?
  ) {
    let scope = ClipboardSyncCrypto.contentHash(
      for: "clipboard-sync-v1\0" + config.serverURL + "\0" + config.authToken,
      secretKey: config.secretKey
    )
    lock.lock()
    defer { lock.unlock() }
    var state = loadStateLocked()
    if state.syncScope != scope || state.deviceId.isEmpty {
      state = PersistedState(deviceId: state.deviceId.isEmpty ? UUID().uuidString.lowercased() : state.deviceId)
      state.syncScope = scope
      saveStateLocked(state)
    }
    return (state.deviceId, scope, state.lastPulledId, state.lastPulledContentHash, state.lastPushedContentHash)
  }

  private func recordPushSuccess(contentHash: String, scope: String) {
    lock.lock()
    defer { lock.unlock() }
    var state = loadStateLocked()
    guard state.syncScope == scope else { return }
    state.lastPushedContentHash = contentHash
    saveStateLocked(state)
  }

  func recordPullSuccess(id: Int64, contentHash: String, scope: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    var state = loadStateLocked()
    guard state.syncScope == scope else { return false }
    if id >= state.lastPulledId {
      state.lastPulledId = id
      state.lastPulledContentHash = contentHash
      saveStateLocked(state)
    }
    return true
  }

  private func shouldSkipAutoPush(contentHash: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    let state = loadStateLocked()
    return state.lastPushedContentHash == contentHash || state.lastPulledContentHash == contentHash
  }

  private func validateFullConfig(_ config: ClipboardSyncConfig) throws {
    _ = try validatedBaseURL(from: config.serverURL)
    guard !config.authToken.isEmpty else {
      throw ClipboardSyncError.invalidConfiguration("请填写 Bearer Auth Token。")
    }
    guard !config.secretKey.isEmpty else {
      throw ClipboardSyncError.invalidConfiguration("请填写端到端加密密钥。")
    }
  }

  private func validatedBaseURL(from raw: String) throws -> URL {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    guard !trimmed.isEmpty else {
      throw ClipboardSyncError.invalidConfiguration("请填写服务器地址。")
    }
    guard let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          let host = url.host,
          !host.isEmpty else {
      throw ClipboardSyncError.invalidServerURL(trimmed)
    }
    return url
  }

  private func performRequest(_ request: URLRequest, trustSelfSignedTLS: Bool) async throws -> Data {
    let sessionConfig = URLSessionConfiguration.ephemeral
    sessionConfig.timeoutIntervalForRequest = 10
    sessionConfig.timeoutIntervalForResource = 15
    let delegate = SelfSignedTLSDelegate(trustSelfSignedTLS: trustSelfSignedTLS)
    let session = URLSession(configuration: sessionConfig, delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw ClipboardSyncError.networkError(error.localizedDescription)
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      throw ClipboardSyncError.networkError("无效的 HTTP 响应。")
    }

    if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
      throw ClipboardSyncError.unauthorized
    }

    guard (200...299).contains(httpResponse.statusCode) else {
      let decodedError = try? JSONDecoder().decode(ErrorResponse.self, from: data)
      let rawText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let message = decodedError?.error
        ?? decodedError?.message
        ?? ((rawText?.isEmpty == false) ? rawText! : HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode))
      throw ClipboardSyncError.serverError(statusCode: httpResponse.statusCode, message: message)
    }

    return data
  }

  private func loadStateLocked() -> PersistedState {
    if FileManager.default.fileExists(atPath: stateFileURL.path),
       let data = try? Data(contentsOf: stateFileURL),
       let decoded = try? JSONDecoder().decode(PersistedState.self, from: data)
    {
      return decoded
    }
    let fresh = PersistedState()
    saveStateLocked(fresh)
    return fresh
  }

  private func saveStateLocked(_ state: PersistedState) {
    let parent = stateFileURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: stateFileURL, options: .atomic)
    }
  }
}
