import SwiftUI

struct TodayView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var now = Date()
    @State private var showWisdom = false
    @State private var wisdomIndex = 0
    @State private var showHistory = false
    @State private var wisdomSheetHeight: CGFloat = 320
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init() {
        // Screenshot helpers: --wisdom opens the 锦囊 sheet, --history expands 7-day history
        if CommandLine.arguments.contains("--wisdom") {
            _showWisdom = State(initialValue: true)
        }
        if CommandLine.arguments.contains("--history") {
            _showHistory = State(initialValue: true)
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                header
                progressBar
                willBanner
                survivalCard
                wealthCard
                missionCard
                cognitionCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .onReceive(timer) { now = $0 }
        .sheet(isPresented: $showWisdom) {
            WisdomSheet(quote: SampleWisdom.quotes[wisdomIndex]) {
                wisdomIndex = (wisdomIndex + 1) % SampleWisdom.quotes.count
            } onHeight: { h in
                // Sheet height follows content; ignore sub-point jitter to avoid loops.
                if abs(h - wisdomSheetHeight) > 0.5 { wisdomSheetHeight = h }
            }
            .presentationDetents([.height(wisdomSheetHeight)])
        }
    }

    // MARK: - Header: avatar + gold/diamond (bare, no capsule) + clock
    private var header: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 36, height: 36)
                .overlay(Image(systemName: "person.fill")
                    .font(.system(size: 16))
                    .foregroundColor(.secondary))

            Spacer()

            // Gold coin: bare radial gold circle + number (tap opens 锦囊)
            Button {
                showWisdom = true
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(RadialGradient(
                            colors: [Color(hex: "FFEFA8"), HUDTheme.goldMid, Color(hex: "C77F00")],
                            center: .center, startRadius: 2, endRadius: 10))
                        .frame(width: 18, height: 18)
                    Text("\(SampleToday.gold)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(HUDTheme.goldNumber(scheme))
                }
            }
            .buttonStyle(.plain)

            // Diamond: bare blue diamond shape + number
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: "BFE9FF"), HUDTheme.diamondText],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 13, height: 13)
                    .rotationEffect(.degrees(45))
                Text("\(SampleToday.diamonds)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(HUDTheme.diamondNumber(scheme))
            }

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

    // MARK: - Today progress bar (mint gradient)
    private var progressBar: some View {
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

    // MARK: - Will banner
    private var willBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Stay cool, stay proud")
                .font(.system(size: 14, weight: .heavy))
                .tracking(0.7)
                .foregroundColor(HUDTheme.textColor(scheme))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HUDTheme.willTrack(scheme))
                    Capsule()
                        .fill(LinearGradient(colors: [HUDTheme.willFrom, HUDTheme.willTo],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * Double(SampleToday.willFilled) / 5.0)
                }
            }
            .frame(height: 6)
            HStack {
                Text("意志充能")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.5)
                Text("\(SampleToday.willFilled)/5")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .foregroundColor(HUDTheme.willLabel(scheme))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Survival card (blue pastel)
    private var survivalCard: some View {
        HUDCard(.survival, scheme: scheme) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("生存")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Text("舌顶上颚、气沉丹田、背部撑住")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                    Spacer()
                    PillBadge(text: "今日 \(SampleToday.doneCount)/\(SampleToday.totalCount)", color: HUDTheme.survivalText)
                }
                .foregroundColor(HUDTheme.survivalText)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(SampleToday.exercises) { ex in
                        exerciseRow(ex)
                    }
                }

                // Boxing: single item
                HStack {
                    Text("空击")
                        .font(.system(size: 13, weight: .semibold))
                    Text("5 分钟")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                    Spacer()
                    fitnessCell(done: SampleToday.boxingDone)
                }
                .foregroundColor(HUDTheme.survivalText)

                // 7-day history (display only), toggled by the round chevron
                if showHistory {
                    VStack(spacing: 7) {
                        ForEach(SampleWisdom.history, id: \.day) { h in
                            HStack(spacing: 8) {
                                Text(h.day)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .frame(width: 42, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.45))
                                        Capsule()
                                            .fill(LinearGradient(colors: [HUDTheme.fitDoneFrom, HUDTheme.fitDoneTo],
                                                                 startPoint: .leading, endPoint: .trailing))
                                            .frame(width: geo.size.width * CGFloat(h.done) / 21.0)
                                    }
                                }
                                .frame(height: 6)
                                Text("\(h.done)/21")
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 36, alignment: .trailing)
                            }
                            .foregroundColor(HUDTheme.survivalText)
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showHistory.toggle() }
                    } label: {
                        Circle()
                            .fill(Color.white.opacity(0.7))
                            .frame(width: 20, height: 20)
                            .overlay(Image(systemName: showHistory ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(HUDTheme.survivalText))
                    }
                }
            }
        }
    }

    private func exerciseRow(_ ex: FitnessExercise) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ex.name)
                    .font(.system(size: 13, weight: .semibold))
                Text(ex.unit)
                    .font(.system(size: 11))
                    .foregroundColor(HUDTheme.survivalText.opacity(HUDTheme.cardSubtitleOpacity))
                Spacer()
                if ex.done == ex.total {
                    Text("✓完成")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.75))
                        .clipShape(Capsule())
                }
            }
            HStack(spacing: 5) {
                ForEach(0..<ex.total, id: \.self) { i in
                    fitnessCell(done: i < ex.done)
                }
            }
        }
        .foregroundColor(HUDTheme.survivalText)
        .background(
            LinearGradient(
                colors: [Color(hex: "8ECBF8").opacity(ex.done == ex.total ? 0.20 : 0),
                         Color(hex: "63C7DE").opacity(ex.done == ex.total ? 0.10 : 0)],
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

    // MARK: - Wealth card (yellow pastel)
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
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(SampleToday.btcPrice)
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                    Text(SampleToday.btcChange)
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundColor(SampleToday.btcChangeUp ? Color(hex: "1E7A46") : Color(hex: "B3261E"))
                }
                .foregroundColor(HUDTheme.wealthText)
                Sparkline(points: SampleToday.sparkline)
                    .frame(height: 44)
            }
        }
    }

    // MARK: - Mission card (pink pastel)
    private var missionCard: some View {
        HUDCard(.mission, scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("主线")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Spacer()
                    PillBadge(text: "待填", color: HUDTheme.missionText)
                }
                .foregroundColor(HUDTheme.missionText)
                Text(SampleToday.missionMain)
                    .font(.system(size: 13))
                    .foregroundColor(HUDTheme.missionText)
                HStack {
                    Text(SampleToday.missionToday)
                        .font(.system(size: 13))
                        .foregroundColor(HUDTheme.missionText)
                    Spacer()
                    Text("保存")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(HUDTheme.missionText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white)
                        .clipShape(Capsule())
                }
            }
        }
    }

    // MARK: - Cognition card (green pastel)
    private var cognitionCard: some View {
        HUDCard(.cognition, scheme: scheme) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("认知")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Spacer()
                    PillBadge(text: "\(SampleToday.cognition.count) 本在列", color: HUDTheme.cognitionText)
                }
                .foregroundColor(HUDTheme.cognitionText)
                ForEach(SampleToday.cognition, id: \.title) { item in
                    HStack {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(item.tag)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.85))
                            .clipShape(Capsule())
                    }
                    .foregroundColor(HUDTheme.cognitionText)
                }
            }
        }
    }
}

