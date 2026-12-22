import Combine
import SwiftUI

struct TodayView: View {
    let openGuide: () -> Void
    @EnvironmentObject private var store: HUDStore
    @Environment(\.colorScheme) private var scheme
    @State private var today = Date()
    @State private var sheet: Panel?
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    enum Panel: String, Identifiable {
        case mission, history, check, finance, crew, tip, muse
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("今日").font(.largeTitle.bold())
                        Text("Be cool, be proud.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Muse") { sheet = .muse }
                        .buttonStyle(.bordered)
                    Button { sheet = .tip } label: { Label("锦囊", systemImage: "sparkles") }
                        .tint(HUDTheme.textColor(scheme))
                }
                Button(action: openGuide) {
                    HUDCard(.cognition, scheme: scheme) {
                        HStack {
                            Image(systemName: "book.closed.fill")
                            VStack(alignment: .leading, spacing: 4) {
                                Text("地球 Online · 生存指南").font(.headline)
                                Text("速通卡、新手任务与八章攻略").font(.caption)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.foregroundStyle(HUDTheme.cognitionText)
                    }
                }.buttonStyle(.plain)
                missionCard
                dayProgress
                checkCard
                HUDCard(.wealth, scheme: scheme) {
                    shortcut("财富", value: wealthLabel, icon: "shield") { sheet = .finance }
                }
                HUDCard(.cognition, scheme: scheme) {
                    shortcut("战后复盘", value: "任务 · 角色 · 系统", icon: "arrow.uturn.backward") {
                        sheet = .history
                    }
                }
            }
            .padding(16)
        }
        .onReceive(timer) { today = $0 }
        .onAppear { today = Date() }
        .sheet(item: $sheet) { panel in
            NavigationStack {
                switch panel {
                case .mission: MissionEditor(draft: store.current ?? Mission())
                case .history: MissionHistory()
                case .check: CheckEditor(day: today, draft: store.data.days[HUDStore.dayKey(today)] ?? DailyCheck())
                case .finance: FinanceEditor(reserve: store.data.reserve, cost: store.data.monthlyCost)
                case .crew:
                    if let mission = store.current { CrewList(mission: mission) }
                case .tip: TipView(day: today)
                case .muse: MuseView()
                }
            }
        }
    }

    private var dayProgress: some View {
        let calendar = Calendar.current
        let window = calendar.dateInterval(of: .day, for: today)
        let remaining = max(0, Int((window?.end.timeIntervalSince(today) ?? 0) / 60))
        let elapsed = max(0, today.timeIntervalSince(window?.start ?? today))
        return VStack(alignment: .leading, spacing: 6) {
            Text("今日还剩 \(remaining / 60) 小时 \(remaining % 60) 分").font(.caption)
            ProgressView(value: min(elapsed, window?.duration ?? 1), total: window?.duration ?? 1)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    private var missionCard: some View {
        HUDCard(.mission, scheme: scheme) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Label("今日主线", systemImage: "flag.fill").font(.headline)
                    Spacer()
                    Button("任务日志") { sheet = .history }.font(.subheadline)
                }
                if let mission = store.current {
                    Text(mission.title).font(.title2.bold())
                    if !mission.next.isEmpty { Text(mission.next).font(.body) }
                    if !mission.acceptance.isEmpty { Text("验收 · " + mission.acceptance).font(.subheadline) }
                    if mission.status == .blocked { Label(mission.obstacle, systemImage: "pause.circle") }
                    if !mission.assumption.isEmpty && !mission.verified {
                        Label("共同前提待核实", systemImage: "questionmark.circle")
                    }
                    HStack {
                        Text(mission.status.rawValue)
                        Spacer()
                        if let margin = mission.margin(on: today) {
                            Label("时间余量 \(margin) 天", systemImage: "hourglass")
                                .foregroundStyle(margin < 0 ? Color.red : HUDTheme.missionText)
                        }
                    }.font(.subheadline.weight(.semibold))
                    HStack {
                        Button("协战") { sheet = .crew }.buttonStyle(.bordered)
                        Spacer()
                        Button { sheet = .mission } label: {
                            Text(mission.finishedAt == nil ? "推进 / 验收" : "查看复盘").foregroundStyle(.white)
                        }
                            .buttonStyle(.borderedProminent).tint(HUDTheme.missionText)
                    }
                } else {
                    Text("今天最值得推进什么？").font(.title2.bold())
                    Button { sheet = .mission } label: { Text("设定主线").foregroundStyle(.white) }
                        .buttonStyle(.borderedProminent).tint(HUDTheme.missionText)
                }
            }.foregroundStyle(HUDTheme.missionText)
        }
    }

    private var checkCard: some View {
        HUDCard(.survival, scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                shortcut("角色状态", value: "今日自评", icon: "heart") { sheet = .check }
                if let check = store.data.days[HUDStore.dayKey(today)] {
                    HStack(spacing: 12) {
                        meter("生命", check.health, .pink)
                        meter("体力", check.energy, .green)
                        meter("精神", check.focus, .blue)
                    }
                    if check.plan != .unset { Text(check.plan.rawValue + (check.training.isEmpty ? "" : " · " + check.training)).font(.footnote) }
                } else {
                    Text("生命、体力和精神还未记录").font(.subheadline)
                }
            }.foregroundStyle(HUDTheme.survivalText)
        }
    }

    private var wealthLabel: String {
        guard store.data.monthlyCost > 0 else { return "设定保命垫" }
        return (store.data.reserve / store.data.monthlyCost).formatted(.number.precision(.fractionLength(1))) + " 个月"
    }

    private func shortcut(_ title: String, value: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
                Text(value).font(.subheadline)
                Image(systemName: "chevron.right").font(.caption)
            }.frame(minHeight: 32).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func meter(_ title: String, _ value: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(title) \(value)/5").font(.caption.weight(.semibold))
            ProgressView(value: Double(value), total: 5).tint(color)
                .accessibilityHidden(true)
        }
    }
}

