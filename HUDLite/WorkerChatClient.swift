import Foundation

struct RouterDraft: Decodable {
    var title: String
    var next: String
    var acceptance: String
    var assumption: String
    var steps: [StepProposal]?
}

struct StepProposal: Codable, Equatable, Sendable {
    var title: String
    var detail: String?
    var tool: StepTool?
    var needsConfirmation: Bool?

    func makeStep() -> MissionStep? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var step = MissionStep()
        step.title = String(clean.prefix(200))
        step.detail = String((detail ?? "").prefix(1_000))
        step.tool = tool ?? .none
        step.needsConfirmation = needsConfirmation ?? false
        return step
    }
}

struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable {
        case system, user, assistant
    }

    let id: UUID
    let role: Role
    let content: String
    /// Set for a finished voice call: this holds its length in seconds.
    var voiceCallSeconds: Int?
    /// Groups the turns of one voice call so the display can still
    /// render a single bubble. Nil for text messages and for calls
    /// recorded before this field existed (those keep their merged
    /// transcript in one message).
    var voiceCallID: UUID?

    private enum CodingKeys: String, CodingKey { case role, content, voiceCallSeconds, voiceCallID }

    init(id: UUID = UUID(), role: Role, content: String, voiceCallSeconds: Int? = nil,
         voiceCallID: UUID? = nil) {
        self.id = id
        self.role = role
        self.content = content
        self.voiceCallSeconds = voiceCallSeconds
        self.voiceCallID = voiceCallID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        role = try values.decode(Role.self, forKey: .role)
        content = try values.decode(String.self, forKey: .content)
        voiceCallSeconds = try values.decodeIfPresent(Int.self, forKey: .voiceCallSeconds)
        voiceCallID = try values.decodeIfPresent(UUID.self, forKey: .voiceCallID)
    }

    /// Splits a finished voice call's turns into one message per turn,
    /// sharing one call id. Model history must see separate turns, not
    /// one merged assistant message: the model would otherwise read
    /// the user's spoken words as its own last reply.
    static func fromVoiceCall(turns: [ChatMessage], seconds: Int) -> [ChatMessage] {
        let callID = UUID()
        return turns.map {
            ChatMessage(id: $0.id, role: $0.role, content: $0.content,
                        voiceCallSeconds: seconds, voiceCallID: callID)
        }
    }
}

/// Thin wrapper over ChatWorkerClient: trims history to the wire caps
/// and converts display messages to wire turns. It never talks to
/// OpenRouter directly — the old name lied about that, so it is now
/// WorkerChatClient.
enum WorkerChatClient {
    /// Worker caps: at most 40 messages, 4000 chars each. Display
    /// history (chat.json) keeps everything; only the wire copy is
    /// trimmed to the most recent turns, newest last.
    static func wireHistory(_ messages: [ChatMessage]) -> [ChatMessage] {
        messages.suffix(40).map { message in
            message.content.count <= 4000 ? message
                : ChatMessage(id: message.id, role: message.role,
                              content: String(message.content.suffix(4000)),
                              voiceCallSeconds: message.voiceCallSeconds,
                              voiceCallID: message.voiceCallID)
        }
    }

    static func chat(messages: [ChatMessage], context: AssistantContext?, webSearch: Bool = true) async throws -> AssistantReply {
        try await ChatWorkerClient.stored().chat(messages: wireTurns(messages), context: context, webSearch: webSearch)
    }

    /// Streaming chat: same request as chat(), but the reply arrives
    /// in fragments — `onDelta` is called with each fragment as it
    /// lands, so the UI can grow the bubble while the model is still
    /// writing. The returned reply is the final full text.
    static func chatStream(messages: [ChatMessage], context: AssistantContext?, webSearch: Bool = true,
                           onDelta: @escaping @MainActor (String) -> Void) async throws -> AssistantReply {
        try await ChatWorkerClient.stored().chatStream(messages: wireTurns(messages), context: context,
                                                      webSearch: webSearch, onDelta: onDelta)
    }

    private static func wireTurns(_ messages: [ChatMessage]) -> [ChatTurn] {
        wireHistory(messages).compactMap { message -> ChatTurn? in
            switch message.role {
            case .user: return ChatTurn(id: message.id, role: .user, content: message.content)
            case .assistant: return ChatTurn(id: message.id, role: .assistant, content: message.content)
            case .system: return nil
            }
        }
    }

    static func organize(_ text: String) async throws -> RouterDraft {
        try await ChatWorkerClient.stored().organize(text)
    }
}
