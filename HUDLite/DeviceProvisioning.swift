import Foundation
import Security

/// The device identity used for auto-provisioning: a UUID generated
/// once per phone, kept in the Keychain next to the Worker token.
/// It is an identifier, not a secret — it is sent to the Worker in
/// the clear when registering — but it must be stable, so the same
/// phone re-registers as the same device and rotates its token
/// instead of minting a new one on every launch.
enum DeviceIdentity {
    private static let service = "com.hudlite.app.hud-worker"
    private static let account = "device-id"

    static func id() -> String {
        if let stored = read(), isUUID(stored) { return stored }
        let fresh = UUID().uuidString
        save(fresh)
        return fresh
    }

    static func isUUID(_ value: String) -> Bool {
        UUID(uuidString: value) != nil
    }

    private static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    private static func save(_ value: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    /// Tests only: clears the stored device id so each test starts clean.
    static func resetForTests() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

/// Auto-provisioning: a fresh install obtains its own Worker token
/// instead of asking the user to type one in.
///
/// Flow: if a token is already in the Keychain, do nothing. Otherwise
/// generate (or reuse) the device id, POST it to /v1/auth/device with
/// no credential — a fresh install has none yet — and store the
/// returned token with ChatWorkerCredential. The Worker never sees
/// the static token here; the device token is a separate per-device
/// credential that authorize() accepts from KV.
///
/// One in-flight provisioning at most: concurrent callers share a
/// single memoized Task, so two triggers (app launch + the settings
/// page) can never mint two tokens for the same device. A failed
/// attempt clears the memo so the next call retries; a success is
/// remembered for the life of the process. Failures are silent by
/// design — the chat keeps showing the manual-entry prompt, exactly
/// as before, and the next launch or settings visit retries.
enum DeviceProvisioning {
    private static let stateLock = NSLock()
    /// A class box so the memoized task has an identity: Task itself
    /// is a struct, so identity comparison cannot apply to two of them.
    private final class Memo {
        let task: Task<Bool, Never>
        init(_ task: Task<Bool, Never>) { self.task = task }
    }
    private static var _memo: Memo?

    static func ensureProvisioned() async -> Bool {
        let memo: Memo = stateLock.withLock {
            if let existing = _memo { return existing }
            let created = Memo(Task.detached { await provisionOnce() })
            _memo = created
            return created
        }
        let ok = await memo.task.value
        if !ok {
            stateLock.withLock { if _memo === memo { _memo = nil } }
        }
        return ok
    }

    private static func provisionOnce() async -> Bool {
        if !ChatWorkerCredential.read().isEmpty { return true }
        let deviceId = DeviceIdentity.id()
        do {
            let token = try await register(deviceId: deviceId)
            guard ChatWorkerCredential.save(token) else { return false }
            ChatWorkerConfig.setAutoProvisioned(true)
            return true
        } catch {
            return false
        }
    }

    /// POST /v1/auth/device with no Authorization header. The address
    /// is validated the same way ChatWorkerClient validates it
    /// (HTTPS, no user/password/query/fragment, no ".." in path).
    private static func register(deviceId: String) async throws -> String {
        let address = ChatWorkerConfig.address
        guard let components = URLComponents(string: address),
              let url = components.url, let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              !components.path.contains("..") else { throw ChatWorkerError.configuration }
        var permitted = components.scheme == "https"
        #if DEBUG
        if components.scheme == "http" && ["localhost", "127.0.0.1"].contains(host) {
            permitted = true
        }
        #endif
        guard permitted else { throw ChatWorkerError.configuration }
        var endpoint = url
        endpoint.appendPathComponent("v1")
        endpoint.appendPathComponent("auth")
        endpoint.appendPathComponent("device")
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["deviceId": deviceId])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { throw ChatWorkerError.failed }
        struct Reply: Decodable { let token: String }
        guard let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        let token = decoded.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw ChatWorkerError.failed }
        return token
    }

    /// Tests only: clears the memoized task so each test starts clean.
    static func resetForTests() {
        stateLock.withLock { _memo = nil }
    }
}
