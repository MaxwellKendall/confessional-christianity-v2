// TKL-1236: pulling the Settings sheet down closes it (it used to spin a refresh
// indicator and stay open). Screenshots go to TEST_RUNNER_SETTINGS_SHOTS=<dir> when set.
import XCTest

final class SettingsSheetDismissUITests: XCTestCase {
    @MainActor func testPullingSettingsDownClosesIt() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-SkipNotificationOffer", "YES",
            "-SeedChildren", "Samuel:9,Thomas:4",
            "-OpenSheet", "settings",
        ]
        app.launch()

        let about = app.buttons["About & Credits"]
        XCTAssertTrue(about.waitForExistence(timeout: 30), "Settings did not open")
        shot(app, "settings-open")

        // Pull from the middle of the sheet's content, not its grabber.
        let start = app.staticTexts["Children"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: 600))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.3)
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "a refresh indicator appeared")

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: about)
        waitForExpectations(timeout: 5)
        shot(app, "settings-dismissed")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SETTINGS_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
