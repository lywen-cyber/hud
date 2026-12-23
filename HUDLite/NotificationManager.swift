import Foundation
import UserNotifications

/// Delivers the signal engine's alerts as local notifications, so the
/// assistant reaches the user instead of waiting to be checked.
///
/// Scheduling rules:
/// - One pending notification per unhandled alert, identifier
///   `hud-alert-<alert.id>`. Alert IDs already embed the margin, so a
///   shrinking margin re-reminds once a day instead of duplicating.
/// - Fire time is the next day-window start (default 12:00, matching
///   his 12:00 → 04:00 window): signals land when his day begins,
///   not in the middle of his night.
/// - Rescheduling replaces the whole `hud-alert-*` set, so handled or
///   vanished alerts never fire. Other notifications are untouched.
/// - No server involved; permission is requested once on first launch
///   and denial simply leaves the in-app signal tray as the surface.
enum NotificationManager {
    private static let prefix = "hud-alert-"

    static func requestAuthorizationIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    /// Next day-window start strictly after `date`.
    static func nextWindowStart(after date: Date, startHour: Int,
                                calendar: Calendar = .current) -> Date {
        let todayStart = calendar.date(
            bySettingHour: startHour, minute: 0, second: 0, of: date) ?? date
        if todayStart > date { return todayStart }
        return calendar.date(byAdding: .day, value: 1, to: todayStart) ?? date
    }

    /// Remote signals last fetched from the Worker, scheduled together
    /// with local alerts at the next window start.
    @MainActor private(set) static var remoteSignals: [RemoteSignal] = []

    /// Pull masa's signals from the Worker and reschedule. Failures are
    /// silent: local alerts keep working without the network.
    @MainActor
    static func refreshRemoteSignals(store: HUDStore) async {
        guard ChatWorkerConfig.isConfigured,
              let signals = try? await ChatWorkerClient.stored().fetchSignals()
        else { return }
        remoteSignals = signals
        scheduleAllAlerts(store: store)
    }

    @MainActor
    static func scheduleAllAlerts(store: HUDStore, on date: Date = Date()) {
        var alerts = store.alerts(on: date)
            .filter { !store.data.readIDs.contains($0.id) }
        alerts += remoteSignals.map {
            HUDStore.Alert(id: "remote-\($0.id)", title: $0.title,
                           detail: $0.content, missionID: UUID())
        }
        let startHour = UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
            ?? DayWindow.defaultStart
        let fireDate = nextWindowStart(after: date, startHour: startHour)
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let stale = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for alert in alerts {
                let content = UNMutableNotificationContent()
                content.title = alert.title
                content.body = alert.detail
                content.sound = .default
                let components = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: fireDate)
                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: components, repeats: false)
                center.add(UNNotificationRequest(
                    identifier: prefix + alert.id, content: content, trigger: trigger))
            }
        }
    }
}
