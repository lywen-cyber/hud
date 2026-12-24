import Foundation
import Security
import SwiftUI

enum ChatWorkerCredential {
    private static let service = "com.hudlite.app.hud-worker"

    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "token",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            let value = String(decoding: data, as: UTF8.self)
            if !value.isEmpty { return value }
        }
        return ChatWorkerDefault.token
    }

    static func save(_ value: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "token"]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

enum ChatWorkerConfig {
    static let addressKey = "hud.worker.address"

    static var address: String {
        let stored = UserDefaults.standard.string(forKey: addressKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? ChatWorkerDefault.address : stored
    }

    static var isConfigured: Bool {
        !address.isEmpty && !ChatWorkerCredential.read().isEmpty
    }

    static func save(address: String, token: String) throws {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try ChatWorkerClient(address: address, token: trimmedToken)
        guard ChatWorkerCredential.save(trimmedToken) else { throw ChatWorkerError.credential }
        UserDefaults.standard.set(address.trimmingCharacters(in: .whitespacesAndNewlines),
                                  forKey: addressKey)
    }
}

enum ChatWorkerError: LocalizedError {
    case missingConfig, configuration, credential, unauthorized, failed, organize

    var errorDescription: String? {
        switch self {
        case .missingConfig:
            return "请先在消息页保存 Worker 地址和访问令牌。聊天和任务整理都走这个 Worker，不再使用手机里的 OpenRouter 密钥。"
        case .configuration:
            return "请填写有效的 HTTPS Worker 地址和访问令牌。"
        case .credential:
            return "无法将访问令牌保存到钥匙串。"
        case .unauthorized:
            return "Worker 拒绝了访问令牌，请检查地址和令牌是否与部署时一致。"
        case .failed:
            return "AI 暂时无法回复，请检查 Worker 是否已部署、网络是否可用。"
        case .organize:
            return "AI 暂时无法整理，请检查 Worker 连接、余额或网络。"
        }
    }
}

struct ChatTurn: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var role: Role
    var content: String

    enum Role: String, Codable, Sendable {
        case user, assistant
    }
}

struct ChatMissionContext: Encodable, Sendable {
    var title: String
    var next: String
    var acceptance: String
    var assumption: String
    var obstacle: String
    var status: String

    init?(mission: Mission?) {
        guard let mission, mission.finishedAt == nil else { return nil }
        title = mission.title
        next = mission.next
        acceptance = mission.acceptance
        assumption = mission.assumption
        obstacle = mission.obstacle
        status = mission.status.rawValue
        if [title, next, acceptance, assumption, obstacle]
            .allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return nil
        }
    }
}

/// The phone validates every proposed action before presenting it. The
/// Worker returns a `{reply, actions}` envelope; actions are proposals
/// only — the user confirms before anything executes, so the model gets
/// no write access.
struct AssistantAction: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case createMission, setNext, recordState, recordIdea, readSignals, setReminder
        case rememberFact, rememberLesson, rememberRule
    }
    var id = UUID()
    var kind: Kind
    var text: String
    var title: String?
    var date: Date?

    private enum CodingKeys: String, CodingKey { case kind, text, title, date }

    init(kind: Kind, text: String, title: String? = nil, date: Date? = nil) {
        self.kind = kind; self.text = text; self.title = title; self.date = date
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        text = try c.decode(String.self, forKey: .text)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        if let iso = try? c.decode(String.self, forKey: .date) {
            date = ISO8601DateFormatter().date(from: iso)
        } else {
            date = try c.decodeIfPresent(Date.self, forKey: .date)
        }
    }

    var isValid: Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .readSignals { return true }
        if kind == .createMission {
            return !(title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (title?.count ?? 0) <= 120 && clean.count <= 500
        }
        if clean.isEmpty || clean.count > 500 { return false }
        if kind == .setReminder { return date != nil && date! > Date() }
        return (title?.count ?? 0) <= 120
    }
}

struct ChatWorkerClient {
    let base: URL
    let token: String

