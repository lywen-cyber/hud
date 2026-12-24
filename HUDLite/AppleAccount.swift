import AuthenticationServices
import Foundation
import Security

/// Apple 登录的账号记录：用户标识 + Apple 给的身份令牌 +
/// 服务端换回来的短期凭证。只存 Keychain，不进 UserDefaults，
/// 不跟聊天记录、健康、日历混在一起。
///
/// 登录是可选的：没登录、或服务端还没接好，App 照常能用。
/// 聊天凭证（ChatWorkerClient.swift 里的共享钥匙）的接线是
/// 下一步，等服务端 POST /v1/auth/apple 接好再合。
struct AppleAccount: Codable, Equatable, Sendable {
    /// Apple 的用户标识（ASAuthorizationAppleIDCredential.user），
    /// 同一 Apple ID + 同一 team 下不变。
    var userID: String
    /// Apple 给的邮箱，可能是中转邮箱（…@privaterelay.appleid.com）。
    /// 只有首次登录时 Apple 才会给，之后再登录拿不到。
    var email: String?
    /// 首次登录时 Apple 给的名字（名 + 姓），之后再登录拿不到。
    var displayName: String?
    /// Apple 的身份令牌（JWT，有效期约 10 分钟），登录后立刻拿去
    /// 跟服务端换短期凭证，换完就没用了，下次登录会刷新。
    var identityToken: String?
    /// 服务端换回来的短期凭证，之后聊天、同步走这个。
    var sessionToken: String?
    /// sessionToken 的过期时间。
    var sessionExpiresAt: Date?

    var hasServerSession: Bool {
        guard let sessionToken, !sessionToken.isEmpty else { return false }
        guard let sessionExpiresAt else { return false }
        return sessionExpiresAt > Date()
    }

    var isRelayEmail: Bool {
        email?.hasSuffix("@privaterelay.appleid.com") ?? false
    }

    var displayLabel: String {
        if let displayName, !displayName.isEmpty { return displayName }
        if let email, !email.isEmpty { return email }
        return "已用 Apple 登录"
    }
}

/// Keychain 里的账号存取：整个 AppleAccount 编成一份 JSON，
/// 一个 generic-password 条目存着，登出时整条删掉。
enum AppleAccountStore {
    private static let service = "com.hudlite.app.apple-account"
    private static let account = "apple-account"

    static func load() -> AppleAccount? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AppleAccount.self, from: data)
    }

    @discardableResult
    static func save(_ value: AppleAccount) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess {
            return true
        }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// 服务端验证接口的契约（POST /v1/auth/apple，完整版见
/// APPLE-AUTH-CONTRACT-20261225.md）。App 只发 identityToken，
/// 不多发名字、邮箱以外的东西；邮箱和名字只在首次登录时由
/// Apple 给，本机显示用，不发给服务端。
struct AppleAuthRequest: Encodable {
    var identityToken: String
}

struct AppleAuthResponse: Decodable {
    var sessionToken: String
    /// ISO8601 时间戳，和 expiresIn 二选一，服务端给哪个都行。
    var expiresAt: String?
    /// 从现在起多少秒过期，和 expiresAt 二选一。
    var expiresIn: Int?

    var sessionExpiry: Date? {
        if let expiresAt,
           let date = ISO8601DateFormatter().date(from: expiresAt) {
            return date
        }
        if let expiresIn { return Date().addingTimeInterval(TimeInterval(expiresIn)) }
        return nil
    }
}

enum AppleAuthError: LocalizedError, Equatable {
    /// 服务端还没有 /v1/auth/apple（404）：登录本身没坏，只是
    /// 云端还没接好；Apple 登录照常成立，云端凭证以后再换。
    case serverNotReady
    case unauthorized
    case invalidResponse
    case network

    var errorDescription: String? {
        switch self {
        case .serverNotReady:
            return "登录服务还没接好，稍后再试。现在不登录也能正常用。"
        case .unauthorized:
            return "Apple 没认出这次登录，请重新登录一次。"
        case .invalidResponse:
            return "登录服务返回了看不懂的内容，请稍后再试。"
        case .network:
            return "网络有问题，没能连上登录服务，请检查网络后重试。"
        }
    }

    /// 按 HTTP 状态码归类，方便测试（不发请求就能验）。
    static func from(httpStatus: Int) -> AppleAuthError {
        switch httpStatus {
        case 404: return .serverNotReady
        case 401, 403: return .unauthorized
        default: return .invalidResponse
        }
    }
}

enum AppleAuthClient {
    static var endpointPath: String { "/v1/auth/apple" }

