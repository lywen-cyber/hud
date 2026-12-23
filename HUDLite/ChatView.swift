import SwiftUI

struct ChatView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hudTabBarClearance) private var tabBarClearance
    @EnvironmentObject private var store: HUDStore
    let openingText: String?
    var showsCloseButton = true
    var persistHistory = false

    @State private var messages: [ChatMessage] = []
    @State private var text = ""
    @State private var isSending = false
    @State private var didSendOpening = false
    @State private var error: String?
    @State private var showSettings = false
    @State private var showVoice = false
    @StateObject private var voice = VoiceCallController()

    init(openingText: String? = nil, showsCloseButton: Bool = true, persistHistory: Bool = false) {
        self.openingText = openingText
        self.showsCloseButton = showsCloseButton
        self.persistHistory = persistHistory
    }

    var body: some View {
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                if !ChatWorkerConfig.isConfigured {
                    Button { showSettings = true } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(ExpeditionStyle.gold)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("还没有 Worker 地址或访问令牌")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(ExpeditionStyle.ink)
                                Text("点这里保存 Cloudflare Worker 的 HTTPS 地址和 HUD_ACCESS_TOKEN。没有这两项时无法对话。")
                                    .font(.caption)
                                    .foregroundStyle(ExpeditionStyle.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .expeditionPanel()
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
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
                                    .textSelection(.enabled)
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
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        scrollToBottom(reader, id: last.id)
                    }
                }
                .onChange(of: isSending) { _, sending in
                    if sending { scrollToBottom(reader, id: "waiting") }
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
                        Button {
                            showVoice = true
                        } label: {
                            Image(systemName: "phone.fill")
                                .font(.body.bold())
                                .foregroundStyle(ExpeditionStyle.background)
                                .frame(width: 44, height: 44)
                                .background(ExpeditionStyle.mint, in: Circle())
                        }
                        .accessibilityIdentifier("voice-open-button")
                        .accessibilityLabel("实时语音")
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
            .padding(.bottom, showsCloseButton ? 0 : tabBarClearance)
        }
        .navigationTitle("AI 对话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("连接") { showSettings = true }
            }
            if showsCloseButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { ChatWorkerSettings() }
        }
        .sheet(isPresented: $showVoice, onDismiss: { voice.stop() }) {
            NavigationStack {
                VoiceCallPanel(
                    controller: voice,
                    history: messages,
                    mission: ChatMissionContext(mission: store.current),
                    onClose: { showVoice = false }
                )
                .navigationTitle("实时语音")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear {
            if persistHistory, messages.isEmpty {
                messages = ChatHistoryStore.load()
            }
        }
        .onChange(of: messages) { _, newValue in
            if persistHistory { ChatHistoryStore.save(newValue) }
        }
        .task {
            guard !didSendOpening, let openingText else { return }
            didSendOpening = true
            send(openingText)
        }
    }

    private func scrollToBottom(_ reader: ScrollViewProxy, id: some Hashable) {
        DispatchQueue.main.async {
            reader.scrollTo(id, anchor: .bottom)
        }
    }

    private func send(_ content: String) {
        let content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSending, !content.isEmpty else { return }
        guard ChatWorkerConfig.isConfigured else {
            error = ChatWorkerError.missingConfig.localizedDescription
            showSettings = true
            return
        }
        messages.append(ChatMessage(role: .user, content: content))
        text = ""
        error = nil
        isSending = true
        let history = messages
        let mission = ChatMissionContext(mission: store.current)
        Task {
            do {
                let reply = try await OpenRouterClient.chat(messages: history, mission: mission)
                messages.append(ChatMessage(role: .assistant, content: reply))
            } catch {
                self.error = error.localizedDescription
            }
            isSending = false
        }
    }
}
