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

    /// Strip ``` fences from a Worker brief and reject JSON-shaped
    /// replies (e.g. a whole ```json {"reply": ...}``` block): the
    /// model sometimes returns its JSON instead of the brief text,
    /// and the raw JSON used to be shown verbatim on the Today card.
    /// Returns nil when the text is unusable, so the caller falls
    /// back to the local four lines. Also applied at read time, so
    /// a raw-JSON brief cached by an older build is cleaned too.
    static func sanitizedBrief(_ text: String) -> String? {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("```") {
            clean = String(clean.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            // A language tag line (e.g. "json") right after the fence.
            if let newline = clean.firstIndex(of: "\n") {
                let firstLine = clean[..<newline].trimmingCharacters(in: .whitespacesAndNewlines)
                let isTag = !firstLine.isEmpty && firstLine.count <= 12
                    && firstLine.unicodeScalars.allSatisfy { $0.isASCII && $0.properties.isAlphabetic }
                if isTag { clean = String(clean[clean.index(after: newline)...]) }
            }
            if clean.hasSuffix("```") {
                clean = String(clean.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !clean.isEmpty else { return nil }
        if clean.hasPrefix("{"),
           let data = clean.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) is [String: Any] {
            return nil
        }
        return clean
    }

    /// Today's brief from the single source. Worker text wins when it
    /// was cached for today; otherwise the local four lines, computed
    /// live so they never go stale.
    @MainActor
    static func lines(store: HUDStore, on date: Date = Date()) -> (lines: [String], source: Source) {
        let today = HUDStore.dayKey(date)
        if UserDefaults.standard.string(forKey: dayKeyKey) == today, !cached.isEmpty,
           let clean = sanitizedBrief(cached) {
            let workerLines = clean.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !Self.isBriefTitle($0) }
            if !workerLines.isEmpty { return (workerLines, .worker) }
        }
        return (NotificationManager.briefingLines(store: store, on: date), .local)
    }

    /// Drop a redundant title line the model sometimes writes at the
    /// top of its brief ("今日简报" / "# 今日简报"): the card already
    /// says 晨间简报, so the model's own title is a duplicate.
    private static func isBriefTitle(_ line: String) -> Bool {
        let stripped = line
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return stripped == "今日简报" || stripped == "晨间简报"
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
            guard let clean = sanitizedBrief(brief), !clean.isEmpty else { return }
            UserDefaults.standard.set(clean, forKey: briefKey)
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
