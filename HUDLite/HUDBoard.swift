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
        Exercise(name: "深蹲", sets: 5, repetitions: 100),
        Exercise(name: "推肩", sets: 5, repetitions: 100),
        Exercise(name: "俯卧撑", sets: 5, repetitions: 50),
        Exercise(name: "单臂划船", sets: 5, repetitions: 50),
        Exercise(name: "空击", sets: 1, repetitions: 0)
    ]
    static let restSeconds = 60
    static let boxingSeconds = 300

    enum Phase { case active, resting, finished }
    private(set) var counts: [String: Int]
    private(set) var phase: Phase = .active
    private(set) var exerciseIndex = 0
    private(set) var repetitionsLeft = 0
    private(set) var restUntil: Date?
    private(set) var boxingUntil: Date?
    private(set) var boxingSecondsLeft = boxingSeconds

    init(counts: [String: Int] = [:]) {
        self.counts = counts
        findNextSet()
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
    var isBoxingRunning: Bool { boxingUntil != nil }

    private mutating func findNextSet() {
        for (index, item) in Self.exercises.enumerated() {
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
        boxingUntil = nil
        boxingSecondsLeft = Self.boxingSeconds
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

    mutating func toggleBoxing(at now: Date) {
        guard phase == .active, exercise?.name == "空击" else { return }
        if let boxingUntil {
            boxingSecondsLeft = max(0, Int(ceil(boxingUntil.timeIntervalSince(now))))
            self.boxingUntil = nil
        } else {
            boxingUntil = now.addingTimeInterval(TimeInterval(boxingSecondsLeft))
        }
    }

    /// Returns true when the five-minute timer reaches zero.
    mutating func updateBoxing(at now: Date) -> Bool {
        guard phase == .active, let boxingUntil else { return false }
        boxingSecondsLeft = max(0, Int(ceil(boxingUntil.timeIntervalSince(now))))
        if boxingSecondsLeft == 0 {
            self.boxingUntil = nil
            return true
        }
        return false
    }

    /// Reuses the board's day key, cap, and plan behavior for each set.
    @MainActor
    static func recordSet(_ name: String, at date: Date, in data: inout HUDData) {
        guard let exercise = exercises.first(where: { $0.name == name }) else { return }
        let key = HUDStore.dayKey(date)
        var check = data.days[key] ?? DailyCheck()
        var counts = check.exerciseCounts ?? [:]
        counts[name] = min((counts[name] ?? 0) + 1, exercise.sets)
        check.exerciseCounts = counts
        if check.plan == .unset { check.plan = .training }
        data.days[key] = check
    }
}

private struct TrainingSessionView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State private var session: TrainingSession?
    @State private var now = Date()
    @State private var speaker = AVSpeechSynthesizer()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("离午夜截止还剩 \(midnightText)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let session {
                    if session.phase == .finished {
                        Text("今日训练已记上").font(.title.bold())
                        ForEach(TrainingSession.exercises, id: \.name) { exercise in
                            Text("\(exercise.name)  \(min(session.counts[exercise.name] ?? 0, exercise.sets))/\(exercise.sets)")
                        }
                    } else if session.phase == .resting {
                        Text("休息").font(.largeTitle.bold())
                        Text("\(session.restSecondsLeft(at: now)) 秒")
                            .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                        if let exercise = session.exercise {
                            Text("接下来：\(exercise.name) · 第 \(session.setNumber) 组")
                        }
                        Button("跳过休息") { skipRest() }
                            .buttonStyle(.borderedProminent)
                    } else if let exercise = session.exercise {
                        Text(exercise.name).font(.largeTitle.bold())
                        if exercise.name == "空击" {
                            Text("5 分钟 · 今日最后一项")
                            Text(String(format: "%d:%02d", session.boxingSecondsLeft / 60, session.boxingSecondsLeft % 60))
                                .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                            Button(session.isBoxingRunning ? "暂停" : "开始") { toggleBoxing() }
                                .buttonStyle(.borderedProminent)
                        } else {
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
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .navigationTitle("训练带练")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
            .onAppear { startSession() }
            .onDisappear { speaker.stopSpeaking(at: .immediate) }
            .onReceive(timer) { date in tick(at: date) }
        }
    }

    private var midnightText: String {
        let calendar = Calendar.current
        let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let minutes = max(0, Int(ceil(next.timeIntervalSince(now) / 60)))
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    private func speak(_ words: String) {
        let utterance = AVSpeechUtterance(string: words)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        speaker.speak(utterance)
    }

    private func announceCurrent(_ session: TrainingSession) {
        guard let exercise = session.exercise else { return }
        let group = exercise.name == "空击" ? "五分钟" : "第\(session.setNumber)组"
        speak("\(exercise.name)，\(group)")
    }

    private func startSession() {
        let date = Date()
        now = date
        let counts = store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:]
        let fresh = TrainingSession(counts: counts)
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

    private func toggleBoxing() {
        guard var current = session else { return }
        current.toggleBoxing(at: Date())
        session = current
    }

    private func tick(at date: Date) {
        now = date
        guard var current = session else { return }
        if current.updateRest(at: date) {
            session = current
            announceCurrent(current)
        } else if current.updateBoxing(at: date) {
            session = current
            completeSet()
        } else {
            session = current
        }
    }
}

// MARK: - Restored HUD Lite board
// Content restored from main (HUD Lite v1): wallet strip, day progress,
// will banner, fitness grid, wealth card, cognition card, feed preview.
// Styling reuses the HUDTheme pastel cards (light and dark variants;
// appearance is user-selectable, including follow-system).
// All data starts empty: the user enters their own numbers on-device.
// Nothing real is baked in, and the market card stays empty until a server
// snapshot exists. Main's mission card is not duplicated here — the branch's
// mission scene + MissionEditor already covers it. Main's WisdomSheet is not
// duplicated either — the branch's TipView covers the 锦囊.

struct HUDWalletStrip: View {
    @EnvironmentObject private var store: HUDStore
    @Binding var sheet: TodayView.Panel?
    let now: Date
    @Environment(\.colorScheme) private var scheme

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
                            colors: [Color(hex: "FFEFA8"), HUDTheme.goldMid, Color(hex: "C77F00")],
                            center: .center, startRadius: 2, endRadius: 10))
                        .frame(width: 18, height: 18)
                    Text("\(store.data.gold)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundColor(HUDTheme.goldNumber(scheme))
                }

                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(hex: "BFE9FF"), HUDTheme.diamondText],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 13, height: 13)
                        .rotationEffect(.degrees(45))
                    Text("\(store.data.diamonds)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundColor(HUDTheme.diamondNumber(scheme))
                }

                Text(clockText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundColor(HUDTheme.dimColor(scheme))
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
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DayWindow.startKey) private var startHour = DayWindow.defaultStart
    @AppStorage(DayWindow.endKey) private var endHour = DayWindow.defaultEnd

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(windowLabel)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(scheme == .dark ? HUDTheme.daybarMetaDark : HUDTheme.daybarMetaLight)
                Spacer()
                Text(statusText)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(HUDTheme.daybarRemaining(scheme))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HUDTheme.daybarTrack(scheme))
                    Capsule()
                        .fill(LinearGradient(colors: HUDTheme.progressFill(scheme),
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * progressFraction)
                }
            }
            .frame(height: 8)
        }
        .padding(16)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 20))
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
    @Binding var sheet: TodayView.Panel?
    let now: Date
    @Environment(\.colorScheme) private var scheme
    @State private var editingBook: CognitionBook?
    @State private var deletingBook: CognitionBook?
    @State private var showingTrainingSession = false

    var body: some View {
        Group {
            willBanner
            fitnessCard
            cognitionCard
        }
        .sheet(item: $editingBook) { book in
            NavigationStack { CognitionEditor(book: book) }
        }
        .sheet(isPresented: $showingTrainingSession) {
            TrainingSessionView()
                .environmentObject(store)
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

    // MARK: - Will banner (tap to set)
    private var willBanner: some View {
        Button { sheet = .wallet } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Oucef cool proud")
                    .font(.headline)
                    .foregroundColor(HUDTheme.textColor(scheme))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(HUDTheme.willTrack(scheme))
                        Capsule()
                            .fill(LinearGradient(colors: HUDTheme.willFill(scheme),
                                                 startPoint: .leading, endPoint: .trailing))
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
                .foregroundColor(HUDTheme.willLabel(scheme))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("意志充能，点按调整")
        .accessibilityValue("\(store.data.willFilled)，共 5 格")
    }

    // MARK: - Fitness grid (reads today's DailyCheck; tap 打卡 to edit)
    private var fitnessCard: some View {
        let counts = store.data.days[HUDStore.dayKey(now)]?.exerciseCounts
        let exercises: [(name: String, unit: String)] = [
            ("深蹲", "每组 100"), ("推肩", "每组 100"),
            ("俯卧撑", "每组 50"), ("单臂划船", "每组 50"),
        ]
        let done = exercises.reduce(0) { $0 + min(counts?[$1.name] ?? 0, 5) }
            + ((counts?["空击"] ?? 0) > 0 ? 1 : 0)
        return HUDCard(.survival, scheme: scheme) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("生存")
                        .font(.headline)
                    Spacer()
                    PillBadge(text: "今日 \(done)/21", color: HUDTheme.survivalText)
                    Button("打卡") { sheet = .fitness }
                        .font(.footnote.bold())
                        .foregroundColor(HUDTheme.survivalText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                        .accessibilityLabel("今日训练打卡")
                }
                .foregroundColor(HUDTheme.survivalText)
                Text("舌顶上颚、气沉丹田、背部撑住")
                    .font(.caption)
                    .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))

                Button { showingTrainingSession = true } label: {
                    HStack {
                        Label(done == 21 ? "查看今日训练" : "开始训练", systemImage: "figure.strengthtraining.traditional")
                        Spacer()
                        Text("今日 \(done)/21").monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("start-training")
                .accessibilityHint("今日已完成 \(done) 组，共 21 组")

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(exercises, id: \.name) { ex in
                        exerciseRow(name: ex.name, unit: ex.unit, done: min(counts?[ex.name] ?? 0, 5))
                    }
                }

                HStack {
                    Text("空击")
                        .font(.subheadline.weight(.semibold))
                    Text("5 分钟")
                        .font(.caption)
                        .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                    Spacer()
                    Button { incrementExercise("空击", cap: 1) } label: {
                        fitnessCell(done: (counts?["空击"] ?? 0) > 0)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled((counts?["空击"] ?? 0) > 0)
                    .accessibilityLabel("空击\((counts?["空击"] ?? 0) > 0 ? "，已完成" : "，点按记为完成")")
                }
                .foregroundColor(HUDTheme.survivalText)
            }
        }
    }

    /// Tapping a grid cell records one more set for today (capped at
    /// the board's display cap) without opening the editor.
    private func incrementExercise(_ name: String, cap: Int) {
        let key = HUDStore.dayKey(now)
        _ = store.update { data in
            var check = data.days[key] ?? DailyCheck()
            var counts = check.exerciseCounts ?? [:]
            counts[name] = min((counts[name] ?? 0) + 1, cap)
            check.exerciseCounts = counts
            if check.plan == .unset { check.plan = .training }
            data.days[key] = check
        }
    }

    private func exerciseRow(name: String, unit: String, done: Int) -> some View {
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
                        .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                }
                Spacer(minLength: 4)
                if done == 5 {
                    Text("✓完成")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Capsule())
                }
            }
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    Button { incrementExercise(name, cap: 5) } label: {
                        fitnessCell(done: i < done)
                            .frame(width: 24, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(done >= 5)
                    .accessibilityLabel(done >= 5
                        ? "\(name) 已完成 5 组"
                        : "\(name) 第 \(i + 1) 组\(i < done ? "，已完成" : "")，点按加一组")
                }
            }
        }
        .foregroundColor(HUDTheme.survivalText)
        .background(
            LinearGradient(
                colors: [Color(hex: "8ECBF8").opacity(done == 5 ? 0.20 : 0),
                         Color(hex: "63C7DE").opacity(done == 5 ? 0.10 : 0)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func fitnessCell(done: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(done
                      ? LinearGradient(colors: [HUDTheme.fitDoneFrom, HUDTheme.fitDoneTo],
                                       startPoint: .top, endPoint: .bottom)
                      : LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.35)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 20, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(HUDTheme.survivalText.opacity(0.35), lineWidth: 1))
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(HUDTheme.survivalText)
            }
        }
    }

    // MARK: - Cognition card (user adds their own books on-device)
    private var cognitionCard: some View {
        HUDCard(.cognition, scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("认知")
                        .font(.headline)
                    Spacer()
                    PillBadge(text: "\(store.data.cognition.count) 本在列", color: HUDTheme.cognitionText)
                    Button("添加") { sheet = .book }
                        .font(.footnote.bold())
                        .foregroundColor(HUDTheme.cognitionText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                        .accessibilityLabel("添加书目")
                }
                .foregroundColor(HUDTheme.cognitionText)
                if store.data.cognition.isEmpty {
                    Text("还没有书目，点右上角添加。")
                        .font(.subheadline)
                        .foregroundColor(HUDTheme.cognitionText.opacity(HUDTheme.cardSubtitleOpacity))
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
                                        .background(Color.white.opacity(0.85))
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
                        .foregroundColor(HUDTheme.cognitionText)
                    }
                }
            }
        }
    }

}

