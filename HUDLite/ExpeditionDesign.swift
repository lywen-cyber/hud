import SwiftUI

import UIKit

enum ExpeditionStyle {
    static func adaptive(_ light: String, _ dark: String) -> Color {
        func uiColor(_ hex: String) -> UIColor {
            let n = UInt64(hex, radix: 16) ?? 0
            return UIColor(red: CGFloat((n >> 16) & 255) / 255,
                           green: CGFloat((n >> 8) & 255) / 255,
                           blue: CGFloat(n & 255) / 255, alpha: 1)
        }
        return Color(uiColor: UIColor { traits in
            uiColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    static let background = adaptive("FBF8F1", "171310")
    static let panel = adaptive("FEFCF8", "221C16")
    static let line = adaptive("E7DFD2", "33291F")
    static let ink = adaptive("2A251D", "F2EBDD")
    static let muted = adaptive("6F6960", "A89E8D")
    /// Terracotta accent, the Blob bright terracotta orange (ou-masa-08, sampled
    /// #D85E2C): unread dots, icons, decorative fills. The warm
    /// design darkened this to #A1593B for 4.5:1 text contrast
    /// (401002d); the user said the theme looked too dark and
    /// wants the logo colour back (2026-12-25).
    static let mint = adaptive("D85E2C", "E08A68")
    /// Terracotta fill that carries white text (user bubbles,
    /// primary buttons, send buttons, ring arc, progress fills):
    /// logo #D85E2C. White on it is about 3.8:1, fine for the bold
    /// button/bubble text it carries (3:1 large-text bar); dark
    /// keeps #E08A68 (7.04:1 with dark ink).
    static let mintFill = adaptive("D85E2C", "E08A68")
    /// Terracotta text for small text on light/dark surfaces:
    /// darkened warm terracotta #A1593B, 5.11:1 on panel and
    /// 4.94:1 on background in light mode (4.5:1 bar). The logo
    /// #D85E2C is only 3.56-3.69:1, so it is kept for large text,
    /// icons and strokes only — see `mintTextBright`.
    /// #E08A68 is 6.43:1 on dark panel.
    static let mintText = adaptive("A1593B", "E08A68")
    /// Logo terracotta #D85E2C for large text (≥14pt bold / ≥18pt),
    /// icons and strokes only — 3.69:1 on panel, above the 3:1
    /// large-text bar but below 4.5:1, so never for small text.
    static let mintTextBright = adaptive("D85E2C", "E08A68")
    /// Text on a terracotta fill (mintFill): white on terracotta
    /// (light mode), dark warm ink on the pale terracotta (dark mode).
    static let onMint = adaptive("FFFFFF", "171310")
    static let gold = adaptive("88570C", "F3C878")
    /// Alert red (unread dot, destructive text). The single red.
    static let danger = adaptive("B42318", "FF8A7A")
    /// Warm umber: group header dots (生存/认知/书目/训练). A muted
    /// terracotta-family brown, so the secondary accent stays warm
    /// (no blue, no green in the token set).
    static let sky = adaptive("8C6047", "C49A7A")
    /// Deep rich gold for the coin count (wallet strip): a true gold,
    /// not the muddy olive the `gold` token darkened to for 4.5:1.
    /// Dark value is a lighter gold for dark mode.
    static let coinGold = adaptive("8A6D00", "E9C46A")
    /// Warm bronze for the diamond count (wallet strip): a polished
    /// champagne-bronze, so the gem reads as a gem, not a brown dot.
    static let gem = adaptive("6E5B3E", "D9C49A")
    static let sceneTop = adaptive("F3EAD9", "2C2318")
    static let sceneBottom = adaptive("E4D9C4", "1D1712")
    static let sceneShade = adaptive("F3EAD9", "241B13")
    static let sceneInk = adaptive("2E241A", "F2EBDD")
    static let sceneMuted = adaptive("6F6960", "CFC3B0")
}


/// Progress ring: a thick arc (ExpeditionStyle.mintFill) over a base ring
/// (ExpeditionStyle.line), big center number + small label underneath
/// (reference: "5/6" over "打包"). Pure display: no logic, no game
/// numbers change — callers pass already-computed values.
struct ExpeditionProgressRing: View {
    /// Completed fraction, 0...1 (clamped).
    let fraction: Double
    /// Big center text, e.g. "5/16".
    let center: String
    /// Small label under the ring, e.g. "今日训练" or an exercise
    /// name. nil hides the label.
    let label: String?
    var size: CGFloat = 96
    var lineWidth: CGFloat = 10
    /// VoiceOver reads the ring as one element; defaults to
    /// "<label> <center>" (or just the center with no label).
    var accessibilityText: String? = nil

    private var clampedFraction: Double { min(max(fraction, 0), 1) }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(ExpeditionStyle.line, lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: clampedFraction)
                    .stroke(ExpeditionStyle.mintFill,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(center)
                    .font(.system(size: size * 0.26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ExpeditionStyle.ink)
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
            }
            .frame(width: size, height: size)
            if let label {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(ExpeditionStyle.muted)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? defaultAccessibilityText)
    }

    private var defaultAccessibilityText: String {
        if let label { return "\(label) \(center)" }
        return center
    }
}

/// Group header, the one form for Tools groups, Today sections and the
/// books group: a small low-saturation warm dot + bold group name +
/// a warm-gray count ("n/m") on the right (nil count hides it: the
/// fitness card carries its count in the progress ring below the
/// header instead). The dot color comes from the existing warm
/// tokens only (terracotta shades, warm umber, gold) — never green.
/// The count is plain muted text, not a badge, and stays its own
/// element so UI tests can still read it.
struct GroupHeader<Trailing: View>: View {
    let title: String
    let dot: Color
    let count: String?
    let trailing: () -> Trailing

    /// Plain header: dot + title + count, nothing after the count.
    init(title: String, dot: Color, count: String?) where Trailing == EmptyView {
        self.title = title
        self.dot = dot
        self.count = count
        self.trailing = { EmptyView() }
    }

    /// Header with a trailing action (e.g. 打卡 / 添加) after the count.
    init(title: String, dot: Color, count: String?,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.dot = dot
        self.count = count
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dot)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(ExpeditionStyle.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let count {
                Text(count)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(ExpeditionStyle.muted)
                    .fixedSize()
            }
            trailing()
        }
    }
}

struct ExpeditionArt: View {
    var tint: Color = ExpeditionStyle.mint

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*w, y: y*h) }
            func line(_ points: [CGPoint], color: Color, width: CGFloat = 1) {
                var p = Path()
                p.addLines(points)
                context.stroke(p, with: .color(color), lineWidth: width)
            }
            for i in 0...16 {
                let x = CGFloat(i)/16
                line([point(x, 0), point(x, 1)], color: tint.opacity(0.055))
            }
            for i in 0...9 {
                let y = CGFloat(i)/9
                line([point(0,y), point(1,y)], color: tint.opacity(0.055))
            }
            let center = point(0.78, 0.34)
            for radius in [0.13, 0.19, 0.25] as [CGFloat] {
                let r = h * radius
                let circle = Path(ellipseIn: CGRect(x: center.x-r, y: center.y-r, width: r*2, height: r*2))
                context.stroke(circle, with: .color(tint.opacity(0.27)), lineWidth: 1)
            }
            for i in 0..<26 {
                let x = CGFloat((i*73+19)%101)/101
                let y = CGFloat((i*37+7)%49)/100
                let p = point(x,y)
                context.fill(Path(ellipseIn: CGRect(x:p.x, y:p.y, width:2, height:2)), with: .color(tint.opacity(0.55)))
            }
            let ridges: [[CGFloat]] = [
                [0.73,0.65,0.69,0.48,0.61,0.55,0.40,0.62,0.49,0.66,0.51,0.57,0.44,0.60,0.51,0.67,0.56],
                [0.82,0.72,0.79,0.61,0.70,0.54,0.68,0.59,0.75,0.61,0.70,0.53,0.69,0.62,0.78,0.64,0.72],
                [0.91,0.83,0.87,0.76,0.84,0.68,0.77,0.70,0.85,0.74,0.82,0.69,0.78,0.72,0.88,0.77,0.84]
            ]
            for (j, ridge) in ridges.enumerated() {
                let pts = ridge.enumerated().map { point(CGFloat($0.offset)/CGFloat(ridge.count-1), $0.element) }
                var shape = Path()
                shape.addLines(pts)
                shape.addLine(to: point(1,1)); shape.addLine(to: point(0,1)); shape.closeSubpath()
                let base = [
                    ExpeditionStyle.adaptive("E8DCC8", "3A2E20"),
                    ExpeditionStyle.adaptive("DCCBB2", "33281C"),
                    ExpeditionStyle.adaptive("CBB797", "2B2216")
                ][j]
                context.fill(shape, with: .color(base))
                line(pts, color: tint.opacity(0.58 - Double(j)*0.12))
                for k in stride(from: 1, to: pts.count-1, by: 2) {
                    line([pts[k], point(CGFloat(k+1)/16, min(1, ridge[k]+0.17)), point(CGFloat(k+2)/16, 1)],
                         color: tint.opacity(0.12))
                }
            }
            var route = Path()
            route.move(to: point(0.45,0.96))
            route.addQuadCurve(to: point(0.72,0.82), control: point(0.51,0.79))
            route.addQuadCurve(to: point(0.89,0.60), control: point(0.88,0.81))
            context.stroke(route, with: .color(ExpeditionStyle.gold.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            for p in [point(0.45,0.96), point(0.72,0.82), point(0.89,0.60)] {
                context.fill(Path(ellipseIn: CGRect(x:p.x-3,y:p.y-3,width:6,height:6)), with: .color(ExpeditionStyle.gold))
            }
        }
        .accessibilityHidden(true)
    }
}

