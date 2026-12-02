// TKL-1192: renames (and adds) a child through the real sheets, so a check of web ↔ app
// convergence ("edit the same child on both, newest wins") has an app-side
// edit made the way a person makes it. Runs only when asked:
//   TEST_RUNNER_RENAME_FROM=Ruth TEST_RUNNER_RENAME_TO="Ruth Anne" xcodebuild test … \
//     -only-testing:ConfessionalChristianityUITests/ChildRenameUITests
// The app must already be signed in for the rename to sync.
import XCTest

final class ChildRenameUITests: XCTestCase {
    @MainActor func testRenameAChildFromSettings() throws {
        let env = ProcessInfo.processInfo.environment
        guard let from = env["RENAME_FROM"], let to = env["RENAME_TO"] else {
            throw XCTSkip("Set TEST_RUNNER_RENAME_FROM and TEST_RUNNER_RENAME_TO to run.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-SkipNotificationOffer", "YES", "-OpenSheet", "settings", "-EditChild", from]
        app.launch()

        let field = app.textFields["First name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 3) { app.menuItems["Select All"].tap() }
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        field.typeText(to)
        app.buttons["Save"].firstMatch.tap()

        // The sheet closes and the new name is listed; leave time for the push.
        XCTAssertTrue(app.staticTexts[to].waitForExistence(timeout: 15))
        sleep(8)
    }

    /// Adds a child through the real Add a child sheet (TEST_RUNNER_ADD_NAME),
    /// for the "add a child in the app → it shows on the web" check.
    @MainActor func testAddAChildFromSettings() throws {
        guard let name = ProcessInfo.processInfo.environment["ADD_NAME"] else {
            throw XCTSkip("Set TEST_RUNNER_ADD_NAME to run.")
        }
        let app = XCUIApplication()
        app.launchArguments = [
            "-SkipNotificationOffer", "YES", "-OpenSheet", "addChild",
            "-AddChildName", name, "-AddChildCatechism", "CfYC", "-AddChildStart", "3",
        ]
        app.launch()

        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 15))
        sleep(8)
    }
}
