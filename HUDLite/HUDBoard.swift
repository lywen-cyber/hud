import AVFoundation
import Combine
import SwiftUI

/// The session's progress and timers are independent of SwiftUI. Completed sets
/// are reconstructed from the same DailyCheck counts used by the board.
struct TrainingSession {
    struct Exercise {
        let name: String
        let sets: Int
        let repetitions: Int
    }

    static let exercises = [
        Exercise(name: "深蹲", sets: 4, repetitions: 50),
        Exercise(name: "推肩", sets: 4, repetitions: 50),
        Exercise(name: "俯卧撑", sets: 4, repetitions: 50),
        Exercise(name: "单臂划船", sets: 4, repetitions: 50)
    ]
    static let restSeconds = 60
    static var totalSets: Int { exercises.reduce(0) { $0 + $1.sets } }

    enum Phase { case active, resting, finished }
    private(set) var counts: [String: Int]
    private(set) var phase: Phase = .active
    private(set) var exerciseIndex = 0
    private(set) var repetitionsLeft = 0
    private(set) var restUntil: Date?

    init(counts: [String: Int] = [:]) {
        self.counts = counts
        findNextSet()
    }

    /// Starts at the chosen exercise instead of the first incomplete
    /// one (the user picks where to begin; the rest still follows the
    /// fixed order). Wraps around: if the chosen exercise is already
    /// full, the next incomplete one after it is used.
    init(counts: [String: Int] = [:], startingAt index: Int) {
        self.counts = counts
        findNextSet(from: index)
    }

    var exercise: Exercise? {
        guard phase != .finished else { return nil }
        return Self.exercises[exerciseIndex]
    }
    var setNumber: Int {
        guard let exercise else { return 0 }
        return min(max(counts[exercise.name] ?? 0, 0), exercise.sets) + 1
    }
    var completedCount: Int {
        Self.exercises.reduce(0) { $0 + min(max(counts[$1.name] ?? 0, 0), $1.sets) }
    }

    private mutating func findNextSet() {
        findNextSet(from: 0)
    }

    /// First incomplete exercise at or after `start`, wrapping to the
    /// start of the list; finished when every exercise is full.
    /// `start` is clamped to a valid index.
    private mutating func findNextSet(from start: Int) {
        let base = ((start % Self.exercises.count) + Self.exercises.count) % Self.exercises.count
        for offset in 0..<Self.exercises.count {
            let index = (base + offset) % Self.exercises.count
            let item = Self.exercises[index]
            if (counts[item.name] ?? 0) < item.sets {
                exerciseIndex = index
                repetitionsLeft = item.repetitions
                return
            }
        }
        phase = .finished
        exerciseIndex = Self.exercises.count
        repetitionsLeft = 0
    }

    /// Returns true when this tap completes the set.
    mutating func tapRepetition() -> Bool {
        guard phase == .active, let exercise, exercise.repetitions > 0,
              repetitionsLeft > 0 else { return false }
        repetitionsLeft -= 1
        return repetitionsLeft == 0
    }

    mutating func finishSet(at now: Date) {
        guard phase == .active, let exercise else { return }
        counts[exercise.name] = min((counts[exercise.name] ?? 0) + 1, exercise.sets)
        findNextSet()
        if phase != .finished {
            phase = .resting
            restUntil = now.addingTimeInterval(TimeInterval(Self.restSeconds))
        }
    }

    mutating func skipRest() {
        guard phase == .resting else { return }
        restUntil = nil
        phase = .active
    }

    /// Returns true when the rest period ended.
    mutating func updateRest(at now: Date) -> Bool {
        guard phase == .resting, let restUntil, now >= restUntil else { return false }
        skipRest()
        return true
    }

    func restSecondsLeft(at now: Date) -> Int {
        guard let restUntil else { return 0 }
        return max(0, Int(ceil(restUntil.timeIntervalSince(now))))
    }

