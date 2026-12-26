import Combine
import SwiftUI

struct TodayView: View {
    var toolsMode = false
    @EnvironmentObject private var store: HUDStore
    @Environment(\.hudTabBarClearance) private var tabBarClearance
    @State private var today = Date()
    @State private var sheet: Panel?
    @State private var showingGuide = false
    @State private var showAllSignals = false
    @State private var missionChat: Mission?
    /// 今日任务链卡里正在新建/编辑的步骤；保存后直接写回主线并落盘。
    @State private var editingChainStep: MissionStep?
    @AppStorage("starter.complete") private var starterComplete = false
    /// The signed-in Apple account, for the top-bar avatar. Loaded
    /// from the Keychain on appear and whenever a sheet closes
    /// (sign-in/out happens inside the AI & Sync sheet).
    @State private var avatarAccount: AppleAccount?
    /// Current theme + day window, for the 外观 row's detail line.
    @AppStorage("appearance.theme") private var theme = AppTheme.light
    @AppStorage(DayWindow.startKey) private var dayStart = DayWindow.defaultStart
    @AppStorage(DayWindow.endKey) private var dayEnd = DayWindow.defaultEnd
    /// UI 测试时关掉（见 TestTimers）：60 秒一跳，只在跨天时写 state。
    /// 10 秒一跳会让整个今日页每 10 秒全量重算一次；日期本身只在跨天
    /// 时变，时钟和进度条各有自己的 60 秒定时器（HUDWalletStrip /
    /// HUDProgressBar），不用这里每跳都写 state 来推着走。
    private let timer = Timer.publish(every: TestTimers.disabled ? 3600 : 60, on: .main, in: .common).autoconnect()

