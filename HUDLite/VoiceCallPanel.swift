import SwiftUI

struct VoiceCallPanel: View {
    @ObservedObject var controller: VoiceCallController
    let history: [ChatMessage]
    let mission: ChatMissionContext?
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("实时语音")
                    .font(.headline)
                    .foregroundStyle(ExpeditionStyle.ink)
                Spacer()
                Button("关闭") {
                    controller.stop()
                    onClose()
                }
                .font(.subheadline)
            }

            Text("默认 AssemblyAI：边说边转写，再走 Worker 对话，最后播报。OpenRouter Realtime 是备选通道，可自己切换。")
                .font(.caption)
                .foregroundStyle(ExpeditionStyle.muted)

            Picker("语音通道", selection: Binding(
                get: { controller.channel },
                set: { controller.selectChannel($0) }
            )) {
                ForEach(VoiceChannelId.allCases) { channel in
                    Text(channel.title).tag(channel)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isInCall)
            .accessibilityIdentifier("voice-channel-picker")

            Text(controller.channel.subtitle)
                .font(.caption2)
                .foregroundStyle(ExpeditionStyle.muted)

            VStack(alignment: .leading, spacing: 6) {
                Text(statusText)
                    .font(.subheadline.bold())
                    .foregroundStyle(ExpeditionStyle.ink)
                    .accessibilityIdentifier("voice-status")
                if !controller.liveTranscript.isEmpty {
                    Text("你：\(controller.liveTranscript)")
                        .font(.footnote)
                        .foregroundStyle(ExpeditionStyle.muted)
                }
                if !controller.lastReply.isEmpty {
                    Text("AI：\(controller.lastReply)")
                        .font(.footnote)
                        .foregroundStyle(ExpeditionStyle.ink)
                }
                if !controller.sessionReadyNote.isEmpty {
                    Text(controller.sessionReadyNote)
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("voice-session-ready")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(ExpeditionStyle.panel, in: RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 10) {
                Button {
                    Task { await controller.probeSessionOnly() }
                } label: {
                    Text("测试会话")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(isInCall)
                .accessibilityIdentifier("voice-probe-session")

                if isInCall {
                    Button {
                        controller.stop()
                        if case .failed = controller.phase { controller.phase = .idle }
                    } label: {
                        Text("挂断")
                            .font(.subheadline.bold())
                            .foregroundStyle(ExpeditionStyle.background)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.red.opacity(0.85), in: Capsule())
                    }
                    .accessibilityIdentifier("voice-hangup")
                } else {
                    Button {
                        controller.start(history: history, mission: mission)
                    } label: {
                        Text(controller.channel == .openrouter ? "尝试接通" : "开始通话")
                            .font(.subheadline.bold())
                            .foregroundStyle(ExpeditionStyle.background)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(ExpeditionStyle.mint, in: Capsule())
                    }
                    .accessibilityIdentifier("voice-start-call")
                }
            }
        }
        .padding(16)
        .background(ExpeditionStyle.background)
    }

    private var isInCall: Bool {
        switch controller.phase {
        case .connecting, .listening, .thinking, .speaking: return true
        default: return false
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .failed(let message): return message
        default: return controller.phase.label
        }
    }
}