    /// Reuses the board's day key, cap, and plan behavior for each set.
    /// Also pays the game rewards for the set (see GameRules): a tap at
    /// the cap completes no new set and earns nothing.
    @MainActor
    static func recordSet(_ name: String, at date: Date, in data: inout HUDData) {
        guard let exercise = exercises.first(where: { $0.name == name }) else { return }
        let key = HUDStore.dayKey(date)
        let oldCheck = data.days[key]
        var check = oldCheck ?? DailyCheck()
        var counts = check.exerciseCounts ?? [:]
        let before = counts[name] ?? 0
        counts[name] = min(before + 1, exercise.sets)
        check.exerciseCounts = counts
        if check.plan == .unset { check.plan = .training }
        data.days[key] = check
        if counts[name]! > before {
            GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: oldCheck, newCheck: check)
        }
    }

    /// The exact inverse of one board tap: removes the last recorded
    /// set for `name` and reverses that set's gold (web HUD rule:
    /// cancel a set, its reward goes back). Only the per-set gold is
    /// reversed; the first-record bonus and the routine bonus are
    /// sticky by design, and manual corrections in the editor still
    /// go through GameRules.applyExerciseChange, which never claws
    /// back. Returns true when a set was actually removed.
    @MainActor
    static func unrecordSet(_ name: String, at date: Date, in data: inout HUDData) -> Bool {
        guard exercises.contains(where: { $0.name == name }) else { return false }
        let key = HUDStore.dayKey(date)
        guard var check = data.days[key] else { return false }
        var counts = check.exerciseCounts ?? [:]
        let before = counts[name] ?? 0
        guard before > 0 else { return false }
        counts[name] = before - 1
        check.exerciseCounts = counts
        data.days[key] = check
        data.gold = max(0, data.gold - GameRules.goldPerSet)
        return true
    }
}

