import Foundation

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
    /// Set for a finished voice call: content holds the full
    /// transcript, this holds its length in seconds.
    var voiceCallSeconds: Int?

    private enum CodingKeys: String, CodingKey { case role, content, voiceCallSeconds }

    init(id: UUID = UUID(), role: Role, content: String, voiceCallSeconds: Int? = nil) {
        self.id = id
        self.role = role
        self.content = content
        self.voiceCallSeconds = voiceCallSeconds
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        role = try values.decode(Role.self, forKey: .role)
        content = try values.decode(String.self, forKey: .content)
        voiceCallSeconds = try values.decodeIfPresent(Int.self, forKey: .voiceCallSeconds)
    }
}

enum OpenRouterClient {
    static func chat(messages: [ChatMessage], context: AssistantContext?) async throws -> AssistantReply {
        let turns = messages.compactMap { message -> ChatTurn? in
            switch message.role {
            case .user: return ChatTurn(id: message.id, role: .user, content: message.content)
            case .assistant: return ChatTurn(id: message.id, role: .assistant, content: message.content)
            case .system: return nil
            }
        }
        return try await ChatWorkerClient.stored().chat(messages: turns, context: context)
    }

    static func organize(_ text: String) async throws -> RouterDraft {
        try await ChatWorkerClient.stored().organize(text)
    }
}
