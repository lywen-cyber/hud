import SwiftUI
import UserNotifications

@main
struct HUDLiteApp: App {
    @StateObject private var store = HUDStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance.theme") private var theme = AppTheme.light
    @State private var lastAlertFingerprint: String?

    init() {
        // Route notification taps (calendar event detail) into the app.
        // No permission is requested here.
        UNUserNotificationCenter.current().delegate = NotificationResponseDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
                .preferredColorScheme(theme.scheme)
                .onAppear {
                    // Settle yesterday before anything else reads the
                    // board: an idle day costs 1 will (see GameRules).
                    store.settleDayIfNeeded()
                    store.executor.resumeAll()
                    store.executor.startIfNeeded(missionID: store.data.selectedMissionID)
                    NotificationManager.requestAuthorizationIfNeeded()
                    // Fresh install: obtain this phone own Worker
                    // so the user never has to type one in.
                    // Already configured is a no-op.
                    Task { await DeviceProvisioning.ensureProvisioned() }
                    // Calendar/Health access is NOT asked here on purpose:
                    // the HealthKit sheet would cover the whole app on
                    // first launch. The user connects them from
                    // MuseView ("AI 与同步" -> 信号来源) instead.
                    // refresh() is safe while unauthorized (clears cache).
                    Task { await CalendarSignals.refresh() }
                    Task { await HealthSignals.refresh() }
                    NotificationManager.scheduleAllAlerts(store: store)
                    NotificationManager.scheduleIdeaReminders(store: store)
                    Task { await NotificationManager.refreshRemoteSignals(store: store) }
                    Task { await CloudMemoryStore.refresh() }
                    Task { await MorningBrief.refreshIfNeeded(store: store) }
                }
                .onReceive(store.$data) { _ in
                    // @Published sends before `data` is assigned; defer
                    // the check so a newly saved mission is visible.
                    Task { @MainActor in
                        store.executor.startIfNeeded(missionID: store.data.selectedMissionID)
                    }
                    let fingerprint = NotificationManager.alertFingerprint(store: store)
                    if fingerprint != lastAlertFingerprint {
                        lastAlertFingerprint = fingerprint
                        NotificationManager.scheduleAllAlerts(store: store)
                    }
                }
                .onChange(of: phase) { _, newPhase in
                    // Writes are queued off-main; drain them under a
                    // background task instead of blocking the main
                    // thread while the app is leaving the foreground.
                    if newPhase != .active { store.flushPendingWritesInBackground() }
                    if newPhase == .active {
                        store.settleDayIfNeeded()
                        store.executor.resumeAll()
                        Task { await CalendarSignals.refresh() }
                        Task { await HealthSignals.refresh() }
                        NotificationManager.scheduleAllAlerts(store: store)
                        NotificationManager.scheduleIdeaReminders(store: store)
                        Task { await NotificationManager.refreshRemoteSignals(store: store) }
                        Task { await CloudMemoryStore.refresh() }
                        Task { await MorningBrief.refreshIfNeeded(store: store) }
                    }
                }
        }
    }
}