private struct TrainingSessionView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State private var session: TrainingSession?
    @State private var now = Date()
    @State private var speaker = AVSpeechSynthesizer()
    /// Exercise names of the sets finished in this session, in order
    /// (only these can be undone; sets recorded elsewhere are not
    /// touched by the undo button).
    @State private var completedOrder: [String] = []
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Today's counts straight from the store, so the picker shows
    /// what is still left.
    private var todayCounts: [String: Int] {
        store.data.days[HUDStore.dayKey(Date())]?.exerciseCounts ?? [:]
    }

    /// Exercises with sets still left, in fixed order.
    private var remainingExercises: [(index: Int, exercise: TrainingSession.Exercise)] {
        TrainingSession.exercises.enumerated().compactMap { index, exercise in
            (todayCounts[exercise.name] ?? 0) < exercise.sets ? (index, exercise) : nil
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("离今日截止还剩 \(windowDeadlineText)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let session {
                    if session.phase == .finished {
                        Text("今日训练已记上").font(.title.bold())
                        // Per-exercise progress as rings (same form as
                        // the board hero ring): center "n/sets", label
                        // is the exercise name. Adaptive grid so the
                        // four rings wrap on narrow screens instead of
                        // squeezing.
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 16)], spacing: 16) {
                            ForEach(TrainingSession.exercises, id: \.name) { exercise in
                                let done = min(session.counts[exercise.name] ?? 0, exercise.sets)
                                ExpeditionProgressRing(fraction: Double(done) / Double(exercise.sets),
                                                       center: "\(done)/\(exercise.sets)",
                                                       label: exercise.name,
                                                       size: 64, lineWidth: 7)
                            }
                        }
                    } else if session.phase == .resting {
                        Text("休息").font(.largeTitle.bold())
                        Text("\(session.restSecondsLeft(at: now)) 秒")
                            .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                        if let exercise = session.exercise {
                            Text("接下来：\(exercise.name) · 第 \(session.setNumber) 组")
                        }
                        Button("跳过休息") { skipRest() }
                            .expeditionPrimaryButton()
                    } else if let exercise = session.exercise {
                        Text(exercise.name).font(.largeTitle.bold())
                        Text("第 \(session.setNumber) 组 / 共 \(exercise.sets) 组")
                        Button { tapRepetition() } label: {
                            VStack(spacing: 10) {
                                Text("本组还剩")
                                Text("\(session.repetitionsLeft)")
                                    .font(.system(size: 76, weight: .bold, design: .rounded).monospacedDigit())
                                Text("点一下，完成 1 个")
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 24))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(exercise.name)第\(session.setNumber)组，还剩\(session.repetitionsLeft)个，点按完成一个")
                        Button("完成这组") { completeSet() }
                            .expeditionPrimaryButton()
                    }
                } else {
                    // No session yet: pick an exercise to start from.
                    Text("选一个项目开始").font(.title2.bold())
                    Text("挑一个开始练，练完按顺序继续。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(remainingExercises, id: \.index) { item in
                        Button { startSession(at: item.index) } label: {
                            HStack {
                                Text(item.exercise.name).font(.headline)
                                Text("每组 \(item.exercise.repetitions)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("还剩 \(item.exercise.sets - (todayCounts[item.exercise.name] ?? 0)) 组")
                                    .font(.subheadline.bold())
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundColor(ExpeditionStyle.ink)
                            .padding(16)
                        }
                        .expeditionPanel()
                        .accessibilityIdentifier("pick-exercise-\(item.exercise.name)")
                    }
                    Button("按顺序开始") { startSession(at: 0) }
                        .expeditionPrimaryButton()
                }
                if session != nil, !completedOrder.isEmpty {
                    Button("撤销上一组 · \(completedOrder.last ?? "")") { undoLastSet() }
                        .font(.subheadline)
                        .foregroundColor(ExpeditionStyle.muted)
                        .accessibilityIdentifier("undo-last-set")
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .navigationTitle("训练带练")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
            .onAppear { prepareSession() }
            .onDisappear { speaker.stopSpeaking(at: .immediate) }
            .onReceive(timer) { date in tick(at: date) }
        }
    }

    /// Time left until the current window day ends, from the same
    /// day-window calculation records use (`HUDStore.dayWindowEnd`):
    /// at 01:00 this counts down to 04:00 today, not to midnight.
    private var windowDeadlineText: String {
        let end = HUDStore.dayWindowEnd(for: now)
        let minutes = max(0, Int(ceil(end.timeIntervalSince(now) / 60)))
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    private func speak(_ words: String) {
        let utterance = AVSpeechUtterance(string: words)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        speaker.speak(utterance)
    }

    private func announceCurrent(_ session: TrainingSession) {
        guard let exercise = session.exercise else { return }
        speak("\(exercise.name)，第\(session.setNumber)组")
    }

    /// One exercise left: start it directly. Nothing left: show the
    /// finished state. More than one left: show the picker and let the
    /// user choose where to begin.
    private func prepareSession() {
        let date = Date()
        now = date
        let counts = store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:]
        let remaining = TrainingSession.exercises.filter { (counts[$0.name] ?? 0) < $0.sets }
        if remaining.count == 1, let only = remaining.first,
           let index = TrainingSession.exercises.firstIndex(where: { $0.name == only.name }) {
            startSession(at: index)
        } else if remaining.isEmpty {
            session = TrainingSession(counts: counts)
        }
    }

    private func startSession(at index: Int) {
        let date = Date()
        now = date
        let counts = store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:]
        let fresh = TrainingSession(counts: counts, startingAt: index)
        session = fresh
        if fresh.phase == .active { announceCurrent(fresh) }
    }

    /// Removes the last set finished in this session and resumes the
    /// guided session at that exercise (first-action and routine
    /// bonuses stay: they are sticky by design, see unrecordSet).
    private func undoLastSet() {
        guard let last = completedOrder.last else { return }
        let date = Date()
        var removed = false
        guard store.update({ removed = TrainingSession.unrecordSet(last, at: date, in: &$0) }) else { return }
        guard removed else { return }
        completedOrder.removeLast()
        let counts = store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:]
        let index = TrainingSession.exercises.firstIndex(where: { $0.name == last }) ?? 0
        let fresh = TrainingSession(counts: counts, startingAt: index)
        session = fresh
        if fresh.phase == .active { announceCurrent(fresh) }
    }

    private func tapRepetition() {
        guard var current = session else { return }
        let finished = current.tapRepetition()
        session = current
        if finished { completeSet() }
    }

    private func completeSet() {
        guard var current = session, current.phase == .active,
              let exercise = current.exercise else { return }
        let group = current.setNumber
        let date = Date()
        guard store.update({ TrainingSession.recordSet(exercise.name, at: date, in: &$0) }) else { return }
        completedOrder.append(exercise.name)
        current.finishSet(at: date)
        session = current
        if current.phase == .finished {
            speak("全部完成，今日训练已记上")
        } else {
            speak("\(exercise.name)第\(group)组完成，休息六十秒")
        }
    }

    private func skipRest() {
        guard var current = session else { return }
        current.skipRest()
        session = current
        announceCurrent(current)
    }

    private func tick(at date: Date) {
        now = date
        guard var current = session else { return }
        if current.updateRest(at: date) {
            session = current
            announceCurrent(current)
        } else {
            session = current
        }
    }
}

