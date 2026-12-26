import AuthenticationServices
import Foundation
import Security

/// Apple 登录的账号记录：用户标识 + 名字/邮箱（本机显示用）。
/// 只存 Keychain，不进 UserDefaults，不跟聊天记录、健康、日历
/// 混在一起。
///
/// 登录是本机账号：只用来区分这台手机上的账号，不产生后端
/// 访问权限，不做云端同步。以前这里有一条跟服务端换短期凭证
/// （sessionToken）的路径，但那把凭证没有任何接口认，App 也
/// 从不在请求里发它，是死的——已经收掉，不留着装样子。
/// 聊天凭证仍是 ChatWorkerClient.swift 里的共享钥匙，不动它。
/// 登录是可选的：没登录，App 照常能用。
struct AppleAccount: Codable, Equatable, Sendable {
    /// Apple 的用户标识（ASAuthorizationAppleIDCredential.user），
    /// 同一 Apple ID + 同一 team 下不变。
    var userID: String
    /// Apple 给的邮箱，可能是中转邮箱（…@privaterelay.appleid.com）。
    /// 只有首次登录时 Apple 才会给，之后再登录拿不到。
    var email: String?
    /// 首次登录时 Apple 给的名字（名 + 姓），之后再登录拿不到。
    var displayName: String?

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

/// Apple 登录的状态机：只管登录本身（Apple 授权 + Keychain），
/// 不管聊天。登录是可选的，失败不挡 App。
@MainActor
final class AppleSignInManager: ObservableObject {
    @Published private(set) var account: AppleAccount?
    @Published private(set) var isSigningIn = false
    /// 最近一次要告诉用户的话，空表示没事。
    @Published private(set) var notice = ""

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
        // 换了 Apple ID 登录就当新账号：旧的名字、邮箱不留。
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
        account = updated
        AppleAccountStore.save(updated)
        notice = ""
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
        notice = ""
    }
}