// MARK: - 锦囊 sheet (dark purple in dark mode, cream in light mode)
// Height follows content: the sheet reports its VStack height so the
// detent can hug it instead of leaving a blank half sheet.
private struct WisdomHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct WisdomSheet: View {
    let quote: (quote: String, source: String)
    let onDraw: () -> Void
    let onHeight: (CGFloat) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 16) {
            Text("刺客锦囊")
                .font(.system(size: 18, weight: .bold))
            Text("50 金币抽一张今日锦囊")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Text(quote.quote)
                .font(.system(size: 16, weight: .medium))
                .multilineTextAlignment(.center)
                .lineSpacing(5)
                .padding(.vertical, 8)
            Text(quote.source)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            HStack(spacing: 12) {
                Button("关闭") { dismiss() }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(Capsule())
                Button { onDraw() } label: {
                    HStack(spacing: 6) {
                        Text("抽一张 · 50")
                        // Same radial gold coin as the header gold/diamond row
                        Circle()
                            .fill(RadialGradient(
                                colors: [Color(hex: "FFEFA8"), HUDTheme.goldMid, Color(hex: "C77F00")],
                                center: .center, startRadius: 1, endRadius: 7))
                            .frame(width: 14, height: 14)
                    }
                }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Color(hex: "3A2E00"))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(HUDTheme.goldText)
                    .clipShape(Capsule())
            }
            .padding(.top, 4)
            Text("智慧辨局，耐心等风，勇气出手 — 猎手")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: WisdomHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(WisdomHeightKey.self, perform: onHeight)
        .background(
            scheme == .dark
                ? LinearGradient(colors: [Color(hex: "2A1F3D"), Color(hex: "1C2030")],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                : LinearGradient(colors: [Color(hex: "FDF3D3"), Color(hex: "FDFAF0")],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
        )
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
