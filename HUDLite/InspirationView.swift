import SwiftUI

struct InspirationView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var selected: Idea?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("灵感").font(.largeTitle.bold())
                HUDCard(.influence, scheme: scheme) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("记一个灵感", text: $text, axis: .vertical)
                        Button("保存灵感") {
                            let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if store.update({ $0.ideas.insert(Idea(text: note), at: 0) }) { text = "" }
                        }.buttonStyle(.borderedProminent)
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                ForEach(store.data.ideas) { idea in
                    HUDCard(.cognition, scheme: scheme) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(idea.text)
                            if idea.trialID == nil {
                                Button("转为试探任务") { selected = idea }
                            } else { Label("已转为任务", systemImage: "checkmark.circle").font(.caption) }
                        }
                    }
                }
            }.padding(16)
        }
        .sheet(item: $selected) { idea in
            NavigationStack { TrialEditor(idea: idea) }
        }
    }
}

private struct TrialEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let idea: Idea
    @State private var action = ""
    @State private var limit = ""
    @State private var signal = ""

    var body: some View {
        Form {
            Section("灵感") { Text(idea.text) }
            Section("试探") {
                TextField("最小行动", text: $action)
                TextField("投入上限与停手条件", text: $limit)
                TextField("观察什么结果", text: $signal)
            }
        }
        .navigationTitle("试探任务")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("加入任务日志") {
                    let mission = Mission(title: idea.text, next: action + "\n上限与停手 · " + limit, acceptance: signal)
                    if store.update({ data in
                        guard let i = data.ideas.firstIndex(where: { $0.id == idea.id }),
                              data.ideas[i].trialID == nil else { return }
                        data.ideas[i].trialID = mission.id
                        data.missions.insert(mission, at: 0)
                        if data.selectedMissionID == nil { data.selectedMissionID = mission.id }
                    }) { dismiss() }
                }.disabled([action, limit, signal].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }
        }
    }
}
