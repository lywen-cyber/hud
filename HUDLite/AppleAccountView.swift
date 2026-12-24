import AuthenticationServices
import SwiftUI

/// AI 与同步页顶上的账号卡：显示登录状态、登录/退出。
/// 登录是可选的，不登录也能正常用，卡片里写清楚。
struct AccountCard: View {
    @StateObject private var manager = AppleSignInManager()

    var body: some View {
        ExpeditionFormCard {
            ExpeditionFormCardTitle("账号")
            if let account = manager.account {
                signedIn(account)
            } else {
                signedOut
            }
            if !manager.notice.isEmpty {
                Text(manager.notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("登录提示：\(manager.notice)")
            }
        }
        .task { await manager.checkCredentialState() }
    }

    private func signedIn(_ account: AppleAccount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.displayLabel)
                    Text(account.isRelayEmail
                         ? "Apple 中转邮箱（真实邮箱没发给我们）"
                         : (account.email ?? "Apple 登录"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Label("已登录", systemImage: "checkmark")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if manager.serverSessionReady == false {
                Text("云端登录还没接好：你的账号只存在这台手机上，换手机数据不会跟着走。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("退出登录", role: .destructive) { manager.signOut() }
        }
    }

    private var signedOut: some View {
        VStack(alignment: .leading, spacing: 8) {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName, .email]
            } onCompletion: { result in
                Task { await manager.handle(result: result) }
            }
            .signInWithAppleButtonStyle(.whiteOutline)
            .frame(height: 44)
            .accessibilityLabel("使用 Apple 账号登录")
            .disabled(manager.isSigningIn)
            ExpeditionFormCardDescription("可选：登录后云端能分清是你，换手机数据也不丢。不登录也能正常用。")
        }
    }
}