// MARK: - Restored HUD Lite board
// Content restored from main (HUD Lite v1): wallet strip, day progress,
// will banner, fitness grid, wealth card, cognition card, feed preview.
// Styling uses the single ExpeditionStyle token set and the shared
// .expeditionPanel() card (white card + 1pt line); the old HUDTheme
// pastel cards are gone.
// All data starts empty: the user enters their own numbers on-device.
// Nothing real is baked in, and the market card stays empty until a server
// snapshot exists. Main's mission card is not duplicated here — the branch's
// mission scene + MissionEditor already covers it. Main's WisdomSheet is not
// duplicated either — the branch's TipView covers the 锦囊.

struct HUDWalletStrip: View {
    @EnvironmentObject private var store: HUDStore
    @Binding var sheet: TodayView.Panel?
    let now: Date

    var body: some View {
        // The whole strip is one button: the avatar and the
        // "点按设置" hint look tappable, so they are.
        Button { sheet = .wallet } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 36, height: 36)
                    .overlay(Image(systemName: "person.fill")
                        .font(.body)
                        .foregroundColor(.secondary))
                    .accessibilityHidden(true)

                Spacer()

                if store.data.gold == 0 && store.data.diamonds == 0 {
                    Text("点按设置金币 / 钻石")
                        .font(.caption).foregroundColor(.secondary)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(RadialGradient(
                            colors: [Color(hex: "FFEFA8"), ExpeditionStyle.gold, Color(hex: "C77F00")],
                            center: .center, startRadius: 2, endRadius: 10))
                        .frame(width: 18, height: 18)
                    Text("\(store.data.gold)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundColor(ExpeditionStyle.gold)
                }

                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(hex: "BFE9FF"), ExpeditionStyle.sky],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 13, height: 13)
                        .rotationEffect(.degrees(45))
                    Text("\(store.data.diamonds)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundColor(ExpeditionStyle.sky)
                }

                Text(clockText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundColor(ExpeditionStyle.muted)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("金币 \(store.data.gold)，钻石 \(store.data.diamonds)，点按设置")
    }

    private var clockText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: now)
    }
}

