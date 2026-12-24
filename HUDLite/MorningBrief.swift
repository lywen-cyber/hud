import Foundation
import UserNotifications

/// Morning brief: generated once per day-window from the context
/// pack, cached on-device, shown at the top of the messages tray,
/// and delivered as a local notification at the next window start.
/// Generation happens on launch/foreground when today's brief is
/// missing; failures leave yesterday's brief in place.
enum MorningBrief {
    private static let briefKey = "brief.text"
    private static let dayKeyKey = "brief.dayKey"

    static var cached: String {
        UserDefaults.standard.string(forKey: briefKey) ?? ""
    }

    @MainActor
    static func refreshIfNeeded(store: HUDStore, on date: Date = Date()) async {
        let today = HUDStore.dayKey(date)
        guard UserDefaults.standard.string(forKey: dayKeyKey) != today,
              ChatWorkerConfig.isConfigured
        else { return }
        let context = AssistantContext.build(store: store, on: date)
        guard let brief = try? await ChatWorkerClient.stored().fetchBrief(context: context),
              !brief.isEmpty
        else { return }
        UserDefaults.standard.set(brief, forKey: briefKey)
        UserDefaults.standard.set(today, forKey: dayKeyKey)
        scheduleNotification(brief: brief, on: date)
    }

    /// Deliver tomorrow's brief slot at the next window start with
    /// today's text as a placeholder summary; regenerated on open.
    private static func scheduleNotification(brief: String, on date: Date) {
        let startHour = UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
            ?? DayWindow.defaultStart
        let fireDate = NotificationManager.nextWindowStart(after: date, startHour: startHour)
        let content = UNMutableNotificationContent()
        content.title = "晨间简报"
        content.body = brief.components(separatedBy: "\n").first ?? brief
        content.sound = .default
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: fireDate)
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "hud-brief",
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
    }
}