struct ExpeditionPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ExpeditionStyle.panel, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(ExpeditionStyle.line, lineWidth: 1))
    }
}

extension View {
    func expeditionPanel() -> some View { modifier(ExpeditionPanel()) }

    /// Sheets use the same page background as the four tabs instead of
    /// the system grouped background, so opening an editor does not
    /// feel like leaving the app. Form rows keep their system grouped
    /// row background (readable in both schemes); only the page behind
    /// the groups changes. Section headers/footers sit on
    /// ExpeditionStyle.background: system secondary is ~3.3:1 there in
    /// light mode (standard for grouped footers), ~5.9:1 in dark.
    func expeditionForm() -> some View {
        scrollContentBackground(.hidden)
            .background(ExpeditionStyle.background)
    }
}

enum AppTheme: String, CaseIterable {
    case system, light, dark

    /// nil lets the system appearance decide.
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// Configurable "day window" for the Today progress bar (batch 5).
/// Stored as whole hours; the end hour may fall on the next day
/// (default 12:00 -> next day 04:00).
enum DayWindow {
    static let startKey = "dayWindow.startHour"
    static let endKey = "dayWindow.endHour"
    static let defaultStart = 12
    static let defaultEnd = 4

    /// Whether the window crosses midnight: end <= start (end == start
    /// is a full 24h window). Same rule as `HUDStore.dayDate` — keep
    /// them in sync.
    static func isOvernight(start: Int, end: Int) -> Bool { end <= start }