    enum Panel: String, Identifiable {
        case mission, newMission, history, check, fitness, finance, crew, tip, muse, starter, wallet, book, appearance, privacy
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if toolsMode {
                    toolsContent
                } else {
                    todayContent
                }
            }
            .padding(18)
            // P1-4: the floating tab bar covers the last card; give the
            // Tools scroll content the same bottom clearance the chat
            // and chapter pages use, so 添加书目 can scroll above it.
            .padding(.bottom, toolsMode ? tabBarClearance : 0)
        }
        .safeAreaPadding(.top, 3)
        .onReceive(timer) { date in
            if !Calendar.current.isDate(date, inSameDayAs: today) { today = date }
        }
        .onAppear {
            today = Date()
            avatarAccount = AppleAccountStore.load()
        }
        .onChange(of: sheet) { _, newValue in
            if newValue == nil { avatarAccount = AppleAccountStore.load() }
        }
        .sheet(item: $sheet) { panel in
            NavigationStack {
                switch panel {
                case .mission:
                    MissionEditor(draft: store.current ?? Mission(),
                                  isNew: store.current == nil)
                case .newMission: MissionEditor(draft: Mission(), isNew: true)
                case .history: MissionHistory()
                case .check: CheckEditor(day: today, draft: store.data.days[HUDStore.dayKey(today)] ?? DailyCheck())
                case .fitness:
                    // 打卡 from the fitness board: preset plan to 训练 so
                    // the exercise steppers are visible right away.
                    CheckEditor(day: today, draft: fitnessDraft)
                case .finance: FinanceEditor(reserve: store.data.reserve, cost: store.data.monthlyCost)
                case .crew:
                    if let mission = store.current { CrewList(mission: mission) }
                case .tip: TipView(day: today)
                case .muse: MuseView()
                case .starter: StarterQuestView()
                case .wallet: WalletEditor(gold: store.data.gold, diamonds: store.data.diamonds, will: store.data.willFilled)
                case .book: CognitionEditor()
                case .appearance: AppearanceView()
                case .privacy: PrivacyView()
                }
            }
        }
        // GuideView brings its own NavigationStack, so it gets its own
        // sheet instead of the NavigationStack-wrapped panel sheet.
        .sheet(isPresented: $showingGuide) {
            GuideView(showsCloseButton: true)
                // A sheet has no floating tab bar, so no clearance.
                .environment(\.hudTabBarClearance, 0)
        }
        .sheet(item: $missionChat) { mission in
            NavigationStack { ChatView(missionID: mission.id) }
        }
        .sheet(item: $editingChainStep) { step in
            NavigationStack {
                MissionStepEditor(
                    step: step,
                    onDelete: store.current?.steps.contains(where: { $0.id == step.id }) == true ? {
                        guard var mission = store.current else { return }
                        mission.steps.removeAll(where: { $0.id == step.id })
                        _ = store.save(mission, select: true)
                    } : nil
                ) { updated in
                    guard var mission = store.current else { return }
                    if let i = mission.steps.firstIndex(where: { $0.id == updated.id }) {
                        mission.steps[i] = updated
                    } else {
                        mission.steps.append(updated)
                    }
                    _ = store.save(mission, select: true)
                }
            }
        }
        .sheet(isPresented: $showAllSignals) {
            NavigationStack { AllSignalsView() }
        }
    }

    private struct TodayItem: Identifiable {
        enum Action {
            case alert(HUDStore.Alert)
        }

        let id: String
        let title: String
        let detail: String
        let button: String
        let overdue: Bool
        let action: Action
    }

    private var activeMission: Mission? {
        guard let mission = store.current, mission.finishedAt == nil else { return nil }
        return mission
    }

    private var nextTitle: String {
        guard let mission = activeMission else {
            return store.current == nil ? "设定第一条主线" : "设定下一条主线"
        }
        if !mission.assumption.isEmpty && !mission.verified { return "验证共同前提" }
        if mission.status == .blocked { return "处理当前卡点" }
        return mission.next.isEmpty ? "写下今天的下一步" : mission.next
    }

    private var nextDetail: String {
        guard let mission = activeMission else {
            return "写下一个明确目标，今天就能开始推进。"
        }
        if !mission.assumption.isEmpty && !mission.verified { return mission.assumption }
        if mission.status == .blocked { return mission.obstacle }
        return mission.title
    }

    private var pendingAlerts: [HUDStore.Alert] {
        store.alerts(on: today).filter { !store.data.readIDs.contains($0.id) }
    }

    private var pendingCount: Int {
        pendingAlerts.count
    }

    private var priorityItems: [TodayItem] {
        let alerts = pendingAlerts.sorted { priority($0) < priority($1) }.map { alert in
            let overdue = isOverdue(alert)
            return TodayItem(id: alert.id, title: alert.title, detail: alert.detail,
                             button: overdue ? "调整截止日" : "处理",
                             overdue: overdue, action: .alert(alert))
        }
        // Training is the fourth fixed action on Today, so show at most three signals here.
        return Array(alerts.prefix(3))
    }

    private func priority(_ alert: HUDStore.Alert) -> Int {
        if isOverdue(alert) { return 0 }
        if alert.isCrewReview { return 1 }
        if alert.title == "主线卡住了" { return 2 }
        return 3
    }

    private func isOverdue(_ alert: HUDStore.Alert) -> Bool {
        guard let deadline = store.data.missions.first(where: { $0.id == alert.missionID })?.deadline
        else { return false }
        return Calendar.current.startOfDay(for: deadline) < Calendar.current.startOfDay(for: today)
    }

    /// The morning brief from the single source (Worker text when
    /// cached for today, else the local four lines). The "本机版" badge
    /// shows when it is the on-device fallback.
    private var briefCard: some View {
        let brief = MorningBrief.lines(store: store, on: today)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("晨间简报", systemImage: "sunrise.fill")
                    .font(.headline).foregroundStyle(ExpeditionStyle.mintText)
                if brief.source == .local {
                    Text("本机版")
                        .font(.caption.bold())
                        .foregroundStyle(ExpeditionStyle.muted)
                }
            }
            ForEach(brief.lines, id: \.self) { sentence in
                MarkdownText(text: sentence, font: .subheadline)
                    .foregroundStyle(ExpeditionStyle.ink)
                    .lineLimit(2)
            }
            Text(dateLine)
                .font(.caption)
                .foregroundStyle(ExpeditionStyle.muted)
            if brief.source == .local && MorningBrief.remoteUnreachable {
                Text("远端没连上。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .expeditionPanel()
    }

    /// Date line under the morning brief: the card already says
    /// 晨间简报, so a date is all the extra header needed — no
    /// second title.
    private var dateLine: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f.string(from: today)
    }

    private func stepIcon(_ state: MissionStep.State) -> String {
        switch state {
        case .pending: return "circle"
        case .running: return "play.circle.fill"
        case .waitingConfirm: return "hand.raised.circle.fill"
        case .done: return "checkmark.circle.fill"
        case .blocked: return "exclamationmark.circle.fill"
        }
    }

    private var todayContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("今日")
                .font(.title2.bold()).foregroundStyle(ExpeditionStyle.ink)

            Button {
                sheet = activeMission == nil
                    ? (store.current == nil ? .mission : .newMission) : .mission
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(nextTitle)
                        .font(.title.bold()).foregroundStyle(ExpeditionStyle.sceneInk)
                        .lineLimit(3)
                    Text(nextDetail)
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.sceneMuted)
                        .lineLimit(2)
                    Label("现在处理", systemImage: "arrow.right")
                        .font(.subheadline.bold())
                        .foregroundStyle(ExpeditionStyle.background)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(ExpeditionStyle.mintFill, in: Capsule())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(
                    LinearGradient(colors: [ExpeditionStyle.sceneTop, ExpeditionStyle.sceneBottom],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today-next-action")

            briefCard

            if let mission = store.current {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("任务链 · \(mission.title)", systemImage: "list.number")
                            .font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.ink)
                        Spacer()
                        Text("\(mission.doneStepCount)/\(mission.steps.count)")
                            .font(.caption.monospacedDigit()).foregroundStyle(ExpeditionStyle.muted)
                    }
                    ProgressView(value: Double(mission.doneStepCount),
                                 total: Double(max(1, mission.steps.count)))
                        .tint(ExpeditionStyle.mint)
                    if let run = store.data.runs.last(where: { $0.missionID == mission.id }) {
                        Text("执行：\(run.state.title)")
                            .font(.caption.bold()).foregroundStyle(ExpeditionStyle.ink)
                        if let reason = run.blockedReason {
                            Text(reason).font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        }
                        if run.state == .waitingConfirm, let stepID = run.currentStepID,
                           let step = mission.steps.first(where: { $0.id == stepID }) {
                            Text("确认执行「\(step.title)」")
                                .font(.caption).foregroundStyle(ExpeditionStyle.ink)
                            Button("确认这一步") {
                                store.executor.approve(runID: run.id, stepID: stepID)
                            }
                            .foregroundStyle(ExpeditionStyle.mintText)
                        }
                        if run.state == .running {
                            Button("停止执行") { store.executor.cancel(runID: run.id) }
                                .foregroundStyle(ExpeditionStyle.mintText)
                        }
                    }
                    if mission.steps.isEmpty {
                        Text("还没有步骤，点下面加一个。")
                            .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                    }
                    ForEach(Array(mission.steps.enumerated()), id: \.element.id) { index, step in
                        Button { editingChainStep = step } label: {
                            HStack(spacing: 8) {
                                Image(systemName: stepIcon(step.state))
                                    .font(.caption)
                                    .foregroundStyle(step.state == .blocked ? Color.red : ExpeditionStyle.mint)
                                Text("\(index + 1). \(step.title)")
                                    .font(.caption)
                                    .foregroundStyle(step.state == .done
                                                     ? ExpeditionStyle.muted : ExpeditionStyle.ink)
                                    .strikethrough(step.state == .done)
                                Spacer()
                                Text(step.state.rawValue)
                                    .font(.caption2).foregroundStyle(ExpeditionStyle.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("编辑步骤 \(step.title.isEmpty ? "未命名" : step.title)")
                        if !step.note.isEmpty {
                            Text(step.note)
                                .font(.caption2)
                                .foregroundStyle(ExpeditionStyle.muted)
                                .textSelection(.enabled)
                        }
                    }
                    if let source = store.data.ideas.first(where: { $0.id == mission.sourceIdeaID }) {
                        Text("来自灵感：\(source.text.prefix(40))")
                            .font(.caption2).foregroundStyle(ExpeditionStyle.muted)
                    }
                    Button { editingChainStep = MissionStep() } label: {
                        Label("添加步骤", systemImage: "plus")
                            .font(.caption.bold()).foregroundStyle(ExpeditionStyle.mintText)
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("today-chain-add-step")
                    Button {
                        missionChat = mission
                    } label: {
                        Label("进任务对话", systemImage: "bubble.left.and.bubble.right")
                            .font(.caption.bold()).foregroundStyle(ExpeditionStyle.mintText)
                            .frame(minHeight: 44)
                    }
                }
                .padding(16)
                .expeditionPanel()
                .accessibilityIdentifier("today-mission-chain")
            }

            if !priorityItems.isEmpty {
                GroupHeader(title: "待处理 · 按紧急程度", dot: ExpeditionStyle.mint,
                            count: "\(priorityItems.count)/\(pendingCount)")
                ForEach(priorityItems) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.subheadline.bold())
                                .foregroundStyle(item.overdue ? Color.red : ExpeditionStyle.ink)
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(item.overdue ? Color.red : ExpeditionStyle.muted)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Button(item.button) { handle(item) }
                            .font(.caption.bold())
                            .frame(minWidth: 70, minHeight: 44)
                            .foregroundStyle(item.overdue ? Color.red : ExpeditionStyle.mintText)
                    }
                    .padding(12)
                    .expeditionPanel()
                }
            }

            // Today shows at most three signals inline; the rest live
            // behind this entry point.
            if !store.alerts(on: today).isEmpty {
                Button {
                    showAllSignals = true
                } label: {
                    HStack {
                        Label("查看全部信号", systemImage: "tray.full.fill")
                            .font(.subheadline.bold())
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(ExpeditionStyle.mint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .expeditionPanel()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today-view-all-signals")
            }

            HUDBoardSection(sheet: $sheet, now: today)
        }
    }

    private var toolsContent: some View {
        // Group-header counts are the items listed under each header
        // (钱包 2: strip + 保命垫; 指南 3; 角色 2: progress + status;
        // 历史 1; 隐私 1). 书目 and 训练 carry real progress instead.
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                AvatarTopBarButton(account: avatarAccount) { sheet = .muse }
            }
            GroupHeader(title: "钱包", dot: ExpeditionStyle.gold, count: nil)
            HUDWalletStrip(sheet: $sheet)
            miniPanel("保命垫", detail: wealthLabel, icon: "shield.lefthalf.filled",
                      color: ExpeditionStyle.gold) { sheet = .finance }
            GroupHeader(title: "指南", dot: ExpeditionStyle.mint, count: "\(GuidePanel.allCases.count) 项")
            ForEach(GuidePanel.allCases) { panel in
                let config = guideConfig(for: panel)
                miniPanel(config.title, detail: config.detail, icon: config.icon,
                          color: config.color, action: config.action)
            }
            GroupHeader(title: "书目", dot: ExpeditionStyle.sky,
                        count: "\(booksProgress.read)/\(booksProgress.total)")
            CognitionBoardCard(sheet: $sheet)
            GroupHeader(title: "角色", dot: ExpeditionStyle.mint.opacity(0.55), count: nil)
            HUDProgressBar()
            statusPanel
            GroupHeader(title: "训练", dot: ExpeditionStyle.sky,
                        count: "\(trainingProgress.done)/\(trainingProgress.total)")
            miniPanel("训练打卡", detail: "深蹲 · 推肩 · 俯卧撑 · 划船", icon: "dumbbell.fill",
                      color: ExpeditionStyle.mint) { sheet = .fitness }
            GroupHeader(title: "历史", dot: ExpeditionStyle.gold.opacity(0.6), count: nil)
            miniPanel("任务日志", detail: "记录与复盘", icon: "book.closed.fill",
                      color: ExpeditionStyle.mint) { sheet = .history }
            GroupHeader(title: "设置", dot: ExpeditionStyle.mint, count: nil)
            miniPanel("外观", detail: appearanceDetail, icon: "circle.lefthalf.filled",
                      color: ExpeditionStyle.mint) { sheet = .appearance }
            miniPanel("隐私与数据", detail: "权限 · 处理方 · Ou 了解的我", icon: "lock.shield.fill",
                      color: ExpeditionStyle.mint) { sheet = .privacy }
        }
    }

    private func handle(_ item: TodayItem) {
        switch item.action {
        case .alert(let alert):
            guard store.update({
                if !item.overdue { $0.readIDs.insert(alert.id) }
                $0.selectedMissionID = alert.missionID
            }) else { return }
            sheet = alert.isCrewReview ? .crew : .mission
        }
    }

    private var fitnessDraft: DailyCheck {
        var draft = store.data.days[HUDStore.dayKey(today)] ?? DailyCheck()
        draft.plan = .training
        return draft
    }

    /// Books progress for the 书目 group header: read / total.
    private var booksProgress: (read: Int, total: Int) {
        let books = store.data.cognition
        return (books.filter { $0.tag == "已读" }.count, books.count)
    }

    /// Today's training progress for the 训练 group header: sets done / total.
    private var trainingProgress: (done: Int, total: Int) {
        let counts = store.data.days[HUDStore.dayKey(today)]?.exerciseCounts
        let done = TrainingSession.exercises.reduce(0) {
            $0 + min(max(counts?[$1.name] ?? 0, 0), $1.sets)
        }
        return (done, TrainingSession.totalSets)
    }

    private var statusPanel: some View {
        let check = store.data.days[HUDStore.dayKey(today)]
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("角色状态", systemImage: "waveform.path.ecg").font(.headline)
                    .foregroundStyle(ExpeditionStyle.ink)
                Spacer()
                Button(check == nil ? "开始自评" : "更新") { sheet = .check }
                    .font(.footnote.bold()).foregroundStyle(ExpeditionStyle.mintText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            HStack(alignment: .top, spacing: 14) {
                stat("生命", value: check?.health, color: ExpeditionStyle.adaptive("A73B51", "F28A97"))
                stat("体力", value: check?.energy, color: ExpeditionStyle.mintText)
                stat("精神", value: check?.focus, color: ExpeditionStyle.adaptive("285EA8", "8BB5F5"))
            }
        }.padding(16).expeditionPanel()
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
                    Capsule().fill(i < (value ?? 0) ? color : ExpeditionStyle.muted.opacity(0.35)).frame(height: 5)
                }
            }
        }.frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value.map { "\($0)，共 5 格" } ?? "未自评")
    }

    /// The guide panels under 工具 → 指南. The header count
    /// ("\(GuidePanel.allCases.count) 项") is generated from this list,
    /// so adding or removing a panel updates the count.
    private enum GuidePanel: String, CaseIterable, Identifiable {
        case guide, starter, tip
        var id: String { rawValue }
    }

    private func guideConfig(for panel: GuidePanel)
        -> (title: String, detail: String, icon: String, color: Color, action: () -> Void)
    {
        switch panel {
        case .guide:
            return ("生存指南", "章节与搜索", "book.pages.fill", ExpeditionStyle.mint,
                    { showingGuide = true })
        case .starter:
            return (starterComplete ? "查看新手规划" : "新手任务", "从十年后倒推",
                    "flag.fill", ExpeditionStyle.gold, { sheet = .starter })
        case .tip:
            return ("今日锦囊", "每天一句", "sparkles", ExpeditionStyle.mint,
                    { sheet = .tip })
        }
    }

    private func miniPanel(_ title: String, detail: String, icon: String, color: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(ExpeditionStyle.ink)
                        .lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(ExpeditionStyle.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).expeditionPanel()
        }.buttonStyle(.plain)
        .accessibilityIdentifier(title)
    }

    private var wealthLabel: String {
        guard store.data.monthlyCost > 0 else { return "设定储备" }
        return (store.data.reserve / store.data.monthlyCost).formatted(.number.precision(.fractionLength(1))) + " 个月"
    }

    /// Detail line for the 外观 row: current theme + day window.
    private var appearanceDetail: String {
        "\(theme.title) · \(DayWindow.describe(start: dayStart, end: dayEnd))"
    }
}

