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

    struct UpcomingEvent: Codable, Sendable, Identifiable {
        var id: String
        var title: String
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
                refresh()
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
    @MainActor
    static func refresh(on date: Date = Date()) {
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess || status == .authorized else {
            save(summary: "", events: [])
            return
        }
        let end = date.addingTimeInterval(48 * 3600)
        let predicate = store.predicateForEvents(withStart: date, end: end, calendars: nil)
        let events = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(10)
            .map {
                UpcomingEvent(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title ?? "（无标题）",
                    start: $0.startDate,
                    end: $0.endDate,
                    allDay: $0.isAllDay
                )
            }
        save(summary: summarize(Array(events), on: date), events: Array(events))
    }

    private static func summarize(_ events: [UpcomingEvent], on date: Date) -> String {
        guard !events.isEmpty else { return "未来 48 小时日历上没有安排。" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        let lines = events.map { event in
            event.allDay
                ? "\(formatter.string(from: event.start)) 全天：\(event.title)"
                : "\(formatter.string(from: event.start))：\(event.title)"
        }
        return "未来 48 小时日程：\n" + lines.joined(separator: "\n")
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
    static func requestAccessIfNeeded(onComplete: (() -> Void)? = nil) {
        guard HKHealthStore.isHealthDataAvailable() else {
            onComplete?()
            return
        }
        var types = Set<HKObjectType>()
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) {
            types.insert(steps)
        }
        types.insert(HKObjectType.workoutType())
        store.requestAuthorization(toShare: [], read: types) { _, _ in
            Task { @MainActor in
                await refresh()
                onComplete?()
            }
        }
    }

    private static var readTypes: [HKObjectType] {
        var types: [HKObjectType] = []
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.append(sleep)
        }
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) {
            types.append(steps)
        }
        types.append(HKObjectType.workoutType())
        return types
    }

    static var isDenied: Bool {
        let states = readTypes.map { store.authorizationStatus(for: $0) }
        return !states.isEmpty
            && states.allSatisfy { $0 == .sharingDenied }
    }

    static func authorizationDescription() -> String {
        let states = readTypes.map { store.authorizationStatus(for: $0) }
        if states.allSatisfy({ $0 == .notDetermined }) { return "未连接" }
        if states.contains(.sharingAuthorized) { return "已连接" }
        return "已拒绝，去系统设置里打开"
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
