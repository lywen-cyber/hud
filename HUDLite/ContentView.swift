import SwiftUI

enum Tab: String, CaseIterable {
    case today, guide, inspiration, messages

    var title: String {
        switch self {
        case .today: return "今日"
        case .guide: return "指南"
        case .inspiration: return "灵感"
        case .messages: return "消息"
        }
    }

    var icon: String {
        switch self {
        case .today: return "house.fill"
        case .guide: return "book.closed.fill"
        case .inspiration: return "lightbulb.fill"
        case .messages: return "envelope.fill"
        }
    }
}

struct ContentView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var tab: Tab
    @EnvironmentObject private var store: HUDStore

    init() {
        var initial: Tab = .today
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--tab=") }) {
            switch String(arg.dropFirst(6)) {
            case "guide": initial = .guide
            case "inspiration": initial = .inspiration
            case "messages": initial = .messages
            default: initial = .today
            }
        }
        _tab = State(initialValue: initial)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ExpeditionStyle.background
                .ignoresSafeArea()

            Group {
                switch tab {
                case .today: TodayView(openGuide: { tab = .guide }, openMessages: { tab = .messages })
                case .guide: GuideView()
                case .inspiration: InspirationView()
                case .messages: MessagesView { tab = .today }
                }
            }
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 82) }

            // Floating frosted-glass capsule nav (HUD Lite style)
            floatingTabBar
                .padding(.horizontal, 24)
                .padding(.bottom, 14)
        }
        .safeAreaInset(edge: .top) {
            if let error = store.storageError {
                Text(error).font(.footnote).padding(8).frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
    }

    private var floatingTabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { tab = item }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: 19, weight: .semibold))
                            if item == .messages, store.alerts(on: Date()).contains(where: { !store.data.readIDs.contains($0.id) }) {
                                Circle()
                                    .fill(HUDTheme.unreadRed)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 4, y: -2)
                            }
                        }
                        Text(item.title)
                            .font(.system(size: 11.5, weight: tab == item ? .bold : .regular))
                            .tracking(0.4)
                    }
                    .foregroundColor(tab == item
                        ? HUDTheme.navSelectedText(scheme)
                        : HUDTheme.navUnselected(scheme))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        tab == item
                            ? HUDTheme.navSelectedBg(scheme)
                            : Color.clear
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 999))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 372)
        .background(ExpeditionStyle.panel.opacity(0.96))
        .overlay(Capsule().stroke(ExpeditionStyle.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 999))
        .shadow(color: Color.black.opacity(0.14), radius: 18, x: 0, y: 8)
    }
}
