import SwiftUI

@main
struct HUDLiteApp: App {
    @StateObject private var store = HUDStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance.theme") private var theme = AppTheme.light

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
                .preferredColorScheme(theme.scheme)
                .onAppear {
                    NotificationManager.requestAuthorizationIfNeeded()
                    NotificationManager.scheduleAllAlerts(store: store)
                    Task { await NotificationManager.refreshRemoteSignals(store: store) }
                }
                .onReceive(store.$data) { _ in
                    // Signals may have changed: re-deliver at the next
                    // window start. Scheduling replaces the whole set,
                    // so repeated calls are harmless.
                    NotificationManager.scheduleAllAlerts(store: store)
                }
                .onChange(of: phase) { _, newPhase in
                    // Writes are queued off-main; drain before the app
                    // can be killed in the background.
                    if newPhase != .active { store.flushPendingWrites() }
                    if newPhase == .active {
                        NotificationManager.scheduleAllAlerts(store: store)
                        Task { await NotificationManager.refreshRemoteSignals(store: store) }
                    }
                }
        }
    }
}
