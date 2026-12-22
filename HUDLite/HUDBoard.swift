import SwiftUI

// MARK: - Restored HUD Lite board
// Content restored from main (HUD Lite v1): wallet strip, day progress,
// will banner, fitness grid, wealth card, cognition card, feed preview.
// Styling reuses the HUDTheme pastel cards (dark variants; the app forces dark mode).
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
        HStack(spacing: 12) {
            Circle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 36, height: 36)
                .overlay(Image(systemName: "person.fill")
                    .font(.system(size: 16))
                    .foregroundColor(.secondary))

            Spacer()

            Button { sheet = .wallet } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(RadialGradient(
                            colors: [Color(hex: "FFEFA8"), HUDTheme.goldMid, Color(hex: "C77F00")],
                            center: .center, startRadius: 2, endRadius: 10))
                        .frame(width: 18, height: 18)
                    Text("\(store.data.gold)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(HUDTheme.goldNumber(scheme))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("金币，点按设置")

            Button { sheet = .wallet } label: {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(hex: "BFE9FF"), HUDTheme.diamondText],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 13, height: 13)
                        .rotationEffect(.degrees(45))
                    Text("\(store.data.diamonds)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(HUDTheme.diamondNumber(scheme))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("钻石，点按设置")

            Text(clockText)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(HUDTheme.dimColor(scheme))
        }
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

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("12:00 — 次日 04:00")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(scheme == .dark ? HUDTheme.daybarMetaDark : HUDTheme.daybarMetaLight)
                Spacer()
                Text("今日还剩 \(remainingText)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HUDTheme.daybarRemaining)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HUDTheme.daybarTrack(scheme))
                    Capsule()
                        .fill(LinearGradient(colors: [HUDTheme.progressFrom, HUDTheme.progressTo],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * progressFraction)
                }
            }
            .frame(height: 8)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // Day window: 12:00 -> next day 04:00 (16h)
    private var progressFraction: Double {
        let cal = Calendar.current
        let h = cal.component(.hour, from: now)
        let m = cal.component(.minute, from: now)
        let mins = h * 60 + m
        if mins >= 12 * 60 {
            return Double(mins - 12 * 60) / Double(16 * 60)
        } else if mins < 4 * 60 {
            return Double(mins + 12 * 60) / Double(16 * 60)
        }
        // 04:00–12:00: today's window has ended, bar full.
        return 1
    }

    private var remainingText: String {
        let cal = Calendar.current
        let h = cal.component(.hour, from: now)
        let m = cal.component(.minute, from: now)
        let mins = h * 60 + m
        let remain: Int
        if mins >= 12 * 60 {
            remain = 16 * 60 - (mins - 12 * 60)
        } else if mins < 4 * 60 {
            remain = 4 * 60 - mins
        } else {
            // 04:00–12:00: today's window has ended, nothing left.
            remain = 0
        }
        return "\(remain / 60) 小时 \(remain % 60) 分"
    }
}

struct HUDBoardSection: View {
    @EnvironmentObject private var store: HUDStore
    @Binding var sheet: TodayView.Panel?
    let now: Date
    let openMessages: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var editingBook: CognitionBook?
    @State private var deletingBook: CognitionBook?

