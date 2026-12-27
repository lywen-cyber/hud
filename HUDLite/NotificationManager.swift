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
///
/// Proactive nudges — an invitation to tap in, not an alarm. Only two
/// moments, nothing else:
/// - Calendar: 30 minutes before a non-all-day event in the next 48h,
///   one notification per event, start time + title in the body.
///   Tapping it opens the event detail in the app.
/// - Fitness: one gentle sentence at 20:00 if today's 4x50 is
///   unfinished; nothing at all if it is done. Fires at most once.
enum NotificationManager {
    private static let prefix = "hud-alert-"
    private static let briefingID = "hud-morning-briefing"
    private static let fitnessPrefix = "hud-fitness-"

    /// Deep link from a tapped notification: the calendar event to show.
    /// Set by the notification delegate; ContentView presents it.
    @MainActor static let router = NotificationRouter()

    @MainActor
    /// Local brief lines: only what actually exists, never padded
    /// to four. The next step already sits on the big Today card;
    /// "no deadline / no review / no status" is the absence of news,
    /// not a line; and a recorded-but-plain status says nothing new.
    /// An empty result is fine: the card then shows just its title
    /// and date.
    static func briefingLines(store: HUDStore, on date: Date) -> [String] {
        var lines: [String] = []
        let mission = store.current.flatMap { $0.finishedAt == nil ? $0 : nil }
        if let margin = mission?.margin(on: date) {
            lines.append(margin <= 1 ? "主线余量 \(margin) 天，今天要处理。" : "主线余量 \(margin) 天。")
        }
        let review = store.data.crew.filter { $0.state == .review }.count
        if review > 0 {
            lines.append("有 \(review) 项协战等你验收。")
        }
        if let check = store.data.days[HUDStore.dayKey(date)] {
            if check.energy <= 2 || check.focus <= 2 {
                lines.append("今天状态偏低，先做可撤回的小事。")
            } else if !check.note.isEmpty {
                lines.append("状态记录：\(check.note.prefix(40))")
            }
        }
        return lines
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

    // MARK: - Idea reminders (`remindAt`)

    /// One notification per idea, identifier
    /// `hud-idea-reminder-<idea.id>`. Fires once at the set time and
    /// never repeats; tapping it just opens the app (the delegate
    /// ignores kind "idea" — there is no idea detail route yet).
    static let ideaReminderPrefix = "hud-idea-reminder-"

    /// Pure construction; the center calls stay in
    /// scheduleIdeaReminders. Nil when there is nothing to remind
    /// about: no time set, time already past, or empty text.
    static func ideaReminderRequest(_ idea: Idea, on date: Date = Date()) -> UNNotificationRequest? {
        guard let remindAt = idea.remindAt, remindAt > date else { return nil }
        let text = idea.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "灵感提醒"
        content.body = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
        content.sound = .default
        content.userInfo = ["kind": "idea", "ideaID": idea.id.uuidString]
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: remindAt),
            repeats: false)
        return UNNotificationRequest(
            identifier: ideaReminderPrefix + idea.id.uuidString,
            content: content, trigger: trigger)
    }

    /// Replaces the whole `hud-idea-reminder-*` set from the store, so
    /// a moved or cleared reminder never fires and a set one fires
    /// exactly once. Permission denied: silently skipped, no error, no
    /// prompt — the time still shows in the idea list. Other
    /// notifications are untouched.
    @MainActor
    static func scheduleIdeaReminders(store: HUDStore, on date: Date = Date()) {
        let requests = store.data.ideas.compactMap { ideaReminderRequest($0, on: date) }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else { return }
            center.getPendingNotificationRequests { pending in
                let stale = pending.map(\.identifier).filter { $0.hasPrefix(ideaReminderPrefix) }
                center.removePendingNotificationRequests(withIdentifiers: stale)
                for request in requests { center.add(request) { _ in } }
            }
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

    /// Last remote refresh failed while a connection is configured:
    /// the list above may be stale or empty, and the UI says so
    /// ("远端没连上") instead of pretending there are no signals.
    @MainActor static var remoteUnreachable = false

    /// Pull masa's signals from the Worker and reschedule. A failed
    /// refresh leaves the last list in place and marks the remote
    /// unreachable; local alerts keep working without the network.
    @MainActor
    static func refreshRemoteSignals(store: HUDStore) async {
        guard ChatWorkerConfig.isConfigured else {
            remoteUnreachable = false
            return
        }
        do {
            let signals = try await ChatWorkerClient.stored().fetchSignals()
            remoteSignals = signals
            remoteUnreachable = false
            router.remoteSignalsVersion += 1
            scheduleAllAlerts(store: store)
        } catch {
            remoteUnreachable = true
        }
    }

    /// Test hook: replace the fetched list (production path is
    /// refreshRemoteSignals, which reads the Worker).
    @MainActor
    static func setRemoteSignalsForTests(_ signals: [RemoteSignal]) {
        remoteSignals = signals
        router.remoteSignalsVersion += 1
    }

    /// Read/dismiss state for remote signals. Raw Worker ids are stored
    /// in HUDData (readSignalIDs / dismissedSignalIDs), not in readIDs:
    /// update() prunes readIDs down to local alert ids.
    @MainActor
    static func visibleRemoteSignals(store: HUDStore) -> [RemoteSignal] {
        remoteSignals.filter { !store.data.dismissedSignalIDs.contains($0.id) }
    }

    @MainActor
    static func isRemoteSignalRead(_ signal: RemoteSignal, store: HUDStore) -> Bool {
        store.data.readSignalIDs.contains(signal.id)
    }

    @MainActor
    static func hasUnreadRemoteSignals(store: HUDStore) -> Bool {
        visibleRemoteSignals(store: store).contains { !isRemoteSignalRead($0, store: store) }
    }

    // MARK: - Calendar event time label

    /// "今天 15:30" / "明天 09:00" / "后天 09:00", farther out "MM-dd HH:mm".
    static func eventTimeLabel(_ event: CalendarSignals.UpcomingEvent,
                               on date: Date,
                               calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: event.start)
        let startDay = calendar.startOfDay(for: event.start)
        let today = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: today, to: startDay).day ?? 0
        switch days {
        case 0: return "今天 \(time)"
        case 1: return "明天 \(time)"
        case 2: return "后天 \(time)"
        default:
            formatter.dateFormat = "MM-dd HH:mm"
            return formatter.string(from: event.start)
        }
    }

    /// Notification content for one calendar event: start time only.
    /// No title — calendar is busy/free only (privacy scheme), so the
    /// title is never read, stored, or put in a notification. The
    /// event itself stays in userInfo so a tap opens its detail.
    static func calendarNotificationContent(_ event: CalendarSignals.UpcomingEvent,
                                            on date: Date,
                                            calendar: Calendar = .current)
    -> (title: String, body: String, userInfo: [String: Any]) {
        let label = eventTimeLabel(event, on: date, calendar: calendar)
        return (
            title: "日程将开始",
            body: "\(label) 有日程即将开始",
            userInfo: [
                "kind": "calendar",
                "eventID": event.id,
                "start": event.start.timeIntervalSince1970,
                "end": event.end.timeIntervalSince1970
            ]
        )
    }

    // MARK: - Fitness 20:00 nudge

    /// 20:00 on the calendar day of the current day-window.
    /// At 15:00 that is today 20:00; at 01:00 (still the previous
    /// window day) that is yesterday 20:00, already past, so nothing
    /// is scheduled for a day that is over.
    @MainActor
    static func fitnessFireDate(on date: Date,
                                endHour: Int? = nil,
                                calendar: Calendar = .current) -> Date {
        let windowDay = HUDStore.dayDate(date, endHour: endHour, calendar: calendar)
        let comps = calendar.dateComponents([.year, .month, .day], from: windowDay)
        return calendar.date(from: DateComponents(
            year: comps.year, month: comps.month, day: comps.day,
            hour: 20, minute: 0)) ?? date
    }

    /// True when every exercise has all 4 sets recorded.
    static func isTrainingComplete(counts: [String: Int]) -> Bool {
        TrainingSession(counts: counts).phase == .finished
    }

    @MainActor
    static func isTrainingComplete(store: HUDStore, on date: Date) -> Bool {
        let counts = store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:]
        return isTrainingComplete(counts: counts)
    }

    /// One gentle sentence. The remaining count is from the last
    /// schedule; completing sets re-schedules with the new count.
    static func fitnessBody(remainingSets: Int) -> String {
        if remainingSets >= TrainingSession.totalSets {
            return "今天还没动，空了动一动？"
        }
        return "今天还差 \(remainingSets) 组，空了动一动。"
    }

    /// Identifier for today's fitness nudge; one per day, replaced on
    /// every reschedule so it fires at most once.
    @MainActor
    static func fitnessIdentifier(on date: Date,
                                  endHour: Int? = nil,
                                  calendar: Calendar = .current) -> String {
        fitnessPrefix + HUDStore.dayKey(date, endHour: endHour, calendar: calendar)
    }

    /// Invitation text for the morning-brief notification. The brief
    /// for the new day is generated when the app opens, so a pending
    /// notification must never embed wording from an earlier day.
    static let briefingInvitationBody = "新一天的简报已备好，打开 App 看看。"

    /// Title/body/userInfo for the morning-brief notification: an
    /// invitation to open the freshly generated brief, never stale text.
    static func briefingNotificationContent()
    -> (title: String, body: String, userInfo: [String: Any]) {
        (title: "HUD 晨间简报", body: briefingInvitationBody, userInfo: ["kind": "briefing"])
    }

    /// Serializes scheduleAllAlerts: bumped per call; only the latest
    /// generation's pending-request callback may apply its plan, so a
    /// slow callback can no longer delete a newer plan's requests.
    @MainActor private static var scheduleGeneration = 0
    /// Cap on signal-alert notifications per plan: briefing (1) +
    /// fitness (1) + calendar (<=10) + alerts (<=40) stays under the
    /// system's 64 pending-request limit.
    static let maxScheduledAlerts = 40
    /// Adds that failed in the last applied plan (0 when clean).
    /// Diagnostics only; the in-app signal tray stays the fallback.
    @MainActor private(set) static var lastScheduleFailedAdds = 0

    /// Inputs from HUDData that can change the pending alert plan.
    @MainActor
    static func alertFingerprint(store: HUDStore) -> String {
        struct Inputs: Encodable {
            let alerts: [[String]]
            let readIDs: [String]
            let readSignalIDs: [String]
            let dismissedSignalIDs: [String]
            let remoteSignalIDs: [String]
            let exerciseCounts: [String]
            let windowStart: Int
        }
        let date = Date()
        let inputs = Inputs(
            alerts: store.alerts(on: date).map { [$0.id, $0.title, $0.detail] },
            readIDs: store.data.readIDs.sorted(),
            readSignalIDs: store.data.readSignalIDs.sorted(),
            dismissedSignalIDs: store.data.dismissedSignalIDs.sorted(),
            remoteSignalIDs: remoteSignals.map(\.id).sorted(),
            exerciseCounts: (store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:])
                .map { "\($0.key):\($0.value)" }.sorted(),
            windowStart: UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
                ?? DayWindow.defaultStart
        )
        return (try? JSONEncoder().encode(inputs).base64EncodedString()) ?? ""
    }

    /// Alert requests for one plan, in store order, capped so the whole
    /// plan stays under the pending-request limit. Pure construction;
    /// the center calls stay in scheduleAllAlerts.
    static func alertRequests(_ alerts: [HUDStore.Alert], fireDate: Date) -> [UNNotificationRequest] {
        alerts.prefix(maxScheduledAlerts).map { alert in
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.detail
            if alert.id.hasPrefix("remote-") {
                // Tapping opens the signal in the inbox.
                content.userInfo = [
                    "kind": "signal",
                    "signalID": String(alert.id.dropFirst("remote-".count)),
                ]
            }
            content.sound = .default
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: components, repeats: false)
            return UNNotificationRequest(
                identifier: prefix + alert.id, content: content, trigger: trigger)
        }
    }

    @MainActor
    static func scheduleAllAlerts(store: HUDStore, on date: Date = Date()) {
        scheduleGeneration += 1
        let generation = scheduleGeneration
        var alerts = store.alerts(on: date)
            .filter { !store.data.readIDs.contains($0.id) }
        // Read or cleared remote signals do not re-notify; the
        // in-app list is where they live now.
        alerts += remoteSignals.filter {
            !store.data.readSignalIDs.contains($0.id)
                && !store.data.dismissedSignalIDs.contains($0.id)
        }.map {
            HUDStore.Alert(id: "remote-\($0.id)", title: $0.title,
                           detail: $0.content, missionID: UUID())
        }
        let startHour = UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
            ?? DayWindow.defaultStart
        let fireDate = nextWindowStart(after: date, startHour: startHour)
        let center = UNUserNotificationCenter.current()
        // Invitation only: the brief for the new day is generated
        // when the app opens, so this pending notification never embeds
        // today's (by then yesterday's) wording.
        let invitation = briefingNotificationContent()
        let briefing = UNMutableNotificationContent()
        briefing.title = invitation.title
        briefing.body = invitation.body
        briefing.userInfo = invitation.userInfo
        briefing.sound = .default
        let briefingTrigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fireDate), repeats: false)
        let briefingRequest = UNNotificationRequest(
            identifier: briefingID, content: briefing, trigger: briefingTrigger)
        // Fitness nudge inputs, decided now so the pending-request
        // closure below only schedules or removes.
        let fitnessDate = fitnessFireDate(on: date)
        let fitnessID = fitnessIdentifier(on: date)
        let trainingCounts = store.data.days[HUDStore.dayKey(date)]?.exerciseCounts ?? [:]
        let training = TrainingSession(counts: trainingCounts)
        let fitnessDone = training.phase == .finished
        let fitnessRemaining = TrainingSession.totalSets - training.completedCount
        center.getPendingNotificationRequests { pending in
            Task { @MainActor in
                // A newer plan has superseded this one: drop it, or its
                // stale snapshot would delete the newer requests.
                guard generation == scheduleGeneration else { return }
                lastScheduleFailedAdds = 0
                let center = UNUserNotificationCenter.current()
                func add(_ request: UNNotificationRequest) {
                    center.add(request) { error in
                        if error != nil {
                            Task { @MainActor in
                                if generation == scheduleGeneration {
                                    lastScheduleFailedAdds += 1
                                }
                            }
                        }
                    }
                }
                center.removePendingNotificationRequests(withIdentifiers: [briefingID])
                add(briefingRequest)
                let stale = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
                center.removePendingNotificationRequests(withIdentifiers: stale)
                // Calendar events remind 30 minutes before they start,
                // independent of the day-window signal batch.
                for event in CalendarSignals.upcomingEvents() where !event.allDay {
                    let remindAt = event.start.addingTimeInterval(-30 * 60)
                    guard remindAt > date else { continue }
                    let note = calendarNotificationContent(event, on: date)
                    let content = UNMutableNotificationContent()
                    content.title = note.title
                    content.body = note.body
                    content.userInfo = note.userInfo
                    content.sound = .default
                    let components = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute], from: remindAt)
                    add(UNNotificationRequest(
                        identifier: prefix + "calendar-" + event.id,
                        content: content,
                        trigger: UNCalendarNotificationTrigger(
                            dateMatching: components, repeats: false)))
                }
                // Fitness: one gentle nudge at 20:00 if today's 4x50 is
                // unfinished. The whole hud-fitness-* set is replaced on
                // every reschedule, so finishing the training removes the
                // pending nudge and it fires at most once a day.
                let staleFitness = pending.map(\.identifier).filter { $0.hasPrefix(fitnessPrefix) }
                center.removePendingNotificationRequests(withIdentifiers: staleFitness)
                if fitnessDate > date && !fitnessDone {
                    let content = UNMutableNotificationContent()
                    content.title = "动一动"
                    content.body = fitnessBody(remainingSets: fitnessRemaining)
                    content.sound = .default
                    let components = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute], from: fitnessDate)
                    add(UNNotificationRequest(
                        identifier: fitnessID,
                        content: content,
                        trigger: UNCalendarNotificationTrigger(
                            dateMatching: components, repeats: false)))
                }
                for request in alertRequests(alerts, fireDate: fireDate) {
                    add(request)
                }
            }
        }
    }
}