    /// One-line window description, shared by the Appearance page and
    /// the assistant context pack so both always agree: a same-day
    /// window reads "09:00 → 17:00", an overnight window
    /// "12:00 → 次日 04:00".
    static func describe(start: Int, end: Int) -> String {
        let startText = String(format: "%02d:00", start)
        let endText = String(format: "%02d:00", end)
        return isOvernight(start: start, end: end)
            ? "\(startText) → 次日 \(endText)"
            : "\(startText) → \(endText)"
    }
}

struct AppearanceView: View {
    @AppStorage("appearance.theme") private var theme = AppTheme.light
    @AppStorage(DayWindow.startKey) private var dayStart = DayWindow.defaultStart
    @AppStorage(DayWindow.endKey) private var dayEnd = DayWindow.defaultEnd
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("界面主题")
                // Option rows instead of a segmented picker: three
                // segments truncate at accessibility text sizes,
                // full-width rows never do.
                ExpeditionRowGroup {
                    ForEach(AppTheme.allCases, id: \.self) { option in
                        Button { theme = option } label: {
                            ExpeditionRow {
                                ExpeditionRowContent {
                                    ExpeditionRowTitle(option.title)
                                }
                                ExpeditionRowActions {
                                    if theme == option {
                                        Image(systemName: "checkmark")
                                            .font(.body.bold())
                                            .foregroundStyle(ExpeditionStyle.mint)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(theme == option ? [.isSelected] : [])
                    }
                }
                ExpeditionFormCardDescription("选择后立即应用，并保存在这台设备上。")
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("今日窗口")
                HStack(alignment: .top, spacing: 16) {
                    ExpeditionField("开始") {
                        WheelPicker(hour: $dayStart, label: "开始时间")
                    }
                    .frame(maxWidth: .infinity)
                    ExpeditionField("结束") {
                        WheelPicker(hour: $dayEnd, label: "结束时间")
                    }
                    .frame(maxWidth: .infinity)
                }
                ExpeditionFormCardDescription("当前窗口：\(DayWindow.describe(start: dayStart, end: dayEnd))。今日页的进度条按这个窗口计算；结束早于开始时按次日算（默认 12:00 到次日 04:00），结束晚于开始时按当日算（例如 09:00 到 17:00）。窗口开始前显示「窗口未开始」。改窗口不移动已有记录。")
            }
            ExpeditionFormCardTitle("预览")
            HStack(spacing: 12) {
                Image(systemName: "flag.fill").foregroundStyle(ExpeditionStyle.gold)
                VStack(alignment: .leading, spacing: 4) {
                    Text("今日主线").font(.headline).foregroundStyle(ExpeditionStyle.ink)
                    Text("任务与角色状态").font(.caption).foregroundStyle(ExpeditionStyle.muted)
                }
                Spacer()
                Circle().fill(ExpeditionStyle.mint).frame(width: 18, height: 18)
            }.padding(16).expeditionPanel()
        }
        .preferredColorScheme(theme.scheme)
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "完成") { dismiss() }
            }
        }
    }
}

