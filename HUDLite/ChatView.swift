import SwiftUI

struct ChatView: View {
    private struct ActionCard {
        let title: String
        let lines: [String]
        let icon: String
        var undo: (() -> Void)? = nil
    }

    @Environment(\.hudTabBarClearance) private var tabBarClearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: HUDStore
    /// Per-mission session: nil = main chat (chat.json). A mission
    /// chat keeps its own history in HUDData.missionChats and its
    /// context is scoped to that mission.
    var missionID: UUID?

    private var mission: Mission? {
        missionID.flatMap { id in store.data.missions.first { $0.id == id } }
    }

    @State private var messages: [ChatMessage] = []
    @State private var text = ""
    @State private var isSending = false
    @State private var sendTask: Task<Void, Never>?
    @State private var isNearBottom = true
    /// Floating jump-to-latest button: true only while the list
    /// is scrolled more than one screen above the newest
    /// message (see the GeometryReader tracking on the list).
    @State private var showJumpToLatest = false
    /// Viewport height of the message list, tracked so the
    /// jump-to-latest button knows what "one screen" is.
    @State private var chatViewportHeight: CGFloat = 0
    /// The ScrollView's proxy, captured so `send()` (which has no access
    /// to the ScrollViewReader closure) can force a scroll to the newest
    /// message. Without it the sent bubble can sit below the fold while
    /// `isNearBottom` is false and the follow logic never fires.
    @State private var scrollProxy: ScrollViewProxy?
    /// Counts sends; the send watchdog only acts while its generation
    /// still matches, so a stale watchdog can never cancel a later send.
    @State private var sendGeneration = 0
    /// Last time a stream delta arrived (view-level so send() can read
    /// it). Reset on every send; updated by onDelta.
    @State private var lastDeltaAt = Date()
    /// A send tapped while a previous stream is still settling: the text
    /// is kept here and sent once the old stream is cancelled and its
    /// tail has run, so a tap in the gap is never silently dropped.
    @State private var pendingSendText: String?
    @State private var historySaveTask: Task<Void, Never>?
    /// The assistant bubble currently growing from stream deltas, if
    /// any. While set, the typing indicator hides — the growing bubble
    /// itself shows progress — and the list follows it near the bottom.
    @State private var streamingReplyID: UUID?
    /// Web search toggle (lives in Settings, not on the chat page):
    /// defaults to on; read here so text chat sends the current value.
    @AppStorage("chat.webSearchEnabled") private var webSearchEnabled = true
    @State private var error: String?
    /// A failed chat-history write (P2-5): the chat still works, but
    /// the history may not survive a relaunch until a save lands.
    @State private var historySaveFailed = false
    /// A failed chat-history load (corrupt file): writes are locked
    /// until the user exports the original and resets after backup.
    @State private var historyCorrupted = false
    @State private var showSettings = false
    @State private var voiceActive = false
    @State private var showMemory = false
    /// 首次发消息前的同意（隐私三件套）：没同意过就先弹处理方
    /// 清单，点了同意再发；攒着的那条消息等 sheet 关掉再发。
    @State private var showPrivacyConsent = false
    @State private var pendingConsentText: String?
    @State private var confirmClear = false
    @State private var pendingAction: AssistantAction?
    @State private var pendingMessageID: UUID?
    @State private var reminderDate = Date().addingTimeInterval(3600)
    @State private var proposed: [UUID: [AssistantAction]] = [:]
    @State private var actionStatus: [UUID: String] = [:]
    @State private var actionCards: [UUID: ActionCard] = [:]
    @StateObject private var memories = MemoryStore.shared
    /// Provisioning status: drives the tiny "configuring…" strip.
    /// Observed (not a static read) so the strip disappears the
    /// moment a token lands, without waiting for a page re-render.
    @StateObject private var provisioning = DeviceProvisioningStatus.shared
    /// Mirrors ChatWorkerConfig.isConfigured, but as observable state:
    /// the static read never notifies SwiftUI, so the strip would not
    /// appear/disappear when the token changes elsewhere (settings
    /// save/delete). Refreshed on appear, on settings dismiss, and
    /// whenever provisioning state changes.
    @State private var configured = ChatWorkerConfig.isConfigured
    @State private var pendingActions: [ProposedAction] = []
    /// The idea this chat was opened from, if any. The next mission
    /// created in this chat links back to it (see P1-9); cleared once
    /// a mission has been created from this opening.
    @State private var openingIdeaID: UUID?
    @State private var actionNote: String?
    @StateObject private var voice = VoiceCallController()

    /// Consecutive turns of one voice call render as a single bubble;
    /// every other message is its own group.
    private struct MessageGroup: Identifiable {
        var id: UUID
        var messages: [ChatMessage]
        var isVoiceCall: Bool { messages.first?.voiceCallSeconds != nil }
        var voiceSeconds: Int? { messages.first?.voiceCallSeconds }
        /// New calls store one message per turn; older calls keep the
        /// whole transcript in a single message.
        var isSplitCall: Bool { messages.first?.voiceCallID != nil }
        /// Messages that get an action bar: every assistant message,
        /// except a split voice call gets one bar for the whole call,
        /// keyed by its last assistant turn.
        var actionMessages: [ChatMessage] {
            let assistants = messages.filter { $0.role == .assistant }
            if isSplitCall { return assistants.last.map { [$0] } ?? [] }
            return assistants
        }
    }

    private var messageGroups: [MessageGroup] {
        var groups: [MessageGroup] = []
        for message in messages {
            if let callID = message.voiceCallID,
               let last = groups.last,
               last.messages.first?.voiceCallID == callID {
                groups[groups.count - 1].messages.append(message)
            } else {
                groups.append(MessageGroup(id: message.id, messages: [message]))
            }
        }
        return groups
    }

