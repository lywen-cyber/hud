import EventKit
import Foundation

/// External signal sources, one by one: calendar, health, mail,
/// market. Calendar and health are read on-device with the user's
/// permission and summarized into the context pack; mail and market
/// arrive through the Worker's signal list. Nothing here writes to
/// the source, and denial simply leaves that layer empty.
///
/// Requires `NSCalendarsUsageDescription` in the app's Info.plist
/// (project setting, owned by masa/Codex).
enum CalendarSignals {
    private static let store = EKEventStore()
    private static let cacheKey = "signals.calendarSummary"
    private static let eventsKey = "signals.calendarEvents"

    /// A busy interval only: no title, no location, no notes.
    /// The privacy scheme promises calendar is busy/free only, so
    /// titles are never read, stored, or sent anywhere.
    struct UpcomingEvent: Codable, Sendable, Identifiable {
        var id: String
        var start: Date
        var end: Date
        var allDay: Bool
    }

    /// Ask once; read-only access is enough (iOS 17+).
    /// Only call from explicit user action (settings), never on launch:
    /// the system prompt covers the screen until answered.
    static func requestAccessIfNeeded(onComplete: (() -> Void)? = nil) {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined
        else {
            onComplete?()
            return
        }
        store.requestFullAccessToEvents { _, _ in
            Task { @MainActor in
                await refresh()
                onComplete?()
            }
        }
    }

    static var isDenied: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        return status == .denied || status == .restricted
    }

    static func authorizationDescription() -> String {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: return "已连接"
        case .denied, .restricted: return "已拒绝，去系统设置里打开"
        case .writeOnly: return "仅可写入，未接读取"
        case .notDetermined: return "未连接"
        @unknown default: return "未连接"
        }
    }

    /// Re-read the next 48 hours and cache a summary + event list.
    /// Safe to call when unauthorized: clears the cache instead.
    /// The EventKit query runs off the main thread: `events(matching:)`
    /// is a database read and can stall the UI on a slow store.
    /// Callers must await; the cache updates when the read lands.
    @MainActor
    static func refresh(on date: Date = Date()) async {
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess || status == .authorized else {
            save(summary: "", events: [])
            return
        }
        let end = date.addingTimeInterval(48 * 3600)
        // EKEventStore is thread-safe; run the query detached and hop
        // back to the main actor only to write the cache.
        let events = await Task.detached(priority: .userInitiated) { [store] in
            let predicate = store.predicateForEvents(withStart: date, end: end, calendars: nil)
            return store.events(matching: predicate)
                .sorted { $0.startDate < $1.startDate }
                .prefix(10)
                .map {
                    UpcomingEvent(
                        id: $0.eventIdentifier ?? UUID().uuidString,
                        start: $0.startDate,
                        end: $0.endDate,
                        allDay: $0.isAllDay
                    )
                }
        }.value
        save(summary: summarize(Array(events), on: date), events: Array(events))
    }

    /// Busy intervals only — no titles. An all-day event is one line
    /// ("MM-dd 全天忙碌"); a timed event is "MM-dd HH:mm–HH:mm 忙碌".
    private static func summarize(_ events: [UpcomingEvent], on date: Date) -> String {
        guard !events.isEmpty else { return "未来 48 小时日历上没有安排。" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        let endFormatter = DateFormatter()
        endFormatter.locale = Locale(identifier: "zh_CN")
        endFormatter.dateFormat = "HH:mm"
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "zh_CN")
        dayFormatter.dateFormat = "MM-dd"
        let lines = events.map { event in
            event.allDay
                ? "\(dayFormatter.string(from: event.start)) 全天忙碌"
                : "\(formatter.string(from: event.start))–\(endFormatter.string(from: event.end)) 忙碌"
        }
        return "未来 48 小时忙碌时段：\n" + lines.joined(separator: "\n")
    }

    private static func save(summary: String, events: [UpcomingEvent]) {
        UserDefaults.standard.set(summary, forKey: cacheKey)
        if let data = try? JSONEncoder().encode(events) {
            UserDefaults.standard.set(data, forKey: eventsKey)
        }
    }

    static func summary() -> String {
        UserDefaults.standard.string(forKey: cacheKey) ?? ""
    }

    static func upcomingEvents() -> [UpcomingEvent] {
        guard let data = UserDefaults.standard.data(forKey: eventsKey),
              let events = try? JSONDecoder().decode([UpcomingEvent].self, from: data)
        else { return [] }
        return events.filter { $0.end > Date() }
    }
}

import HealthKit

/// Health summary (last night's sleep, today's steps and workouts)
/// read on-device with permission, cached into the context pack.
/// Requires HealthKit capability + `NSHealthShareUsageDescription`
/// in the project (owned by masa/Codex). Denial leaves the layer empty.
enum HealthSignals {
    private static let store = HKHealthStore()
    private static let cacheKey = "signals.healthSummary"

