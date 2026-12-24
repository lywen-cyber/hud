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
    private static let briefingID = "hud-morning-briefing"

    @MainActor
    static func briefingLines(store: HUDStore, on date: Date) -> [String] {
        let mission = store.current.flatMap { $0.finishedAt == nil ? $0 : nil }
        let next = mission?.next.isEmpty == false ? mission!.next : "设定今天的主线下一步"
        let margin = mission?.margin(on: date)
        let due = margin.map { $0 <= 1 ? "主线余量 \($0) 天，今天要处理。" : "主线余量 \($0) 天。" }
            ?? "当前没有临近截止日。"
        let review = store.data.crew.filter { $0.state == .review }.count
        let approvals = review > 0 ? "有 \(review) 项协战等你验收。" : "没有待验收协战。"
        let check = store.data.days[HUDStore.dayKey(date)]
        let state = check.map { check in
            if check.energy <= 2 || check.focus <= 2 {
                return "今天状态偏低，先做可撤回的小事。"
            }
            if !check.note.isEmpty { return "状态记录：\(check.note.prefix(40))" }
            return "今天状态已记录，按计划推进。"
        }
            ?? "今天状态尚未记录；可以在聊天里说一句。"
        return ["主线下一步：\(next)", due, approvals, state]
    }

    static func scheduleReminder(title: String, at date: Date,
                                 completion: @escaping (Bool) -> Void) {
        guard date > Date(), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion(false); return
        }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else {
                completion(false); return
            }
            let content = UNMutableNotificationContent()
            content.title = "HUD 提醒"
            content.body = title
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                repeats: false)
            center.add(UNNotificationRequest(identifier: "hud-reminder-\(UUID().uuidString)",
                                             content: content, trigger: trigger)) { error in
                completion(error == nil)
            }
        }
    }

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
        let briefing = UNMutableNotificationContent()
        briefing.title = "HUD 晨间简报"
        briefing.body = briefingLines(store: store, on: date).joined(separator: "\n")
        briefing.sound = .default
        let briefingTrigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fireDate), repeats: false)
        center.removePendingNotificationRequests(withIdentifiers: [briefingID])
        center.add(UNNotificationRequest(identifier: briefingID, content: briefing,
                                         trigger: briefingTrigger))
        center.getPendingNotificationRequests { pending in
            let center = UNUserNotificationCenter.current()
            let stale = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            // Calendar events remind 30 minutes before they start,
            // independent of the day-window signal batch.
            for event in CalendarSignals.upcomingEvents() where !event.allDay {
                let remindAt = event.start.addingTimeInterval(-30 * 60)
                guard remindAt > date else { continue }
                let content = UNMutableNotificationContent()
                content.title = "日程将开始"
                content.body = event.title
                content.sound = .default
                let components = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: remindAt)
                center.add(UNNotificationRequest(
                    identifier: prefix + "calendar-" + event.id,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(
                        dateMatching: components, repeats: false)))
            }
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
