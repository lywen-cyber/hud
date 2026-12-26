import SwiftUI
import UIKit

enum Tab: String, CaseIterable {
    case today, dialogue, inspiration, tools

    var title: String {
        switch self {
        case .today: return "今日"
        case .dialogue: return "对话"
        case .inspiration: return "灵感"
        case .tools: return "工具"
        }
    }

    var icon: String {
        switch self {
        case .today: return "house.fill"
        case .dialogue: return "message.fill"
        case .inspiration: return "lightbulb.fill"
        case .tools: return "square.grid.2x2.fill"
        }
    }
}

struct ContentView: View {
    @State private var tab: Tab = .today
    /// Tabs already visited: a tab's view is built the first time it
    /// is selected and then stays mounted, so drafts, scroll position
    /// and navigation stacks survive switches — but unvisited tabs
    /// cost nothing until first opened.
    @State private var visitedTabs: Set<Tab> = [.today]
    @EnvironmentObject private var store: HUDStore
    @StateObject private var notificationRouter = NotificationManager.router
    @State private var confirmReset = false
    @State private var tabBarHeight: CGFloat = 70

    var body: some View {
        GeometryReader { proxy in
        ZStack(alignment: .bottom) {
            ExpeditionStyle.background
                .ignoresSafeArea()

            // All tabs stay mounted so drafts, scroll position and
            // the guide navigation stack survive tab switches; only the
            // selected tab is visible, tappable and exposed to VoiceOver.
            ZStack {
                if visitedTabs.contains(.today) {
                    tabPage(.today) {
                        TodayView()
                    }
                }
                if visitedTabs.contains(.inspiration) {
                    tabPage(.inspiration) { InspirationView() }
                }
                if visitedTabs.contains(.dialogue) {
                    tabPage(.dialogue) { MessagesView { tab = .today } }
                }
                if visitedTabs.contains(.tools) {
                    tabPage(.tools) {
                        TodayView(toolsMode: true)
                    }
                }
            }
            // Reserve exactly the tab bar's footprint (its measured
            // height plus how far it sits from the physical bottom,
            // minus the safe-area inset the scroll view already has),
            // so the last card clears the bar without a dead gap.
            .safeAreaInset(edge: .bottom) {
                // The tab bar sits flush on the physical bottom (offset 0),
                // so reserve its measured height minus the safe-area inset
                // the scroll view already has, plus a small gap.
                Color.clear.frame(height: max(0, tabBarHeight
                    - proxy.safeAreaInsets.bottom + 6))
            }
            // Embedded chat (对话 tab) lives inside a NavigationStack and
            // does not get the inset above; hand it the bar's footprint
            // measured from the physical bottom so its input bar can sit
            // above the tab bar.
            .environment(\.hudTabBarClearance, tabBarHeight + 6)
            .environment(\.hudSelectedTab, tab)
            .onChange(of: tab) { _, newTab in
                visitedTabs.insert(newTab)
                // A hidden tab keeps its @State (and any focused field);
                // drop the keyboard so it does not float over the new tab.
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder),
                    to: nil, from: nil, for: nil)
            }
            .onChange(of: store.chatOpeningRequest) { _, request in
                // An idea or the Muse page asked to open the chat: switch
                // to the 对话 tab; ChatView consumes the request.
                if request != nil { tab = .dialogue }
            }
            .onChange(of: notificationRouter.pendingBrief) { _, brief in
                // Morning-brief notification tap: open Today, where the
                // brief for the new day is generated on open.
                if brief {
                    tab = .today
                    notificationRouter.pendingBrief = false
                }
            }
            .onChange(of: notificationRouter.pendingSignalID) { _, signalID in
                // Remote-signal notification tap: the 对话 tab's inbox
                // opens that signal; MessagesView consumes the id.
                if signalID != nil { tab = .dialogue }
            }

            // Floating frosted-glass capsule nav (HUD Lite style).
            // Sits flush on the physical bottom edge (gap 0).
            floatingTabBar
                .padding(.horizontal, 24)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        }
        .safeAreaInset(edge: .top) {
            if let error = store.storageError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(error).font(.footnote)
                    if store.loadFailed {
                        HStack(spacing: 16) {
                            ShareLink(item: store.stateFileURL) {
                                Label("导出原文件", systemImage: "square.and.arrow.up")
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            Button("重置本地记录", role: .destructive) { confirmReset = true }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }.font(.footnote.weight(.semibold))
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial)
            }
        }
        .confirmationDialog("重置本地记录？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("备份原文件并重置", role: .destructive) { store.resetStorage() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("原 state.json 会改名备份保留，不会删除；App 将从空记录重新开始。建议先导出原文件。")
        }
        .sheet(item: $notificationRouter.pendingEvent) { event in
            CalendarEventDetailSheet(event: event)
        }
    }

    @ViewBuilder
    private func tabPage<Content: View>(_ page: Tab,
                                        @ViewBuilder content: () -> Content) -> some View {
        content()
            .opacity(tab == page ? 1 : 0)
            .allowsHitTesting(tab == page)
            .accessibilityHidden(tab != page)
    }

    private var floatingTabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { item in
                let hasUnread = item == .dialogue
                    && (store.alerts(on: Date()).contains(where: { !store.data.readIDs.contains($0.id) })
                        || NotificationManager.hasUnreadRemoteSignals(store: store))
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { tab = item }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.title3.weight(.semibold))
                            if hasUnread {
                                Circle()
                                    .fill(ExpeditionStyle.danger)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 4, y: -2)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(item.title)
                            .font(tab == item ? .caption.bold() : .caption)
                            .tracking(0.4)
                    }
                    .foregroundColor(tab == item
                        ? ExpeditionStyle.mintText
                        : ExpeditionStyle.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .background(
                        tab == item
                            ? ExpeditionStyle.mint.opacity(0.14)
                            : Color.clear
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 999))
                }
                .accessibilityLabel(hasUnread ? "\(item.title)，有未读信号" : item.title)
                .accessibilityIdentifier(item.title)
                .accessibilityAddTraits(tab == item ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 372)
        .background(ExpeditionStyle.panel.opacity(0.96))
        .overlay(Capsule().stroke(ExpeditionStyle.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 999))
        .shadow(color: Color.black.opacity(0.14), radius: 18, x: 0, y: 8)
        .background(GeometryReader { bar in
            Color.clear.preference(key: TabBarHeightKey.self, value: bar.size.height)
        })
        .onPreferenceChange(TabBarHeightKey.self) { tabBarHeight = $0 }
    }
}

