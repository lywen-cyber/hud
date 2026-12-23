import SwiftUI

struct ChatView: View {
    private enum ReplyAction: String, CaseIterable {
        case create = "建任务", signals = "查信号", edit = "改主线", note = "记一条"

        var icon: String {
            switch self {
            case .create: "plus.circle"
            case .signals: "waveform.path"
            case .edit: "pencil.line"
            case .note: "note.text.badge.plus"
            }
        }
    }

    private struct ActionCard {
        let title: String
        let lines: [String]
        let icon: String
    }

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
    @State private var pendingEditID: UUID?
    @State private var actionStatus: [UUID: String] = [:]
    @State private var actionCards: [UUID: ActionCard] = [:]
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
                            VStack(alignment: .leading, spacing: 8) {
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
                                if message.role == .assistant {
                                    actionBar(for: message)
                                    if let status = actionStatus[message.id] {
                                        ProgressView(status)
                                            .font(.footnote)
                                            .accessibilityIdentifier("chat-action-status")
                                    }
                                    if let card = actionCards[message.id] {
                                        resultCard(card)
                                    }
                                }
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
        .confirmationDialog("确认修改主线？", isPresented: Binding(
            get: { pendingEditID != nil },
            set: { if !$0 { pendingEditID = nil } }),
            titleVisibility: .visible) {
            Button("确认修改") {
                if let id = pendingEditID,
                   let message = messages.first(where: { $0.id == id }) {
                    run(.edit, for: message)
                }
                pendingEditID = nil
            }
            Button("取消", role: .cancel) { pendingEditID = nil }
        } message: {
            Text("将这条 AI 回复写入当前主线的「下一步」，覆盖原内容。")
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

    private func actionBar(for message: ChatMessage) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ReplyAction.allCases, id: \.self) { action in
                    Button {
                        if action == .edit, store.current != nil {
                            pendingEditID = message.id
                        } else {
                            run(action, for: message)
                        }
                    } label: {
                        Label(action.rawValue, systemImage: action.icon)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(ExpeditionStyle.panel, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(actionStatus[message.id] != nil)
                }
            }
        }
        .accessibilityIdentifier("chat-reply-actions")
    }

    private func resultCard(_ card: ActionCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(card.title, systemImage: card.icon)
                .font(.subheadline.bold())
                .foregroundStyle(ExpeditionStyle.mint)
            ForEach(Array(card.lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote).foregroundStyle(ExpeditionStyle.ink)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .expeditionPanel()
        .accessibilityIdentifier("chat-action-result")
    }

    private func run(_ action: ReplyAction, for message: ChatMessage) {
        guard actionStatus[message.id] == nil else { return }
        actionStatus[message.id] = "正在做：\(action.rawValue)…"
        actionCards[message.id] = nil
        Task { @MainActor in
            await Task.yield()
            actionCards[message.id] = perform(action, with: message.content)
            actionStatus[message.id] = nil
        }
    }

    private func perform(_ action: ReplyAction, with reply: String) -> ActionCard {
        let content = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .create:
            let parts = content.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            let title = String((parts.first ?? "任务").prefix(80))
            let next = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let mission = Mission(title: title, next: next)
            guard store.save(mission, select: true) else {
                return ActionCard(title: "建任务失败", lines: ["本机记录未能保存，请稍后重试。"], icon: "exclamationmark.triangle")
            }
            return ActionCard(title: "已建主线任务", lines: [title], icon: "checkmark.circle")
        case .signals:
            let current = Array(store.data.feed.prefix(3))
            let pending = store.alerts(on: Date()).filter { !store.data.readIDs.contains($0.id) }
            let unread = store.data.feed.filter(\.unread)
            var lines = ["当前信号 \(store.data.feed.count) 条 · 待处理 \(pending.count + unread.count) 条"]
            lines += current.map { "\($0.source.rawValue)：\($0.title)" }
            lines += unread.map { "待处理：\($0.source.rawValue) · \($0.title)" }
            lines += pending.map { "待处理：\($0.title) · \($0.detail)" }
            if current.isEmpty && pending.isEmpty { lines.append("目前没有信号。") }
            return ActionCard(title: "信号概览", lines: lines, icon: "waveform.path")
        case .edit:
            guard var mission = store.current else {
                return ActionCard(title: "无法修改主线", lines: ["请先建立一条主线任务。"], icon: "exclamationmark.triangle")
            }
            mission.next = content
            guard store.save(mission, select: true) else {
                return ActionCard(title: "修改失败", lines: ["本机记录未能保存，请稍后重试。"], icon: "exclamationmark.triangle")
            }
            return ActionCard(title: "已更新主线下一步", lines: [mission.title, String(content.prefix(160))], icon: "checkmark.circle")
        case .note:
            let idea = Idea(text: content)
            guard store.update({ $0.ideas.insert(idea, at: 0) }) else {
                return ActionCard(title: "记录失败", lines: ["本机记录未能保存，请稍后重试。"], icon: "exclamationmark.triangle")
            }
            return ActionCard(title: "已记一条灵感", lines: [String(content.prefix(160))], icon: "checkmark.circle")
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
