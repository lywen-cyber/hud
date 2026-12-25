import Foundation
import UserNotifications

/// Morning brief: the single source of truth for today's brief.
/// - Primary: the Worker-generated brief, cached on-device once per
///   day-window (generated on launch/foreground when missing).
/// - Fallback: the locally computed four lines, computed live from the
///   store. Shown with a "本机版" label so the user knows it is the
///   on-device version.
/// Today and the messages inbox both read `lines(store:on:)` — one
/// brief everywhere, never two different ones. Failures leave the
/// local fallback in place; yesterday's Worker brief is never shown
/// as today's.
enum MorningBrief {
    private static let briefKey = "brief.text"
    private static let dayKeyKey = "brief.dayKey"

    enum Source { case worker, local }

    static var cached: String {
        UserDefaults.standard.string(forKey: briefKey) ?? ""
    }

    /// Today's brief from the single source. Worker text wins when it
    /// was cached for today; otherwise the local four lines, computed
    /// live so they never go stale.
    @MainActor
    static func lines(store: HUDStore, on date: Date = Date()) -> (lines: [String], source: Source) {
        let today = HUDStore.dayKey(date)
        if UserDefaults.standard.string(forKey: dayKeyKey) == today, !cached.isEmpty {
            let workerLines = cached.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !workerLines.isEmpty { return (workerLines, .worker) }
        }
        return (NotificationManager.briefingLines(store: store, on: date), .local)
    }

    /// Last brief refresh failed while a connection is configured:
    /// the local four lines are shown, and the UI says so
    /// ("远端没连上") instead of pretending there is no brief.
    @MainActor static var remoteUnreachable = false

    @MainActor
    static func refreshIfNeeded(store: HUDStore, on date: Date = Date()) async {
        let today = HUDStore.dayKey(date)
        guard UserDefaults.standard.string(forKey: dayKeyKey) != today else { return }
        guard ChatWorkerConfig.isConfigured else {
            remoteUnreachable = false
            return
        }
        let context = AssistantContext.build(store: store, on: date)
        do {
            let brief = try await ChatWorkerClient.stored().fetchBrief(context: context)
            guard !brief.isEmpty else { return }
            UserDefaults.standard.set(brief, forKey: briefKey)
            UserDefaults.standard.set(today, forKey: dayKeyKey)
            remoteUnreachable = false
            scheduleNotification(on: date)
        } catch {
            remoteUnreachable = true
        }
    }

    /// Deliver tomorrow's brief slot at the next window start as an
    /// invitation to open the freshly generated brief — never today's
    /// text, which would be stale by delivery time.
    private static func scheduleNotification(on date: Date) {
        let startHour = UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
            ?? DayWindow.defaultStart
        let fireDate = NotificationManager.nextWindowStart(after: date, startHour: startHour)
        let invitation = NotificationManager.briefingNotificationContent()
        let content = UNMutableNotificationContent()
        content.title = invitation.title
        content.body = invitation.body
        content.userInfo = invitation.userInfo
        content.sound = .default
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: fireDate)
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "hud-brief",
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
    }
}