/// Deep link from a tapped notification: the calendar event to show.
/// Set by the notification delegate; ContentView presents it as a sheet.
@MainActor
final class NotificationRouter: ObservableObject {
    @Published var pendingEvent: CalendarSignals.UpcomingEvent?
    /// Morning-brief notification tapped: open Today, where the brief
    /// for the new day is generated on open.
    @Published var pendingBrief = false
    /// Remote-signal notification tapped: the inbox opens that signal.
    @Published var pendingSignalID: String?
    /// Bumped whenever the fetched remote list changes, so views that
    /// read the static list re-render.
    @Published var remoteSignalsVersion = 0
}

/// Receives notification taps (and foreground presentation) and routes
/// calendar events into the app. No permission is requested here.
final class NotificationResponseDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationResponseDelegate()
    private override init() { super.init() }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        switch info["kind"] as? String {
        case "briefing":
            // Morning brief: the brief itself is generated when the app
            // opens; the tap just opens Today.
            Task { @MainActor in NotificationManager.router.pendingBrief = true }
        case "signal":
            // Remote signal: the inbox opens that signal's detail.
            if let signalID = info["signalID"] as? String {
                Task { @MainActor in NotificationManager.router.pendingSignalID = signalID }
            }
        case "calendar":
            if let id = info["eventID"] as? String,
               let start = info["start"] as? TimeInterval,
               let end = info["end"] as? TimeInterval {
                let event = CalendarSignals.UpcomingEvent(
                    id: id,
                    start: Date(timeIntervalSince1970: start),
                    end: Date(timeIntervalSince1970: end),
                    allDay: false)
                Task { @MainActor in NotificationManager.router.pendingEvent = event }
            }
        default:
            break
        }
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Show as a banner even while the app is open, so a 20:00
        // nudge or a 30-minute heads-up is seen, not swallowed.
        completionHandler([.banner, .sound])
    }
}
