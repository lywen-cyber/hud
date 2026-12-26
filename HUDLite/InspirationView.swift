import SwiftUI
import UIKit

struct InspirationView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var editing: Idea?
    @State private var deleting: Idea?
    @State private var openingMission: Mission?
    @State private var missionChat: Mission?
    @State private var expandedIdeas: Set<UUID> = []
    /// AI 一句话摘要（POST /v1/organize 的“下一步”）：只放内存，
    /// 不存盘、不进 HUDStore；失败时卡片静默回落到本地正文。
    @State private var summaries: [UUID: (text: String, draft: RouterDraft)] = [:]
    @State private var summarizing: Set<UUID> = []

    var body: some View {
        ScrollView {
            // Lazy: only the cards on screen build (and fire their
            // /v1/organize summary task); opening the page with N
            // ideas no longer fires N model calls at once.
            LazyVStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("FIELD NOTES  /  LAB").font(.caption2.bold().monospaced())
                        .tracking(1.4).foregroundStyle(ExpeditionStyle.mintText)
                    Text("灵感").font(.largeTitle.bold()).foregroundStyle(ExpeditionStyle.ink)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label("低成本试探", systemImage: "flask.fill")
                        .font(.headline).foregroundStyle(ExpeditionStyle.gold)
                    Text("先记下想法。")
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                    TextField("记一个灵感", text: $text, axis: .vertical)
                        .lineLimit(1...6)
                        .padding(12).background(ExpeditionStyle.background, in: RoundedRectangle(cornerRadius: 12))
                    Button("保存灵感") {
                        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if store.update({ $0.ideas.insert(Idea(text: note), at: 0) }) { text = "" }
                    }
                    .expeditionPrimaryButton()
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                }.padding(16).expeditionPanel()
                ForEach(store.data.ideas) { idea in
                    ideaCard(idea)
                }
            }.padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $editing) { idea in
            NavigationStack { IdeaEditor(idea: idea) }
        }
        .sheet(item: $missionChat) { mission in
            NavigationStack { ChatView(missionID: mission.id) }
        }
        .sheet(item: $openingMission) { mission in
            NavigationStack { MissionEditor(draft: mission, isNew: false) }
        }
        .confirmationDialog("删除这条灵感？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting) { idea in
            Button("删除灵感", role: .destructive) {
                _ = store.update { $0.ideas.removeAll { $0.id == idea.id } }
                summaries.removeValue(forKey: idea.id)
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { idea in
            Text(idea.trialID == nil
                 ? idea.text
                 : "只删灵感本身，已转出的任务会保留在任务日志中。")
        }
    }

    /// One inspiration as a card (wanman-style Ideas Tab): bold title,
    /// one-line AI summary when available, the note itself, and the
    /// actions underneath. Tapping the card body opens the chat with
    /// this idea, same as “开始对话”.
    private func ideaCard(_ idea: Idea) -> some View {
        // Long ideas collapse to 2 lines so one note cannot fill the
        // screen; short ones never show the toggle.
        let isLong = idea.text.count > 180
            || idea.text.filter { $0 == "\n" }.count > 6
        let isExpanded = expandedIdeas.contains(idea.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button { startChat(idea) } label: {
                HStack(alignment: .top, spacing: 12) {
                    ExpeditionRowIcon("lightbulb.fill")
                    VStack(alignment: .leading, spacing: 4) {
                        ExpeditionListRowTitle(ideaTitle(idea),
                                               meta: ideaMeta(idea))
                        if let summary = summaries[idea.id]?.draft.next,
                           !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ExpeditionStyle.gold)
                                Text(summary)
                                    .font(.subheadline)
                                    .foregroundStyle(ExpeditionStyle.muted)
                                    .lineLimit(2)
                                    .accessibilityLabel("灵感摘要：\(summary)")
                            }
                        }
                        if let body = ideaBody(idea, expanded: isExpanded) {
                            ExpeditionListRowDescription(body, lineLimit: isExpanded ? nil : 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("开始对话：\(ideaTitle(idea))")
            .task(id: idea.id) { await ensureSummary(for: idea) }
            // Actions sit under the text column, not under the icon.
            HStack(spacing: 8) {
                if isLong {
                    Button(isExpanded ? "收起" : "展开全文") {
                        if isExpanded { expandedIdeas.remove(idea.id) }
                        else { expandedIdeas.insert(idea.id) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ExpeditionStyle.mintText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                if let mission = store.data.missions.first(
                            where: { $0.id == (idea.missionID ?? idea.trialID) }) {
                    Button { openingMission = mission } label: {
                        Label("已转为任务 · 查看", systemImage: "checkmark.circle")
                    }
                    .font(.caption).foregroundStyle(ExpeditionStyle.mintText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    Button("任务对话") { missionChat = mission }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ExpeditionStyle.mintText)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                } else if idea.trialID != nil {
                    Label("已转为任务（不在任务日志中）",
                          systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        .frame(minHeight: 44)
                }
                Spacer()
                Button("开始对话") { startChat(idea) }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ExpeditionStyle.mintText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                Button("编辑") { editing = idea }
                    .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                // Extra gap so 删除 is not fat-fingered
                // when aiming for 编辑.
                Button("删除", role: .destructive) { deleting = idea }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .padding(.leading, 12)
            }
            .padding(.leading, 52)
            .padding(.top, 8)
        }
        .padding(16)
        .expeditionPanel()
    }

    /// Point the card (or its “开始对话” button) at the chat: the
    /// idea text goes in as the first message and the tab switches.
    private func startChat(_ idea: Idea) {
        // Drop the keyboard first so the tab switch is not presented
        // while the keyboard is animating away.
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
        store.requestChatOpening(text: idea.text, ideaID: idea.id)
    }

    /// AI 一句话摘要：POST /v1/organize 的“下一步”，只放内存，不存盘。
    /// 没配 Worker、调用失败或摘要为空时静默回落，卡片继续显示
    /// 本地标题和正文，永远可用。每条灵感最多调一次，改过文本才重调。
    @MainActor
    private func ensureSummary(for idea: Idea) async {
        let trimmed = idea.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if summaries[idea.id]?.text == trimmed { return }
        guard !summarizing.contains(idea.id) else { return }
        guard ChatWorkerConfig.isConfigured else { return }
        summarizing.insert(idea.id)
        defer { summarizing.remove(idea.id) }
        do {
            let draft = try await OpenRouterClient.organize(trimmed)
            guard !draft.next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            summaries[idea.id] = (text: trimmed, draft: draft)
        } catch {
            // Silent fallback: the card keeps its local title and body.
        }
    }

    /// First line is the card's bold title.
    private func ideaTitle(_ idea: Idea) -> String {
        let text = idea.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
    }

    /// Everything after the first line is the gray description. A
    /// single-line idea has no description when collapsed; expanded,
    /// the whole text shows so a long one-liner is never hidden
    /// behind its truncated bold title.
    private func ideaMeta(_ idea: Idea) -> String {
        var parts = [idea.status.rawValue]
        if let remindAt = idea.remindAt {
            parts.append("提醒 " + remindAt.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    private func ideaBody(_ idea: Idea, expanded: Bool) -> String? {
        let text = idea.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(separator: "\n", maxSplits: 1)
        if parts.count > 1 {
            let rest = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            return rest.isEmpty ? nil : rest
        }
        return expanded ? text : nil
    }
}

private struct IdeaEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let idea: Idea
    @State private var text: String
    @State private var status: Idea.Status
    @State private var remindEnabled: Bool
    @State private var remindAt: Date

    init(idea: Idea) {
        self.idea = idea
        _text = State(initialValue: idea.text)
        _status = State(initialValue: idea.status)
        _remindEnabled = State(initialValue: idea.remindAt != nil)
        _remindAt = State(initialValue: idea.remindAt ?? Date().addingTimeInterval(3600))
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("灵感（一次写完）")
                ExpeditionField("灵感") {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .expeditionInput()
                        .accessibilityLabel("灵感内容，一次写完")
                }
                if idea.trialID != nil {
                    ExpeditionFormCardDescription("只改灵感本身，已转出的任务标题不变。")
                }
                ExpeditionField("状态") {
                    Picker("状态", selection: $status) {
                        ForEach(Idea.Status.allCases, id: \.self) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                ExpeditionField("提醒") {
                    Toggle("到时提醒", isOn: $remindEnabled)
                    if remindEnabled {
                        DatePicker("提醒时间", selection: $remindAt)
                    }
                }
            }
        }
        .navigationTitle("编辑灵感")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                TopBarCapsuleButton(title: "保存", disabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if store.update({ data in
                        if let i = data.ideas.firstIndex(where: { $0.id == idea.id }) {
                            data.ideas[i].text = note
                            data.ideas[i].status = status
                            data.ideas[i].remindAt = remindEnabled ? remindAt : nil
                        }
                    }) {
                        // 到时发一条本地通知（只发一次）；权限没开就静默跳过。
                        NotificationManager.scheduleIdeaReminders(store: store)
                        dismiss()
                    }
                }
            }
        }
    }
}
