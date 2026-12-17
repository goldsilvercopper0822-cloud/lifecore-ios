import XCTest
import UIKit

final class TopNavigationTests: XCTestCase {
    @MainActor
    func testDragUnscheduledTaskIntoCalendar() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad task column") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] = "1"
        app.launch()
        let calendar = app.buttons.matching(identifier: "カレンダー").firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        calendar.tap()
        let source = app.buttons["calendar-unscheduled-424242"]
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        source.tap()
        XCTAssertTrue(app.navigationBars["作業予定"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar-placement-save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar-placement-save"].isEnabled)
        app.buttons["閉じる"].tap()
        for mode in ["日", "週"] {
            app.segmentedControls.containing(.button, identifier: "週").firstMatch.buttons[mode].tap()
            let targetID = mode == "日" ? "calendar-event-layout-wide" : "week-event-week-first"
            let target = app.buttons[targetID]
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "保存しました")).firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(app.navigationBars["作業予定"].exists)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Dropped task " + mode
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let event = app.buttons["week-event-week-first"]
        let destination = app.buttons["week-event-week-second"]
        XCTAssertTrue(event.exists && destination.exists)
        let saved = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "保存しました")).firstMatch
        let previous = saved.label
        event.press(forDuration: 1.2, thenDragTo: destination)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            saved.exists && saved.label != previous
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        XCTAssertFalse(app.navigationBars["予定を移動"].exists)
        XCTAssertFalse(app.navigationBars["予定"].exists)
    }

    @MainActor
    func testBoardShowsCardsInHorizontalColumns() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_BOARD_FIXTURE"] = "1"
        app.launch()
        let board = app.buttons.matching(identifier: "ボード").firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 10))
        board.tap()
        let columns = app.scrollViews["native-board-columns"]
        XCTAssertTrue(columns.waitForExistence(timeout: 5))
        let first = app.descendants(matching: .any).matching(identifier: "board-task-1").firstMatch
        let second = app.descendants(matching: .any).matching(identifier: "board-task-2").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(second.exists)
        XCTAssertLessThan(first.frame.maxX, second.frame.minX)
        XCTAssertEqual(first.frame.minY, second.frame.minY, accuracy: 2)
        XCTAssertGreaterThan(first.frame.height, 30)
        columns.swipeLeft()
        let last = app.descendants(matching: .any).matching(identifier: "board-task-4").firstMatch
        XCTAssertTrue(last.isHittable)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Horizontal board with task cards"
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testMainHomeAndNotificationsOpenWithoutWebView() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_NATIVE_HOME_FIXTURE"] = "1"
        app.launch()

        XCTAssertTrue(app.navigationBars["今の行動"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["native-home-task-42"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.webViews.count, 0)
        app.buttons["native-home-complete-42"].tap()
        let confirmation = app.buttons["native-home-confirm-completion"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["タスクを完了しますか？"].exists)
        app.buttons["キャンセル"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        let notices = app.buttons["native-home-inbox"]
        XCTAssertTrue(notices.exists)
        notices.tap()
        XCTAssertTrue(app.navigationBars["通知"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ネイティブの確認通知"].exists)
        XCTAssertEqual(app.webViews.count, 0)
    }

    @MainActor
    func testCalendarScrollsFromAnEmptyTimeSlot() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] = "1"
        app.launch()

        let calendarButton = app.buttons.matching(identifier: "カレンダー").firstMatch
        XCTAssertTrue(calendarButton.waitForExistence(timeout: 10))
        calendarButton.tap()
        let hour = app.staticTexts["calendar-hour-9"]
        XCTAssertTrue(hour.waitForExistence(timeout: 10))

        let timeline = app.scrollViews["calendar-day-scroll"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let event = app.buttons["calendar-event-layout-wide"]
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        let emptyHour = app.staticTexts["calendar-hour-11"]
        XCTAssertTrue(emptyHour.exists)
        let rowHeight = (emptyHour.frame.minY - hour.frame.minY) / 2
        let startPoint = CGPoint(x: event.frame.midX, y: emptyHour.frame.minY + rowHeight * 0.375)
        let visibleTimeline = timeline.frame.intersection(app.frame)
        XCTAssertTrue(visibleTimeline.contains(startPoint), "Empty slot is outside \(visibleTimeline): \(startPoint)")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: startPoint.x - app.frame.minX, dy: startPoint.y - app.frame.minY))
        let editor = app.navigationBars["予定を追加"]
        start.press(forDuration: 0.85)
        XCTAssertTrue(editor.waitForExistence(timeout: 8),
                      "Missing slot editor at \(startPoint), row \(rowHeight), bars \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)), alerts \(app.alerts.count), selected \(String(describing: app.buttons["予定を追加"].value))")
        let range = app.staticTexts["calendar-duration-range"]
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        XCTAssertEqual(range.label, "11:15〜11:45")
        let ninety = app.buttons["calendar-duration-90"]
        if !ninety.isHittable { app.swipeUp() }
        ninety.tap()
        XCTAssertEqual(range.label, "11:15〜12:45")
        editor.buttons["キャンセル"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        let next = origin.withOffset(CGVector(dx: startPoint.x - app.frame.minX,
                                              dy: startPoint.y - app.frame.minY + rowHeight * 0.25))
        next.press(forDuration: 0.85)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        XCTAssertEqual(range.label, "11:30〜12:00")
        editor.buttons["キャンセル"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), "The editor should close before the next swipe")
        // A tall iPad can open with midnight already visible at the bottom of the viewport.
        // Move toward earlier hours first so both directions have content to scroll into.
        let initialY = hour.frame.midY
        timeline.swipeDown(velocity: .slow)
        let earlierHoursY = hour.frame.midY
        XCTAssertGreaterThan(earlierHoursY, initialY + 25)
        timeline.swipeUp(velocity: .slow)
        XCTAssertFalse(editor.exists)
        XCTAssertLessThan(hour.frame.midY, earlierHoursY - 25)
    }

    @MainActor
    func testCalendarCardScrollPinchAndTap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] = "1"
        app.launch()

        let calendar = app.buttons.matching(identifier: "カレンダー").firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        calendar.tap()
        let week = app.segmentedControls.containing(.button, identifier: "週").firstMatch.buttons["週"]
        let detail = app.navigationBars["予定"]

        for (eventID, scrollID) in [("calendar-event-layout-wide", "calendar-day-scroll"),
                                    ("week-event-week-first", "calendar-week-scroll")] {
            if scrollID == "calendar-week-scroll" { week.tap() }
            let timeline = app.scrollViews[scrollID]
            let event = app.buttons[eventID]
            XCTAssertTrue(timeline.waitForExistence(timeout: 5))
            XCTAssertTrue(event.waitForExistence(timeout: 10))
            XCTAssertTrue(event.isHittable)
            let initialHeight = event.frame.height
            event.pinch(withScale: 1.55, velocity: 1)
            let zoomed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                event.frame.height > initialHeight + 12
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 5), .completed,
                           "Pinching the event should zoom the timeline")

            let frame = event.frame
            let start = CGPoint(x: frame.midX, y: frame.midY)
            let end = CGPoint(x: start.x, y: start.y + 100)
            let visible = timeline.frame.intersection(app.frame)
            XCTAssertTrue(visible.contains(start) && visible.contains(end))
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let startPoint = origin.withOffset(CGVector(dx: start.x - app.frame.minX, dy: start.y - app.frame.minY))
            let endPoint = origin.withOffset(CGVector(dx: end.x - app.frame.minX, dy: end.y - app.frame.minY))
            startPoint.press(forDuration: 0.01, thenDragTo: endPoint)
            let scrolled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                event.frame.minY > frame.minY + 20
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [scrolled], timeout: 5), .completed,
                           "A swipe from the event should scroll to earlier hours")
            XCTAssertFalse(detail.exists)
            XCTAssertFalse(app.navigationBars["予定を移動"].exists)

            // Tap the rendered card itself to exercise the same path as a finger.
            XCTAssertTrue(event.isHittable)
            event.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(detail.waitForExistence(timeout: 5), "A movable event should still open with a tap")
            XCTAssertTrue(app.buttons["calendar-event-name-edit"].exists)
            detail.buttons["閉じる"].tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor
    func testCalendarTaskLeftSwipeOffersCompletion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] = "1"
        app.launch()

        let calendar = app.buttons.matching(identifier: "カレンダー").firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        calendar.tap()
        let row = app.buttons["calendar-unscheduled-424242"]
        if !row.waitForExistence(timeout: 4) {
            app.buttons["day-calendar-tasks"].tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        XCTAssertTrue(app.buttons["完了"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.exists)
    }

    @MainActor
    func testCalendarUsesTheScreenWidthAndShowsEventTitles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] = "1"
        app.launch()

        let calendar = app.buttons.matching(identifier: "カレンダー").firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        calendar.tap()

        // Measure against the calendar pane when the iPad sidebar is open.
        let sidebarWidth: CGFloat = UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 760 ? 217 : 0
        let taskColumnWidth: CGFloat = app.staticTexts["calendar-drag-instructions"].exists ? 201 : 0
        let calendarLeft = app.frame.minX + sidebarWidth + taskColumnWidth
        let calendarWidth = app.frame.width - sidebarWidth - taskColumnWidth

        let event = app.buttons["calendar-event-layout-wide"]
        XCTAssertTrue(event.waitForExistence(timeout: 10))
        XCTAssertTrue(event.isHittable)
        XCTAssertLessThan(event.frame.minX, calendarLeft + calendarWidth * 0.25)
        XCTAssertGreaterThan(event.frame.width, calendarWidth * 0.65)
        XCTAssertTrue(event.label.contains("表示幅を確認する"))

        let hour = app.staticTexts["calendar-hour-9"]
        XCTAssertTrue(hour.exists)
        XCTAssertLessThan(hour.frame.maxX, calendarLeft + calendarWidth * 0.25)

        let left = app.buttons["calendar-event-layout-left"]
        let right = app.buttons["calendar-event-layout-right"]
        XCTAssertTrue(left.exists)
        XCTAssertTrue(right.exists)
        XCTAssertGreaterThan(left.frame.width, calendarWidth * 0.28)
        XCTAssertGreaterThan(right.frame.width, calendarWidth * 0.28)
        XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 1)
        XCTAssertLessThanOrEqual(right.frame.maxX, app.frame.maxX)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Calendar width and titles"
        attachment.lifetime = .keepAlways
        add(attachment)

        event.tap()
        XCTAssertTrue(app.navigationBars["予定"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["表示幅を確認する"].exists)
        app.buttons["閉じる"].tap()

        let week = app.segmentedControls.containing(.button, identifier: "週").firstMatch.buttons["週"]
        XCTAssertTrue(week.exists)
        week.tap()
        let first = app.buttons["week-event-week-first"]
        let second = app.buttons["week-event-week-second"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(second.isHittable)
        XCTAssertLessThanOrEqual(first.frame.maxX, second.frame.minX)
        XCTAssertEqual(first.frame.minY, second.frame.minY, accuracy: 2)
        XCTAssertTrue(app.buttons["week-all-day-week-all-day"].exists)
        let range = app.staticTexts["calendar-week-range"]
        XCTAssertTrue(range.exists)
        let initialRange = range.label
        app.buttons["次の週"].tap()
        XCTAssertNotEqual(range.label, initialRange)
        app.buttons["前の週"].tap()
        XCTAssertEqual(range.label, initialRange)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()
        XCTAssertTrue(app.navigationBars["予定"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["別の日の予定"].exists)
        XCTAssertEqual(app.webViews.count, 0)
    }

    @MainActor
    func testTaskOpensBesideTheListAndCanBeEditedFromItsField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["LIFECORE_TASK_DETAIL_FIXTURE"] = "1"
        app.launch()
        let picker = app.segmentedControls.containing(.button, identifier: "一覧").firstMatch
        let tasks = picker.buttons["一覧"]
        XCTAssertTrue(tasks.waitForExistence(timeout: 10))
        tasks.tap()
        let row = app.descendants(matching: .any).matching(
            identifier: "task-device-list-00000000-0000-0000-0000-000000000001"
        ).firstMatch
        if !row.waitForExistence(timeout: 3) || !row.isHittable {
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.isHittable)
        row.tap()

        let field = app.buttons["task-device-field-title"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(row.exists)
            XCTAssertLessThan(row.frame.midX, field.frame.midX)
        }
        field.tap()
        let name = app.textFields["タスク名"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("更新")
        app.buttons["保存"].tap()
        let updated = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "task-device-field-title", "更新"
        )).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwitchServicesFromTheDockAndSectionsFromTheTop() {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launch()

        let picker = app.segmentedControls.containing(.button, identifier: "カレンダー").firstMatch
        let calendar = picker.buttons["カレンダー"]
        let tasks = picker.buttons["一覧"]
        let board = picker.buttons["ボード"]
        XCTAssertTrue(app.buttons["Business"].waitForExistence(timeout: 10))
        for name in ["Business", "Study", "Health"] {
            let button = app.buttons[name]
            XCTAssertGreaterThan(button.frame.midY, app.frame.minY + app.frame.height * 3 / 4)
            button.tap()
            XCTAssertTrue(app.buttons[name].isSelected)
            XCTAssertFalse(calendar.exists)
        }
        app.buttons["LIFECORE"].tap()
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        XCTAssertTrue(tasks.exists)
        XCTAssertLessThan(calendar.frame.midY, app.frame.minY + app.frame.height / 4)
        XCTAssertLessThan(tasks.frame.midY, app.frame.minY + app.frame.height / 4)

        calendar.tap()
        XCTAssertTrue(calendar.isSelected)
        let calendarAction = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "day-calendar-tasks", "やること"
        )).firstMatch
        XCTAssertTrue(calendarAction.waitForExistence(timeout: 10))
        XCTAssertTrue(calendarAction.isHittable)
        let taskColumn = app.staticTexts["calendar-drag-instructions"]
        let hasColumn = taskColumn.exists
        calendarAction.tap()
        if hasColumn {
            XCTAssertFalse(taskColumn.exists)
            calendarAction.tap()
            XCTAssertTrue(taskColumn.exists)
        } else {
            XCTAssertTrue(app.navigationBars["やること"].waitForExistence(timeout: 5))
            app.buttons["閉じる"].tap()
        }
        XCTAssertTrue(tasks.isHittable)

        board.tap()
        XCTAssertTrue(board.isSelected)
        XCTAssertTrue(app.navigationBars["ボード"].waitForExistence(timeout: 5))
        let columns = app.scrollViews["native-board-columns"]
        XCTAssertTrue(columns.waitForExistence(timeout: 5))
        let firstColumn = columns.staticTexts["未着手"]
        let secondColumn = columns.staticTexts["作業中"]
        XCTAssertTrue(firstColumn.exists)
        XCTAssertTrue(secondColumn.exists)
        XCTAssertLessThan(firstColumn.frame.minX, secondColumn.frame.minX)
        XCTAssertEqual(firstColumn.frame.minY, secondColumn.frame.minY, accuracy: 2)
        columns.swipeLeft()
        app.buttons["native-board-web"].tap()
        let back = app.buttons["main-web-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["LIFECORE"].isHittable)
        back.tap()
        XCTAssertTrue(app.navigationBars["ボード"].waitForExistence(timeout: 5))
        XCTAssertTrue(tasks.isHittable)

        tasks.tap()
        XCTAssertTrue(app.navigationBars["タスク"].waitForExistence(timeout: 5))
        XCTAssertTrue(calendar.isHittable)

        let states = app.segmentedControls.containing(.button, identifier: "未完了").firstMatch
        XCTAssertTrue(states.buttons["未完了"].waitForExistence(timeout: 5))
        XCTAssertTrue(states.buttons["未完了"].isSelected)
        states.buttons["完了"].tap()
        XCTAssertTrue(states.buttons["完了"].isSelected)
        states.buttons["未完了"].tap()
        XCTAssertTrue(states.buttons["未完了"].isSelected)

        calendar.tap()
        XCTAssertTrue(calendarAction.waitForExistence(timeout: 5))
    }
}
