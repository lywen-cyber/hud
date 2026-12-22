import SwiftUI

struct MessagesView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var today = SampleMessages.today
    @State private var yesterday = SampleMessages.yesterday

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                daySection(title: "今天", messages: $today)
                daySection(title: "昨天", messages: $yesterday)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }

    private func daySection(title: String, messages: Binding<[SampleMessage]>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(HUDTheme.textColor(scheme))
            ForEach(messages) { $msg in
                Button {
                    msg.unread = false
                } label: {
                    messageRow(msg)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // Flat list, 15px cards, bare source icon, HH:MM only, unread bold + red dot
    private func messageRow(_ msg: SampleMessage) -> some View {
        HStack(spacing: 10) {
            sourceIcon(msg.source)
                .frame(width: 26, height: 26)

            Text(msg.title)
                .font(.system(size: 13.5, weight: msg.unread ? .bold : .regular))
                .foregroundColor(HUDTheme.textColor(scheme))
                .opacity(msg.unread ? 1 : 0.65)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(msg.time)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(HUDTheme.dimColor(scheme))
                if msg.unread {
                    Circle()
                        .fill(HUDTheme.unreadRed)
                        .frame(width: 8, height: 8)
                }
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(HUDTheme.dimColor(scheme))
        }
        .padding(13)
        .background(scheme == .dark ? HUDTheme.darkCard : Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .shadow(color: Color.black.opacity(0.05), radius: 6, x: 0, y: 3)
    }

    // Bare source icons: 𝕏 black, ₿ orange, ⚡, 📈 — no capsule
    @ViewBuilder
    private func sourceIcon(_ source: MessageSource) -> some View {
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
}
