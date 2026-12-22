import SwiftUI

// MARK: - Hex color
extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch h.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255,
                  blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

// MARK: - HUD design tokens (from HUD Lite design spec)
enum HUDTheme {
    static let mint = Color(hex: "6FE3C1")
    static let progressFrom = Color(hex: "7ED4A0")
    static let progressTo = Color(hex: "9BDDB4")
    static let darkBG = Color(hex: "14161C")
    static let darkCard = Color(hex: "121620")
    static let lightBGFrom = Color(hex: "F6F8FF")
    static let lightBGTo = Color(hex: "FFF7FA")
    static let cardText = Color(hex: "22242B")
    static let cardMuted = Color(hex: "22242B").opacity(0.62)
    static let survivalFrom = Color(hex: "A9D9F7")
    static let survivalTo = Color(hex: "6CBCEF")
    static let wealthFrom = Color(hex: "F9E29B")
    static let wealthTo = Color(hex: "F7C65C")
    static let missionFrom = Color(hex: "F9C2D8")
    static let missionTo = Color(hex: "F78FB9")
    static let cognitionFrom = Color(hex: "D3EDB2")
    static let cognitionTo = Color(hex: "B0DD8F")
    static let influenceFrom = Color(hex: "E2D7F8")
    static let influenceTo = Color(hex: "C4B3EE")
    static let goldMid = Color(hex: "F5B301")
    static let goldText = Color(hex: "FFD166")
    static let diamondText = Color(hex: "8FD8FF")
    static let fitDoneFrom = Color(hex: "8ECBF8")
    static let fitDoneTo = Color(hex: "63C7DE")
    static let unreadRed = Color(hex: "FF3B5C")
    static let btcOrange = Color(hex: "F7931A")
    static let willFrom = Color(hex: "8ECBF8")
    static let willTo = Color(hex: "63C7DE")
    static let chartLine = Color(hex: "8A5A00")

    // MARK: - Original HUD Lite tokens (theme.css, light + dark)
    static let textLight = Color(hex: "23262E")
    static let textDark = Color(hex: "F4F4F5")
    static let dimLight = Color(hex: "5C6270")
    static let dimDark = Color(hex: "8B8FA3")
    static let pageMid = Color(hex: "F7F8FA")

    // Card gradients: light mode is much paler than dark mode
    static let survivalLightFrom = Color(hex: "C9E7FB")
    static let survivalLightTo = Color(hex: "A3D4F8")
    static let wealthLightFrom = Color(hex: "FDF0B8")
    static let wealthLightTo = Color(hex: "FCE9A0")
    static let missionLightFrom = Color(hex: "FCE0EC")
    static let missionLightTo = Color(hex: "FBD2E2")
    static let cognitionLightFrom = Color(hex: "E0F2C6")
    static let cognitionLightTo = Color(hex: "D2ECB4")
    static let influenceLightFrom = Color(hex: "ECE5FC")
    static let influenceLightTo = Color(hex: "E0D5F7")

    // Card text colors (same in both modes; subtitles use the same color at 0.9)
    static let survivalText = Color(hex: "152237")
    static let wealthText = Color(hex: "4A3200")
    static let missionText = Color(hex: "5E1230")
    static let cognitionText = Color(hex: "2E4D12")
    static let influenceText = Color(hex: "2C1A5E")
    static let cardSubtitleOpacity = 0.9

    // Wallet numbers
    static let goldNumberLight = Color(hex: "92600A")
    static let diamondNumberLight = Color(hex: "0369A1")

    // Daybar
    static let daybarTrackLight = Color(hex: "DFF1E4")
    static let daybarMetaLight = Color(hex: "3F4756")
    static let daybarMetaDark = Color(hex: "A7ADBD")
    static let daybarRemainingLight = Color(hex: "2E6B45")
    static let daybarRemainingDark = Color(hex: "7ED4A0")

    // Will banner
    static let willLabelLight = Color(hex: "5C6270")
    static let willLabelDark = Color(hex: "A7ADBD")

    // Bottom nav
    static let navSelectedTextLight = Color(hex: "2E6B45")
    static let navSelectedBgLight = Color(hex: "DFF1E4")
    static let navSelectedTextDark = Color(hex: "9BDDB4")
    static let navUnselectedLight = Color(hex: "6D7280")
    static let navUnselectedDark = Color(hex: "C6C9D4")

    // Message source glyphs (.msg-tag colors)
    static let msgBtcLight = Color(hex: "B95E04")
    static let msgBtcDark = Color(hex: "FFB35C")
    static let msgXLight = Color(hex: "111318")
    static let msgXDark = Color(hex: "FFFFFF")
    static let msgFlashLight = Color(hex: "D92D20")
    static let msgFlashDark = Color(hex: "FF9D8A")