struct MissionEditor: View {
    /// Pushed from the mission log (not a sheet root): round back
    /// button instead of a 取消 capsule in the leading slot.
    var showBackButton = false
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State var draft: Mission
    @State private var text: String
    @State private var showStatusDetails: Bool
    @State private var settings = false
    @State private var busy = false
    @State private var error = ""
    // AI整理结果先放这里预览确认，不直接覆盖用户已填内容。
    @State private var previewText: String?
    /// 正在新建/编辑的步骤；保存后写回 draft.steps，点主线保存才落盘。
    @State private var editingStep: MissionStep?
    private let isNew: Bool

    private static let labels = ["目标", "下一步", "今天的下一步", "验收", "怎样算通过",
                                 "前提", "共同前提", "卡点", "复盘", "下次会改变哪一步"]

    /// `isNew` is explicit at call sites: guessing from an empty title
    /// would treat editing a title-less history mission as new and
    /// steal the current slot on save.
    init(draft: Mission, isNew: Bool, showBackButton: Bool = false) {
        _draft = State(initialValue: draft)
        // Status + deadline start folded away: a fresh mission shows
        // only its content. A mission that already carries a status or
        // a deadline opens expanded so nothing set is hidden.
        _showStatusDetails = State(initialValue: draft.status != .active || draft.deadline != nil)
        self.isNew = isNew
        self.showBackButton = showBackButton
        _text = State(initialValue: LabeledText.compose([
            ("目标", draft.title), ("下一步", draft.next),
            ("验收", draft.acceptance), ("前提", draft.assumption),
            ("卡点", draft.obstacle), ("复盘", draft.reflection)
        ]))
    }