struct HUDProgressBar: View {
    let now: Date
    @AppStorage(DayWindow.startKey) private var startHour = DayWindow.defaultStart
    @AppStorage(DayWindow.endKey) private var endHour = DayWindow.defaultEnd

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(windowLabel)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(ExpeditionStyle.muted)
                Spacer()
                Text(statusText)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(ExpeditionStyle.mint)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(ExpeditionStyle.line)
                    Capsule()
                        .fill(ExpeditionStyle.mint)
                        .frame(width: geo.size.width * progressFraction)
                }
            }
            .frame(height: 8)
        }
        .padding(16)
        .expeditionPanel()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日窗口 \(windowLabel)")
        .accessibilityValue(accessibilityStatus)
    }

    // Window length in minutes; end <= start means it ends next day.
    // Equal start/end is treated as a full 24h window.
    private var windowMinutes: Int {
        let diff = (endHour - startHour + 24) % 24
        return (diff == 0 ? 24 : diff) * 60
    }

    /// Minutes since the most recent window start.
    private var elapsedMinutes: Int {
        let cal = Calendar.current
        let mins = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        return (mins - startHour * 60 + 24 * 60) % (24 * 60)
    }

    private var inWindow: Bool { elapsedMinutes < windowMinutes }

    private var progressFraction: Double {
        guard inWindow else { return 0 }
        return Double(elapsedMinutes) / Double(windowMinutes)
    }

    private var windowLabel: String {
        let endSuffix = endHour <= startHour ? "次日 " : ""
        return String(format: "%02d:00 — %@%02d:00", startHour, endSuffix, endHour)
    }

    private var statusText: String {
        guard inWindow else {
            return String(format: "窗口未开始 · %02d:00 开始", startHour)
        }
        let remain = windowMinutes - elapsedMinutes
        return "今日还剩 \(remain / 60) 小时 \(remain % 60) 分"
    }

    private var accessibilityStatus: String {
        guard inWindow else { return statusText }
        return "已过 \(Int((progressFraction * 100).rounded()))%，\(statusText)"
    }
}

