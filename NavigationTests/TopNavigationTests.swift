import XCTest

final class TopNavigationTests: XCTestCase {
    @MainActor
    func testSwitchSectionsFromTheTop() {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launch()

        let picker = app.segmentedControls.firstMatch
        let calendar = picker.buttons["カレンダー"]
        let tasks = picker.buttons["タスク"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        XCTAssertTrue(tasks.exists)
        XCTAssertLessThan(calendar.frame.midY, app.frame.minY + app.frame.height / 4)
        XCTAssertLessThan(tasks.frame.midY, app.frame.minY + app.frame.height / 4)

        calendar.tap()
        XCTAssertTrue(app.navigationBars["今日の予定"].waitForExistence(timeout: 5))
        XCTAssertTrue(tasks.isHittable)

        tasks.tap()
        XCTAssertTrue(app.navigationBars["タスク"].waitForExistence(timeout: 5))
        XCTAssertTrue(calendar.isHittable)

        calendar.tap()
        XCTAssertTrue(app.navigationBars["今日の予定"].waitForExistence(timeout: 5))
    }
}