    var body: some View {
        ExpeditionFormPage {
            if previewText == nil {
            ExpeditionFormCard {
                ExpeditionFormCardTitle(isNew ? "一次写完" : "主线（一次写完）")
                Text("注意项：目标、今天的下一步、怎样算通过 / 谁验收、共同前提；卡住时写卡点，收尾时写复盘。可以分行标注，也可以写成一段，第一行作为标题。")
                    .font(.footnote).foregroundStyle(.secondary)
                ExpeditionField("任务内容") {
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                        .expeditionInput()
                        .disabled(busy)
                        .accessibilityLabel("任务内容，一次写完")
                        .accessibilityHint("注意写清目标、下一步、验收和共同前提")
                }
                if let invalidReason {
                    Text(invalidReason).font(.footnote).foregroundStyle(scheme == .dark ? Color.orange : Color(hex: "9A5B00"))
                }
                if isNew {
                    Button {
                        if !ChatWorkerConfig.isConfigured { settings = true }
                        else { Task { await organizePreview() } }
                    } label: {
                        if busy { ProgressView() }
                        else { Label("AI 整理预览", systemImage: "sparkles") }
                    }
                    .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("AI 会通过你的 Cloudflare Worker 整理下一步和验收条件，结果先预览确认，不会覆盖你已填的内容。也可以直接保存。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(scheme == .dark ? Color.red : Color(hex: "B42318")) }
            }
            } else {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("原文")
                    Text(text).font(.footnote).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("AI 整理预览")
                    ExpeditionField("AI 整理预览") {
                        TextEditor(text: Binding(get: { previewText ?? "" },
                                                 set: { previewText = $0 }))
                            .frame(minHeight: 140)
                            .expeditionInput()
                            .accessibilityLabel("AI 整理预览，一次改完")
                            .accessibilityHint("注意目标、下一步、验收和共同前提")
                    }
                    Text("可以先改再采用。AI 留空的项不会覆盖你已填的内容；放弃预览则保留原文。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(scheme == .dark ? Color.red : Color(hex: "B42318")) }
                    Button("采用预览并保存") { adoptPreview() }.disabled(busy)
                        .expeditionPrimaryButton()
                    Button("放弃预览", role: .destructive) { previewText = nil }
                        .disabled(busy)
                        .foregroundStyle(.red)
                }
            }
            ExpeditionFormCard {
                DisclosureGroup(isExpanded: $showStatusDetails) {
                    if let invalidReason {
                        Text(invalidReason).font(.footnote).foregroundStyle(scheme == .dark ? Color.orange : Color(hex: "9A5B00"))
                    }
                    Picker("状态", selection: $draft.status) {
                        ForEach(Mission.Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if !parsed.assumption.isEmpty || draft.verified {
                        Toggle("已核实前提", isOn: $draft.verified)
                    }
                    Toggle("设截止日", isOn: Binding(get: { draft.deadline != nil },
                                                       set: { draft.deadline = $0 ? Date() : nil }))
                    if let deadline = draft.deadline {
                        DatePicker("截止日", selection: Binding(get: { draft.deadline ?? deadline },
                                                                 set: { draft.deadline = $0 }), displayedComponents: .date)
                        HStack {
                            Text("发现与补救")
                            Spacer()
                            ScrubCapsule(value: $draft.recoveryDays, range: 0...365, label: "发现与补救天数", unit: "天")
                        }
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            ExpeditionFormCardTitle("状态与截止")
                            Text(statusSummary).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("mission-status-details")
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("任务链")
                if draft.steps.isEmpty {
                    Text("还没有步骤。步骤是这条主线要走的顺序，点下面加一个。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Array(draft.steps.enumerated()), id: \.element.id) { index, step in
                    HStack(spacing: 8) {
                        Button { editingStep = step } label: {
                            HStack(spacing: 8) {
                                Text("\(index + 1).")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.title.isEmpty ? "（未命名步骤）" : step.title)
                                        .font(.subheadline).foregroundStyle(ExpeditionStyle.ink)
                                        .lineLimit(1)
                                    Text(step.state.rawValue)
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("编辑步骤 \(step.title.isEmpty ? "未命名" : step.title)")
                        Button {
                            draft.steps.move(fromOffsets: IndexSet(integer: index),
                                             toOffset: max(0, index - 1))
                        } label: {
                            Image(systemName: "chevron.up").font(.caption)
                        }
                        .buttonStyle(.plain)
                        .disabled(index == 0)
                        .accessibilityLabel("步骤上移")
                        Button {
                            draft.steps.move(fromOffsets: IndexSet(integer: index),
                                             toOffset: min(draft.steps.count, index + 2))
                        } label: {
                            Image(systemName: "chevron.down").font(.caption)
                        }
                        .buttonStyle(.plain)
                        .disabled(index == draft.steps.count - 1)
                        .accessibilityLabel("步骤下移")
                    }
                }
                Button { editingStep = MissionStep() } label: {
                    Label("添加步骤", systemImage: "plus")
                }
                .accessibilityIdentifier("mission-add-step")
            }
            if draft.status == .passed || draft.status == .closed {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("收尾收获")
                    Text("这次拿到了哪几种经验？会记入任务日志的三种经验计数。")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(Mission.Gain.allCases) { gain in
                        Toggle(gain.rawValue, isOn: Binding(
                            get: { draft.gains.contains(gain) },
                            set: { on in
                                var gains = draft.gains
                                if on { gains.insert(gain) } else { gains.remove(gain) }
                                draft.gains = gains
                            }))
                    }
                }
            }
        }
        .navigationTitle(isNew ? "新任务" : "编辑主线")
        .navigationBarTitleDisplayMode(.inline)
        .topBarBackButton(showBackButton, dismiss: dismiss)
        .toolbar {
            if showBackButton {
                ToolbarItem(placement: .confirmationAction) {
                    TopBarCapsuleButton(title: "保存", disabled: !valid || busy) { _ = save() }
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    TopBarCircleButton(systemName: "xmark", label: "取消", disabled: busy) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    TopBarCapsuleButton(title: "保存", disabled: !valid || busy) { _ = save() }
                }
            }
        }
        .sheet(isPresented: $settings) { NavigationStack { ChatWorkerSettings() } }
        .sheet(item: $editingStep) { step in
            NavigationStack {
                MissionStepEditor(
                    step: step,
                    onDelete: draft.steps.contains(where: { $0.id == step.id }) ? {
                        draft.steps.removeAll(where: { $0.id == step.id })
                    } : nil
                ) { updated in
                    if let i = draft.steps.firstIndex(where: { $0.id == updated.id }) {
                        draft.steps[i] = updated
                    } else {
                        draft.steps.append(updated)
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private struct Fields {
        var title = "", next = "", acceptance = "", assumption = ""
        var obstacle = "", reflection = ""
    }

    private func parse(_ body: String) -> Fields {
        let raw = LabeledText.parse(body, labels: Self.labels)
        var fields = Fields(
            title: raw["目标"] ?? "",
            next: raw["下一步"] ?? raw["今天的下一步"] ?? "",
            acceptance: raw["验收"] ?? raw["怎样算通过"] ?? "",
            assumption: raw["前提"] ?? raw["共同前提"] ?? "",
            obstacle: raw["卡点"] ?? "",
            reflection: raw["复盘"] ?? raw["下次会改变哪一步"] ?? "")
        let preambleLines = (raw[""] ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if fields.title.isEmpty {
            fields.title = preambleLines.first.map {
                LabeledText.firstLine($0, labels: Self.labels)
            } ?? ""
            // Unlabeled lines after the title are kept as the next step,
            // ahead of any labeled 下一步, instead of being dropped.
            let rest = preambleLines.dropFirst().joined(separator: "\n")
            if !rest.isEmpty {
                fields.next = fields.next.isEmpty ? rest : rest + "\n" + fields.next
            }
        } else if !preambleLines.isEmpty {
            let preamble = preambleLines.joined(separator: "\n")
            fields.next = fields.next.isEmpty ? preamble : preamble + "\n" + fields.next
        }
        fields.title = LabeledText.firstLine(fields.title)
        return fields
    }

    private var parsed: Fields { parse(text) }

    /// Collapsed "状态与截止" header: what is already set, or that
    /// this is optional and can be skipped.
    private var statusSummary: String {
        var parts = [draft.status.rawValue]
        if let deadline = draft.deadline {
            parts.append("截止 \(deadline.formatted(.dateTime.month().day()))")
        }
        if draft.status == .active && draft.deadline == nil {
            parts.append("可选，不填也能保存")
        }
        return parts.joined(separator: " · ")
    }

    private func isValid(_ fields: Fields) -> Bool {
        !fields.title.isEmpty &&
            (draft.status != .passed || !fields.acceptance.isEmpty) &&
            (draft.status != .blocked || !fields.obstacle.isEmpty)
    }

    private var valid: Bool { isValid(parsed) }

    private var invalidReason: String? {
        let fields = parsed
        if fields.title.isEmpty { return "先写目标，第一行作为标题。" }
        if draft.status == .passed && fields.acceptance.isEmpty {
            return "状态为已验收时，文本里要写「验收：…」。"
        }
        if draft.status == .blocked && fields.obstacle.isEmpty {
            return "状态为卡住了时，文本里要写「卡点：…」。"
        }
        return nil
    }

    @MainActor private func organizePreview() async {
        guard !busy else { return }
        busy = true
        error = ""
        defer { busy = false }
        do {
            let result = try await WorkerChatClient.organize(text)
            previewText = LabeledText.compose([
                ("目标", result.title), ("下一步", result.next),
                ("验收", result.acceptance), ("前提", result.assumption)
            ])
        } catch { self.error = error.localizedDescription }
    }

    private func adoptPreview() {
        guard let previewText else { return }
        var merged = parsed
        let preview = parse(previewText)
        // Only non-empty AI fields replace the draft, so details the
        // user already filled in survive an empty AI answer.
        if !preview.title.isEmpty { merged.title = preview.title }
        if !preview.next.isEmpty { merged.next = preview.next }
        if !preview.acceptance.isEmpty { merged.acceptance = preview.acceptance }
        if !preview.assumption.isEmpty { merged.assumption = preview.assumption }
        guard isValid(merged) else {
            error = "还不能保存：状态为已验收需要验收条件，卡住了需要写卡点。预览已保留，补齐后再采用。"
            return
        }
        // Only replace the original text after a successful save, so
        // abandoning the preview always returns to what the user wrote.
        if save(merged) {
            text = LabeledText.compose([
                ("目标", merged.title), ("下一步", merged.next),
                ("验收", merged.acceptance), ("前提", merged.assumption),
                ("卡点", merged.obstacle), ("复盘", merged.reflection)
            ])
            self.previewText = nil
        }
    }

    @discardableResult
    private func save(_ fields: Fields? = nil) -> Bool {
        let fields = fields ?? parsed
        draft.title = fields.title
        draft.next = fields.next
        draft.acceptance = fields.acceptance
        if fields.assumption != draft.assumption { draft.verified = false }
        draft.assumption = fields.assumption
        draft.obstacle = fields.obstacle
        draft.reflection = fields.reflection
        if draft.status == .passed || draft.status == .closed { draft.finishedAt = draft.finishedAt ?? Date() }
        else { draft.finishedAt = nil }
        // Only a new mission (or the already-current one) becomes /
        // stays current; editing history must not switch the main line.
        if store.save(draft, select: isNew || store.data.selectedMissionID == draft.id) {
            error = ""
            dismiss()
            return true
        }
        error = "保存失败，内容未丢失。请检查本机存储后重试。"
        return false
    }
}

/// 新建/编辑任务链里的一步：标题、细节、用的工具、要不要执行前
/// 确认、当前状态。标题为空不让保存；删步骤只在编辑已有步骤时
/// 出现。调用方负责把 onSave 的结果写回任务并落盘。
struct MissionStepEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var step: MissionStep
    @State private var content: String
    private let onDelete: (() -> Void)?
    private let onSave: (MissionStep) -> Void

    init(step: MissionStep, onDelete: (() -> Void)? = nil,
         onSave: @escaping (MissionStep) -> Void) {
        _step = State(initialValue: step)
        _content = State(initialValue: LabeledText.compose([
            ("标题", step.title), ("细节", step.detail)
        ]))
        self.onDelete = onDelete
        self.onSave = onSave
    }

    private var parsedContent: (title: String, detail: String) {
        let fields = LabeledText.parse(content, labels: ["标题", "细节"])
        let plain = fields[""] ?? ""
        let lines = plain.components(separatedBy: "\n")
        let title = (fields["标题"] ?? lines.first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = fields["细节"] ?? lines.dropFirst().joined(separator: "\n")
        return (title, detail.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle(step.title.isEmpty ? "新步骤" : "编辑步骤")
                ExpeditionField("步骤（标题、细节写在一起）") {
                    TextEditor(text: $content)
                        .frame(minHeight: 110)
                        .expeditionInput()
                        .accessibilityLabel("步骤内容")
                }
                ExpeditionField("用的工具") {
                    Picker("用的工具", selection: $step.tool) {
                        ForEach(StepTool.allCases) { tool in
                            Text(tool.title).tag(tool)
                        }
                    }
                    .accessibilityLabel("步骤用的工具")
                }
                Toggle("执行前先确认", isOn: $step.needsConfirmation)
                Text("状态：\(step.state.rawValue)")
                    .foregroundStyle(ExpeditionStyle.muted)
                if let onDelete {
                    Button("删除这一步", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("mission-step-delete")
                }
            }
        }
        .navigationTitle(step.title.isEmpty ? "新步骤" : "编辑步骤")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                TopBarCapsuleButton(
                    title: "保存",
                    disabled: parsedContent.title.isEmpty
                ) {
                    var updated = step
                    updated.title = parsedContent.title
                    updated.detail = parsedContent.detail
                    onSave(updated)
                    dismiss()
                }
            }
        }
    }
}

struct MissionHistory: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("三种经验")
                ExpeditionRowGroup {
                    ForEach(Mission.Gain.allCases) { gain in
                        LabeledContent(gain.rawValue, value: "\(store.data.missions.filter { $0.finishedAt != nil && $0.gains.contains(gain) }.count)")
                    }
                }
            }
            // Warm list rows (no card box): icon + bold name with the
            // status as inline gray meta + up to two gray description
            // lines, hairline between rows. The "三种经验" card above
            // is untouched — only the task list drops its frame.
            // A finished mission shows the completed stamp in place of
            // the gray status meta.
            ExpeditionFormCardTitle("任务")
            if store.data.missions.isEmpty {
                Text("还没有任务记录，设定第一条主线后会出现在这里。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.data.missions) { mission in
                    ExpeditionListRow {
                        ExpeditionRowIcon("flag.fill")
                        NavigationLink {
                            MissionEditor(draft: mission, isNew: false, showBackButton: true)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    ExpeditionListRowTitle(mission.title, meta: mission.finishedAt == nil ? mission.status.rawValue : nil)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if mission.finishedAt != nil {
                                        CompletedStamp(mission.status.rawValue)
                                    }
                                }
                                if !mission.next.isEmpty {
                                    ExpeditionListRowDescription("下一步：\(mission.next)")
                                }
                                if let second = secondLine(for: mission) {
                                    ExpeditionListRowDescription(second)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        Button("置为主线") {
                            if store.update({ $0.selectedMissionID = mission.id }) { dismiss() }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ExpeditionStyle.mintText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
                NavigationLink {
                    MissionEditor(draft: Mission(), isNew: true, showBackButton: true)
                } label: {
                    ExpeditionListRow {
                        ExpeditionRowIcon("plus")
                        ExpeditionListRowTitle("新建主线")
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("任务日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
    }

    /// Second gray description line: reflection first, then the
    /// blocker, then the acceptance bar. Labels match the editor's
    /// field names (复盘 / 卡点 / 验收).
    private func secondLine(for mission: Mission) -> String? {
        if !mission.reflection.isEmpty { return "复盘：\(mission.reflection)" }
        if !mission.obstacle.isEmpty { return "卡点：\(mission.obstacle)" }
        if !mission.acceptance.isEmpty { return "验收：\(mission.acceptance)" }
        return nil
    }
}

private struct CheckEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let day: Date
    @State var draft: DailyCheck

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("自评")
                HStack {
                    Text("生命")
                    Spacer()
                    ScrubCapsule(value: $draft.health, range: 1...5, label: "生命", unit: "/5")
                }
                HStack {
                    Text("体力")
                    Spacer()
                    ScrubCapsule(value: $draft.energy, range: 1...5, label: "体力", unit: "/5")
                }
                HStack {
                    Text("精神")
                    Spacer()
                    ScrubCapsule(value: $draft.focus, range: 1...5, label: "精神", unit: "/5")
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("状态记录")
                Text("聊天里「记状态」写的内容会出现在这里，可以接着改。")
                    .font(.footnote).foregroundStyle(.secondary)
                ExpeditionField("状态记录") {
                    TextEditor(text: $draft.note)
                        .frame(minHeight: 80)
                        .expeditionInput()
                        .accessibilityLabel("状态记录")
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("训练与恢复")
                Picker("计划", selection: $draft.plan) {
                    ForEach(DailyCheck.Plan.allCases) { Text($0.rawValue).tag($0) }
                }
                if draft.plan == .training {
                    ForEach(TrainingSession.exercises, id: \.name) { exercise in
                        let binding = Binding(get: {
                            min(max(draft.exerciseCounts?[exercise.name] ?? 0, 0), exercise.sets)
                        }, set: { count in
                            var counts = draft.exerciseCounts ?? [:]
                            counts[exercise.name] = count
                            draft.exerciseCounts = counts
                        })
                        HStack(spacing: 12) {
                            // Progress toward this exercise's target
                            // sets is a small ring (center "n/sets");
                            // the stepper still edits the count.
                            ExpeditionProgressRing(fraction: Double(binding.wrappedValue) / Double(exercise.sets),
                                                   center: "\(binding.wrappedValue)/\(exercise.sets)",
                                                   label: nil,
                                                   size: 52, lineWidth: 6,
                                                   accessibilityText: "\(exercise.name) \(binding.wrappedValue) 组，共 \(exercise.sets) 组")
                            Text(exercise.name)
                            Spacer()
                            ScrubCapsule(value: binding, range: 0...exercise.sets,
                                         label: "\(exercise.name)组数")
                        }
                    }
                }
                ExpeditionField("今天做了什么？") {
                    TextField("今天做了什么？", text: $draft.training, axis: .vertical)
                        .expeditionInput()
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("最近七天")
                ExpeditionRowGroup {
                    // Walk back from the window day, not the calendar day:
                    // at 01:00 the row labeled "昨天" must show yesterday's
                    // window record, not the one filed under today.
                    ForEach(0..<7) { offset in
                        if let date = Calendar.current.date(byAdding: .day, value: -offset, to: HUDStore.dayDate(day)) {
                            let previous = store.data.days[HUDStore.dayKey(date)]
                            LabeledContent(date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))),
                                           value: previous?.plan.rawValue ?? "未记录")
                        }
                    }
                }
            }
        }
        .navigationTitle("角色状态")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                TopBarCapsuleButton(title: "保存") {
                    // Day at save time, not open time: an editor left
                    // open across midnight records the window day at
                    // save time (00:00-03:59 still counts as yesterday).
                    // Rewards settle from the old-vs-new counts in the
                    // same update, so sets added here earn exactly
                    // like sets tapped on the board (see
                    // HUDStore.recordCheckin).
                    if store.recordCheckin({ _ in draft }) { dismiss() }
                }
            }
        }
    }
}

private struct FinanceEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var text: String

    init(reserve: Double, cost: Double) {
        _text = State(initialValue: reserve == 0 && cost == 0 ? ""
            : "\(Self.format(reserve)) / \(Self.format(cost))")
    }

    private static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...6)).grouping(.never))
    }

    /// One input, two numbers: "可用储备 / 每月基本开销", same currency.
    private var amounts: (reserve: Double, cost: Double)? { AmountPair.parse(text) }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("保命垫（一次写完）")
                Text("注意项：可用储备、每月基本开销，用同一种货币，写成「储备 / 月开销」，例如 12000 / 3000。")
                    .font(.footnote).foregroundStyle(.secondary)
                ExpeditionField("可用储备 / 每月基本开销") {
                    TextField("12000 / 3000", text: $text)
                        .keyboardType(.numbersAndPunctuation)
                        .expeditionInput()
                        .accessibilityLabel("可用储备除以每月基本开销")
                        .accessibilityHint("格式：储备斜杠月开销，例如 12000 斜杠 3000")
                }
                if amounts == nil,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label("格式应为：可用储备 / 每月基本开销，例如 12000 / 3000",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(scheme == .dark ? Color.orange : Color(hex: "9A5B00"))
                }
            }
            if let amounts, amounts.cost > 0 {
                ExpeditionFormCard {
                    LabeledContent("保命垫", value: (amounts.reserve / amounts.cost)
                        .formatted(.number.precision(.fractionLength(1))) + " 个月")
                }
            }
        }
        .navigationTitle("保命垫")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                TopBarCapsuleButton(title: "保存", disabled: amounts == nil) {
                    guard let amounts else { return }
                    if store.update({ $0.reserve = amounts.reserve; $0.monthlyCost = amounts.cost }) {
                        dismiss()
                    }
                }
            }
        }
    }
}