    /// 拿 identityToken 跟服务端换短期凭证。只发 identityToken。
    static func exchange(identityToken: String, workerAddress: String) async throws -> AppleAuthResponse {
        guard let base = URL(string: workerAddress),
              let url = URL(string: endpointPath, relativeTo: base) else {
            throw AppleAuthError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = try JSONEncoder().encode(AppleAuthRequest(identityToken: identityToken))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw AppleAuthError.network
        }
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppleAuthError.from(httpStatus: http.statusCode)
        }
        do {
            return try JSONDecoder().decode(AppleAuthResponse.self, from: data)
        } catch {
            throw AppleAuthError.invalidResponse
        }
    }
}

/// Apple 登录的状态机：只管登录本身（Apple 授权 + Keychain +
/// 跟服务端换凭证），不管聊天。登录是可选的，失败不挡 App。
@MainActor
final class AppleSignInManager: ObservableObject {
    @Published private(set) var account: AppleAccount?
    @Published private(set) var isSigningIn = false
    /// 最近一次要告诉用户的话（比如“登录服务还没接好”），空表示没事。
    @Published private(set) var notice = ""
    /// 服务端换凭证是否成功过：nil = 还没试过，false = 试过但没接好。
    @Published private(set) var serverSessionReady: Bool?

    init() {
        account = AppleAccountStore.load()
    }

    /// SignInWithAppleButton 回调的结果。
    func handle(result: Result<ASAuthorization, Error>) async {
        switch result {
        case .success(let authorization):
            await handle(authorization: authorization)
        case .failure(let error):
            handle(error: error)
        }
    }

    func handle(authorization: ASAuthorization) async {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            notice = "这次登录返回的内容不对，请再试一次。"
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }
        // 换了 Apple ID 登录就当新账号：旧的名字、邮箱、云端凭证不留。
        let merged: AppleAccount
        if let existing = account, existing.userID == credential.user {
            merged = existing
        } else {
            merged = AppleAccount(userID: credential.user)
        }
        var updated = merged
        // 名字和邮箱只有首次登录时 Apple 才给，之后是 nil：
        // 有新的就更新，没有就留着上次存的。
        if let email = credential.email, !email.isEmpty { updated.email = email }
        if let name = credential.fullName {
            let formatted = PersonNameComponentsFormatter().string(from: name)
            if !formatted.isEmpty { updated.displayName = formatted }
        }
        if let tokenData = credential.identityToken,
           let token = String(data: tokenData, encoding: .utf8),
           !token.isEmpty {
            updated.identityToken = token
        }
        account = updated
        AppleAccountStore.save(updated)
        notice = ""
        await exchangeSession(for: updated)
    }

    func handle(error: Error) {
        if let authError = error as? ASAuthorizationError, authError.code == .canceled {
            // 用户自己点了取消，不算错，什么都不说。
            return
        }
        notice = "登录没完成，请再试一次。"
    }

    /// App 打开时核对一次：用户如果在系统设置里撤了授权，
    /// 本机账号就清掉，避免顶着一个失效的登录态。
    func checkCredentialState() async {
        guard let account else { return }
        let state = await withCheckedContinuation { continuation in
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: account.userID) { state, _ in
                continuation.resume(returning: state)
            }
        }
        switch state {
        case .revoked, .transferred:
            signOut()
            notice = "Apple 登录已在别处撤销，请重新登录。"
        case .notFound:
            signOut()
        case .authorized:
            break
        @unknown default:
            break
        }
    }

    func signOut() {
        AppleAccountStore.delete()
        account = nil
        serverSessionReady = nil
        notice = ""
    }

    /// 拿刚拿到的 identityToken 跟服务端换短期凭证。
    /// 换不到也不影响 Apple 登录本身：账号留着，只告诉用户
    /// 云端还没接好，等服务端接好后重新登录一次就能换。
    private func exchangeSession(for account: AppleAccount) async {
        guard let identityToken = account.identityToken, !identityToken.isEmpty else {
            serverSessionReady = false
            notice = "这次没拿到 Apple 的身份令牌，请重新登录一次。"
            return
        }
        let address = ChatWorkerConfig.address
        guard !address.isEmpty else {
            serverSessionReady = false
            notice = AppleAuthError.serverNotReady.localizedDescription
            return
        }
        do {
            let response = try await AppleAuthClient.exchange(
                identityToken: identityToken, workerAddress: address)
            var updated = account
            updated.sessionToken = response.sessionToken
            updated.sessionExpiresAt = response.sessionExpiry
            self.account = updated
            AppleAccountStore.save(updated)
            serverSessionReady = true
            notice = ""
        } catch let error as AppleAuthError {
            serverSessionReady = false
            notice = error.localizedDescription
        } catch {
            serverSessionReady = false
            notice = AppleAuthError.network.localizedDescription
        }
    }
}