// MARK: - Shared form shell (ExpeditionForm)
//
// Structure borrowed from swiftui-flx (Card + Form Field + Item —
// shadcn/ui for SwiftUI, copy-paste, no dependency), re-skinned with
// Expedition tokens (terracotta primary, warm paper background,
// warm-white cards, warm charcoal ink). One definition; every
// secondary/tertiary form page uses these
// pieces instead of native Form/List, so no page hand-styles its rows.
//
// Spacing rhythm (flx, adapted): field internals 8, label-to-control 4,
// card padding and internal gaps 16, row gap 12, group stacking 4,
// page padding 20 (matches the primary pages). Card radius 20 matches
// expeditionPanel; rows and inputs use 12. No validation or focus logic
// lives here — errors are caller-computed, like flx.

/// Page wrapper: ScrollView + spaced stack + page padding + background.
/// Replaces `Form` at the top level of a secondary/tertiary page.
/// The caller sets navigationTitle / toolbar as usual.
struct ExpeditionFormPage<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(20)
        }
        .background(ExpeditionStyle.background)
    }
}

/// Card container (flx Card): one white panel holding a section of fields.
/// Header / content / footer are plain views inside; use
/// ExpeditionFormCardTitle / ExpeditionFormCardDescription for the header.
struct ExpeditionFormCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .padding(16)
            .expeditionPanel()
    }
}

/// Card title: semibold, ink. Card description: subheadline, muted.
struct ExpeditionFormCardTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.title3.weight(.semibold)).foregroundStyle(ExpeditionStyle.ink)
    }
}

struct ExpeditionFormCardDescription: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
    }
}

/// One labelled field (flx FormField + FieldLabel): label over the control,
/// optional description and caller-computed error underneath. Pure spacing
/// wrapper — no background, no border.
struct ExpeditionField<Content: View>: View {
    let label: String
    let description: String?
    let error: String?
    let content: Content
    init(_ label: String, description: String? = nil, error: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.label = label
        self.description = description
        self.error = error
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.subheadline).foregroundStyle(ExpeditionStyle.ink)
            content
            if let description {
                Text(description).font(.footnote).foregroundStyle(ExpeditionStyle.muted)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }
}

/// Styled input (TextField / TextEditor): panel background, radius 12,
/// 1pt line border. Apply to the control, not the field wrapper.
struct ExpeditionInput: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .background(ExpeditionStyle.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(ExpeditionStyle.line, lineWidth: 1))
    }
}

extension View {
    func expeditionInput() -> some View { modifier(ExpeditionInput()) }
}