    /// Only call from explicit user action (settings), never on launch:
    /// the HealthKit sheet covers the whole app until answered.
    /// The completion reports a request failure message (nil when the
    /// request itself went through; denial is not an error — it shows
    /// up in `authorizationDescription()` instead). iOS shows the
    /// sheet only once per type: after the user has answered, a later
    /// call returns immediately without a sheet, so denied types must
    /// be fixed in Settings — see `hasDeniedTypes`.
    static func requestAccessIfNeeded(onComplete: ((String?) -> Void)? = nil) {
        guard HKHealthStore.isHealthDataAvailable() else {
            onComplete?("这台设备不支持健康数据")
            return
        }
        let types = Set(readTypes.map(\.type))
        store.requestAuthorization(toShare: [], read: types) { _, error in
            Task { @MainActor in
                await refresh()
                onComplete?(error?.localizedDescription)
            }
        }
    }

    /// The types the health summary reads, with the name shown to the
    /// user for each. Keep the two in one place so the status text can
    /// name exactly which types are still denied.
    private static var readTypes: [(name: String, type: HKObjectType)] {
        var types: [(name: String, type: HKObjectType)] = []
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.append(("睡眠", sleep))
        }
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) {
            types.append(("步数", steps))
        }
        types.append(("运动", HKObjectType.workoutType()))
        return types
    }

    /// Current per-type states, in `readTypes` order.
    private static var states: [HKAuthorizationStatus] {
        readTypes.map { store.authorizationStatus(for: $0.type) }
    }

    /// True when every requested type was denied.
    static var isDenied: Bool {
        let current = states
        return !current.isEmpty
            && current.allSatisfy { $0 == .sharingDenied }
    }

    /// True when any requested type was denied. Those types can only be
    /// re-enabled in Settings (the system sheet does not come back),
    /// so the UI must offer the Settings path for these too — not just
    /// for the all-denied case.
    static var hasDeniedTypes: Bool {
        states.contains(.sharingDenied)
    }

    static func authorizationDescription() -> String {
        let named = readTypes.map { item in
            (name: item.name, state: store.authorizationStatus(for: item.type))
        }
        return describe(named)
    }

    /// Pure mapping from per-type states to the row text. No HealthKit
    /// calls here, so unit tests can cover every combination.
    /// - all notDetermined -> 未连接
    /// - all authorized -> 已连接
    /// - all denied -> 已拒绝，去系统设置里打开
    /// - mixed -> 部分连接：<denied names>未授权
    static func describe(_ namedStates: [(name: String, state: HKAuthorizationStatus)]) -> String {
        let states = namedStates.map(\.state)
        if states.isEmpty || states.allSatisfy({ $0 == .notDetermined }) { return "未连接" }
        if states.allSatisfy({ $0 == .sharingAuthorized }) { return "已连接" }
        if states.allSatisfy({ $0 == .sharingDenied }) { return "已拒绝，去系统设置里打开" }
        let denied = namedStates.filter { $0.state == .sharingDenied }.map(\.name)
        return "部分连接：" + denied.joined(separator: "、") + "未授权"
    }

    @MainActor
    static func refresh(on date: Date = Date()) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        var lines: [String] = []
        if let sleepHours = await lastNightSleepHours(on: date) {
            lines.append(String(format: "昨晚睡眠约 %.1f 小时", sleepHours))
        }
        if let steps = await todaySteps(on: date) {
            lines.append("今日步数 \(steps)")
        }
        let workouts = await todayWorkouts(on: date)
        if workouts > 0 {
            lines.append("今日已记录运动 \(workouts) 次")
        }
        let summary = lines.isEmpty ? "" : "健康：" + lines.joined(separator: "、") + "。"
        UserDefaults.standard.set(summary, forKey: cacheKey)
    }

    static func summary() -> String {
        UserDefaults.standard.string(forKey: cacheKey) ?? ""
    }

    private static func lastNightSleepHours(on date: Date) async -> Double? {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)
        else { return nil }
        let start = Calendar.current.date(byAdding: .hour, value: -24, to: date) ?? date
        let predicate = HKQuery.predicateForSamples(
            withStart: start, end: date, options: .strictStartDate)
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, results, _ in
                continuation.resume(returning: results as? [HKCategorySample] ?? [])
            }
            store.execute(query)
        }
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
        ]
        let seconds = samples
            .filter { asleepValues.contains($0.value) }
            .reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
        return seconds > 0 ? seconds / 3600 : nil
    }

    private static func todaySteps(on date: Date) async -> Int? {
        guard let type = HKObjectType.quantityType(forIdentifier: .stepCount)
        else { return nil }
        let start = Calendar.current.startOfDay(for: date)
        let predicate = HKQuery.predicateForSamples(
            withStart: start, end: date, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type, quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, _ in
                let value = statistics?.sumQuantity()?
                    .doubleValue(for: .count())
                continuation.resume(returning: value.map(Int.init))
            }
            store.execute(query)
        }
    }

    private static func todayWorkouts(on date: Date) async -> Int {
        let start = Calendar.current.startOfDay(for: date)
        let predicate = HKQuery.predicateForSamples(
            withStart: start, end: date, options: .strictStartDate)
        let samples: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(), predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, results, _ in
                continuation.resume(returning: results as? [HKWorkout] ?? [])
            }
            store.execute(query)
        }
        return samples.count
    }
}
