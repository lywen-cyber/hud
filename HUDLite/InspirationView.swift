import SwiftUI
import UIKit

struct InspirationView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var editing: Idea?
    @State private var deleting: Idea?
    @State private var openingMission: Mission?
    @State private var chattingIdea: Idea?
    @State private var expandedIdeas: Set<UUID> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("FIELD NOTES  /  LAB").font(.caption2.bold().monospaced())
                        .tracking(1.4).foregroundStyle(ExpeditionStyle.mint)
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
                    Button {
                        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if store.update({ $0.ideas.insert(Idea(text: note), at: 0) }) { text = "" }
                    } label: {
                        // Custom label: borderedProminent puts white text
                        // on mint, unreadable against dark-mode mint.
                        Text("保存灵感")
                            .font(.subheadline.bold())
                            .foregroundStyle(ExpeditionStyle.background)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(ExpeditionStyle.mint, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                }.padding(16).expeditionPanel()
                ForEach(store.data.ideas) { idea in
                    VStack(alignment: .leading, spacing: 10) {
                        // Long ideas collapse to 6 lines so one note
                        // cannot fill the screen; short ones never
                        // show the toggle.
                        let isLong = idea.text.count > 180
                            || idea.text.filter { $0 == "\n" }.count > 6
                        let isExpanded = expandedIdeas.contains(idea.id)
                        Text(idea.text).font(.body).foregroundStyle(ExpeditionStyle.ink)
                            .lineLimit(isLong && !isExpanded ? 6 : nil)
                        if isLong {
                            Button(isExpanded ? "收起" : "展开全文") {
                                if isExpanded { expandedIdeas.remove(idea.id) }
                                else { expandedIdeas.insert(idea.id) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ExpeditionStyle.mint)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        HStack(spacing: 8) {
                            if let mission = store.data.missions.first(
                                        where: { $0.id == idea.trialID }) {
                                Button { openingMission = mission } label: {
                                    Label("已转为任务 · 查看", systemImage: "checkmark.circle")
                                }
                                .font(.caption).foregroundStyle(ExpeditionStyle.mint)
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
                            Button("开始对话") {
                                    // Drop the keyboard first so the chat
                                    // sheet is not presented while the
                                    // keyboard is animating away.
                                    UIApplication.shared.sendAction(
                                        #selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
                                    chattingIdea = idea
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ExpeditionStyle.mint)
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
                    }.padding(16).expeditionPanel()
                }
            }.padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $editing) { idea in
            NavigationStack { IdeaEditor(idea: idea) }
        }
        .sheet(item: $openingMission) { mission in
            NavigationStack { MissionEditor(draft: mission, isNew: false) }
        }
        .sheet(item: $chattingIdea) { idea in
            NavigationStack { ChatView(openingText: idea.text) }
        }
        .confirmationDialog("删除这条灵感？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting) { idea in
            Button("删除灵感", role: .destructive) {
                _ = store.update { $0.ideas.removeAll { $0.id == idea.id } }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { idea in
            Text(idea.trialID == nil
                 ? idea.text
                 : "只删灵感本身，已转出的任务会保留在任务日志中。")
        }
    }
}

private struct IdeaEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let idea: Idea
    @State private var text: String

    init(idea: Idea) {
        self.idea = idea
        _text = State(initialValue: idea.text)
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
            }
        }
        .navigationTitle("编辑灵感")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if store.update({ data in
                        if let i = data.ideas.firstIndex(where: { $0.id == idea.id }) {
                            data.ideas[i].text = note
                        }
                    }) { dismiss() }
                }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