/// Terracotta capsule primary button (flx Button, primary). Full-width,
/// terracotta fill, on-terracotta text, pressed state dims to 0.7. The label is inset
/// horizontally so its content never touches the capsule's rounded
/// ends — a full-width label (the training button's trailing count)
/// was being clipped by the curve.
struct ExpeditionPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(ExpeditionStyle.onMint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .background(ExpeditionStyle.mintFill, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    func expeditionPrimaryButton() -> some View {
        buttonStyle(ExpeditionPrimaryButtonStyle())
    }
}

// MARK: - Top bar
//
// One top-bar set for the whole app: a round button for back/close, a
// centered inline title, capsules for text actions. The buttons
// are bare ink glyphs/text with no custom fill or border; the native
// toolbar glass is the frame -- never the system blue. Sizes
// are fixed (36pt circle, 34pt capsule) so a long title cannot squeeze
// the buttons and a long label cannot push the title out.

/// Round top-bar button: back (chevron.left), close (xmark), or one
/// icon action (new chat, inbox). Bare 15pt ink glyph in a 36pt box;
/// no custom fill/border; hit area is 44x44 (transparent padding
/// around the 36pt box). `label` is the VoiceOver / UI-test label: it
/// keeps the word the old text button used (关闭 / 完成 / 新会话 …),
/// so existing UI tests keep finding the button.
struct TopBarCircleButton: View {
    let systemName: String
    let label: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ExpeditionStyle.ink)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        // 44pt hit area: the visual circle stays 36pt, the frame
        // around it makes the tappable area 44x44.
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(label)
    }
}

/// Round top-bar avatar: the account entry point on the Tools page.
/// Signed in, it shows the account's initial on a terracotta fill;
/// signed out, a person glyph on the panel fill. Same 36pt circle
/// and 44x44 hit area as TopBarCircleButton. The accessibility
/// label stays "AI 与同步" so the UI tests that open the AI & Sync
/// page from this button keep finding it.
struct AvatarTopBarButton: View {
    /// The signed-in account, if any. Loaded from the Keychain;
    /// the parent reloads it when a sheet closes (sign-in/out
    /// happens inside the AI & Sync sheet).
    let account: AppleAccount?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if let initial {
                    Circle()
                        .fill(ExpeditionStyle.mintFill)
                        .frame(width: 36, height: 36)
                    Text(initial)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(ExpeditionStyle.onMint)
                } else {
                    Circle()
                        .fill(ExpeditionStyle.panel)
                        .frame(width: 36, height: 36)
                        .overlay(Circle().stroke(ExpeditionStyle.line, lineWidth: 1))
                    Image(systemName: "person.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ExpeditionStyle.muted)
                }
            }
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("AI 与同步")
    }

    /// First character of the account's display name, else its email.
    /// nil (person glyph) when there is no usable name or email.
    private var initial: String? {
        let name = account?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty { return String(name.prefix(1)) }
        let email = account?.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let email, !email.isEmpty { return String(email.prefix(1)) }
        return nil
    }
}

/// Capsule top-bar button: a text action (保存 / 完成 / 记忆 …).
/// Trailing slot only: on iOS 27 a text capsule in the leading slot
/// is squeezed to icon width and shows only its first character
/// (screenshot proof: 取消 -> 取, 连接 -> 连), while the same capsule
/// trailing renders perfectly. The leading slot always takes a round
/// button instead. 34pt tall bare ink text, no custom fill/border.
/// Hit area is at least 44pt tall (transparent padding around the
/// 34pt capsule).
/// Disabled actions dim instead of disappearing, so the range of
/// actions stays visible.
struct TopBarCapsuleButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ExpeditionStyle.ink)
                .padding(.horizontal, 14)
                .frame(height: 34)
        }
        .buttonStyle(.plain)
        // 44pt hit area: the visual capsule stays 34pt tall, the
        // frame around it makes the tappable area at least 44pt tall.
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// Restores the system swipe-back gesture on pages whose system back
/// button was replaced by a round button: hiding the back button
/// disables the interactive pop gesture, so the nearest navigation
/// controller gets a delegate that re-enables it whenever its stack is
/// deeper than one page. The delegate is stateless (it finds the
/// navigation controller from the gesture itself), so one shared
/// instance serves every NavigationStack in the app and popping a page
/// can never leave a controller with a deallocated delegate.
private struct SwipeBackEnabler: UIViewRepresentable {
    final class Delegate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            var responder: UIResponder? = gestureRecognizer.view
            while let current = responder {
                if let nav = current as? UINavigationController {
                    return nav.viewControllers.count > 1
                }
                responder = current.next
            }
            return false
        }
    }

    private static let delegate = Delegate()

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        // The view is not in the hierarchy yet at creation time; arm
        // the gesture on the next run loop, once it is.
        DispatchQueue.main.async {
            var responder: UIResponder? = view
            while let current = responder {
                if let nav = current as? UINavigationController {
                    nav.interactivePopGestureRecognizer?.delegate = Self.delegate
                    break
                }
                responder = current.next
            }
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Fallback edge swipe for pushed pages: a rightward drag that
/// starts within 24pt of the left edge and travels over 80pt pops the
/// page. The system interactive pop gesture is restored by
/// SwipeBackEnabler above, but it stayed dead on the wider model
/// (iPhone 18 Pro Max: the recorded edge drag did nothing at all),
/// so the round back button needs a second way home. Simultaneous
/// with the ScrollView's own gesture, so scrolling is untouched; and
/// it cannot fire on a text drag by accident -- page content starts
/// at 36pt from the edge (20pt page + 16pt card padding), so a drag
/// starting inside 24pt never starts on text.
private struct EdgeSwipeBackModifier: ViewModifier {
    let dismiss: DismissAction

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .global)
                .onEnded { value in
                    if value.startLocation.x < 24 && value.translation.width > 80 {
                        dismiss()
                    }
                }
        )
    }
}

