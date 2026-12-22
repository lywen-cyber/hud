import SwiftUI

struct InspirationView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var selected: Idea?

    private static let prompts = [
        "用 30 分钟做一个小工具，解决本周重复最多的动作",
        "写一篇内容，观察读者是否愿意继续提问",
        "请教一位同行，验证当前最不确定的前提"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("FIELD NOTES  /  LAB").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1.4).foregroundStyle(ExpeditionStyle.mint)
                    Text("灵感实验室").font(.system(size: 32, weight: .bold)).foregroundStyle(ExpeditionStyle.ink)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label("低成本试探", systemImage: "flask.fill")
                        .font(.headline).foregroundStyle(ExpeditionStyle.gold)
                    Text("先记下想法，转为试探任务时一次写清最小行动、投入上限和观察信号。")
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                    TextField("记一个灵感", text: $text, axis: .vertical)
                        .padding(12).background(ExpeditionStyle.background, in: RoundedRectangle(cornerRadius: 12))
                    Button("保存灵感") {
                        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if store.update({ $0.ideas.insert(Idea(text: note), at: 0) }) { text = "" }
                    }
                    .buttonStyle(.borderedProminent).tint(ExpeditionStyle.mint)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(18).expeditionPanel()
                if store.data.ideas.isEmpty {
                    Text("试探灵感").font(.title3.bold()).foregroundStyle(ExpeditionStyle.ink)
                    ForEach(Self.prompts, id: \.self) { prompt in
                        Button { selected = Idea(text: prompt) } label: {
                            HStack {
                                Image(systemName: "sparkle").foregroundStyle(ExpeditionStyle.gold)
                                Text(prompt).font(.subheadline).foregroundStyle(ExpeditionStyle.ink)
                                Spacer()
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(ExpeditionStyle.muted)
                            }.padding(15).expeditionPanel()
                        }.buttonStyle(.plain)
                    }
                }
                ForEach(store.data.ideas) { idea in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(idea.text).font(.body).foregroundStyle(ExpeditionStyle.ink)
                        if idea.trialID == nil {
                            Button("转为试探任务") { selected = idea }.tint(ExpeditionStyle.mint)
                        } else {
                            Label("已转为任务", systemImage: "checkmark.circle")
                                .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        }
                    }.padding(16).expeditionPanel()
                }
            }.padding(18)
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
    @State private var text = ""

    var body: some View {
        Form {
            Section("灵感") { Text(idea.text) }
            Section("试探（一次写完）") {
                Text("注意写清三件事：最小行动是什么、投入上限与停手条件、观察什么结果。可以分行写，也可以写成一段。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .frame(minHeight: 140)
                    .accessibilityLabel("试探内容，一次写完")
                    .accessibilityHint("注意写清最小行动、投入上限与停手条件、观察什么结果")
            }
        }
        .navigationTitle("试探任务")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("加入任务日志") {
                    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let fields = LabeledText.parse(body, labels: ["最小行动", "投入上限与停手条件", "上限与停手", "观察什么结果", "观察结果", "验收"])
                    let limit = fields["投入上限与停手条件"] ?? fields["上限与停手"]
                    let preamble = fields[""] ?? ""
                    let action = fields["最小行动"]
                    let nextParts = [preamble, action ?? "",
                                     limit.map { "上限与停手 · " + $0 } ?? ""]
                        .filter { !$0.isEmpty }
                    let next = nextParts.isEmpty ? body : nextParts.joined(separator: "\n")
                    let mission = Mission(
                        title: idea.text,
                        next: next,
                        acceptance: fields["观察什么结果"] ?? fields["观察结果"] ?? fields["验收"] ?? "")
                    if store.update({ data in
                        if !data.ideas.contains(where: { $0.id == idea.id }) { data.ideas.insert(idea, at: 0) }
                        guard let i = data.ideas.firstIndex(where: { $0.id == idea.id }),
                              data.ideas[i].trialID == nil else { return }
                        data.ideas[i].trialID = mission.id
                        data.missions.insert(mission, at: 0)
                        if data.selectedMissionID == nil { data.selectedMissionID = mission.id }
                    }) { dismiss() }
                }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