// MARK: - Feed row + source icon (shared by Today preview and Messages)
struct FeedRow: View {
    let item: FeedItem
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            feedSourceIcon(item.source, scheme: scheme)
                .frame(width: 26, height: 26)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(feedSourceName(item.source))
            Text(item.title)
                .font(item.unread ? .subheadline.bold() : .subheadline)
                .foregroundColor(ExpeditionStyle.ink)
                .opacity(item.unread ? 1 : 0.65)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.time)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(ExpeditionStyle.muted)
                if item.unread {
                    Circle()
                        .fill(HUDTheme.unreadRed)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// Spoken name for a feed source icon (the glyphs alone are unreadable
/// to VoiceOver).
func feedSourceName(_ source: FeedItem.FeedSource) -> String {
    switch source {
    case .briefing: return "简报"
    case .x: return "X 动态"
    case .flash: return "快讯"
    case .cme: return "CME 行情"
    }
}

@ViewBuilder
func feedSourceIcon(_ source: FeedItem.FeedSource, scheme: ColorScheme) -> some View {
    switch source {
    case .briefing:
        Text("₿")
            .font(.body.bold())
            .foregroundColor(HUDTheme.msgBtc(scheme))
    case .x:
        Text("𝕏")
            .font(.subheadline.bold())
            .foregroundColor(HUDTheme.msgX(scheme))
    case .flash:
        // Text-presentation bolt so the color applies (emoji ignores it)
        Text("\u{26A1}\u{FE0E}")
            .font(.body.bold())
            .foregroundColor(HUDTheme.msgFlash(scheme))
    case .cme:
        // CME shares the flash color; SF Symbol so the color applies
        Image(systemName: "chart.line.uptrend.xyaxis")
            .font(.subheadline.bold())
            .foregroundColor(HUDTheme.msgFlash(scheme))
    }
}

// MARK: - Wallet + will editor (user enters their own numbers on-device)
struct WalletEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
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
        Form {
            Section("钱包（一次写完）") {
                Text("注意项：金币、钻石，写成「金币 / 钻石」，例如 1200 / 30。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("1200 / 30", text: $text)
                    .keyboardType(.numbersAndPunctuation)
                    .accessibilityLabel("金币除以钻石")
                    .accessibilityHint("格式：金币斜杠钻石，例如 1200 斜杠 30")
                if let invalidReason {
                    Label(invalidReason, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(scheme == .dark ? Color.orange : Color(hex: "9A5B00"))
                }
            }
            Section("意志") {
                Stepper("意志充能 \(will)/5", value: $will, in: 0...5)
            }
        }
        .expeditionForm()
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
        Form {
            TextField("书名", text: $title)
                .accessibilityLabel("书名")
            Picker("状态", selection: $tag) {
                ForEach(tagOptions, id: \.self) { Text($0).tag($0) }
            }
            if book != nil {
                Section {
                    Button("删除这本书", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .expeditionForm()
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