extension View {
    /// Pushed page top bar: round back button + centered inline title.
    /// Hides the system back button (blue chevron + previous title).
    /// Pass `false` to leave a sheet root untouched. The swipe-back
    /// gesture keeps working: SwipeBackEnabler restores the system one,
    /// EdgeSwipeBackModifier below is the fallback for models where
    /// the system gesture stays dead.
    @ViewBuilder
    func topBarBackButton(_ show: Bool, dismiss: DismissAction) -> some View {
        if show {
            background(SwipeBackEnabler())
                .modifier(EdgeSwipeBackModifier(dismiss: dismiss))
                .navigationBarBackButtonHidden(true)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        TopBarCircleButton(systemName: "chevron.left", label: "返回") { dismiss() }
                    }
                }
        } else {
            self
        }
    }
}


/// Hour wheel for the day-window start/end (Appearance page): the
/// iPhone alarm-clock way of picking an hour. A native wheel Picker,
/// 0-23, minutes fixed at 00; the selected row is terracotta, the
/// rest warm grey. Replaces the bare system Stepper that used to sit
/// here (light-grey pill, no tint at all).
struct WheelPicker: View {
    @Binding var hour: Int
    /// Accessibility label, e.g. "开始时间".
    let label: String

    var body: some View {
        Picker(label, selection: $hour) {
            ForEach(0..<24, id: \.self) { h in
                Text(String(format: "%02d:00", h))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(h == hour ? ExpeditionStyle.mintTextBright : ExpeditionStyle.muted)
                    .tag(h)
            }
        }
        .pickerStyle(.wheel)
        .frame(height: 132)
        .clipped()
        .accessibilityLabel(label)
    }
}

