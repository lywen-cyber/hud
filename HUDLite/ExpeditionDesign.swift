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

    static let background = adaptive("F3F6F8", "0B121B")
    static let panel = adaptive("FFFFFF", "142230")
    static let line = adaptive("D8E2E8", "26394A")
    static let ink = adaptive("182C38", "EAF2F4")
    static let muted = adaptive("526878", "95AABB")
    static let mint = adaptive("08785F", "69E6BC")
    static let gold = adaptive("88570C", "F3C878")
    static let sceneTop = adaptive("E0F3F1", "183A45")
    static let sceneBottom = adaptive("CBE3EE", "101D2C")
    static let sceneShade = adaptive("E0F3F1", "102631")
    static let sceneInk = adaptive("183642", "FFFFFF")
    static let sceneMuted = adaptive("395B68", "C5D8DE")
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
                    ExpeditionStyle.adaptive("B6D9DA", "173B45"),
                    ExpeditionStyle.adaptive("A4CCD1", "14303A"),
                    ExpeditionStyle.adaptive("91BBC5", "102530")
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
}

struct AppearanceView: View {
    @AppStorage("appearance.theme") private var theme = AppTheme.light
    @AppStorage(DayWindow.startKey) private var dayStart = DayWindow.defaultStart
    @AppStorage(DayWindow.endKey) private var dayEnd = DayWindow.defaultEnd
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("界面主题") {
                // Option rows instead of a segmented picker: three
                // segments truncate at accessibility text sizes,
                // full-width rows never do.
                ForEach(AppTheme.allCases, id: \.self) { option in
                    Button { theme = option } label: {
                        HStack {
                            Text(option.title)
                                .foregroundStyle(ExpeditionStyle.ink)
                            Spacer()
                            if theme == option {
                                Image(systemName: "checkmark")
                                    .font(.body.bold())
                                    .foregroundStyle(ExpeditionStyle.mint)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme == option ? [.isSelected] : [])
                }
                Text("选择后立即应用，并保存在这台设备上。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("今日窗口") {
                Stepper("开始 \(String(format: "%02d:00", dayStart))", value: $dayStart, in: 0...23)
                Stepper("结束 \(String(format: "%02d:00", dayEnd))", value: $dayEnd, in: 0...23)
                Text("今日页的进度条按这个窗口计算；结束早于开始时按次日算（默认 12:00 到次日 04:00）。窗口开始前显示「窗口未开始」。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("预览") {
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
        }
        .expeditionForm()
        .preferredColorScheme(theme.scheme)
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("完成") { dismiss() } }
    }
}