private struct TabBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 70
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Distance from the physical bottom of the screen to just above the
/// floating tab bar. 0 outside ContentView (e.g. previews).
private struct HUDTabBarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct HUDSelectedTabKey: EnvironmentKey {
    static let defaultValue: Tab = .today
}

extension EnvironmentValues {
    var hudTabBarClearance: CGFloat {
        get { self[HUDTabBarClearanceKey.self] }
        set { self[HUDTabBarClearanceKey.self] = newValue }
    }

    var hudSelectedTab: Tab {
        get { self[HUDSelectedTabKey.self] }
        set { self[HUDSelectedTabKey.self] = newValue }
    }
}

/// Detail shown when a calendar notification is tapped: time range
/// only, and a single dismiss button. No title is shown — calendar
/// is busy/free only, so the app never reads event titles.
/// Nothing is edited here.
private struct CalendarEventDetailSheet: View {
    var event: CalendarSignals.UpcomingEvent
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("日程")
                .font(.title3.bold())
            Text(timeRange)
                .font(.body)
                .foregroundColor(ExpeditionStyle.muted)
            Button("知道了") { dismiss() }
                .expeditionPrimaryButton()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ExpeditionStyle.background)
        .presentationDetents([.medium])
    }

    private var timeRange: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM月dd日 HH:mm"
        let start = formatter.string(from: event.start)
        formatter.dateFormat = "HH:mm"
        return "\(start) – \(formatter.string(from: event.end))"
    }
}