/// Pure scrub math for ScrubCapsule, kept separate from the view so
/// tests can cover it: every 14pt of (gain-scaled) horizontal travel
/// is one step; the gain grows with drag distance, up to 4x. Short
/// drags stay 1x so a small nudge is still exactly one step.
enum ScrubMath {
    /// Horizontal travel per step, in points.
    static let pointsPerStep: CGFloat = 14
    /// Speed gain: 1x for a short drag (under 100pt), up to 4x for a
    /// long one.
    static func gain(for travel: CGFloat) -> CGFloat {
        1 + min(3, max(0, abs(travel) - 100) / 150)
    }
    /// Whole steps for a drag of `travel` points (truncates toward 0,
    /// so a short wiggle either way is no step).
    static func steps(for travel: CGFloat) -> Int {
        Int(travel * gain(for: travel) / pointsPerStep)
    }
    static func clamped(_ value: Int, in range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Scrub capsule (ScrubStepper style, no -/+ buttons): a terracotta
/// outlined capsule on the warm panel, one big terracotta number.
/// Three ways to change the value, none of them a plus/minus icon:
/// tap the left third -1, tap the right third +1, drag sideways to
/// scrub (14pt per step, speed gain up to 4x, a light tick per step),
/// tap the number itself to type a value on the keyboard. Replaces
/// every ExpeditionStepper and every bare system Stepper outside the
/// day-window wheels.
struct ScrubCapsule: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var value: Int
    let range: ClosedRange<Int>
    /// For accessibility, e.g. "深蹲组数".
    let label: String
    /// Small unit shown after the number, e.g. "天", "小时", "/5".
    var unit: String = ""

    @State private var isEditingText = false
    @State private var draftText = ""
    @FocusState private var textFocused: Bool
    @State private var dragBase: Int?
    @State private var capsuleWidth: CGFloat = 0
    @State private var tickCount = 0
    @State private var lastTick = Date.distantPast

    var body: some View {
        HStack(spacing: 4) {
            if isEditingText {
                TextField(label, text: $draftText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(ExpeditionStyle.mintTextBright)
                    .focused($textFocused)
                    .frame(minWidth: 44)
                    .onSubmit(commitText)
                    .onChange(of: textFocused) { _, focused in
                        if !focused { commitText() }
                    }
            } else {
                Text("\(value)")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(ExpeditionStyle.mintTextBright)
                    .contentTransition(.numericText())
            }
            if !unit.isEmpty {
                Text(unit)
                    .font(.subheadline.bold())
                    .foregroundStyle(ExpeditionStyle.muted)
            }
        }
        .frame(minWidth: 120, minHeight: 44)
        .padding(.horizontal, 16)
        .background(ExpeditionStyle.panel, in: Capsule())
        .overlay(Capsule().stroke(ExpeditionStyle.mint, lineWidth: 1.5))
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { capsuleWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, newWidth in capsuleWidth = newWidth }
            }
        )
        .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: value)
        .sensoryFeedback(.selection, trigger: tickCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value)\(unit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setValue(value + 1)
            case .decrement: setValue(value - 1)
            @unknown default: break
            }
        }
        .simultaneousGesture(scrubGesture, including: isEditingText ? .none : .all)
        .onChange(of: isEditingText) { _, editing in
            if editing { textFocused = true }
        }
        .toolbar {
            if isEditingText {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { commitText() }
                }
            }
        }
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                if dragBase == nil { dragBase = value }
                let translation = drag.translation
                // A mostly-vertical drag is the page scrolling, not a scrub.
                guard abs(translation.width) >= abs(translation.height) else { return }
                let steps = ScrubMath.steps(for: translation.width)
                let next = ScrubMath.clamped((dragBase ?? value) + steps, in: range)
                if next != value {
                    value = next
                    tick()
                }
            }
            .onEnded { drag in
                defer { dragBase = nil }
                let translation = drag.translation
                guard abs(translation.width) < 10, abs(translation.height) < 10 else { return }
                // Tap: left third -1, right third +1, middle (the number)
                // opens the keyboard for direct input.
                let x = drag.location.x
                if x < capsuleWidth / 3 {
                    setValue(value - 1)
                } else if x > capsuleWidth * 2 / 3 {
                    setValue(value + 1)
                } else {
                    draftText = "\(value)"
                    isEditingText = true
                }
            }
    }

    private func setValue(_ newValue: Int) {
        let clamped = ScrubMath.clamped(newValue, in: range)
        if clamped != value {
            value = clamped
            tick()
        }
    }

    /// Light tick per step, at most one every 35ms while scrubbing fast.
    private func tick() {
        let now = Date()
        guard now.timeIntervalSince(lastTick) >= 0.035 else { return }
        lastTick = now
        tickCount += 1
    }

    private func commitText() {
        guard isEditingText else { return }
        isEditingText = false
        textFocused = false
        if let number = Int(draftText.trimmingCharacters(in: .whitespaces)) {
            setValue(number)
        }
    }
}

/// One horizontal row (flx Item): media + title/description + trailing
/// actions. Use inside ExpeditionRowGroup, or standalone.
enum ExpeditionRowVariant {
    /// Transparent, no border (default).
    case regular
    /// Transparent + 1pt line border.
    case outline
    /// Muted background, no border.
    case muted
}

enum ExpeditionRowSize {
    case regular, small
}

struct ExpeditionRow<Content: View>: View {
    let variant: ExpeditionRowVariant
    let size: ExpeditionRowSize
    let content: Content
    init(variant: ExpeditionRowVariant = .regular, size: ExpeditionRowSize = .regular,
         @ViewBuilder content: () -> Content) {
        self.variant = variant
        self.size = size
        self.content = content()
    }
    var body: some View {
        HStack(alignment: .center, spacing: 12) { content }
            .padding(size == .regular ? 16 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(variant == .outline ? ExpeditionStyle.line : .clear, lineWidth: 1))
    }
    private var rowBackground: Color {
        switch variant {
        case .muted: return ExpeditionStyle.line.opacity(0.35)
        default: return .clear
        }
    }
}