struct HUDBoardSection: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var sheet: TodayView.Panel?
    let now: Date
    @State private var showingTrainingSession = false

    var body: some View {
        Group {
            willBanner
            fitnessCard
        }
        .sheet(isPresented: $showingTrainingSession) {
            TrainingSessionView()
                .environmentObject(store)
        }
    }

    // MARK: - Will banner (tap to set)
    private var willBanner: some View {
        Button { sheet = .wallet } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("意志充能")
                    .font(.headline)
                    .foregroundColor(ExpeditionStyle.ink)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ExpeditionStyle.line)
                        Capsule()
                            .fill(ExpeditionStyle.mint)
                            .frame(width: geo.size.width * Double(store.data.willFilled) / 5.0)
                    }
                }
                .frame(height: 6)
                HStack {
                    Text("点按调整")
                        .font(.caption2.bold())
                    Text("\(store.data.willFilled)/5")
                        .font(.caption2.bold().monospacedDigit())
                }
                .foregroundColor(ExpeditionStyle.muted)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .expeditionPanel()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("意志充能，点按调整")
        .accessibilityValue("\(store.data.willFilled)，共 5 格")
    }

    // MARK: - Fitness grid (reads today's DailyCheck; tap 打卡 to edit)
    private var fitnessCard: some View {
        let counts = store.data.days[HUDStore.dayKey(now)]?.exerciseCounts
        let exercises = TrainingSession.exercises
        let done = exercises.reduce(0) { $0 + min(max(counts?[$1.name] ?? 0, 0), $1.sets) }
        let total = TrainingSession.totalSets
        return VStack(alignment: .leading, spacing: 12) {
            fitnessHeader()
            // Overall progress is the ring, not the old "今日 n/16"
            // badge / button count: terracotta arc, warm line base,
            // big center number, small label underneath.
            HStack {
                Spacer()
                ExpeditionProgressRing(fraction: total > 0 ? Double(done) / Double(total) : 0,
                                       center: "\(done)/\(total)",
                                       label: "今日训练")
                    .accessibilityIdentifier("fitness-progress-ring")
                Spacer()
            }
            Text("舌顶上颚、气沉丹田、背部撑住")
                .font(.caption)
                .foregroundColor(ExpeditionStyle.muted)

            Button { showingTrainingSession = true } label: {
                HStack {
                    Label(done == total ? "查看今日训练" : "开始训练", systemImage: "figure.strengthtraining.traditional")
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .expeditionPrimaryButton()
            .accessibilityIdentifier("start-training")
            .accessibilityHint("今日已完成 \(done) 组，共 \(total) 组")

            LazyVGrid(columns: fitnessGridColumns, spacing: 12) {
                ForEach(exercises, id: \.name) { ex in
                    exerciseRow(name: ex.name, unit: "每组 \(ex.repetitions)",
                                done: min(max(counts?[ex.name] ?? 0, 0), ex.sets), sets: ex.sets)
                }
            }
        }
        .padding(16)
        .expeditionPanel()
    }

    /// Fitness header: icon + title + 打卡 button in one row while
    /// it fits; at narrow widths or accessibility text sizes the
    /// button drops to its own full-width row instead of squeezing
    /// the title out of the card. Progress lives in the ring below
    /// the header now, not in a count badge here.
    private func fitnessHeader() -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                cardTitleIcon("figure.strengthtraining.traditional", tint: ExpeditionStyle.sky)
                Text("生存")
                    .font(.headline)
                Spacer()
                checkinButton()
            }
            .foregroundColor(ExpeditionStyle.ink)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardTitleIcon("figure.strengthtraining.traditional", tint: ExpeditionStyle.sky)
                    Text("生存")
                        .font(.headline)
                }
                checkinButton(fullWidth: true)
            }
            .foregroundColor(ExpeditionStyle.ink)
        }
    }

    /// The 打卡 button, shared by both header layouts.
    private func checkinButton(fullWidth: Bool = false) -> some View {
        Button("打卡") { sheet = .fitness }
            .font(.footnote.bold())
            .foregroundColor(ExpeditionStyle.ink)
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .background(ExpeditionStyle.line.opacity(0.35))
            .clipShape(Capsule())
            .contentShape(Capsule())
            .accessibilityLabel("今日训练打卡")
    }

    /// Exercise columns: two across on phones, one when the card is
    /// narrow (320pt screens) or at accessibility text sizes, where a
    /// half-width column would clip names and squeeze the set cells.
    private var fitnessGridColumns: [GridItem] {
        if dynamicTypeSize >= .accessibility1 {
            return [GridItem(.flexible())]
        }
        return [GridItem(.adaptive(minimum: 140), spacing: 12)]
    }

    /// Tapping a grid cell toggles one set: an empty cell records a
    /// set (pays the per-set gold, see TrainingSession.recordSet);
    /// a filled cell cancels the last set for that exercise and
    /// reverses its gold (see TrainingSession.unrecordSet). The cells
    /// stay tappable even when the exercise is full, so an accidental
    /// tap can always be undone. The count is read from the store at
    /// tap time, not from the rendered `done`: two quick taps must
    /// not both see the stale value from before the view re-rendered.
    private func toggleExerciseCell(name: String, cellIndex: Int) {
        let current = store.data.days[HUDStore.dayKey(now)]?.exerciseCounts?[name] ?? 0
        if cellIndex < current {
            _ = store.update { _ = TrainingSession.unrecordSet(name, at: now, in: &$0) }
        } else {
            _ = store.update { TrainingSession.recordSet(name, at: now, in: &$0) }
        }
    }

    private func exerciseRow(name: String, unit: String, done: Int, sets: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // Name gets the full column width (unit goes underneath)
            // so it never truncates in the half-width column; the
            // done badge sits at the top-right without squeezing it.
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                    Text(unit)
                        .font(.caption)
                        .foregroundColor(ExpeditionStyle.muted)
                }
                Spacer(minLength: 4)
                if done == sets {
                    Text("✓完成")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ExpeditionStyle.line.opacity(0.35))
                        .clipShape(Capsule())
                }
            }
            HStack(spacing: 3) {
                ForEach(0..<sets, id: \.self) { i in
                    Button { toggleExerciseCell(name: name, cellIndex: i) } label: {
                        fitnessCell(done: i < done)
                            .frame(width: 24, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("fitness-cell-\(name)-\(i)")
                    .accessibilityLabel(i < done
                        ? "\(name) 第 \(i + 1) 组，已完成，点按取消一组"
                        : "\(name) 第 \(i + 1) 组，点按加一组")
                }
            }
        }
        .foregroundColor(ExpeditionStyle.ink)
        .background(
            LinearGradient(
                colors: [ExpeditionStyle.mint.opacity(done == sets ? 0.15 : 0),
                         ExpeditionStyle.mint.opacity(done == sets ? 0.08 : 0)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// Empty slot: the Expedition line token, not a white gradient —
    /// the white box was the one element on the card that did not
    /// belong to the design system. Done stays mint + checkmark.
    private func fitnessCell(done: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(done
                      ? AnyShapeStyle(ExpeditionStyle.mint)
                      : AnyShapeStyle(ExpeditionStyle.line))
                .frame(width: 20, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(ExpeditionStyle.ink.opacity(0.35), lineWidth: 1))
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(ExpeditionStyle.onMint)
            }
        }
    }

}

// MARK: - Cognition card (user adds their own books on-device)
// Stands alone so Tools can show it in its own 书目 group; Today
// shows only will + fitness (see HUDBoardSection).
struct CognitionBoardCard: View {
    @EnvironmentObject private var store: HUDStore
    @Binding var sheet: TodayView.Panel?
    @State private var editingBook: CognitionBook?
    @State private var deletingBook: CognitionBook?

    /// Progress by tag: 已读 / 待读 / 重读.
    private var progressLine: String {
        let books = store.data.cognition
        let read = books.filter { $0.tag == "已读" }.count
        let todo = books.filter { $0.tag == "待读" }.count
        let reread = books.filter { $0.tag == "重读" }.count
        return "已读 \(read) · 待读 \(todo) · 重读 \(reread)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                cardTitleIcon("book.fill", tint: ExpeditionStyle.mint)
                Text("认知")
                    .font(.headline)
                Spacer()
                countBadge("\(store.data.cognition.count) 本在列")
                Button("添加") { sheet = .book }
                    .font(.footnote.bold())
                    .foregroundColor(ExpeditionStyle.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(ExpeditionStyle.line.opacity(0.35))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .accessibilityLabel("添加书目")
            }
            .foregroundColor(ExpeditionStyle.ink)
            Text(progressLine)
                .font(.caption)
                .foregroundColor(ExpeditionStyle.muted)
            if store.data.cognition.isEmpty {
                Text("还没有书目，点右上角添加。")
                    .font(.subheadline)
                    .foregroundColor(ExpeditionStyle.muted)
            } else {
                ForEach(store.data.cognition) { book in
                    HStack(spacing: 4) {
                        Button { editingBook = book } label: {
                            HStack {
                                Text(book.title)
                                    .font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text(book.tag)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(ExpeditionStyle.line.opacity(0.35))
                                    .clipShape(Capsule())
                                    .fixedSize()
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("编辑《\(book.title)》，\(book.tag)")
                        Button { deletingBook = book } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除《\(book.title)》")
                    }
                    .foregroundColor(ExpeditionStyle.ink)
                }
            }
        }
        .padding(16)
        .expeditionPanel()
        .sheet(item: $editingBook) { book in
            NavigationStack { CognitionEditor(book: book) }
        }
        .confirmationDialog("删除这本书？", isPresented: Binding(
            get: { deletingBook != nil },
            set: { if !$0 { deletingBook = nil } }),
            titleVisibility: .visible, presenting: deletingBook) { book in
            Button("删除《\(book.title)》", role: .destructive) {
                _ = store.update { $0.cognition.removeAll { $0.id == book.id } }
                deletingBook = nil
            }
            Button("取消", role: .cancel) { deletingBook = nil }
        }
    }
}

/// Title-row accent only: a small 40pt badged icon in the card's
/// accent color (sky for fitness, mint for cognition). Pastel
/// survives nowhere else on the board.
private func cardTitleIcon(_ systemName: String, tint: Color) -> some View {
    Image(systemName: systemName)
        .font(.system(size: 18))
        .foregroundStyle(tint)
        .frame(width: 40, height: 40)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.35), lineWidth: 1))
        .accessibilityHidden(true)
}