struct CrewList: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let mission: Mission

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle(mission.title)
                ExpeditionFormCardDescription("状态由你更新。可附上 Agent 会话、PR 或 CI 结果链接。")
                if store.data.crew.filter({ $0.missionID == mission.id }).isEmpty {
                    Text("还没有协战任务，点下方添加。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ExpeditionRowGroup {
                    ForEach(store.data.crew.filter { $0.missionID == mission.id }) { item in
                        NavigationLink {
                            CrewEditor(draft: item)
                        } label: {
                            ExpeditionRow {
                                ExpeditionRowContent {
                                    ExpeditionRowTitle(item.title)
                                    ExpeditionRowDescription([item.owner, item.state.rawValue].filter { !$0.isEmpty }.joined(separator: " · "))
                                }
                            }
                        }
                    }
                    NavigationLink {
                        CrewEditor(draft: CrewTask(missionID: mission.id))
                    } label: {
                        ExpeditionRow {
                            ExpeditionRowIcon("plus")
                            ExpeditionRowContent {
                                ExpeditionRowTitle("添加协战任务")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("协战")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
    }
}

private struct CrewEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State var draft: CrewTask
    @State private var text: String

    private static let labels = ["子任务", "负责人", "Agent 或协作者", "协作者", "成果链接", "链接"]

    init(draft: CrewTask) {
        _draft = State(initialValue: draft)
        _text = State(initialValue: LabeledText.compose([
            ("子任务", draft.title), ("负责人", draft.owner),
            ("成果链接", draft.reference)
        ]))
    }

    private var fields: (title: String, owner: String, reference: String) {
        let raw = LabeledText.parse(text, labels: Self.labels)
        var title = raw["子任务"] ?? ""
        let preambleLines = (raw[""] ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if title.isEmpty {
            // Keep unlabeled extra lines with the title instead of
            // silently dropping them on save.
            title = preambleLines.joined(separator: "\n")
        } else if !preambleLines.isEmpty {
            title += "\n" + preambleLines.joined(separator: "\n")
        }
        return (title,
                raw["负责人"] ?? raw["Agent 或协作者"] ?? raw["协作者"] ?? "",
                raw["成果链接"] ?? raw["链接"] ?? "")
    }

    private var link: URL? {
        let reference = fields.reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: reference), url.scheme == "https", url.host != nil
        else { return nil }
        return url
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("协战任务（一次写完）")
                Text("注意项：子任务、负责人（Agent 或协作者）、成果链接（选填，https）。第一行作为子任务标题。")
                    .font(.footnote).foregroundStyle(.secondary)
                ExpeditionField("协战任务") {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .expeditionInput()
                        .accessibilityLabel("协战任务，一次写完")
                        .accessibilityHint("注意写清子任务、负责人和成果链接")
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("状态")
                Picker("状态", selection: $draft.state) {
                    ForEach(CrewTask.State.allCases) { Text($0.rawValue).tag($0) }
                }
                if let link { Link("打开成果", destination: link) }
                if fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("第一行要写子任务标题。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if !fields.reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          link == nil {
                    Label("成果链接需以 https:// 开头，或删掉链接一行再保存。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(scheme == .dark ? Color.orange : Color(hex: "9A5B00"))
                }
            }
        }
        .navigationTitle("协战任务")
        .navigationBarTitleDisplayMode(.inline)
        .topBarBackButton(true, dismiss: dismiss)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                TopBarCapsuleButton(title: "保存", disabled: fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                           (!fields.reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && link == nil)) {
                    draft.title = fields.title
                    draft.owner = fields.owner
                    draft.reference = fields.reference
                    if store.update({ data in
                        if let index = data.crew.firstIndex(where: { $0.id == draft.id }) {
                            data.crew[index] = draft
                        } else { data.crew.append(draft) }
                        if draft.state != .review { data.readIDs.remove("review-\(draft.id)") }
                    }) { dismiss() }
                }
            }
        }
    }
}

private struct TipView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let day: Date
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("当前锦囊", systemImage: "sparkles").font(.headline)
                Text(store.tip(on: day)).font(.title3)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ExpeditionStyle.background)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
