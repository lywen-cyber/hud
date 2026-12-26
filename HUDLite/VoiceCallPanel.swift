import SwiftUI

/// Inline voice call, embedded in the chat stream: a card with the
/// full transcript in small type, no sheet. The control bar sits
/// where the input row normally is.
struct VoiceCallCard: View {
    @ObservedObject var controller: VoiceCallController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "phone.fill")
                    .font(.caption.bold())
                    .foregroundStyle(ExpeditionStyle.mint)
                Text("语音")
                    .font(.subheadline.bold())
                    .foregroundStyle(ExpeditionStyle.ink)
                Spacer()
                if let startedAt = controller.startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(elapsedText(since: startedAt, now: context.date))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(ExpeditionStyle.muted)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            if controller.turns.isEmpty && controller.liveTranscript.isEmpty {
                Text("直接说话就行，转写会记在这里。")
                    .font(.caption)
                    .foregroundStyle(ExpeditionStyle.muted)
            }
            ForEach(controller.turns) { turn in
                HStack(alignment: .top, spacing: 6) {
                    transcriptLine(role: turn.role, text: turn.content)
                    if turn.role == .assistant {
                        Button { controller.speakOnce(turn.content) } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.caption)
                                .foregroundStyle(ExpeditionStyle.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("朗读这条回复")
                        .accessibilityIdentifier("voice-read-turn")
                    }
                }
            }
            if !controller.liveTranscript.isEmpty,
               !controller.turns.contains(where: { turn in turn.content == controller.liveTranscript }) {
                transcriptLine(role: .user, text: controller.liveTranscript)
                    .opacity(0.6)
            }
            if case .failed(let message) = controller.phase {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ExpeditionStyle.panel, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("voice-call-card")
            .accessibilityElement(children: .contain)
    }

    private func transcriptLine(role: ChatMessage.Role, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(role == .user ? "你" : "AI")
                .font(.caption2.bold())
                .foregroundStyle(role == .user ? ExpeditionStyle.mintText : ExpeditionStyle.muted)
                .frame(width: 18, alignment: .leading)
            MarkdownText(text: text, font: .caption)
                .foregroundStyle(ExpeditionStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct VoiceControlBar: View {
    @ObservedObject var controller: VoiceCallController
    var onHangUp: () -> Void
    var onRetry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 4) {
            // The bar is always on screen; the card is not. Status and
            // errors live here so a failed call is never silent.
            if case .failed(let message) = controller.phase {
                HStack(spacing: 8) {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("voice-error")
                    Spacer()
                    if let onRetry {
                        Button("重试", action: onRetry)
                            .font(.subheadline.bold())
                            .foregroundStyle(ExpeditionStyle.mintTextBright)
                            .accessibilityIdentifier("voice-retry")
                    }
                }
                .padding(.horizontal, 16)
            } else {
                Text(controller.phase.label)
                    .font(.caption)
                    .foregroundStyle(ExpeditionStyle.muted)
                    .accessibilityIdentifier("voice-control-status")
            }
            HStack(spacing: 16) {
                Spacer()
                if let startedAt = controller.startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(elapsedText(since: startedAt, now: context.date))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(ExpeditionStyle.ink)
                    }
                }
                waveform
                Spacer()
                Button {
                    controller.toggleBroadcast()
                } label: {
                    Image(systemName: controller.broadcastEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.body.bold())
                        .foregroundStyle(controller.broadcastEnabled ? ExpeditionStyle.mintTextBright : ExpeditionStyle.muted)
                        .frame(width: 44, height: 44)
                        .background(ExpeditionStyle.panel, in: Circle())
                }
                .accessibilityIdentifier("voice-broadcast-toggle")
                .accessibilityLabel("语音播报")
                .accessibilityValue(controller.broadcastEnabled ? "开" : "关")
                Button {
                    controller.stop()
                    onHangUp()
                } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.body.bold())
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 44)
                        .background(Color.red.opacity(0.9), in: Capsule())
                }
                .accessibilityIdentifier("voice-hangup")
                .accessibilityLabel("挂断")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(ExpeditionStyle.background)
    }

    private var waveform: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(controller.phase == .listening || controller.phase == .speaking
                          ? ExpeditionStyle.mint : ExpeditionStyle.muted.opacity(0.4))
                    .frame(width: 3, height: [10, 18, 24, 18, 10][index])
            }
        }
        .accessibilityHidden(true)
    }
}

func elapsedText(since start: Date, now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(start)))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

func durationText(seconds: Int) -> String {
    String(format: "%d:%02d", seconds / 60, seconds % 60)
}
