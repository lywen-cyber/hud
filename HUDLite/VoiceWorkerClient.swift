import Foundation

// MARK: - Voice

extension ChatWorkerClient {
    func voiceChannels() async throws -> [VoiceChannelInfo] {
        let (data, status) = try await send(method: "GET", path: ["v1", "voice", "channels"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status),
              let decoded = try? JSONDecoder().decode(VoiceChannelsResponse.self, from: data)
        else { throw ChatWorkerError.failed }
        return decoded.channels
    }

    func createAssemblyAIVoiceSession() async throws -> AssemblyAIVoiceSession {
        struct Body: Encodable { let channel: String }
        let (data, status) = try await send(
            method: "POST",
            path: ["v1", "voice", "session"],
            body: try JSONEncoder().encode(Body(channel: "assemblyai"))
        )
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        if let failure = try? JSONDecoder().decode(VoiceSessionFailure.self, from: data),
           !(200..<300).contains(status) {
            let message = failure.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (message?.isEmpty == false) ? message! : "AssemblyAI 语音通道暂时不可用。"
            throw VoiceSessionError.unavailable(text)
        }
        guard (200..<300).contains(status),
              let session = try? JSONDecoder().decode(AssemblyAIVoiceSession.self, from: data),
              !session.stt.token.isEmpty, !session.tts.token.isEmpty
        else { throw VoiceSessionError.failed }
        return session
    }

    func probeOpenRouterVoiceSession() async throws -> Never {
        struct Body: Encodable { let channel: String }
        let (data, status) = try await send(
            method: "POST",
            path: ["v1", "voice", "session"],
            body: try JSONEncoder().encode(Body(channel: "openrouter"))
        )
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        let failure = try? JSONDecoder().decode(VoiceSessionFailure.self, from: data)
        let message = failure?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (message?.isEmpty == false)
            ? message!
            : "OpenRouter Realtime 暂时不可用。"
        if status == 402 {
            throw VoiceSessionError.insufficientCredits(text)
        }
        throw VoiceSessionError.unavailable(text)
    }
}