/// Small inline count capsule (replaces PillBadge): caption2 bold,
/// ink text, line background.
private func countBadge(_ text: String) -> some View {
    Text(text)
        .font(.caption2.bold())
        .foregroundColor(ExpeditionStyle.ink)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(ExpeditionStyle.line.opacity(0.35))
        .clipShape(Capsule())
}

// MARK: - Wallet + will editor (user enters their own numbers on-device)
struct WalletEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State var will: Int

    init(gold: Int, diamonds: Int, will: Int) {
        _text = State(initialValue: gold == 0 && diamonds == 0 ? ""
            : "\(gold) / \(diamonds)")
        _will = State(initialValue: will)
    }

    /// One input, two integers: "金币 / 钻石". Thousands separators
    /// (commas or spaces inside a number) are tolerated; anything
    /// else, negatives, or values over the old stepper cap 99999 are
    /// rejected with a reason instead of silently clamped.
    private var amounts: (gold: Int, diamonds: Int)? {
        let halves = text.split(whereSeparator: { "/／".contains($0) })
        guard halves.count == 2,
              let gold = Self.integer(String(halves[0])),
              let diamonds = Self.integer(String(halves[1])),
              gold <= 99999, diamonds <= 99999 else { return nil }
        return (gold, diamonds)
    }

    private static func integer(_ raw: String) -> Int? {
        let cleaned = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty,
              cleaned.allSatisfy(\.isNumber),
              let value = Int(cleaned) else { return nil }
        return value
    }

    private var invalidReason: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "写成「金币 / 钻石」，例如 1200 / 30；都没有就写 0 / 0。" }
        guard amounts == nil else { return nil }
        return "格式应为两个非负整数「金币 / 钻石」，各不超过 99999，例如 1200 / 30。"
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("钱包（一次写完）")
                ExpeditionFormCardDescription("注意项：金币、钻石，写成「金币 / 钻石」，例如 1200 / 30。")
                ExpeditionField("金币 / 钻石", error: invalidReason) {
                    TextField("1200 / 30", text: $text)
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityLabel("金币除以钻石")
                        .accessibilityHint("格式：金币斜杠钻石，例如 1200 斜杠 30")
                        .expeditionInput()
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("意志")
                Stepper("意志充能 \(will)/5", value: $will, in: 0...5)
            }
        }
        .navigationTitle("钱包与意志")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    guard let amounts else { return }
                    if store.update({ $0.gold = amounts.gold
                                      $0.diamonds = amounts.diamonds
                                      $0.willFilled = will }) {
                        dismiss()
                    }
                }.disabled(amounts == nil)
            }
        }
    }
}

