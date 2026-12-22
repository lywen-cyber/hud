import Combine
import SwiftUI

struct TodayView: View {
    let openGuide: () -> Void
    let openMessages: () -> Void
    @EnvironmentObject private var store: HUDStore
    @Environment(\.colorScheme) private var scheme
    @State private var today = Date()
    @State private var scrollID: String?
    @State private var sheet: Panel?
    @AppStorage("starter.complete") private var starterComplete = false
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    enum Panel: String, Identifiable {
        case mission, history, check, finance, crew, tip, muse, starter, wallet, book, appearance
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("EARTH ONLINE  /  OUCEF")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .tracking(1.6).foregroundStyle(ExpeditionStyle.mint)
                        Text("今日面板").font(.system(size: 32, weight: .bold))
                            .foregroundStyle(ExpeditionStyle.ink)
                    }
                    Spacer()
                    Button { sheet = .appearance } label: {
                        Image(systemName: "circle.lefthalf.filled").font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .foregroundStyle(ExpeditionStyle.muted)
                            .background(ExpeditionStyle.panel, in: Circle())
                    }.accessibilityLabel("切换主题")
                    Button { sheet = .muse } label: {
                        Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .foregroundStyle(ExpeditionStyle.mint)
                            .background(ExpeditionStyle.panel, in: Circle())
                    }.accessibilityLabel("Muse 协作")
                }
                // Restored HUD Lite board: wallet strip + day progress
                HUDWalletStrip(sheet: $sheet, now: today)
                HUDProgressBar(now: today)
                missionScene
                if !starterComplete {
                    Button { sheet = .starter } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "compass.drawing").font(.title2)
                                .foregroundStyle(ExpeditionStyle.gold)
                                .frame(width: 48, height: 48)
                                .background(ExpeditionStyle.gold.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("新手任务 · 30 分钟").font(.headline).foregroundStyle(ExpeditionStyle.ink)
                                Text("选山、倒推、划红线，写出你的第一条主线。")
                                    .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(ExpeditionStyle.gold)
                        }.padding(15).expeditionPanel()
                    }.buttonStyle(.plain)
                }
                statusPanel
                // Restored HUD Lite board: will, fitness, wealth, cognition, feed
                HUDBoardSection(sheet: $sheet, now: today, openMessages: openMessages)
                    .id("hudboard")
                HStack(spacing: 12) {
                    miniPanel("保命垫", detail: wealthLabel, icon: "shield.lefthalf.filled", color: ExpeditionStyle.gold) { sheet = .finance }
                    miniPanel("任务日志", detail: "记录与复盘", icon: "book.closed.fill", color: ExpeditionStyle.mint) { sheet = .history }
                }
                Button(action: openGuide) {
                    HStack(spacing: 12) {
                        Image(systemName: "map.fill").foregroundStyle(ExpeditionStyle.mint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("生存指南").font(.headline).foregroundStyle(ExpeditionStyle.ink)
                            Text("速通卡 · 八章攻略 · 工具箱").font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(ExpeditionStyle.muted)
                    }.padding(16).expeditionPanel()
                }.buttonStyle(.plain)
                Button { sheet = .tip } label: {
                    Label("今日锦囊", systemImage: "lightbulb.fill").font(.subheadline.weight(.semibold))
                        .foregroundStyle(ExpeditionStyle.gold)
                }
            }.padding(18)
        }
        .safeAreaPadding(.top, 3)
        .scrollPosition(id: $scrollID, anchor: .top)
        .onReceive(timer) { today = $0 }
        .onAppear {
            today = Date()
            // Screenshot helper: --hud jumps straight to the restored HUD board.
            if CommandLine.arguments.contains("--hud") { scrollID = "hudboard" }
        }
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
                case .starter: StarterQuestView()
                case .wallet: WalletEditor(gold: store.data.gold, diamonds: store.data.diamonds, will: store.data.willFilled)
                case .book: CognitionEditor()
                case .appearance: AppearanceView()
                }
            }
        }
    }

    private var missionScene: some View {
        let mission = store.current
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [ExpeditionStyle.sceneTop, ExpeditionStyle.sceneBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            ExpeditionArt().frame(height: 215).frame(maxHeight: .infinity, alignment: .bottom)
            LinearGradient(colors: [ExpeditionStyle.sceneShade.opacity(0.95), ExpeditionStyle.sceneShade.opacity(0.55), .clear],
                           startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "flag.fill")
                    Text("主线任务").tracking(1)
                }.font(.system(size: 11, weight: .bold)).foregroundStyle(ExpeditionStyle.gold)
                Text(mission?.title ?? "选择今天的主线")
                    .font(.system(size: 25, weight: .bold)).foregroundStyle(ExpeditionStyle.sceneInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(mission?.next.isEmpty == false ? mission!.next : "确定目标与验收条件，开始推进。")
                    .font(.subheadline).foregroundStyle(ExpeditionStyle.sceneMuted)
                    .lineLimit(3)
                Spacer(minLength: 20)
                HStack(spacing: 12) {
                    Button { sheet = .mission } label: {
                        Label(mission == nil ? "设定主线" : "查看 / 编辑", systemImage: "arrow.right")
                            .font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.background)
                            .padding(.horizontal, 16).padding(.vertical, 11)
                            .background(ExpeditionStyle.mint, in: Capsule())
                    }
                    if let mission, mission.finishedAt == nil {
                        Button("收尾") {
                            var finished = mission
                            finished.status = .closed
                            finished.finishedAt = Date()
                            _ = store.save(finished)
                        }
                        .font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.sceneInk)
                    }
                }
            }.padding(19)
        }
        .frame(minHeight: 225)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(ExpeditionStyle.line, lineWidth: 1))
    }

    private var statusPanel: some View {
        let check = store.data.days[HUDStore.dayKey(today)]
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("角色状态", systemImage: "waveform.path.ecg").font(.headline)
                    .foregroundStyle(ExpeditionStyle.ink)
                Spacer()
                Button(check == nil ? "开始自评" : "更新") { sheet = .check }
                    .font(.caption.bold()).foregroundStyle(ExpeditionStyle.mint)
            }
            HStack(alignment: .top, spacing: 14) {
                stat("生命", value: check?.health, color: ExpeditionStyle.adaptive("A73B51", "F28A97"))
                stat("体力", value: check?.energy, color: ExpeditionStyle.mint)
                stat("精神", value: check?.focus, color: ExpeditionStyle.adaptive("285EA8", "8BB5F5"))
            }
        }.padding(17).expeditionPanel()
    }

    private func stat(_ name: String, value: Int?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name).font(.caption.weight(.semibold)).foregroundStyle(ExpeditionStyle.muted)
                Spacer(minLength: 0)
                Text(value.map { "\($0)/5" } ?? "—").font(.caption.monospacedDigit()).foregroundStyle(color)
            }
            HStack(spacing: 3) {
                ForEach(0..<5) { i in
                    Capsule().fill(i < (value ?? 0) ? color : ExpeditionStyle.line).frame(height: 5)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private func miniPanel(_ title: String, detail: String, icon: String, color: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(color)
                Text(title).font(.headline).foregroundStyle(ExpeditionStyle.ink)
                Text(detail).font(.caption).foregroundStyle(ExpeditionStyle.muted)
            }.padding(15).expeditionPanel()
        }.buttonStyle(.plain)
    }

    private var wealthLabel: String {
        guard store.data.monthlyCost > 0 else { return "设定储备" }
        return (store.data.reserve / store.data.monthlyCost).formatted(.number.precision(.fractionLength(1))) + " 个月"
    }
}