    // Inspiration checkbox (.note-check)
    static let checkDoneBgLight = Color(hex: "3C8A5A").opacity(0.55)
    static let checkDoneBgDark = Color(hex: "7ED4A0").opacity(0.5)
    static let checkDoneBorderLight = Color(hex: "3C8A5A").opacity(0.5)
    static let checkDoneBorderDark = Color(hex: "7ED4A0").opacity(0.55)

    static func textColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? textDark : textLight
    }

    static func dimColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? dimDark : dimLight
    }

    static func daybarRemaining(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? daybarRemainingDark : daybarRemainingLight
    }

    /// Light-mode fills are a shade deeper so the filled part reads
    /// against the pale track; dark mode keeps the bright originals.
    static func progressFill(_ scheme: ColorScheme) -> [Color] {
        scheme == .dark ? [progressFrom, progressTo]
                        : [Color(hex: "3C8A5A"), Color(hex: "57A773")]
    }

    static func willFill(_ scheme: ColorScheme) -> [Color] {
        scheme == .dark ? [willFrom, willTo]
                        : [Color(hex: "2E7FB8"), Color(hex: "3A9BC2")]
    }

    static func daybarTrack(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? daybarTrackLight.opacity(0.22) : daybarTrackLight
    }

    static func willTrack(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(hex: "94A3B8").opacity(0.25)
            : Color(hex: "1E2D46").opacity(0.16)
    }

    static func willLabel(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? willLabelDark : willLabelLight
    }

    static func goldNumber(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? goldText : goldNumberLight
    }

    static func diamondNumber(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? diamondText : diamondNumberLight
    }

    static func navSelectedText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? navSelectedTextDark : navSelectedTextLight
    }

    static func navSelectedBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(hex: "7ED4A0").opacity(0.18)
            : navSelectedBgLight
    }

    static func navUnselected(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? navUnselectedDark : navUnselectedLight
    }

    static func msgBtc(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? msgBtcDark : msgBtcLight
    }

    static func msgX(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? msgXDark : msgXLight
    }

    static func msgFlash(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? msgFlashDark : msgFlashLight
    }

    static func checkBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.22) : Color(hex: "1E2332").opacity(0.25)
    }

    static func checkDoneBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? checkDoneBgDark : checkDoneBgLight
    }

    static func checkDoneBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? checkDoneBorderDark : checkDoneBorderLight
    }

    enum CardKind {
        case survival, wealth, mission, cognition, influence
    }

    static func cardStyle(_ kind: CardKind, _ scheme: ColorScheme)
        -> (from: Color, to: Color, text: Color) {
        if scheme == .dark {
            switch kind {
            case .survival: return (survivalFrom, survivalTo, survivalText)
            case .wealth: return (wealthFrom, wealthTo, wealthText)
            case .mission: return (missionFrom, missionTo, missionText)
            case .cognition: return (cognitionFrom, cognitionTo, cognitionText)
            case .influence: return (influenceFrom, influenceTo, influenceText)
            }
        }
        switch kind {
        case .survival: return (survivalLightFrom, survivalLightTo, survivalText)
        case .wealth: return (wealthLightFrom, wealthLightTo, wealthText)
        case .mission: return (missionLightFrom, missionLightTo, missionText)
        case .cognition: return (cognitionLightFrom, cognitionLightTo, cognitionText)
        case .influence: return (influenceLightFrom, influenceLightTo, influenceText)
        }
    }

    static func pageBackground(scheme: ColorScheme) -> some View {
        Group {
            if scheme == .dark {
                darkBG
            } else {
                LinearGradient(
                    gradient: Gradient(stops: [
                        .init(color: lightBGFrom, location: 0),
                        .init(color: pageMid, location: 0.55),
                        .init(color: lightBGTo, location: 1),
                    ]),
                    startPoint: .top, endPoint: .bottom)
            }
        }
    }

    static func cardGradient(_ from: Color, _ to: Color) -> LinearGradient {
        // 135 deg pastel gradient; HUDCard corners are the unified 20
        LinearGradient(colors: [from, to], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Pastel card (unified 16 padding / 20 corners, soft shadow)
struct HUDCard<Content: View>: View {
    let from: Color
    let to: Color
    let content: Content

    init(_ from: Color, _ to: Color, @ViewBuilder content: () -> Content) {
        self.from = from
        self.to = to
        self.content = content()
    }

    init(_ kind: HUDTheme.CardKind, scheme: ColorScheme, @ViewBuilder content: () -> Content) {
        let style = HUDTheme.cardStyle(kind, scheme)
        self.from = style.from
        self.to = style.to
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HUDTheme.cardGradient(from, to))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 6)
    }
}

// MARK: - White pill badge (used on pastel cards)
struct PillBadge: View {
    let text: String
    var color: Color = HUDTheme.cardText
    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .tracking(0.2)
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.85))
            .clipShape(Capsule())
    }
}