// MARK: - Cognition book editor
struct CognitionEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    /// nil = adding a new book; otherwise editing this book in place.
    let book: CognitionBook?
    @State private var title: String
    @State private var tag: String
    @State private var confirmDelete = false

    init(book: CognitionBook? = nil) {
        self.book = book
        _title = State(initialValue: book?.title ?? "")
        _tag = State(initialValue: book?.tag ?? "待读")
    }

    private var tagOptions: [String] {
        // Keep an existing custom tag selectable instead of dropping it.
        var options = ["重读", "待读", "已读"]
        if !options.contains(tag) { options.append(tag) }
        return options
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionField("书名") {
                    TextField("书名", text: $title)
                        .accessibilityLabel("书名")
                        .expeditionInput()
                }
                ExpeditionField("状态") {
                    Picker("状态", selection: $tag) {
                        ForEach(tagOptions, id: \.self) { Text($0).tag($0) }
                    }
                    // System picker, Expedition dress: explicit menu
                    // style (no surprise sheet), mint tint, and the
                    // same row padding/background as the text field
                    // above it instead of the bare system control.
                    .pickerStyle(.menu)
                    .tint(ExpeditionStyle.mint)
                    .foregroundStyle(ExpeditionStyle.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .expeditionInput()
                }
            }
            if book != nil {
                ExpeditionFormCard {
                    Button("删除这本书", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(book == nil ? "添加书目" : "编辑书目")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let saved = store.update { data in
                        if let book, let index = data.cognition.firstIndex(where: { $0.id == book.id }) {
                            data.cognition[index].title = name
                            data.cognition[index].tag = tag
                        } else if book == nil {
                            data.cognition.append(CognitionBook(title: name, tag: tag))
                        }
                    }
                    if saved { dismiss() }
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .confirmationDialog("删除这本书？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let book,
                   store.update({ $0.cognition.removeAll { $0.id == book.id } }) {
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}