    /// Tiny provisioning status strip: one line, no warning styling,
    /// no icon. Shows only while a token is being obtained
    /// ("正在配置…") or when the last attempt failed (tap to open
    /// settings). Hidden once configured — the @Published state
    /// change re-renders this view the moment provisioning lands,
    /// so the strip goes away by itself.
    private var provisioningStrip: some View {
        Group {
            if provisioning.lastFailed {
                Button { showSettings = true } label: {
                    Text("自动配置失败，点这里去设置")
                        .font(.caption)
                        .foregroundStyle(ExpeditionStyle.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("provisioning-failed")
            } else {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在配置…")
                        .font(.caption)
                        .foregroundStyle(ExpeditionStyle.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .accessibilityIdentifier("provisioning-strip")
                .task {
                    _ = await DeviceProvisioning.ensureProvisioned()
                }
            }
        }
    }

    var body: some View {
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                if !configured {
                    provisioningStrip
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if messages.isEmpty {
                            Text("直接聊：把想法聊透、拆开、起草，马上动手。")
                                .font(.subheadline)
                                .foregroundStyle(ExpeditionStyle.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(messageGroups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                if group.isVoiceCall, let seconds = group.voiceSeconds {
                                    voiceCallBubble(group, seconds: seconds)
                                } else {
                                    ForEach(group.messages) { message in
                                        HStack {
                                            if message.role == .user { Spacer(minLength: 48) }
                                            MarkdownText(text: message.content, font: .body)
                                                .foregroundStyle(message.role == .user
                                                                 ? ExpeditionStyle.onMint : ExpeditionStyle.ink)
                                                .padding(12)
                                                .background(message.role == .user
                                                            ? ExpeditionStyle.mintFill : ExpeditionStyle.panel,
                                                            in: RoundedRectangle(cornerRadius: 16))
                                                .textSelection(.enabled)
                                            if message.role == .assistant { Spacer(minLength: 48) }
                                        }
                                        .transition(message.role == .user
                                            ? AnyTransition.move(edge: .bottom).combined(with: .opacity)
                                            : .identity)
                                        // Stable handle for UI tests: the
                                        // row's label aggregates the bubble
                                        // text, so a test can watch one
                                        // reply grow as stream deltas land
                                        // without index-based lookups
                                        // going stale mid-stream.
                                        .accessibilityIdentifier(message.role == .assistant
                                            ? "chat-assistant-message" : "chat-user-message")
                                    }
                                }
                                // A split voice call gets one action bar
                                // for the whole call (as before); text
                                // messages keep one per message.
                                ForEach(group.actionMessages) { message in
                                    if let actions = proposed[message.id] {
                                        ForEach(actions) { action in
                                            Button { present(action, for: message.id) } label: {
                                                suggestionLabel(action)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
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
                            .id(group.id)
                        }
                        if voiceActive {
                            VoiceCallCard(controller: voice)
                                .id("voice-card")
                        }
                        if isSending && streamingReplyID == nil {
                            TypingIndicatorView()
                                .id("waiting")
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("chat-bottom")
                            .onAppear { isNearBottom = true }
                            .onDisappear { isNearBottom = false }
                    }
                    .padding(16)
                    .background(
                        GeometryReader { content in
                            Color.clear
                                .onChange(of: content.frame(in: .named("chatScroll"))) { _, frame in
                                    // Distance from the viewport bottom to
                                    // the content bottom: frame.minY is
                                    // -contentOffset.y, frame.height is the
                                    // full content height.
                                    let distance = frame.height + frame.minY - chatViewportHeight
                                    let show = chatViewportHeight > 0 && distance > chatViewportHeight
                                    if show != showJumpToLatest {
                                        withAnimation(.easeInOut(duration: 0.2)) { showJumpToLatest = show }
                                    }
                                }
                        }
                    )
                }
                .onAppear { scrollProxy = reader }
                .scrollDismissesKeyboard(.interactively)
                .coordinateSpace(name: "chatScroll")
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { chatViewportHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { _, h in chatViewportHeight = h }
                    }
                )
                .overlay(alignment: .bottom) {
                    // Floating jump-to-latest: a small terracotta circle
                    // with a light down-arrow, centred at the bottom of
                    // the list just above the input row. Not the old
                    // text "back to bottom" button (removed in build 32
                    // for being wordy) — just an arrow, easy to ignore.
                    if showJumpToLatest {
                        Button { forceScrollToBottom() } label: {
                            Image(systemName: "arrow.down")
                                .font(.body.bold())
                                .foregroundStyle(ExpeditionStyle.onMint)
                                .frame(width: 36, height: 36)
                                .background(ExpeditionStyle.mintFill, in: Circle())
                                .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("回到最新")
                        .accessibilityIdentifier("chat-jump-to-latest")
                        .padding(.bottom, 8)
                        .transition(.opacity)
                    }
                }
                .onChange(of: messages.count) { _, _ in
                    if isNearBottom, let group = messageGroups.last {
                        scrollToBottom(reader, id: group.id)
                    }
                }
                .onChange(of: messages.first(where: { $0.id == streamingReplyID })?.content) { _, _ in
                    // The streaming bubble grows in place (no count
                    // change), so follow its content to keep the newest
                    // text visible.
                    if isNearBottom, let id = streamingReplyID {
                        scrollToBottom(reader, id: id)
                    }
                }
                .onChange(of: isSending) { _, sending in
                    if isNearBottom && sending { scrollToBottom(reader, id: "waiting") }
                }
                .onChange(of: voice.turns.count) { _, _ in
                    if isNearBottom && voiceActive { scrollToBottom(reader, id: "voice-card") }
                }

                bottomSection()
                .padding(16)
                .background(ExpeditionStyle.background)
            }
            .background(ExpeditionStyle.background)
            .padding(.bottom, tabBarClearance)
            .onAppear { configured = ChatWorkerConfig.isConfigured }
            .onChange(of: provisioning.isProvisioning) { _, _ in
                configured = ChatWorkerConfig.isConfigured
            }
            .onChange(of: provisioning.lastFailed) { _, _ in
                configured = ChatWorkerConfig.isConfigured
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                // Tapping the input to type must land on the newest
                // message: the follow logic only fires while
                // isNearBottom, and scrolling up to read old messages
                // clears it, so without this the list just sits on
                // whatever old message was showing.
                forceScrollToBottom()
            }
        }
        .navigationTitle(mission.map { "任务 · \($0.title)" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "gearshape", label: "连接") { showSettings = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                TopBarCircleButton(systemName: "brain.head.profile", label: "记忆") { showMemory = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                TopBarCircleButton(systemName: "square.and.pencil", label: "新会话",
                                   disabled: messages.isEmpty) { confirmClear = true }
            }
        }
        .confirmationDialog("开新会话？当前对话记录会清空。",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空并开新会话", role: .destructive) {
                messages = []
                pendingActions = []
                proposed = [:]
                actionCards = [:]
                actionStatus = [:]
                error = nil
                flushHistorySave()
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showSettings, onDismiss: { configured = ChatWorkerConfig.isConfigured }) {
            NavigationStack { ChatWorkerSettings() }
        }
        .sheet(isPresented: $showMemory) {
            NavigationStack { AssistantMemoryView(memories: memories) }
        }
        .sheet(isPresented: $showPrivacyConsent, onDismiss: privacyConsentDismissed) {
            NavigationStack {
                PrivacyConsentSheet(
                    onAgree: { PrivacyConsent.grant(); showPrivacyConsent = false },
                    onDecline: { pendingConsentText = nil; showPrivacyConsent = false }
                )
            }
        }
        .sheet(item: $pendingAction, onDismiss: { pendingMessageID = nil }) { proposed in
            NavigationStack {
                ExpeditionFormPage {
                    ExpeditionFormCard {
                        ExpeditionFormCardTitle("将要\(label(for: proposed.kind))")
                        if let title = proposed.title { Text("目标：\(title)") }
                        if !proposed.text.isEmpty { Text(proposed.text) }
                        if proposed.kind == .setReminder {
                            DatePicker("提醒时间", selection: $reminderDate,
                                       in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        }
                        Button("确认执行") {
                            if let id = pendingMessageID {
                                var action = proposed
                                if action.kind == .setReminder { action.date = reminderDate }
                                execute(action, for: id)
                            }
                            pendingAction = nil
                        }
                        .expeditionPrimaryButton()
                        Button("取消") { pendingAction = nil }
                            .foregroundStyle(ExpeditionStyle.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                .navigationTitle("确认动作")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onAppear {
            if CommandLine.arguments.contains(PrivacyConsent.resetLaunchArgument) {
                PrivacyConsent.reset()
            }
            if CommandLine.arguments.contains(PrivacyConsent.grantLaunchArgument) {
                PrivacyConsent.grant()
            }
            if let missionID {
                // Mission chat: own history in HUDData.missionChats.
                if messages.isEmpty {
                    messages = store.data.missionChats[missionID.uuidString] ?? []
                    if !messages.isEmpty { forceScrollToBottom() }
                }
            } else {
                Task {
                    if CommandLine.arguments.contains(Self.seedHistoryLaunchArgument) {
                        if messages.isEmpty {
                            messages = Self.seededLongHistory()
                            if !messages.isEmpty { forceScrollToBottom() }
                        }
                        return
                    }
                    switch await ChatHistoryStore.load() {
                    case .empty:
                        break
                    case .loaded(let turns):
                        if messages.isEmpty {
                            messages = turns
                            // Cold start with a long history: the list
                            // begins scrolled up, so `isNearBottom` is
                            // false and the follow logic would never fire.
                            // Jump to the bottom once, on first load.
                            if !turns.isEmpty { forceScrollToBottom() }
                        }
                    case .failed:
                        historyCorrupted = true
                    }
                }
            }
        }
        .onDisappear {
            sendTask?.cancel()
            flushHistorySave()
        }
        .onChange(of: messages) { _, _ in
            scheduleHistorySave()
        }
        .onReceive(NotificationCenter.default.publisher(for: DeleteAllData.didDeleteNotification)) { _ in
            // “删除我的全部数据”：清掉内存里的消息。磁盘文件已经删了，
            // 这里只清内存；随后的 onChange 会把空数组存回去（空文件），
            // 数据已经没了，没关系。
            messages = []
            pendingActions = []
            proposed = [:]
            actionCards = [:]
            actionStatus = [:]
            error = nil
        }
        .onChange(of: store.chatOpeningRequest) { _, request in
            guard let request else { return }
            openingIdeaID = request.ideaID
            if let text = request.text { send(text) }
            store.clearChatOpening()
        }
    }

    private func scheduleHistorySave() {
        let previous = historySaveTask
        previous?.cancel()
        historySaveTask = Task {
            await previous?.value
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await persistHistoryNow()
        }
    }

    private func flushHistorySave() {
        let previous = historySaveTask
        previous?.cancel()
        historySaveTask = Task {
            await previous?.value
            await persistHistoryNow()
        }
    }

    private func persistHistoryNow() async {
        let snapshot = messages
        if let missionID {
            store.update { $0.missionChats[missionID.uuidString] = snapshot }
        } else {
            // A failed load locks the original file against overwrites.
            guard !historyCorrupted, !ChatHistoryStore.writeLocked else { return }
            historySaveFailed = !(await ChatHistoryStore.save(snapshot))
        }
    }

    private func startVoiceCall() {
        voice.onCallEnded = { turns, seconds in
            // One message per turn, sharing one call id: the model
            // history sees separate turns, the display still renders
            // a single bubble (see messageGroups).
            messages.append(contentsOf: ChatMessage.fromVoiceCall(turns: turns, seconds: seconds))
        }
        voiceActive = true
        let topic = messages.suffix(5).map(\.content).joined(separator: "\n")
        voice.start(history: messages, context: AssistantContext.build(store: store, topic: topic, missionID: missionID))
    }

    private func voiceCallBubble(_ group: MessageGroup, seconds: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "phone.fill")
                    .font(.caption.bold())
                    .foregroundStyle(ExpeditionStyle.mint)
                Text("语音 · \(durationText(seconds: seconds))")
                    .font(.subheadline.bold())
                    .foregroundStyle(ExpeditionStyle.ink)
            }
            if group.isSplitCall {
                // New calls store one message per turn; prefix each
                // turn here so the bubble reads like the transcript.
                ForEach(group.messages) { turn in
                    HStack(alignment: .top, spacing: 2) {
                        Text(turn.role == .user ? "你：" : "AI：")
                            .font(.caption.bold())
                            .foregroundStyle(ExpeditionStyle.ink)
                        MarkdownText(text: turn.content, font: .caption)
                            .foregroundStyle(ExpeditionStyle.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            } else if let message = group.messages.first {
                // Calls recorded before the split keep their merged
                // transcript (prefixes already in the content).
                MarkdownText(text: message.content, font: .caption)
                    .foregroundStyle(ExpeditionStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ExpeditionStyle.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private func scrollToBottom(_ reader: ScrollViewProxy, id: some Hashable, animated: Bool = false) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.3)) {
                    reader.scrollTo(id, anchor: .bottom)
                }
            } else {
                reader.scrollTo(id, anchor: .bottom)
            }
        }
    }

    /// Scroll to the newest message no matter where the user is looking.
    /// Used right after sending (the sent bubble must land on screen even
    /// when the list was scrolled up and `isNearBottom` is false) and once
    /// after the initial history load (a cold start with a long history
    /// begins with `isNearBottom` false, so the follow logic would never
    /// fire). The proxy is read on the next runloop, so this is safe to
    /// call from `onAppear` before the ScrollView has appeared.
    private func forceScrollToBottom() {
        isNearBottom = true
        DispatchQueue.main.async {
            if let proxy = self.scrollProxy {
                self.scrollToBottom(proxy, id: "chat-bottom", animated: true)
            }
        }
    }

    /// Clear the input text. No focus management: the field is a
    /// plain TextField and the user taps it to focus.
    private func clearInput() {
        text = ""
    }

    private func resultCard(_ card: ActionCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(card.title, systemImage: card.icon)
                .font(.subheadline.bold())
                .foregroundStyle(ExpeditionStyle.mintTextBright)
            ForEach(Array(card.lines.enumerated()), id: \.offset) { _, line in
                MarkdownText(text: line, font: .footnote).foregroundStyle(ExpeditionStyle.ink)
            }
            if let undo = card.undo {
                Button("撤销") { undo() }
                    .font(.footnote.bold()).frame(minHeight: 44)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .expeditionPanel()
        .accessibilityIdentifier("chat-action-result")
    }

    /// Bottom section (pending actions, notes, voice bar / input row),
    /// split out of body so the compiler can type-check it: the whole
    /// chat body as one expression timed out the solver on clean builds.
    private func bottomSection() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(pendingActions) { action in
                HStack(spacing: 10) {
                    Text(action.summary)
                        .font(.subheadline)
                        .foregroundStyle(ExpeditionStyle.ink)
                    Spacer(minLength: 0)
                    Button("就这么办") {
                        pendingActions.removeAll { $0.id == action.id }
                        if action.type == "remember", let text = action.text {
                            Task {
                                do {
                                    let entry = try await ChatWorkerClient.stored()
                                        .appendMemory(content: text)
                                    CloudMemoryStore.save(CloudMemoryStore.cached() + [entry])
                                    actionNote = "已记住"
                                } catch {
                                    actionNote = "记忆没写上：\(error.localizedDescription)"
                                }
                            }
                        } else if let result = action.apply(to: store, linkIdeaID: openingIdeaID) {
                            actionNote = result
                            if action.type == "create_mission" { openingIdeaID = nil }
                        } else {
                            actionNote = "这条现在办不了"
                        }
                    }
                    .font(.subheadline.bold())
                    Button("不用") {
                        pendingActions.removeAll { $0.id == action.id }
                    }
                    .font(.subheadline)
                    .foregroundStyle(ExpeditionStyle.muted)
                }
                .padding(12)
                .background(ExpeditionStyle.panel,
                            in: RoundedRectangle(cornerRadius: 12))
            }
            if let actionNote {
                Text(actionNote)
                    .font(.footnote)
                    .foregroundStyle(ExpeditionStyle.muted)
            }
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if historySaveFailed {
                // Nonblocking: the chat still works, but the history
                // may not survive a relaunch until a save lands.
                HStack(spacing: 12) {
                    Text("聊天记录没存上，重启后可能丢失。")
                        .font(.footnote)
                        .foregroundStyle(.red)
                    Spacer(minLength: 0)
                    Button("重试") {
                        Task { historySaveFailed = !(await ChatHistoryStore.save(messages)) }
                    }
                    .font(.footnote.bold())
                    .accessibilityIdentifier("chat-history-retry")
                    ShareLink(item: chatExportText, preview: SharePreview("聊天记录")) {
                        Text("导出")
                            .font(.footnote.bold())
                    }
                    .accessibilityIdentifier("chat-history-export")
                }
                .accessibilityIdentifier("chat-history-save-error")
            }
            if historyCorrupted {
                // The original file is untouched and still on disk:
                // export it before resetting, or it is gone for good.
                HStack(spacing: 12) {
                    Text("聊天记录文件损坏了，已停止写入，原文件还在。")
                        .font(.footnote)
                        .foregroundStyle(.red)
                    Spacer(minLength: 0)
                    if let corruptURL = ChatHistoryStore.corruptFileURL {
                        ShareLink(item: corruptURL, preview: SharePreview("损坏的聊天记录")) {
                            Text("导出原文件")
                                .font(.footnote.bold())
                        }
                        .accessibilityIdentifier("chat-history-export-corrupt")
                    }
                    Button("备份后重置") {
                        Task {
                            if await ChatHistoryStore.backupAndReset() != nil {
                                historyCorrupted = false
                                historySaveFailed = !(await ChatHistoryStore.save(messages))
                            }
                        }
                    }
                    .font(.footnote.bold())
                    .accessibilityIdentifier("chat-history-reset-after-backup")
                }
                .accessibilityIdentifier("chat-history-corrupt")
            }
            if voiceActive {
                VoiceControlBar(controller: voice, onHangUp: { voiceActive = false }, onRetry: { startVoiceCall() })
            } else {
            HStack(spacing: 10) {
                // No long-press gesture on the TextField. Hold to talk
                // lives on the phone button instead (see below).
                TextField("点按打字", text: $text)
                    .submitLabel(.send)
                    .onSubmit { send(text) }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(ExpeditionStyle.panel,
                                in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("chat-input")
                Button {
                    startVoiceCall()
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.body.bold())
                        .foregroundStyle(ExpeditionStyle.onMint)
                        .frame(width: 36, height: 36)
                        .background(ExpeditionStyle.mintFill, in: Circle())
                }
                .accessibilityIdentifier("voice-open-button")
                .accessibilityLabel("实时语音")
                .onLongPressGesture(minimumDuration: 0.4) { startVoiceCall() }
                if isSending {
                    Button {
                        sendTask?.cancel()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.body.bold())
                            .foregroundStyle(ExpeditionStyle.muted)
                            .frame(width: 36, height: 36)
                            .background(ExpeditionStyle.line, in: Circle())
                    }
                    .accessibilityLabel("停止")
                    .accessibilityIdentifier("chat-stop-button")
                } else {
                    Button {
                        send(text)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.body.bold())
                            .foregroundStyle(ExpeditionStyle.onMint)
                            .frame(width: 36, height: 36)
                            .background(ExpeditionStyle.mintFill, in: Circle())
                    }
                    .accessibilityLabel("发送")
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            }
        }
    }

    /// Split out so the compiler can type-check the suggestion row:
    /// the inline Label + modifier chain timed out the solver on a
    /// clean build.
    private func suggestionLabel(_ action: AssistantAction) -> some View {
        Label("建议：\(label(for: action.kind)) · \(action.text)", systemImage: "checkmark.circle")
            .font(.footnote).lineLimit(2)
            .foregroundStyle(ExpeditionStyle.mintText)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(ExpeditionStyle.panel, in: Capsule())
            .overlay(Capsule().stroke(ExpeditionStyle.mintTextBright, lineWidth: 1))
    }

    private func label(for kind: AssistantAction.Kind) -> String {
        switch kind {
        case .createMission: "建主线"
        case .setNext: "改下一步"
        case .recordState: "记状态"
        case .recordIdea: "记灵感"
        case .readSignals: "查信号"
        case .setReminder: "设提醒"
        case .rememberFact: "记事实与决定"
        case .rememberLesson: "记事件与教训"
        case .rememberRule: "记规矩"
        }
    }

    private func present(_ action: AssistantAction, for id: UUID) {
        guard action.isValid || action.kind == .setReminder else {
            actionCards[id] = ActionCard(title: "动作无效", lines: ["请重新描述。"], icon: "exclamationmark.triangle")
            return
        }
        if action.kind == .readSignals {
            execute(action, for: id)
        } else if action.kind == .recordIdea || action.kind == .recordState {
            execute(action, for: id) // Low risk and reversible.
        } else {
            pendingAction = action
            pendingMessageID = id
        }
    }

    /// A title that looks like a JSON object (starts with `{` and carries
    /// draft keys) is a leaked organize payload, not a real title.
    private func looksLikeJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return false }
        return trimmed.contains("\"title\"") || trimmed.contains("\"next\"")
            || trimmed.contains("\"acceptance\"") || trimmed.contains("\"assumption\"")
    }

    private func execute(_ action: AssistantAction, for id: UUID) {
        guard action.isValid else {
            actionCards[id] = ActionCard(title: "动作无效", lines: ["内容或提醒时间无效。"], icon: "exclamationmark.triangle")
            return
        }
        let failure = ActionCard(title: "保存失败", lines: ["本机记录未能保存，请稍后重试。"], icon: "exclamationmark.triangle")
        switch action.kind {
        case .createMission:
            let title = action.title ?? action.text
            // Never store a JSON blob as the mission title (e.g. an organize
            // draft that came back as raw JSON). Reject it instead of saving.
            if looksLikeJSON(title) {
                actionCards[id] = ActionCard(title: "整理失败", lines: ["整理出来的标题不对，没存下来。"], icon: "exclamationmark.triangle")
                return
            }
            var mission = Mission(title: title, next: action.text)
            mission.steps = Array((action.steps ?? []).compactMap { $0.makeStep() }.prefix(10))
            if store.save(mission, select: true, linkIdeaID: openingIdeaID) {
                log("建主线", mission.title)
                let linked = openingIdeaID != nil
                    && store.data.ideas.contains { $0.id == openingIdeaID && $0.trialID == mission.id }
                openingIdeaID = nil
                var lines = [mission.title, mission.next]
                if linked { lines.append("已关联到灵感，在灵感里可以查看。") }
                actionCards[id] = ActionCard(title: "已建主线", lines: lines, icon: "checkmark.circle")
            } else { actionCards[id] = failure }
        case .setNext:
            guard var mission = store.current else {
                actionCards[id] = ActionCard(title: "没有当前主线", lines: ["请先建立主线。"], icon: "exclamationmark.triangle")
                return
            }
            mission.next = action.text
            if store.save(mission, select: true) {
                log("改下一步", mission.next)
                actionCards[id] = ActionCard(title: "已更新下一步", lines: [mission.title, mission.next], icon: "checkmark.circle")
            } else { actionCards[id] = failure }
        case .recordIdea:
            let idea = Idea(text: action.text)
            if store.update({ $0.ideas.insert(idea, at: 0) }) {
                log("记灵感", idea.text)
                actionCards[id] = ActionCard(title: "已记灵感", lines: [idea.text], icon: "checkmark.circle", undo: {
                    _ = store.update { $0.ideas.removeAll { $0.id == idea.id } }
                    log("撤销灵感", idea.text)
                    actionCards[id] = nil
                })
            } else { actionCards[id] = failure }
        case .recordState:
            let previous = store.data.days[HUDStore.dayKey(Date())]
            if store.recordCheckin({ old in
                var check = old ?? DailyCheck()
                check.note = action.text
                return check
            }) {
                log("记状态", action.text)
                actionCards[id] = ActionCard(title: "已记今日状态", lines: [action.text], icon: "checkmark.circle", undo: {
                    _ = store.recordCheckin { _ in previous }
                    log("撤销状态", action.text)
                    actionCards[id] = nil
                })
            } else { actionCards[id] = failure }
        case .readSignals:
            actionStatus[id] = "正在查信号…"
            Task { @MainActor in
                var remote: [RemoteSignal] = []
                var remoteFailed = false
                if ChatWorkerConfig.isConfigured {
                    do {
                        remote = try await ChatWorkerClient.stored().fetchSignals()
                    } catch {
                        remoteFailed = true
                    }
                }
                let local = store.alerts(on: Date()).filter { !store.data.readIDs.contains($0.id) }
                var lines = local.map { "\($0.title)：\($0.detail)" }
                    + remote.map { "\($0.title)：\($0.content)" }
                if remoteFailed { lines.append("远端没连上。") }
                actionCards[id] = ActionCard(title: "信号概览", lines: lines.isEmpty ? ["目前没有待处理信号。"] : lines, icon: "waveform.path")
                log("查信号", "本地 \(local.count) 条，远端 \(remote.count) 条" + (remoteFailed ? "，远端没连上" : ""))
                actionStatus[id] = nil
            }
        case .setReminder:
            NotificationManager.scheduleReminder(title: action.text, at: action.date!) { success in
                Task { @MainActor in
                    if success { log("设提醒", action.text) }
                    actionCards[id] = success
                        ? ActionCard(title: "已设本地提醒", lines: [action.text], icon: "bell.badge")
                        : ActionCard(title: "提醒未能设置", lines: ["请检查通知权限或时间。"], icon: "exclamationmark.triangle")
                }
            }
        case .rememberFact, .rememberLesson, .rememberRule:
            let kind: AssistantMemory.Kind = action.kind == .rememberRule ? .rule
                : (action.kind == .rememberLesson ? .lesson : .fact)
            memories.reload()
            memories.propose(action.text, kind: kind)
            showMemory = true
            actionCards[id] = ActionCard(title: "待确认记忆", lines: [action.text], icon: "brain.head.profile")
        }
    }

    private func log(_ kind: String, _ summary: String) {
        MemoryStore.shared.log(kind: kind, summary: summary)
        memories.reload()
    }

    /// Plain-text rendering of the conversation for the history-save
    /// export fallback (P2-5): always available even when the history
    /// file itself cannot be written.
    private var chatExportText: String {
        messages.map { ($0.role == .user ? "你：" : "AI：") + $0.content }
            .joined(separator: "\n\n")
    }

    /// Test-only: launch the app with this argument and send() answers
    /// with a canned reply after a short delay instead of calling the
    /// Worker, so UI tests can observe the waiting indicator. A fresh
    /// install has no Worker token, so a live reply cannot be driven
    /// in tests. Never set outside tests.
    static let simulatedReplyLaunchArgument = "-chat-simulated-reply"
    /// The canned reply the simulated send answers with; UI tests
    /// wait for this string to know the reply has landed.
    static let simulatedReplyText = "模拟回复：收到。"
    /// Test-only: launch with this argument to start with a long (140
    /// message) history instead of the saved file, so the cold-start
    /// path can be exercised without seeding the container (which the
    /// test runner wipes on reinstall). Never set outside tests.
    static let seedHistoryLaunchArgument = "-seed-chat-history-140"
    /// 140 generated turns (user/assistant alternating, a few long
    /// assistant replies), the same shape as the real-device history
    /// that exposed the send freeze.
    static func seededLongHistory() -> [ChatMessage] {
        var turns: [ChatMessage] = []
        turns.reserveCapacity(140)
        for i in 0..<140 {
            if i.isMultiple(of: 2) {
                turns.append(ChatMessage(role: .user, content: "测试消息第 \(i / 2 + 1) 条，随便聊聊今天的安排和想法。"))
            } else {
                let content = i % 10 == 9
                    ? String(repeating: "这是一段很长的 AI 回复，用来模拟真实对话里的长回答。", count: 20)
                    : "好的，收到。这是第 \(i / 2 + 1) 条 AI 回复，简短一点。"
                turns.append(ChatMessage(role: .assistant, content: content))
            }
        }
        return turns
    }

    /// Simulated send for UI tests: mirrors the real send path (same
    /// insertion animation, same waiting state) but answers locally
    /// after a delay instead of calling the Worker.
    private func simulatedSend(_ content: String) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8)) {
            messages.append(ChatMessage(role: .user, content: content))
        }
        clearInput()
        error = nil
        isSending = true
        // Same as send(): the bubble must land on screen even when the
        // list was scrolled up with a long history.
        forceScrollToBottom()
        sendTask = Task {
            do {
                try await Task.sleep(for: .seconds(4))
                messages.append(ChatMessage(role: .assistant, content: Self.simulatedReplyText))
            } catch is CancellationError {
                // The user's message remains in history.
            } catch {
                self.error = error.localizedDescription
            }
            sendTask = nil
            isSending = false
            flushHistorySave()
        }
    }

    private func send(_ content: String) {
        let content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        // The reply text can look finished while the stream is still
        // settling: the model keeps generating the actions JSON after
        // the reply text, so `done` arrives ~1s after the last delta
        // (longer through a proxy). While isSending, the Send button
        // is a Stop button and a keyboard return would be silently
        // swallowed by the guard below — exactly the "second send
        // freezes" the user reports. If the stream has been silent
        // for >= 1s the user has judged the reply done: cancel the
        // old stream, wait for its tail to run, then send. A tap in
        // the gap is never dropped. If the stream is still actively
        // delivering deltas, keep the old behaviour (the Stop button
        // is the way to interrupt it). 0.5s of silence is the line:
        // the model streams tokens far faster than that while it is
        // still writing, so half a second quiet means the reply text
        // is done and only the actions JSON / close is left.
        if isSending {
            guard Date().timeIntervalSince(lastDeltaAt) >= 0.5 else { return }
            if pendingSendText != nil {
                // A deferred send is already queued; latest text wins.
                pendingSendText = content
                return
            }
            if let old = sendTask {
                pendingSendText = content
                old.cancel()
                Task {
                    _ = await old.value
                    if let text = pendingSendText {
                        pendingSendText = nil
                        send(text)
                    }
                }
                return
            }
            // Stale flag with no task behind it: clear it and send normally.
            isSending = false
        }
        // 本地命令先走：记灵感、查信号这些纯本机操作不发任何东西
        // 出手机，第一次用也不用先弹隐私同意。
        if handleLocalCommand(content) { return }
        // 首次发消息前征得同意（隐私三件套）：没同意过就先弹处理方
        // 清单，点了同意再发；同意只存本机。
        if !PrivacyConsent.isGranted {
            pendingConsentText = content
            showPrivacyConsent = true
            return
        }
        // Test-only simulated reply (see simulatedReplyLaunchArgument).
        if CommandLine.arguments.contains(Self.simulatedReplyLaunchArgument) {
            simulatedSend(content)
            return
        }
        // Use the tracked `configured` state, not a live Keychain read:
        // SecItemCopyMatching on the main thread can stall (a stuck
        // Keychain blocks the tap, and a long stall gets the app killed
        // by the watchdog) — the bubble must land and the input clear
        // before any credential work happens. `configured` is refreshed
        // on appear, on provisioning changes and on settings dismiss;
        // if it is stale-true with no token, stored() below throws
        // missingConfig and the send shows an error instead of crashing.
        guard configured else {
            error = ChatWorkerError.missingConfig.localizedDescription
            showSettings = true
            return
        }
        // The sent bubble flies up from the input instead of flashing
        // in: the row carries a bottom+fade insertion transition and
        // this append runs inside a spring.
        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8)) {
            messages.append(ChatMessage(role: .user, content: content))
        }
        clearInput()
        error = nil
        isSending = true
        lastDeltaAt = Date()
        sendGeneration += 1
        let generation = sendGeneration
        // The sent bubble must land on screen even when the list was
        // scrolled up: the follow logic only scrolls while `isNearBottom`.
        forceScrollToBottom()
        let history = messages
        // Topic for memory relevance: the new message plus the last few
        // turns, so the context pack carries the memories this
        // conversation is actually about.
        let topic = history.suffix(5).map(\.content).joined(separator: "\n")
        sendTask = Task {
            // 发送失败重试一次：网络抖动很常见，用户不该为一次失败
            // 就重打一遍。两次都失败才显示错误。已经冒出文字的流
            // 不重试——再发一次会在半截回复旁边多贴一个气泡。
            var succeeded = false
            var lastError: Error?
            var anyDeltaReceived = false
            var timedOut = false
            // 看门狗：30 秒内一个片段都没收到，主动取消；收到片段后，
            // 流要是静默超过 30 秒也取消——之前只防“开头没片段”，
            // 流半路停住（done 迟迟不来、关流拖住）会一直卡在发送中，
            // 下一条发不出去，看着就像卡死。慢速流不触发：只要 30 秒内
            // 有片段来，就一直等下去。
            let watchdog = Task {
                try? await Task.sleep(for: .seconds(30))
                guard generation == sendGeneration else { return }
                if !anyDeltaReceived {
                    timedOut = true
                    sendTask?.cancel()
                    return
                }
                while generation == sendGeneration {
                    try? await Task.sleep(for: .seconds(5))
                    guard generation == sendGeneration else { return }
                    guard Date().timeIntervalSince(lastDeltaAt) > 30 else { continue }
                    let stillSending = await MainActor.run { isSending }
                    guard stillSending else { return }
                    timedOut = true
                    sendTask?.cancel()
                    return
                }
            }
            // Build the context pack here, not in send(): it reads the
            // whole store, and doing it after the bubble lands and the
            // input clears means a slow build can never freeze the tap.
            let context = AssistantContext.build(store: store, topic: topic, missionID: missionID)
            for attempt in 0..<2 {
                if Task.isCancelled { break }
                let replyID = UUID()
                var receivedDelta = false
                var streamedText = ""
                var lastRenderedAt = 0.0
                do {
                    let result = try await WorkerChatClient.chatStream(
                        messages: history, context: context, webSearch: webSearchEnabled
                    ) { fragment in
                        lastDeltaAt = Date()
                        if !receivedDelta {
                            receivedDelta = true
                            anyDeltaReceived = true
                            streamingReplyID = replyID
                            messages.append(ChatMessage(id: replyID, role: .assistant, content: ""))
                        }
                        streamedText += fragment
                        let now = Date().timeIntervalSinceReferenceDate
                        if lastRenderedAt == 0 || now - lastRenderedAt >= 0.1 {
                            updateStreamingBubble(replyID, text: streamedText)
                            lastRenderedAt = now
                        }
                    }
                    if Task.isCancelled {
                        updateStreamingBubble(replyID, text: streamedText)
                        streamingReplyID = nil
                        break
                    }
                    // The done event's full text wins over the
                    // accumulated deltas, so a trailing partial
                    // fragment never sticks.
                    if let index = messages.firstIndex(where: { $0.id == replyID }) {
                        messages[index] = ChatMessage(id: replyID, role: .assistant,
                                                      content: result.reply)
                    } else {
                        messages.append(ChatMessage(role: .assistant, content: result.reply))
                    }
                    streamingReplyID = nil
                    pendingActions = result.actions
                    succeeded = true
                    break
                } catch {
                    if receivedDelta { updateStreamingBubble(replyID, text: streamedText) }
                    streamingReplyID = nil
                    if error is CancellationError || Task.isCancelled { break }
                    lastError = error
                    if receivedDelta { break }
                    if attempt == 0 {
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
            }
            watchdog.cancel()
            // Only the latest send owns isSending/sendTask: an older
            // task finishing late (e.g. cancelled for a deferred send)
            // must not clobber a newer send's state. The bubble and
            // the history save below still run for every send.
            if generation == sendGeneration {
                if timedOut, !succeeded {
                    self.error = ChatWorkerError.sendTimeout.localizedDescription
                } else if !succeeded, !Task.isCancelled, let lastError {
                    self.error = lastError.localizedDescription
                }
                sendTask = nil
                isSending = false
            }
            flushHistorySave()
        }
    }

    private func updateStreamingBubble(_ id: UUID, text: String) {
        if let index = messages.firstIndex(where: { $0.id == id }) {
            messages[index] = ChatMessage(id: id, role: .assistant, content: text)
        }
    }

    /// 同意 sheet 关掉后：如果刚点了同意，就把攒着的那条消息发出去；
    /// 如果是“以后再说”或划掉的，攒着的消息作废，下次发送重新问。
    private func privacyConsentDismissed() {
        guard PrivacyConsent.isGranted, let pending = pendingConsentText else {
            pendingConsentText = nil
            return
        }
        pendingConsentText = nil
        send(pending)
    }

    /// Explicit phrases are local commands. They work even before the
    /// Worker is deployed; ordinary conversation still goes to the model.
    private func handleLocalCommand(_ text: String) -> Bool {
        let direct: AssistantAction?
        if ["查信号", "什么快到期了"].contains(text) {
            direct = AssistantAction(kind: .readSignals, text: "")
        } else if text.hasPrefix("记灵感：") {
            direct = AssistantAction(kind: .recordIdea, text: String(text.dropFirst(4)))
        } else if text.hasPrefix("记状态：") {
            direct = AssistantAction(kind: .recordState, text: String(text.dropFirst(4)))
        } else if text.hasPrefix("改下一步：") {
            direct = AssistantAction(kind: .setNext, text: String(text.dropFirst(5)))
        } else if text.hasPrefix("建任务：") {
            direct = AssistantAction(kind: .createMission, text: "",
                                     title: String(text.dropFirst(4)))
        } else if text.hasPrefix("设提醒：") {
            direct = AssistantAction(kind: .setReminder, text: String(text.dropFirst(4)),
                                     date: Date().addingTimeInterval(3600))
        } else if text.hasPrefix("记住：") {
            direct = AssistantAction(kind: .rememberFact, text: String(text.dropFirst(3)))
        } else {
            return false
        }
        guard let action = direct, action.isValid else { return false }
        messages.append(ChatMessage(role: .user, content: text))
        let reply = ChatMessage(role: .assistant, content: "已准备好：\(label(for: action.kind))。")
        messages.append(reply)
        clearInput()
        error = nil
        forceScrollToBottom()
        present(action, for: reply.id)
        return true
    }
}

/// Three-dot typing indicator: three terracotta dots bouncing in turn,
/// shown left-aligned where the AI reply will land while a reply is
/// awaited. Replaces the old spinner + "AI 正在回复…".
///
/// No generic copy sits next to the dots (no "正在回复" / "回复中" and
/// the like — they say nothing). `step` is only filled when the app
/// truly knows which step the AI is on (e.g. 正在整理 / 正在查信号 /
/// 正在拼起来); the backend reports no stages today, so the call site
/// passes nil and the indicator renders dots only. When the backend
/// can report stages, pass the step here instead of inventing copy.
private struct TypingIndicatorView: View {
    /// Short step label, shown only when the AI's current step is known.
    var step: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(ExpeditionStyle.mintFill)
                        .frame(width: 8, height: 8)
                        // Reduce Motion on: the dots sit still
                        // instead of bouncing forever.
                        .offset(y: reduceMotion ? 0 : (animating ? -4 : 4))
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 0.5)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.15),
                            value: animating
                        )
                }
            }
            if let step {
                Text(step)
                    .font(.footnote)
                    .foregroundStyle(ExpeditionStyle.muted)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("chat-typing-indicator")
        .accessibilityLabel(step ?? "对方正在输入")
        .onAppear { animating = true }
    }
}

private struct AssistantMemoryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var memories: MemoryStore
    @State private var text = ""
    @State private var kind: AssistantMemory.Kind = .fact
    @State private var deletingMemory: AssistantMemory?

    var body: some View {
        ExpeditionFormPage {
            if let error = memories.error {
                ExpeditionFormCard {
                    Text(error).foregroundStyle(.red)
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("学习")
                Toggle("暂停学习新记忆", isOn: Binding(
                    get: { memories.value.paused },
                    set: { paused in _ = memories.update { $0.paused = paused } }))
                ExpeditionFormCardDescription("已确认的记忆仍可用于对话。聊天提出的新记忆要你确认后才生效。")
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("手工记一条")
                Picker("类型", selection: $kind) {
                    ForEach(AssistantMemory.Kind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                ExpeditionField("内容") {
                    TextField("一次写完要记住的内容", text: $text, axis: .vertical)
                        .lineLimit(2...5)
                        .expeditionInput()
                }
                Button("加入待确认") {
                    memories.propose(text, kind: kind, source: .manual)
                    text = ""
                }
                .expeditionPrimaryButton()
                .disabled(memories.value.paused || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ForEach(AssistantMemory.Kind.allCases) { sectionKind in
                ExpeditionFormCard {
                    ExpeditionFormCardTitle(sectionKind.rawValue)
                    let items = memories.value.entries.filter { $0.kind == sectionKind }
                    if items.isEmpty {
                        Text("暂无记录").foregroundStyle(.secondary)
                    } else {
                        ExpeditionRowGroup {
                            ForEach(items) { item in
                                ExpeditionRow(variant: .outline) {
                                    ExpeditionRowContent {
                                        Text(item.content)
                                        Text("\(item.source.rawValue) · \(item.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Locale(identifier: "zh_CN")))) · \(item.confirmed ? "已确认" : "待确认")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    ExpeditionRowActions {
                                        if !item.confirmed {
                                            Button("确认记住") {
                                                _ = memories.update { file in
                                                    if let index = file.entries.firstIndex(where: { $0.id == item.id }) {
                                                        file.entries[index].confirmed = true
                                                    }
                                                }
                                            }
                                            .disabled(memories.value.paused)
                                        }
                                        Button(item.confirmed ? "删除" : "否掉", role: .destructive) {
                                            deletingMemory = item
                                        }
                                    }
                                    .buttonStyle(.borderless)
                                    .layoutPriority(1)
                                }
                            }
                        }
                    }
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("助理动作记录")
                if memories.value.actions.isEmpty {
                    Text("暂无动作").foregroundStyle(.secondary)
                } else {
                    ExpeditionRowGroup {
                        ForEach(memories.value.actions) { action in
                            ExpeditionRow(variant: .outline) {
                                ExpeditionRowContent {
                                    Text("\(action.kind)：\(action.summary)")
                                    Text(action.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "zh_CN"))))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("助理记忆")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "完成") { dismiss() }
            }
        }
        .onAppear { memories.reload() }
        .confirmationDialog("删除这条记忆？", isPresented: Binding(
            get: { deletingMemory != nil }, set: { if !$0 { deletingMemory = nil } }),
            titleVisibility: .visible, presenting: deletingMemory) { item in
            Button(item.confirmed ? "删除记忆" : "否掉这条记忆", role: .destructive) {
                _ = memories.update { $0.entries.removeAll { $0.id == item.id } }
                deletingMemory = nil
            }
            Button("取消", role: .cancel) { deletingMemory = nil }
        } message: { item in
            Text(item.content)
        }
    }
}
