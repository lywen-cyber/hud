import Foundation
import SwiftUI

enum VoiceChannelId: String, CaseIterable, Identifiable, Sendable {
    case assemblyai
    case openrouter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .assemblyai: return "AssemblyAI"
        case .openrouter: return "OpenRouter Realtime"
        }
    }

    var subtitle: String {
        switch self {
        case .assemblyai: return "语音识别 → Worker 对话 → 语音播报"
        case .openrouter: return "端到端实时语音（备选）"
        }
    }
}

enum VoiceChannelPreference {
    static let key = "hud.voice.channel"

    static var selected: VoiceChannelId {
        get {
            let raw = UserDefaults.standard.string(forKey: key) ?? ""
            return VoiceChannelId(rawValue: raw) ?? .assemblyai
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

/// Whether voice-call replies are spoken aloud. Default off: the
/// reply shows as text in the transcript, and the user taps the
/// speaker (in the call bar, or on one AI turn) to hear it.
enum VoiceBroadcastPreference {
    static let key = "hud.voice.broadcast"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

struct VoiceChannelInfo: Decodable, Sendable {
    let id: String
    let label: String
    let available: Bool
    let mode: String
    let `default`: Bool?
}

struct VoiceChannelsResponse: Decodable, Sendable {
    let channels: [VoiceChannelInfo]
}

struct VoiceEndpointInfo: Decodable, Sendable {
    let product: String?
    let token: String
    let expires_in_seconds: Int?
    let websocket_url: String
    let sample_rate: Int?
    let encoding: String?
    let voice_id: String?
}

struct VoiceChatInfo: Decodable, Sendable {
    let path: String
    let method: String?
}

struct AssemblyAIVoiceSession: Decodable, Sendable {
    let channel: String
    let mode: String?
    let expires_in_seconds: Int?
    let chat: VoiceChatInfo
    let stt: VoiceEndpointInfo
    let tts: VoiceEndpointInfo
}

struct VoiceSessionFailure: Decodable, Sendable {
    let error: String
    let channel: String?
    let message: String?
    let credits_remaining: Double?
    let probe_status: Int?
    let probe_body: String?
}

enum VoiceSessionError: LocalizedError {
    case insufficientCredits(String)
    case unavailable(String)
    case microphoneDenied
    case failed
    /// A TTS wait (Begin / flush / playback) ran past its deadline.
    case timeout

    var errorDescription: String? {
        switch self {
        case .insufficientCredits(let message): return message
        case .unavailable(let message): return message
        case .microphoneDenied:
            return "需要麦克风权限才能语音通话。请到系统设置里打开 Ou 的麦克风权限。"
        case .failed: return "语音通道暂时不可用，请稍后重试。"
        case .timeout: return "语音播报等太久没回应，请再试一次。"
        }
    }
}
