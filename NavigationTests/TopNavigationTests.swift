import XCTest
import UIKit

final class TopNavigationTests: XCTestCase {
    @MainActor
    func testSwitchSectionsFromTheTop() {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launch()

        let services = app.segmentedControls.containing(.button, identifier: "Business").firstMatch
        let picker = app.segmentedControls.containing(.button, identifier: "カレンダー").firstMatch
        let calendar = picker.buttons["カレンダー"]
        let tasks = picker.buttons["一覧"]
        let board = picker.buttons["ボード"]
        XCTAssertTrue(services.buttons["Business"].waitForExistence(timeout: 10))
        for name in ["Business", "Study", "Helth"] {
            let button = services.buttons[name]
            XCTAssertLessThan(button.frame.midY, app.frame.minY + app.frame.height / 4)
            button.tap()
            XCTAssertTrue(services.buttons[name].isSelected)
            XCTAssertFalse(calendar.exists)
        }
        services.buttons["LIFECORE"].tap()
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        XCTAssertTrue(tasks.exists)
        XCTAssertLessThan(calendar.frame.midY, app.frame.minY + app.frame.height / 4)
        XCTAssertLessThan(tasks.frame.midY, app.frame.minY + app.frame.height / 4)

        calendar.tap()
        XCTAssertTrue(calendar.isSelected)
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let calendarAction = isPhone ? app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "day-calendar-tasks", "やること"
        )).firstMatch : app.buttons["今日の予定"]
        XCTAssertTrue(calendarAction.waitForExistence(timeout: 10))
        XCTAssertTrue(calendarAction.isHittable)
        calendarAction.tap()
        XCTAssertTrue(app.navigationBars[isPhone ? "やること" : "今日の予定"].waitForExistence(timeout: 5))
        app.buttons["閉じる"].tap()
        XCTAssertTrue(tasks.isHittable)

        board.tap()
        XCTAssertTrue(board.isSelected)
        if isPhone {
            XCTAssertTrue(app.navigationBars["ボード"].waitForExistence(timeout: 5))
            let waiting = app.descendants(matching: .any).matching(identifier: "返答待ち").firstMatch
            XCTAssertTrue(waiting.exists)
            waiting.tap()
        }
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