/// Row media: 40pt badged icon (flx ItemMedia .icon).
struct ExpeditionRowIcon: View {
    let systemName: String
    init(_ systemName: String) { self.systemName = systemName }
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18))
            .foregroundStyle(ExpeditionStyle.muted)
            .frame(width: 40, height: 40)
            .background(ExpeditionStyle.line.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(ExpeditionStyle.line, lineWidth: 1))
    }
}

/// Row content: title + description stacked, 4pt apart (flx ItemContent).
struct ExpeditionRowContent<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Row title: callout, medium, ink, one line. Row description:
/// subheadline, muted, up to two lines (flx ItemTitle / ItemDescription).
struct ExpeditionRowTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout.weight(.medium)).foregroundStyle(ExpeditionStyle.ink).lineLimit(1)
    }
}

struct ExpeditionRowDescription: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(ExpeditionStyle.muted).lineLimit(2)
    }
}
/// Completed-state stamp (warm step 4): an outlined, slightly tilted
/// (-8 deg) rounded stamp in terracotta, no green anywhere. Replaces the
/// old checkmark / grey-text completed markers on finished missions,
/// fully-checked fitness groups and read books. Completed states only:
/// never use it for selection, progress or anything unfinished.
struct CompletedStamp: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundColor(ExpeditionStyle.mintText)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(ExpeditionStyle.mintTextBright, lineWidth: 1))
            .rotationEffect(.degrees(-8))
            .fixedSize()
    }
}

/// Row trailing actions (flx ItemActions): buttons / chevron, 8pt apart.
struct ExpeditionRowActions<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        HStack(spacing: 8) { content }
    }
}

/// Stack of rows, 4pt apart (flx ItemGroup).
struct ExpeditionRowGroup<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
    }
}

/// 1pt hairline between rows (flx ItemSeparator).
struct ExpeditionRowSeparator: View {
    var body: some View {
        Rectangle().fill(ExpeditionStyle.line).frame(height: 1)
    }
}

// MARK: - Warm list rows (packing-list rows)
//
// Reference: the packing-list rows — soft icon tile, bold name with
// inline gray meta, up to two gray description lines, a hairline
// between rows, no card box. The list sits on the page background;
// whitespace and the hairline carry the structure. Icon reuses
// ExpeditionRowIcon; only the title/description/row shell are new,
// so the form rows (ExpeditionRowTitle / ExpeditionRowDescription)
// keep their existing look elsewhere.

/// Bold name + inline gray meta on one line. The meta keeps its size,
/// so a long name truncates instead of squeezing the meta out.
struct ExpeditionListRowTitle: View {
    let title: String
    let meta: String?
    init(_ title: String, meta: String? = nil) {
        self.title = title
        self.meta = meta
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.headline.bold()).foregroundStyle(ExpeditionStyle.ink).lineLimit(1)
            if let meta, !meta.isEmpty {
                Text(meta).font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                    .lineLimit(1).fixedSize()
            }
        }
    }
}

/// One gray description line (subheadline, muted). Callers add up to
/// two. `lineLimit` is 1 for a labelled field line (mission next /
/// reflection) and 2 for a body-text block (inspiration); nil shows
/// the whole text (inspiration expanded).
struct ExpeditionListRowDescription: View {
    let text: String
    let lineLimit: Int?
    init(_ text: String, lineLimit: Int? = 1) {
        self.text = text
        self.lineLimit = lineLimit
    }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(ExpeditionStyle.muted).lineLimit(lineLimit)
    }
}

/// One list row: the caller's content with vertical breathing room
/// and a 1pt warm hairline below. The caller composes the row
/// (icon + text + trailing action) so rows with and without trailing
/// actions share the same shape; no card box, no background fill.
struct ExpeditionListRow<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) { content }
                .padding(.vertical, 12)
            ExpeditionRowSeparator()
        }
        // Full-width, and the whole rect is hittable: without this a
        // NavigationLink using the row as its label is only as wide
        // as its text, so a tap in the row's empty half misses the
        // link entirely (caught by WarmListRowsTests.testWarmTaskRow).
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