    var body: some View {
        Group {
            willBanner
            fitnessCard
            if store.data.market == nil && store.data.feed.isEmpty {
                // Unsynced server data collapses to one tappable row.
                syncPlaceholder("行情与简报未同步 · 连接 AI 服务后显示")
                cognitionCard
            } else {
                wealthCard
                cognitionCard
                feedPreview
            }
        }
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

    /// One-line collapsed row for unsynced server data; tapping goes to
    /// the Muse / AI-service connection settings instead of a dead card.
    private func syncPlaceholder(_ title: String) -> some View {
        Button { sheet = .muse } label: {
            HStack(spacing: 10) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(ExpeditionStyle.mint)
                Text(title).font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                Spacer()
                Text("去连接").font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.mint)
                Image(systemName: "chevron.right").font(.caption.bold())
                    .foregroundStyle(ExpeditionStyle.muted)
            }
            .padding(16).expeditionPanel()
        }.buttonStyle(.plain)
    }

    // MARK: - Will banner (tap to set)
    private var willBanner: some View {
        Button { sheet = .wallet } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Oucef cool proud")
                    .font(.system(size: 14, weight: .heavy))
                    .tracking(0.7)
                    .foregroundColor(HUDTheme.textColor(scheme))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(HUDTheme.willTrack(scheme))
                        Capsule()
                            .fill(LinearGradient(colors: [HUDTheme.willFrom, HUDTheme.willTo],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * Double(store.data.willFilled) / 5.0)
                    }
                }
                .frame(height: 6)
                HStack {
                    Text("意志充能")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                    Text("\(store.data.willFilled)/5")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .foregroundColor(HUDTheme.willLabel(scheme))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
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
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Text("舌顶上颚、气沉丹田、背部撑住")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                    Spacer()
                    PillBadge(text: "今日 \(done)/21", color: HUDTheme.survivalText)
                    Button("打卡") { sheet = .fitness }
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(HUDTheme.survivalText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Capsule())
                }
                .foregroundColor(HUDTheme.survivalText)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(exercises, id: \.name) { ex in
                        exerciseRow(name: ex.name, unit: ex.unit, done: min(counts?[ex.name] ?? 0, 5))
                    }
                }

                HStack {
                    Text("空击")
                        .font(.system(size: 13, weight: .semibold))
                    Text("5 分钟")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                    Spacer()
                    Button { incrementExercise("空击", cap: 1) } label: {
                        fitnessCell(done: (counts?["空击"] ?? 0) > 0)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
            HStack {
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                Text(unit)
                    .font(.system(size: 11))
                    .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                Spacer()
                if done == 5 {
                    Text("✓完成")
                        .font(.system(size: 9.5, weight: .bold))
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
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name) 第 \(i + 1) 组\(i < done ? "，已完成" : "")，点按加一组")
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
                    .stroke(Color.white.opacity(0.8), lineWidth: 1))
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
            }
        }
    }

    // MARK: - Wealth card (empty until a server snapshot exists)
    private var wealthCard: some View {
        HUDCard(.wealth, scheme: scheme) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("财富")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Spacer()
                    Text("BTC 永续")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.wealthText.opacity(HUDTheme.cardSubtitleOpacity))
                }
                .foregroundColor(HUDTheme.wealthText)
                if let market = store.data.market {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(market.price)
                            .font(.system(size: 17, weight: .bold, design: .monospaced))
                        Text(market.change)
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundColor(market.up ? Color(hex: "1E7A46") : Color(hex: "B3261E"))
                    }
                    .foregroundColor(HUDTheme.wealthText)
                    Sparkline(points: market.points)
                        .frame(height: 44)
                } else {
                    Button { sheet = .muse } label: {
                        HStack {
                            Text("暂无行情，未同步")
                                .font(.system(size: 13))
                            Spacer()
                            Text("去连接").font(.system(size: 12, weight: .bold))
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        }
                        .foregroundColor(HUDTheme.wealthText.opacity(HUDTheme.cardSubtitleOpacity))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Cognition card (user adds their own books on-device)
    private var cognitionCard: some View {
        HUDCard(.cognition, scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("认知")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Spacer()
                    PillBadge(text: "\(store.data.cognition.count) 本在列", color: HUDTheme.cognitionText)
                    Button("添加") { sheet = .book }
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(HUDTheme.cognitionText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Capsule())
                }
                .foregroundColor(HUDTheme.cognitionText)
                if store.data.cognition.isEmpty {
                    Text("还没有书目，点右上角添加。")
                        .font(.system(size: 13))
                        .foregroundColor(HUDTheme.cognitionText.opacity(HUDTheme.cardSubtitleOpacity))
                } else {
                    ForEach(store.data.cognition) { book in
                        HStack(spacing: 4) {
                            Button { editingBook = book } label: {
                                HStack {
                                    Text(book.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    Text(book.tag)
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.white.opacity(0.85))
                                        .clipShape(Capsule())
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑《\(book.title)》，\(book.tag)")
                            Button { deletingBook = book } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .frame(width: 36, height: 44)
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

    // MARK: - Feed preview (full list lives in Messages)
    private var feedPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最新动态")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(ExpeditionStyle.ink)
                Spacer()
                Button("全部") { openMessages() }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ExpeditionStyle.mint)
            }
            if store.data.feed.isEmpty {
                Button { sheet = .muse } label: {
                    HStack {
                        Text("暂无简报与动态，未同步")
                        Spacer()
                        Text("去连接").fontWeight(.bold)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .font(.subheadline)
                    .foregroundStyle(ExpeditionStyle.muted)
                }.buttonStyle(.plain)
            } else {
                ForEach(store.data.feed.prefix(2)) { item in
                    Button { openMessages() } label: {
                        FeedRow(item: item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.title)，打开消息查看详情")
                }
            }
        }
        .padding(16)
        .expeditionPanel()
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
            Text(item.title)
                .font(.system(size: 13.5, weight: item.unread ? .bold : .regular))
                .foregroundColor(ExpeditionStyle.ink)
                .opacity(item.unread ? 1 : 0.65)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.time)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(ExpeditionStyle.muted)
                if item.unread {
                    Circle()
                        .fill(HUDTheme.unreadRed)
                        .frame(width: 8, height: 8)
                }
            }
        }
    }
}

@ViewBuilder
func feedSourceIcon(_ source: FeedItem.FeedSource, scheme: ColorScheme) -> some View {
    switch source {
    case .briefing:
        Text("₿")
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(HUDTheme.msgBtc(scheme))
    case .x:
        Text("𝕏")
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(HUDTheme.msgX(scheme))
    case .flash:
        // Text-presentation bolt so the color applies (emoji ignores it)
        Text("\u{26A1}\u{FE0E}")
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(HUDTheme.msgFlash(scheme))
    case .cme:
        // CME shares the flash color; SF Symbol so the color applies
        Image(systemName: "chart.line.uptrend.xyaxis")
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(HUDTheme.msgFlash(scheme))
    }
}

// MARK: - Sparkline (brown/gold line)
struct Sparkline: View {
    let points: [Double]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let stepX = w / CGFloat(max(points.count - 1, 1))
            let pts: [CGPoint] = points.enumerated().map { i, v in
                CGPoint(x: CGFloat(i) * stepX, y: h - CGFloat(v) * h)
            }
            ZStack {
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: CGPoint(x: first.x, y: h))
                    for pt in pts { p.addLine(to: pt) }
                    p.addLine(to: CGPoint(x: pts.last?.x ?? 0, y: h))
                    p.closeSubpath()
                }
                .fill(HUDTheme.chartLine.opacity(0.18))
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: first)
                    for pt in pts.dropFirst() { p.addLine(to: pt) }
                }
                .stroke(HUDTheme.chartLine, lineWidth: 2)
            }
        }
    }
}

// MARK: - Wallet + will editor (user enters their own numbers on-device)
struct WalletEditor: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State var gold: Int
    @State var diamonds: Int
    @State var will: Int

    var body: some View {
        Form {
            Section("钱包") {
                Stepper("金币 \(gold)", value: $gold, in: 0...99999)
                Stepper("钻石 \(diamonds)", value: $diamonds, in: 0...99999)
            }
            Section("意志") {
                Stepper("意志充能 \(will)/5", value: $will, in: 0...5)
            }
        }
        .navigationTitle("钱包与意志")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if store.update({ $0.gold = gold; $0.diamonds = diamonds; $0.willFilled = will }) {
                        dismiss()
                    }
                }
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
