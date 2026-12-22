import SwiftUI
import Security

enum OpenRouterKey {
    private static let service = "com.hudlite.app.openrouter"
    /// Written to the Keychain on delete instead of removing the item.
    /// Without it, deleting the stored key would fall through to the
    /// prefilled default below and AI organizing would silently keep
    /// working while the settings page claimed it was off.
    private static let tombstone = "\u{0}deleted"

    /// Prefilled builds supply the compiled-in default key here.
    /// MERGE POINT: keep the tombstone check in read() ABOVE this
    /// fallback, or deleting the key in settings stops working.
    private static var embeddedDefaultKey: String { OpenRouterDefault.key }

    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "api-key",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            let stored = String(decoding: data, as: UTF8.self)
            // Tombstone first: an explicit delete beats any default.
            return stored == tombstone ? "" : stored
        }
        return embeddedDefaultKey
    }

    static func save(_ key: String) -> Bool {
        // Saving empty means delete: write the tombstone so read()
        // returns "" even when a prefilled default exists. Saving a
        // real key overwrites the tombstone.
        let value = key.isEmpty ? tombstone : key
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "api-key"]
        let update = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

struct RouterDraft: Decodable {
    var title: String
    var next: String
    var acceptance: String
    var assumption: String
}

struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable {
        case system, user, assistant
    }

    let id: UUID
    let role: Role
    let content: String

    private enum CodingKeys: String, CodingKey { case role, content }

    init(id: UUID = UUID(), role: Role, content: String) {
        self.id = id
        self.role = role
        self.content = content
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        role = try values.decode(Role.self, forKey: .role)
        content = try values.decode(String.self, forKey: .content)
    }
}

enum RouterError: LocalizedError {
    case key, failed, chatFailed
    var errorDescription: String? {
        switch self {
        case .key: return "请先在 OpenRouter 设置中保存 API Key。"
        case .failed: return "AI 暂时无法整理，请检查密钥、余额或网络。"
        case .chatFailed: return "AI 暂时没有回复，请检查密钥、余额或网络。"
        }
    }
}

enum OpenRouterClient {
    static let model = "openai/gpt-4o-mini"
    static let chatSystemPrompt = "你是用户的贴身搭档，陪他把想法聊透、立刻动手。回复要短，只给能直接动手的东西：下一步、草稿、判断或选项。不要先把事情整理成任务表格，不要反问一堆问题。不知道的直说，别编造。"

    static func chat(messages: [ChatMessage]) async throws -> String {
        let key = OpenRouterKey.read()
        guard !key.isEmpty else { throw RouterError.key }
        let body: [String: Any] = [
            "model": model, "store": false, "max_output_tokens": 1000,
            "instructions": messages.first(where: { $0.role == .system })?.content ?? chatSystemPrompt,
            "input": messages.filter { $0.role != .system }.map {
                ["role": $0.role.rawValue, "content": $0.content]
            }
        ]
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/responses")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  data.count < 65536,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["status"] as? String == "completed",
                  let output = json["output"] as? [[String: Any]] else { throw RouterError.chatFailed }
            let text = output.filter { $0["type"] as? String == "message" }
                .flatMap { $0["content"] as? [[String: Any]] ?? [] }
                .filter { $0["type"] as? String == "output_text" }
                .compactMap { $0["text"] as? String }.joined()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.count <= 8000 else { throw RouterError.chatFailed }
            return text
        } catch {
            throw RouterError.chatFailed
        }
    }

    static func organize(_ text: String) async throws -> RouterDraft {
        let key = OpenRouterKey.read()
        guard !key.isEmpty else { throw RouterError.key }
        let properties: [String: Any] = [
            "title": ["type": "string"], "next": ["type": "string"],
            "acceptance": ["type": "string"], "assumption": ["type": "string"]
        ]
        let schema: [String: Any] = ["type": "object", "properties": properties,
            "required": ["title", "next", "acceptance", "assumption"], "additionalProperties": false]
        let body: [String: Any] = [
            "model": model, "store": false, "max_output_tokens": 700,
            "instructions": "将用户的一句话整理成简洁任务。title 是目标，next 是最小下一步，acceptance 是可检查的完成条件，assumption 是需要核实的关键前提。未知内容留空字符串，不编造事实。只输出指定 JSON。",
            "input": text,
            "text": ["format": ["type": "json_schema", "name": "mission_draft",
                                "strict": true, "schema": schema]]
        ]
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/responses")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count < 65536,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["status"] as? String == "completed",
              let output = json["output"] as? [[String: Any]] else { throw RouterError.failed }
        let text = output.filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }
            .filter { $0["type"] as? String == "output_text" }
            .compactMap { $0["text"] as? String }.joined()
        guard let draft = try? JSONDecoder().decode(RouterDraft.self, from: Data(text.utf8)),
              !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.title.count <= 500, draft.next.count <= 2000,
              draft.acceptance.count <= 2000, draft.assumption.count <= 2000 else { throw RouterError.failed }
        return draft
    }
}

struct OpenRouterSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var configured = false
    @State private var confirmDelete = false
    @State private var message = ""

    var body: some View {
        Form {
            Section("OpenRouter · GPT-4o mini") {
                // Configured state only; the stored key is never shown
                // back, and deleting it is an explicit action below
                // (saving an empty field no longer deletes anything).
                Label(configured ? "已配置密钥" : "未配置密钥",
                      systemImage: configured ? "checkmark.circle.fill" : "key.slash")
                    .foregroundStyle(configured ? .green : .secondary)
                SecureField(configured ? "输入新密钥以更换" : "OpenRouter API Key",
                            text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("当前先走直连：手机直接调用 OpenRouter（openai/gpt-4o-mini）整理任务草稿。密钥保存在本机钥匙串；整理时会将任务文字发送至 OpenRouter，调用可能计费。")
                    .font(.footnote)
                Text("若使用预填密钥，它随 App 分发、可从安装包提取；在此删除只停用本机使用，彻底停用需在 OpenRouter 后台吊销该密钥。")
                    .font(.footnote)
                Button(configured ? "更换密钥" : "保存密钥") {
                    if OpenRouterKey.save(key.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        configured = true
                        key = ""
                        message = "已保存。"
                    } else { message = "保存失败，请重试。" }
                }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if configured {
                    Button("删除密钥", role: .destructive) { confirmDelete = true }
                }
            }
            if !message.isEmpty { Text(message).font(.footnote) }
        }
        .navigationTitle("AI 设置")
        .toolbar { Button("完成") { dismiss() } }
        .confirmationDialog("删除 OpenRouter 密钥？", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("删除密钥", role: .destructive) {
                if OpenRouterKey.save("") {
                    configured = false
                    key = ""
                    message = "已删除。AI 整理将不可用，直到重新保存密钥。"
                } else { message = "删除失败，请重试。" }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后本机 AI 整理将不可用（含预填密钥），直到重新保存密钥。不影响 OpenRouter 账户；预填密钥可从安装包提取，彻底停用需在 OpenRouter 后台吊销。")
        }
        .onAppear { configured = !OpenRouterKey.read().isEmpty }
    }
}
