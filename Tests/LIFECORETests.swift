import XCTest
@testable import LIFECORE

final class LIFECORETests: XCTestCase {
    func testNotificationAndWidgetDeepLinks() throws {
        let id = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
        XCTAssertEqual(AppRoute(url: AppRoute.task(id).url), .task(id))
        XCTAssertEqual(AppRoute(url: AppRoute.today.url), .today)
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "lifecore://task/bad-id"))))
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "lifecore://today?next=task"))))
    }

    func testRemindersKeepOnlyValidFutureEvents() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let start = now.addingTimeInterval(60)
        let due = now.addingTimeInterval(300)
        var task = TaskItem(title: "資料の提出", due: due, scheduled: start, important: true)
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.start, .due])
        XCTAssertEqual(task.reminders(after: start).map(\.kind), [.due])
        task.due = start
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.start])
        task.phase = .started
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.due])
        task.phase = .completed
        XCTAssertTrue(task.reminders(after: now).isEmpty)
        task.phase = .open
        task.important = false
        XCTAssertTrue(task.reminders(after: now).isEmpty)
    }

    func testTodayPreservesAllDayAndOvernightEventsInJapanTime() throws {
        let value = """
        { "items": [
          { "id": "past", "summary": "前日",
            "start": {"date":"2026-11-15"}, "end": {"date":"2026-11-16"} },
          { "id": "all", "summary": "終日",
            "start": {"date":"2026-11-16"}, "end": {"date":"2026-11-17"} },
          { "id": "night", "summary": "日付をまたぐ",
            "start": {"dateTime":"2026-11-15T23:00:00+09:00"}, "end": {"dateTime":"2026-11-16T02:00:00+09:00"} },
          { "id": "tomorrow", "summary": "翌日",
            "start": {"dateTime":"2026-11-17T00:00:00+09:00"}, "end": {"dateTime":"2026-11-17T00:30:00+09:00"} }
        ] }
        """
        let midnight = try XCTUnwrap(JapanTime.day("2026-11-16"))
        let items = try CalendarConnection.decode(Data(value.utf8))
        let today = ScheduleItem.today(items, on: midnight)
        XCTAssertEqual(today.map(\.id), ["all", "night"])
        XCTAssertEqual(today.first?.timeLabel, "終日")
        XCTAssertEqual(ScheduleItem.today(items, on: midnight.addingTimeInterval(86400)).map(\.id), ["tomorrow"])
    }
}
