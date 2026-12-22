import SwiftUI
import UIKit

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
    @State private var tab: Tab = .today
    @EnvironmentObject private var store: HUDStore
    @State private var confirmReset = false
    @State private var tabBarHeight: CGFloat = 70

    var body: some View {
        GeometryReader { proxy in
        ZStack(alignment: .bottom) {
            ExpeditionStyle.background
                .ignoresSafeArea()

            // All four tabs stay mounted so drafts, scroll position and
            // the guide navigation stack survive tab switches; only the
            // selected tab is visible, tappable and exposed to VoiceOver.
            ZStack {
                tabPage(.today) {
                    TodayView(openGuide: { tab = .guide }, openMessages: { tab = .messages })
                }
                tabPage(.guide) { GuideView() }
                tabPage(.inspiration) { InspirationView() }
                tabPage(.messages) { MessagesView { tab = .today } }
            }
            // Reserve exactly the tab bar's footprint (its measured
            // height plus how far it sits from the physical bottom,
            // minus the safe-area inset the scroll view already has),
            // so the last card clears the bar without a dead gap.
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: max(0, tabBarHeight
                    + Self.tabBarBottomOffset(safeAreaBottom: proxy.safeAreaInsets.bottom)
                    - proxy.safeAreaInsets.bottom + 6))
            }
            .onChange(of: tab) { _, _ in
                // A hidden tab keeps its @State (and any focused field);
                // drop the keyboard so it does not float over the new tab.
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder),
                    to: nil, from: nil, for: nil)
            }

            // Floating frosted-glass capsule nav (HUD Lite style).
            // It hugs the physical bottom instead of floating a full
            // safe-area inset plus padding above it: 18pt on
            // home-indicator devices keeps the indicator (top edge
            // ~13pt from the bottom) clear of the bar, 10pt elsewhere.
            floatingTabBar
                .padding(.horizontal, 24)
                .padding(.bottom, Self.tabBarBottomOffset(
                    safeAreaBottom: proxy.safeAreaInsets.bottom))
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
    }

    private static func tabBarBottomOffset(safeAreaBottom: CGFloat) -> CGFloat {
        safeAreaBottom > 0 ? 18 : 10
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
                let hasUnread = item == .messages
                    && (store.data.feed.contains(where: \.unread)
                        || store.alerts(on: Date()).contains(where: { !store.data.readIDs.contains($0.id) }))
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { tab = item }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.title3.weight(.semibold))
                            if hasUnread {
                                Circle()
                                    .fill(HUDTheme.unreadRed)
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
                        ? HUDTheme.navSelectedText(scheme)
                        : HUDTheme.navUnselected(scheme))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .background(
                        tab == item
                            ? HUDTheme.navSelectedBg(scheme)
                            : Color.clear
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 999))
                }
                .accessibilityLabel(hasUnread ? "\(item.title)，有未读信号" : item.title)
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