struct MissionEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: Mission
    @State private var details = false
    @State private var settings = false
    @State private var busy = false
    @State private var error = ""
    // AI整理结果先放这里预览确认，不直接覆盖用户已填内容。
    @State private var preview: RouterDraft?
    private let isNew: Bool

    init(draft: Mission) {
        _draft = State(initialValue: draft)
        isNew = draft.title.isEmpty
    }

    var body: some View {
        Form {
            Section(isNew ? "一句话创建任务" : "主线") {
                TextField("想完成什么？直接说一句话", text: $draft.title, axis: .vertical)
                    .lineLimit(2...6).disabled(busy)
                if isNew {
                    Button {
                        if OpenRouterKey.read().isEmpty { settings = true }
                        else { Task { await organizePreview() } }
                    } label: {
                        if busy { ProgressView() }
                        else { Label("GPT-4o mini 整理预览", systemImage: "sparkles") }
                    }
                    .disabled(busy || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("AI（openai/gpt-4o-mini）会整理下一步和验收条件，结果先预览确认，不会覆盖你已填的内容。也可以直接保存。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            if preview != nil {
                Section("AI 整理预览") {
                    TextField("目标", text: previewBinding(\.title), axis: .vertical)
                    TextField("今天的下一步", text: previewBinding(\.next), axis: .vertical)
                    TextField("怎样算通过 / 谁验收", text: previewBinding(\.acceptance), axis: .vertical)
                    TextField("共同前提", text: previewBinding(\.assumption), axis: .vertical)
                    Text("可以先改再采用。AI 留空的项不会覆盖你已填的内容；放弃预览则保留原文。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("采用预览并保存") { adoptPreview() }
                        .disabled(busy || (preview?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false && draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    Button("放弃预览", role: .destructive) { preview = nil }
                        .disabled(busy)
                }
            }
            Section {
                DisclosureGroup("任务详情（选填）", isExpanded: $details) {
                    TextField("今天的下一步", text: $draft.next, axis: .vertical)
                    TextField("怎样算通过 / 谁验收", text: $draft.acceptance, axis: .vertical)
                    TextField("共同前提", text: $draft.assumption)
                    if !draft.assumption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Toggle("已核实前提", isOn: $draft.verified)
                    }
                    Toggle("设截止日", isOn: Binding(get: { draft.deadline != nil },
                                                       set: { draft.deadline = $0 ? Date() : nil }))
                    if let deadline = draft.deadline {
                        DatePicker("截止日", selection: Binding(get: { draft.deadline ?? deadline },
                                                                 set: { draft.deadline = $0 }), displayedComponents: .date)
                        Stepper("发现与补救 \(draft.recoveryDays) 天", value: $draft.recoveryDays, in: 0...365)
                    }
                    Picker("状态", selection: $draft.status) {
                        ForEach(Mission.Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if draft.status == .blocked { TextField("卡在哪一步？", text: $draft.obstacle) }
                    TextField("下次会改变哪一步？", text: $draft.reflection, axis: .vertical)
                }
            }
        }
        .navigationTitle(isNew ? "新任务" : "编辑主线")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(!valid || busy) }
        }
        .sheet(isPresented: $settings) { NavigationStack { OpenRouterSettings() } }
        .interactiveDismissDisabled(busy)
        .onChange(of: draft.assumption) { _, _ in draft.verified = false }
    }

    private var valid: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (draft.status != .passed || !draft.acceptance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        (draft.status != .blocked || !draft.obstacle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func previewBinding(_ keyPath: WritableKeyPath<RouterDraft, String>) -> Binding<String> {
        Binding(get: { preview?[keyPath: keyPath] ?? "" },
                set: { preview?[keyPath: keyPath] = $0 })
    }

    @MainActor private func organizePreview() async {
        guard !busy else { return }
        busy = true
        error = ""
        defer { busy = false }
        do {
            preview = try await OpenRouterClient.organize(draft.title)
        } catch { self.error = error.localizedDescription }
    }

    private func adoptPreview() {
        guard let preview else { return }
        // Only non-empty AI fields replace the draft, so details the
        // user already filled in survive an empty AI answer.
        if !preview.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.title = preview.title
        }
        if !preview.next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.next = preview.next
        }
        if !preview.acceptance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.acceptance = preview.acceptance
        }
        if !preview.assumption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.assumption = preview.assumption
            draft.verified = false
        }
        guard valid else {
            error = "还不能保存：状态为已验收需要验收条件，卡住了需要写卡点。预览已保留，补齐后再采用。"
            return
        }
        if save() { self.preview = nil }
        // On save failure the preview and the original text both stay,
        // and save() has already set the error message.
    }

    @discardableResult
    private func save() -> Bool {
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.status == .passed || draft.status == .closed { draft.finishedAt = draft.finishedAt ?? Date() }
        else { draft.finishedAt = nil }
        if store.save(draft) {
            error = ""
            dismiss()
            return true
        }
        error = "保存失败，内容未丢失。请检查本机存储后重试。"
        return false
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