    init(address: String, token: String) throws {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty,
              let components = URLComponents(string: trimmedAddress),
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
        base = url
        self.token = trimmedToken
    }

    static func stored() throws -> ChatWorkerClient {
        let address = ChatWorkerConfig.address
        let token = ChatWorkerCredential.read()
        guard !address.isEmpty, !token.isEmpty else { throw ChatWorkerError.missingConfig }
        return try ChatWorkerClient(address: address, token: token)
    }

    func testConnection() async throws {
        let (data, status) = try await send(method: "GET", path: ["v1", "health"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        struct Health: Decodable { let ok: Bool }
        guard (200..<300).contains(status),
              (try? JSONDecoder().decode(Health.self, from: data))?.ok == true
        else { throw ChatWorkerError.failed }
    }

    func chat(messages: [ChatTurn], context: AssistantContext?) async throws -> AssistantReply {
        struct Body: Encodable {
            let messages: [Payload]
            let mission: ChatMissionContext?
            let context: AssistantContext?
            struct Payload: Encodable {
                let role: String
                let content: String
            }
        }
        struct Reply: Decodable {
            let reply: String
            let actions: [ProposedAction]?
        }
        let body = Body(
            messages: messages.map { .init(role: $0.role.rawValue, content: $0.content) },
            mission: context?.mission,
            context: context
        )
        let (data, status) = try await send(method: "POST", path: ["v1", "chat"],
                                            body: try JSONEncoder().encode(body))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 65_536,
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        let reply = decoded.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { throw ChatWorkerError.failed }
        return AssistantReply(reply: reply, actions: decoded.actions ?? [])
    }

    /// Signals written by masa to the Worker (GET /v1/signals).
    /// The app only reads; expired signals are filtered server-side.
    func fetchSignals() async throws -> [RemoteSignal] {
        struct Reply: Decodable { let signals: [RemoteSignal] }
        let (data, status) = try await send(method: "GET", path: ["v1", "signals"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 262_144,
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.signals
    }

    func fetchMemory() async throws -> [MemoryEntry] {
        struct Reply: Decodable { let entries: [MemoryEntry] }
        let (data, status) = try await send(method: "GET", path: ["v1", "memory"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 1_048_576,
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.entries
    }

    /// Appends one confirmed memory entry; returns the stored entry.
    func appendMemory(content: String, kind: String = "fact") async throws -> MemoryEntry {
        struct Body: Encodable {
            let kind: String
            let content: String
            let source: String
            let confirmed: Bool
        }
        struct Reply: Decodable { let entry: MemoryEntry }
        let body = Body(kind: kind, content: content, source: "chat", confirmed: true)
        let (data, status) = try await send(method: "POST", path: ["v1", "memory"],
                                            body: try JSONEncoder().encode(body))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status),
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.entry
    }

    func fetchBrief(context: AssistantContext) async throws -> String {
        struct Body: Encodable { let context: AssistantContext }
        struct Reply: Decodable { let brief: String }
        let (data, status) = try await send(method: "POST", path: ["v1", "brief"],
                                            body: try JSONEncoder().encode(Body(context: context)))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status),
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.brief.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func organize(_ text: String) async throws -> RouterDraft {
        struct Body: Encodable { let text: String }
        let (data, status) = try await send(method: "POST", path: ["v1", "organize"],
                                            body: try JSONEncoder().encode(Body(text: text)))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 65_536,
              let draft = try? JSONDecoder().decode(RouterDraft.self, from: data),
              !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.title.count <= 500, draft.next.count <= 2000,
              draft.acceptance.count <= 2000, draft.assumption.count <= 2000 else {
            throw ChatWorkerError.organize
        }
        return draft
    }

    func send(method: String, path: [String], body: Data? = nil) async throws -> (Data, Int) {
        var url = base
        for component in path { url.appendPathComponent(component) }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatWorkerError.failed }
        return (data, http.statusCode)
    }
}

enum ChatHistoryStore {
    static var fileURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appending(path: "HUDLite/chat.json")
    }

    static func load() -> [ChatMessage] {
        guard let data = try? Data(contentsOf: fileURL),
              let turns = try? JSONDecoder().decode([ChatMessage].self, from: data) else { return [] }
        return turns.filter { $0.role != .system }
    }

    /// Returns false when the history could not be written, so the
    /// chat can surface the failure instead of staying silent (P2-5).
    /// A failed write never blocks sending the next message.
    @discardableResult
    static func save(_ turns: [ChatMessage]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(turns.filter { $0.role != .system }).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

struct ChatWorkerSettings: View {
    /// Pushed from MuseView (not a sheet root): round back button in
    /// the leading slot, 完成 as a trailing capsule.
    var showBackButton = false
    @Environment(\.dismiss) private var dismiss
    @State private var address = ChatWorkerConfig.address
    @State private var token = ""
    @State private var configured = ChatWorkerConfig.isConfigured
    @State private var message = ""
    @State private var busy = false
    @State private var confirmDelete = false

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("HUD AI Worker")
                Label(configured ? "已保存 Worker 连接" : "尚未保存 Worker 连接",
                      systemImage: configured ? "checkmark.circle.fill" : "link.badge.plus")
                    .foregroundStyle(configured ? ExpeditionStyle.mintText : .secondary)
                ExpeditionField("Worker 地址",
                                description: "聊天和任务整理都发到你自己的 Cloudflare Worker。手机只保存 Worker 地址和访问令牌；OpenRouter 密钥只放在 Worker secret 里，不要填到 App。") {
                    TextField("HTTPS Worker 地址", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .expeditionInput()
                }
                ExpeditionField("访问令牌",
                                description: "访问令牌对应 Worker 的 HUD_ACCESS_TOKEN，不是 OpenRouter 密钥。令牌保存在本机钥匙串。") {
                    SecureField(configured ? "输入新令牌以更换" : "Worker 访问令牌", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .expeditionInput()
                }
                Button("测试连接") { Task { await testConnection() } }
                    .expeditionPrimaryButton()
                    .disabled(busy)
                Button("保存连接") { save() }
                    .expeditionPrimaryButton()
                    .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if configured {
                    Button("删除连接", role: .destructive) { confirmDelete = true }
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                }
            }
            if !message.isEmpty {
                Text(message).font(.footnote).foregroundStyle(ExpeditionStyle.muted)
            }
        }
        .navigationTitle("AI 连接")
        .navigationBarTitleDisplayMode(.inline)
        .topBarBackButton(showBackButton, dismiss: dismiss)
        .toolbar {
            if showBackButton {
                ToolbarItem(placement: .topBarTrailing) {
                    TopBarCapsuleButton(title: "完成") { dismiss() }
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    TopBarCircleButton(systemName: "xmark", label: "完成") { dismiss() }
                }
            }
        }
        .confirmationDialog("删除 Worker 连接？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除连接", role: .destructive) {
                if ChatWorkerCredential.save("") {
                    UserDefaults.standard.removeObject(forKey: ChatWorkerConfig.addressKey)
                    configured = false
                    address = ""
                    token = ""
                    message = "已删除。聊天和任务整理将不可用，直到重新保存 Worker 连接。"
                } else {
                    message = "删除失败，请重试。"
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会清除本机保存的 Worker 地址和访问令牌，不会改动 Cloudflare 上的 Worker。")
        }
        .onAppear {
            address = ChatWorkerConfig.address
            configured = ChatWorkerConfig.isConfigured
        }
    }

    private func save() {
        do {
            try ChatWorkerConfig.save(address: address, token: token)
            configured = true
            token = ""
            message = "已保存。"
        } catch {
            message = error.localizedDescription
        }
    }

    @MainActor private func testConnection() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let draftToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
            let client = try ChatWorkerClient(
                address: address,
                token: draftToken.isEmpty ? ChatWorkerCredential.read() : draftToken
            )
            try await client.testConnection()
            message = "连接正常，地址可达且令牌被接受。记得点保存连接。"
        } catch {
            message = error.localizedDescription
        }
    }
}
