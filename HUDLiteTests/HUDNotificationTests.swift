import XCTest
@testable import HUDLite

/// Proactive nudges: the calendar 30-minute heads-up (start time only,
/// neutral body — no event title, per the privacy plan) and the single
/// gentle 20:00 fitness nudge. Pure helpers only; the
/// UNUserNotificationCenter scheduling itself is not unit-tested.
///
/// @MainActor because NotificationManager's store helpers and dayKey
/// are MainActor-isolated, same as the store tests.
@MainActor
final class NotificationTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    override func setUp() {
        super.setUp()
        // Default-path tests must see the default 04:00 window end,
        // not a value left in the test host's defaults by another run.
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                           hour: hour, minute: minute))!
    }

    private func event(startDay: Int, hour: Int, minute: Int = 0) -> CalendarSignals.UpcomingEvent {
        let start = date(startDay, hour, minute)
        return CalendarSignals.UpcomingEvent(
            id: "e1",
            start: start, end: start.addingTimeInterval(3600), allDay: false)
    }

    // MARK: - Event time label

    func testTimeLabelToday() {
        let label = NotificationManager.eventTimeLabel(
            event(startDay: 24, hour: 15, minute: 30), on: date(24, 10), calendar: calendar)
        XCTAssertEqual(label, "今天 15:30")
    }

    func testTimeLabelTomorrow() {
        let label = NotificationManager.eventTimeLabel(
            event(startDay: 25, hour: 9), on: date(24, 10), calendar: calendar)
        XCTAssertEqual(label, "明天 09:00")
    }

    func testTimeLabelDayAfter() {
        let label = NotificationManager.eventTimeLabel(
            event(startDay: 26, hour: 9), on: date(24, 10), calendar: calendar)
        XCTAssertEqual(label, "后天 09:00")
    }

    func testTimeLabelFartherOutUsesDate() {
        let label = NotificationManager.eventTimeLabel(
            event(startDay: 28, hour: 9), on: date(24, 10), calendar: calendar)
        XCTAssertEqual(label, "12-28 09:00")
    }

    // MARK: - Calendar notification content

    func testCalendarContentHasTimeNoTitle() {
        let content = NotificationManager.calendarNotificationContent(
            event(startDay: 24, hour: 15, minute: 30), on: date(24, 10), calendar: calendar)
        XCTAssertEqual(content.title, "日程将开始")
        XCTAssertEqual(content.body, "今天 15:30 有日程即将开始")
        XCTAssertFalse(content.body.contains("开会"), "通知正文不带日程标题")
        XCTAssertEqual(content.userInfo["kind"] as? String, "calendar")
        XCTAssertEqual(content.userInfo["eventID"] as? String, "e1")
        XCTAssertNil(content.userInfo["title"], "userInfo 也不带标题")
        XCTAssertNotNil(content.userInfo["start"])
        XCTAssertNotNil(content.userInfo["end"])
    }

    // MARK: - Fitness fire date

    func testFitnessFireDateIsEightPM() {
        let fire = NotificationManager.fitnessFireDate(
            on: date(24, 15), endHour: 4, calendar: calendar)
        XCTAssertEqual(fire, date(24, 20))
    }

    func testFitnessFireDateIsPastAfterEightPM() {
        let fire = NotificationManager.fitnessFireDate(
            on: date(24, 21), endHour: 4, calendar: calendar)
        XCTAssertLessThan(fire, date(24, 21))
    }

    func testFitnessFireDateAtOneAMIsYesterdayEightPM() {
        // 01:00 still belongs to the previous window day, whose 20:00
        // already passed: no nudge for a day that is over.
        let fire = NotificationManager.fitnessFireDate(
            on: date(25, 1), endHour: 4, calendar: calendar)
        XCTAssertEqual(fire, date(24, 20))
        XCTAssertLessThan(fire, date(25, 1))
    }

    // MARK: - Training completion

    func testEmptyCountsNotComplete() {
        XCTAssertFalse(NotificationManager.isTrainingComplete(counts: [:]))
    }

    func testPartialCountsNotComplete() {
        XCTAssertFalse(NotificationManager.isTrainingComplete(counts: [
            "深蹲": 4, "推肩": 4, "俯卧撑": 4]))
    }

    func testAllSetsComplete() {
        XCTAssertTrue(NotificationManager.isTrainingComplete(counts: [
            "深蹲": 4, "推肩": 4, "俯卧撑": 4, "单臂划船": 4]))
    }

    func testExtraSetsStillComplete() {
        XCTAssertTrue(NotificationManager.isTrainingComplete(counts: [
            "深蹲": 5, "推肩": 4, "俯卧撑": 4, "单臂划船": 4]))
    }

    // MARK: - Fitness body and identifier

    func testFitnessBodyWhenNothingDone() {
        XCTAssertEqual(
            NotificationManager.fitnessBody(remainingSets: 16),
            "今天还没动，空了动一动？")
    }

    func testFitnessBodyWhenSomeLeft() {
        XCTAssertEqual(
            NotificationManager.fitnessBody(remainingSets: 3),
            "今天还差 3 组，空了动一动。")
    }

    func testFitnessBodyIsOneSentence() {
        for remaining in [16, 5, 1] {
            let body = NotificationManager.fitnessBody(remainingSets: remaining)
            XCTAssertFalse(body.contains("\n"), "fitness body must be one line: \(body)")
        }
    }

    func testFitnessIdentifierEmbedsDayKey() {
        XCTAssertEqual(
            NotificationManager.fitnessIdentifier(
                on: date(24, 15), endHour: 4, calendar: calendar),
            "hud-fitness-2026-12-24")
    }

    // MARK: - Alert requests: capped, ordered, remote userInfo

    private func alert(id: String) -> HUDStore.Alert {
        HUDStore.Alert(id: id, title: "标题 \(id)", detail: "内容 \(id)",
                       missionID: UUID())
    }

    func testAlertRequestsEmptyInEmptyOut() {
        XCTAssertTrue(NotificationManager.alertRequests([], fireDate: date(24, 12)).isEmpty)
    }

    func testAlertRequestsKeepOrderAndPrefix() {
        let requests = NotificationManager.alertRequests(
            [alert(id: "a1"), alert(id: "a2")], fireDate: date(24, 12))
        XCTAssertEqual(requests.map(\.identifier), ["hud-alert-a1", "hud-alert-a2"])
        XCTAssertEqual(requests[0].content.title, "标题 a1")
        XCTAssertEqual(requests[0].content.body, "内容 a1")
        XCTAssertNil(requests[0].content.userInfo["signalID"])
    }

    func testAlertRequestsRemoteSignalCarriesSignalID() {
        let requests = NotificationManager.alertRequests(
            [alert(id: "remote-s9")], fireDate: date(24, 12))
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0].identifier, "hud-alert-remote-s9")
        XCTAssertEqual(requests[0].content.userInfo["kind"] as? String, "signal")
        XCTAssertEqual(requests[0].content.userInfo["signalID"] as? String, "s9")
    }

    func testAlertRequestsCappedAtMax() {
        let many = (0..<100).map { alert(id: "a\($0)") }
        let requests = NotificationManager.alertRequests(many, fireDate: date(24, 12))
        XCTAssertEqual(requests.count, NotificationManager.maxScheduledAlerts)
        XCTAssertEqual(requests.first?.identifier, "hud-alert-a0")
        XCTAssertEqual(requests.last?.identifier,
                       "hud-alert-a\(NotificationManager.maxScheduledAlerts - 1)")
    }

    // MARK: - Idea reminders (`remindAt`)

    private func idea(text: String = "试试新写法", hour: Int = 16) -> Idea {
        Idea(text: text, remindAt: date(24, hour))
    }

    func testIdeaReminderNilWithoutRemindAt() {
        XCTAssertNil(NotificationManager.ideaReminderRequest(Idea(text: "没有提醒")))
    }

    func testIdeaReminderNilWhenTimePassed() {
        XCTAssertNil(NotificationManager.ideaReminderRequest(idea(hour: 9), on: date(24, 10)))
    }

    func testIdeaReminderNilWhenTextEmpty() {
        XCTAssertNil(NotificationManager.ideaReminderRequest(
            Idea(text: "   ", remindAt: date(24, 16)), on: date(24, 10)))
    }

    func testIdeaReminderRequestContent() {
        let idea = idea(text: "试试新写法\n第二行细节")
        let request = NotificationManager.ideaReminderRequest(idea, on: date(24, 10))
        XCTAssertEqual(request?.identifier,
                       NotificationManager.ideaReminderPrefix + idea.id.uuidString)
        XCTAssertEqual(request?.content.title, "灵感提醒")
        XCTAssertEqual(request?.content.body, "试试新写法")
        XCTAssertEqual(request?.content.userInfo["kind"] as? String, "idea")
        XCTAssertEqual(request?.content.userInfo["ideaID"] as? String, idea.id.uuidString)
        let trigger = request?.trigger as? UNCalendarNotificationTrigger
        XCTAssertNotNil(trigger)
        XCTAssertEqual(trigger?.repeats, false)
        // The trigger fires on wall-clock time in the device's time
        // zone, so derive the expectation from the same calendar the
        // builder uses instead of hard-coding the Shanghai hour.
        let expected = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: date(24, 16))
        XCTAssertEqual(trigger?.dateComponents.year, expected.year)
        XCTAssertEqual(trigger?.dateComponents.month, expected.month)
        XCTAssertEqual(trigger?.dateComponents.day, expected.day)
        XCTAssertEqual(trigger?.dateComponents.hour, expected.hour)
        XCTAssertEqual(trigger?.dateComponents.minute, expected.minute)
    }

    func testIdeaReminderIdentifierIsStablePerIdea() {
        // Same idea rescheduled: the same identifier, so the new
        // request replaces the old one instead of doubling the ping.
        let idea = idea()
        let first = NotificationManager.ideaReminderRequest(idea, on: date(24, 10))
        let second = NotificationManager.ideaReminderRequest(idea, on: date(24, 10))
        XCTAssertEqual(first?.identifier, second?.identifier)
    }
}
