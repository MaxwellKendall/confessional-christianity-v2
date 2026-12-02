import XCTest

/// TKL-1158: adds each of the app's widgets (every gallery page: the Lord's Day and
/// Catechism widgets in small, medium and large) to the Home Screen through SpringBoard
/// and screenshots it there. Not part of Verify; the store must already be seeded
/// (`-FreshLordsDayStore YES -SeedSermonWeek YES -SeedChildren ...`, TKL-1182: without the first,
/// a note an earlier run left skips the seed). TEST_RUNNER_WIDGET_SHOTS=/tmp/dir.
final class WidgetHomeScreenUITests: XCTestCase {
    @MainActor
    func testEachWidgetOnTheHomeScreen() throws {
        let shots = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WIDGET_SHOTS"] ?? NSTemporaryDirectory())
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let env = ProcessInfo.processInfo.environment
        var page = Int(env["WIDGET_START_PAGE"] ?? "0") ?? 0
        let lastPage = Int(env["WIDGET_END_PAGE"] ?? "8") ?? 8
        XCUIDevice.shared.press(.home)
        sleep(1)
        removeOurWidgets(sb)
        while page <= lastPage {
            XCUIDevice.shared.press(.home)
            sleep(1)
            if !sb.buttons["Edit"].exists {
                sb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 1.5)
            }
            XCTAssertTrue(sb.buttons["Edit"].waitForExistence(timeout: 5))
            sb.buttons["Edit"].tap()
            sb.buttons["Add Widget"].firstMatch.tap()
            let search = sb.searchFields["Search Widgets"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Confessional")
            let app = sb.cells.containing(.staticText, identifier: "Confessional Christianity").firstMatch
            XCTAssertTrue(app.waitForExistence(timeout: 10))
            app.tap()
            sleep(2)
            for _ in 0..<page { sb.swipeLeft(); sleep(1) }
            let widget = sb.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confessional Christianity, ' AND value BEGINSWITH 'Widget'"))
                .allElementsBoundByIndex.first { $0.isHittable }
            guard let widget else { break }
            let name = "\(widget.label) \(widget.value as? String ?? "")"
            if page > 0, name == lastName { break }
            lastName = name
            sb.buttons[" Add Widget"].tap()
            sleep(2)
            if sb.buttons["Done"].exists { sb.buttons["Done"].tap() }
            sleep(4)
            let file = name.replacingOccurrences(of: "Confessional Christianity, ", with: "")
                .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: " ", with: "-")
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: shots.appendingPathComponent("\(page)-\(file).png"))
            removeOurWidgets(sb)
            page += 1
        }
    }

    /// Each screenshot shows one widget: the app's widgets on the Home Screen go first.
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

    private var lastName = ""
}