struct MissionEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: Mission

    var body: some View {
        Form {
            Section("通关条件") {
                TextField("主线标题", text: $draft.title)
                TextField("今天的下一步", text: $draft.next, axis: .vertical)
                TextField("怎样算通过 / 谁验收", text: $draft.acceptance, axis: .vertical)
                TextField("共同前提（选填）", text: $draft.assumption)
                if !draft.assumption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Toggle("已核实前提", isOn: $draft.verified)
                }
            }
            Section("时间余量") {
                Toggle("设截止日", isOn: Binding(get: { draft.deadline != nil },
                                                   set: { draft.deadline = $0 ? Date() : nil }))
                if let deadline = draft.deadline {
                    DatePicker("截止日", selection: Binding(get: { draft.deadline ?? deadline },
                                                             set: { draft.deadline = $0 }), displayedComponents: .date)
                    Stepper("发现与补救 \(draft.recoveryDays) 天", value: $draft.recoveryDays, in: 0...365)
                    Text("包含外部响应、排队和缓冲。").font(.footnote)
                }
            }
            Section("进度与复盘") {
                Picker("状态", selection: $draft.status) {
                    ForEach(Mission.Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if draft.status == .blocked { TextField("卡在哪一步？", text: $draft.obstacle) }
                TextField("下次会改变哪一步？", text: $draft.reflection, axis: .vertical)
                ForEach(Mission.Gain.allCases) { gain in
                    Toggle(gain.rawValue, isOn: Binding(get: { draft.gains.contains(gain) }, set: {
                        if $0 { draft.gains.insert(gain) } else { draft.gains.remove(gain) }
                    }))
                }
            }
        }
        .navigationTitle("主线")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save).disabled(!valid)
            }
        }
        .onChange(of: draft.assumption) { _, _ in draft.verified = false }
    }

    private var valid: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (draft.status != .passed || !draft.acceptance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        (draft.status != .blocked || !draft.obstacle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func save() {
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.status == .passed || draft.status == .closed { draft.finishedAt = draft.finishedAt ?? Date() }
        else { draft.finishedAt = nil }
        if store.save(draft) { dismiss() }
    }
}

struct MissionHistory: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("三种经验") {
                ForEach(Mission.Gain.allCases) { gain in
                    LabeledContent(gain.rawValue, value: "\(store.data.missions.filter { $0.finishedAt != nil && $0.gains.contains(gain) }.count)")
                }
            }
            Section("任务") {
                ForEach(store.data.missions) { mission in
                    NavigationLink {
                        MissionEditor(draft: mission)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mission.title)
                            Text(mission.status.rawValue).font(.caption).foregroundStyle(.secondary)
                            if !mission.reflection.isEmpty { Text(mission.reflection).font(.subheadline) }
                        }
                    }
                    .swipeActions {
                        Button("置为主线") {
                            if store.update({ $0.selectedMissionID = mission.id }) { dismiss() }
                        }.tint(.blue)
                    }
                }
                NavigationLink("新建主线") { MissionEditor(draft: Mission()) }
            }
        }
        .navigationTitle("任务日志")
        .toolbar { Button("关闭") { dismiss() } }
    }
}

