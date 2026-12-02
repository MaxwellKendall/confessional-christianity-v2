import XCTest

/// TKL-1186: the Lord's Day widget's position rail moves it on a card without opening the app,
/// and a tap anywhere else still opens the reel. Adds the small "This Lord's Day" widget to the
/// Home Screen through SpringBoard, taps the rail twice (a screenshot after each), then taps the
/// card. Not part of Verify; seed the store first (`-FreshLordsDayStore YES -SeedSermonWeek YES`).
/// Known (2026-12-02): this cannot pass on the simulators this Mac has (iOS 18.4, 26.5). Two
/// separate things stop it, found in that order:
///   1. The simulator signs the extension ad-hoc, so linkd logs "Failed to generate bundleIdentity
///      / Unable to get teamId" and the extension logs "Failed to fetch metadata for
///      NextLordsDayCardIntent" on every render. Re-signing the .appex and .app with the Apple
///      Development identity (team 7GZKY29XJH) and rebooting the simulator clears that entirely.
///   2. Team-signed, the errors are gone but a rail tap still performs nothing: SpringBoard routes
///      the touch into the widget ("Not allowing tap gesture to begin because ... the custom view
///      controller's user interaction is enabled"), yet the extension is never launched and no
///      offset reaches the App Group. Apple report App Intents not running on iOS Simulator 26.5.
/// Everything else here was checked by hand on 26.5: the rail draws as before and a tap outside it
/// still opens the reel at the card shown. The tap itself has to be proved on a device.
/// TEST_RUNNER_WIDGET_SHOTS=/tmp/dir.
final class WidgetNextCardUITests: XCTestCase {
    @MainActor
    func testTheRailAdvancesTheCardWithoutOpeningTheApp() throws {
        let shots = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WIDGET_SHOTS"] ?? NSTemporaryDirectory())
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = XCUIApplication(bundleIdentifier: "com.confessionalchristianity.app")
        app.terminate()
        XCUIDevice.shared.press(.home)
        sleep(1)
        removeOurWidgets(sb)

        // Add the first gallery page: the small Lord's Day widget.
        sb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 1.5)
        XCTAssertTrue(sb.buttons["Edit"].waitForExistence(timeout: 5))
        sb.buttons["Edit"].tap()
        sb.buttons["Add Widget"].firstMatch.tap()
        let search = sb.searchFields["Search Widgets"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Confessional")
        let entry = sb.cells.containing(.staticText, identifier: "Confessional Christianity").firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        sleep(2)
        sb.buttons[" Add Widget"].tap()
        sleep(2)
        if sb.buttons["Done"].exists { sb.buttons["Done"].tap() }
        sleep(4)

        let widget = sb.icons.matching(NSPredicate(format: "label == 'Confessional Christianity' AND value BEGINSWITH 'Widget'")).firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 5))
        let frame = widget.frame
        try shot("0-before", to: shots)

        // The rail's row: 13.5 pt above the widget's bottom edge (11 pt padding + half the 5 pt rail),
        // at its leading end. The icon's frame also holds the label under the widget, so measure from
        // the top: a small widget is square.
        let rail = sb.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX + 22, dy: frame.minY + frame.width - 13.5))
        var face = widget.screenshot().pngRepresentation
        for tap in 1...2 {
            rail.tap()
            sleep(3)
            XCTAssertNotEqual(app.state, .runningForeground, "a rail tap must not open the app")
            let next = widget.screenshot().pngRepresentation
            XCTAssertNotEqual(next, face, "rail tap \(tap) did not move the widget to another card")
            face = next
            try shot("\(tap)-after-tap-\(tap)", to: shots)
        }

        // Outside the rail the tap still falls through to widgetURL: the app opens on the reel.
        sb.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.width * 0.4)).tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "a tap on the card opens the app")
        sleep(2)
        try shot("3-card-tap-opens-reel", to: shots)

        app.terminate()
        XCUIDevice.shared.press(.home)
        sleep(1)
        removeOurWidgets(sb)
    }

    @MainActor
    private func shot(_ name: String, to dir: URL) throws {
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("nextcard-\(name).png"))
    }

    @MainActor
    private func removeOurWidgets(_ sb: XCUIApplication) {
        if sb.buttons["Done"].exists { sb.buttons["Done"].tap(); sleep(1) }
        for _ in 0..<6 {
            let ours = sb.icons.matching(NSPredicate(format: "label == 'Confessional Christianity' AND value BEGINSWITH 'Widget'")).firstMatch
            guard ours.exists, ours.isHittable else { return }
            ours.press(forDuration: 1.2)
            let remove = sb.buttons["Remove Widget"]
            guard remove.waitForExistence(timeout: 3) else { return }
            remove.tap()
            let confirm = sb.alerts.buttons["Remove"]
            if confirm.waitForExistence(timeout: 3) { confirm.tap() }
            sleep(1)
        }
    }
}
