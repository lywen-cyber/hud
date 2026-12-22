import SwiftUI

struct ChatView: View {
    @Environment(\.dismiss) private var dismiss
    let openingText: String?

    @State private var messages: [ChatMessage] = []
    @State private var text = ""
    @State private var isSending = false
    @State private var didSendOpening = false
    @State private var error: String?

    init(openingText: String? = nil) {
        self.openingText = openingText
    }

    var body: some View {
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if messages.isEmpty && openingText == nil {
                            Text("直接聊：把想法聊透、拆开、起草，马上动手。")
                                .font(.subheadline)
                                .foregroundStyle(ExpeditionStyle.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(messages) { message in
                            HStack {
                                if message.role == .user { Spacer(minLength: 48) }
                                Text(message.content)
                                    .font(.body)
                                    .foregroundStyle(message.role == .user
                                                     ? ExpeditionStyle.background : ExpeditionStyle.ink)
                                    .padding(12)
                                    .background(message.role == .user
                                                ? ExpeditionStyle.mint : ExpeditionStyle.panel,
                                                in: RoundedRectangle(cornerRadius: 16))
                                if message.role == .assistant { Spacer(minLength: 48) }
                            }
                            .id(message.id)
                        }
                        if isSending {
                            ProgressView("AI 正在回复…")
                                .font(.footnote)
                                .foregroundStyle(ExpeditionStyle.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("waiting")
                        }
                    }
                    .padding(16)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation { reader.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .onChange(of: isSending) { _, sending in
                    if sending { withAnimation { reader.scrollTo("waiting", anchor: .bottom) } }
                }

                VStack(alignment: .leading, spacing: 8) {
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    HStack(spacing: 10) {
                        TextField("跟 AI 说一句…", text: $text)
                            .submitLabel(.send)
                            .onSubmit { send(text) }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(ExpeditionStyle.panel,
                                        in: RoundedRectangle(cornerRadius: 12))
                        Button("发送") { send(text) }
                            .font(.subheadline.bold())
                            .foregroundStyle(ExpeditionStyle.background)
                            .frame(minWidth: 56, minHeight: 44)
                            .background(ExpeditionStyle.mint, in: Capsule())
                            .disabled(isSending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(16)
                .background(ExpeditionStyle.background)
            }
            .background(ExpeditionStyle.background)
        }
        .navigationTitle("AI 对话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("关闭") { dismiss() } }
        .task {
            guard !didSendOpening, let openingText else { return }
            didSendOpening = true
            send(openingText)
        }
    }

    private func send(_ content: String) {
        let content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSending, !content.isEmpty else { return }
        messages.append(ChatMessage(role: .user, content: content))
        text = ""
        error = nil
        isSending = true
        let history = [ChatMessage(role: .system, content: OpenRouterClient.chatSystemPrompt)] + messages
        Task {
            do {
                let reply = try await OpenRouterClient.chat(messages: history)
                messages.append(ChatMessage(role: .assistant, content: reply))
            } catch {
                self.error = error.localizedDescription
            }
            isSending = false
        }
    }
}