private struct CheckEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let day: Date
    @State var draft: DailyCheck

    var body: some View {
        Form {
            Section("自评") {
                Stepper("生命 \(draft.health)/5", value: $draft.health, in: 1...5)
                Stepper("体力 \(draft.energy)/5", value: $draft.energy, in: 1...5)
                Stepper("精神 \(draft.focus)/5", value: $draft.focus, in: 1...5)
            }
            Section("训练与恢复") {
                Picker("计划", selection: $draft.plan) {
                    ForEach(DailyCheck.Plan.allCases) { Text($0.rawValue).tag($0) }
                }
                if draft.plan == .training {
                    ForEach(["深蹲", "推肩", "俯卧撑", "单臂划船", "空击"], id: \.self) { name in
                        let binding = Binding(get: { draft.exerciseCounts?[name] ?? 0 }, set: { count in
                            var counts = draft.exerciseCounts ?? [:]
                            counts[name] = count
                            draft.exerciseCounts = counts
                        })
                        Stepper("\(name) \(binding.wrappedValue) 组", value: binding, in: 0...20)
                    }
                }
                TextField("今天做了什么？", text: $draft.training, axis: .vertical)
            }
            Section("最近七天") {
                ForEach(0..<7) { offset in
                    if let date = Calendar.current.date(byAdding: .day, value: -offset, to: day) {
                        let previous = store.data.days[HUDStore.dayKey(date)]
                        LabeledContent(date.formatted(.dateTime.month().day()),
                                       value: previous?.plan.rawValue ?? "未记录")
                    }
                }
            }
        }
        .navigationTitle("角色状态")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if store.update({ $0.days[HUDStore.dayKey(day)] = draft }) { dismiss() }
                }
            }
        }
    }
}

private struct FinanceEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State var reserve: Double
    @State var cost: Double

    var body: some View {
        Form {
            Section("用同一种货币填写") {
                LabeledContent("可用储备") {
                    TextField("0", value: $reserve, format: .number).keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("每月基本开销") {
                    TextField("0", value: $cost, format: .number).keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
            if cost > 0 && (reserve / cost).isFinite {
                LabeledContent("保命垫", value: (reserve / cost).formatted(.number.precision(.fractionLength(1))) + " 个月")
            }
        }
        .navigationTitle("财富")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if store.update({ $0.reserve = reserve; $0.monthlyCost = cost }) { dismiss() }
                }.disabled(!reserve.isFinite || !cost.isFinite || reserve < 0 || cost < 0 ||
                           (cost > 0 && !(reserve / cost).isFinite))
            }
        }
    }
}

private struct CrewList: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let mission: Mission

    var body: some View {
        List {
            Section {
                ForEach(store.data.crew.filter { $0.missionID == mission.id }) { item in
                    NavigationLink {
                        CrewEditor(draft: item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                            Text([item.owner, item.state.rawValue].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink("添加协战任务") { CrewEditor(draft: CrewTask(missionID: mission.id)) }
            } header: { Text(mission.title) }
            footer: { Text("状态由你更新。可附上 Agent 会话、PR 或 CI 结果链接。") }
        }
        .navigationTitle("协战")
        .toolbar { Button("关闭") { dismiss() } }
    }
}

private struct CrewEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: CrewTask

    private var link: URL? {
        guard let url = URL(string: draft.reference.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    var body: some View {
        Form {
            TextField("子任务", text: $draft.title)
            TextField("Agent 或协作者", text: $draft.owner)
            Picker("状态", selection: $draft.state) {
                ForEach(CrewTask.State.allCases) { Text($0.rawValue).tag($0) }
            }
            TextField("成果链接（选填）", text: $draft.reference)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            if let link { Link("打开成果", destination: link) }
        }
        .navigationTitle("协战任务")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if store.update({ data in
                        if let index = data.crew.firstIndex(where: { $0.id == draft.id }) {
                            data.crew[index] = draft
                        } else { data.crew.append(draft) }
                        if draft.state != .review { data.readIDs.remove("review-\(draft.id)") }
                    }) { dismiss() }
                }.disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                           (!draft.reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && link == nil))
            }
        }
    }
}

private struct TipView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let day: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("当前锦囊", systemImage: "sparkles").font(.headline)
            Text(store.tip(on: day)).font(.title3)
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        .toolbar { Button("关闭") { dismiss() } }
        .presentationDetents([.medium])
    }
}
