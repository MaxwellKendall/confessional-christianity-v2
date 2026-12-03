// TKL-1214: a child's Edit is reached from where the child is shown, not only
// from Settings. Today: a long press on a child's row offers Edit (a tap still
// starts the session). Catechism: the name on the child's card opens Edit.
// Both open the one EditChildView ("Edit <name>").
// Screenshots when TEST_RUNNER_EDIT_SHOTS=<dir> is set, named with
// TEST_RUNNER_EDIT_THEME (light|dark; set the simulator's appearance to match
// with `xcrun simctl ui <dev> appearance dark` and run test-without-building again).
import XCTest

final class ChildEditGatewayUITests: XCTestCase {
    private let seed = ["-SkipNotificationOffer", "YES", "-SeedChildren", "Samuel:9:WSC,Thomas:12:CfYC"]

    override func setUp() { continueAfterFailure = false }

    @MainActor func testTodayRowLongPressOffersEdit() throws {
        do { // one launch, one appearance
            let app = XCUIApplication()
            app.launchArguments = seed + ["-StartTab", "today"]
            app.launch()

            // Samuel is the hero; Thomas is the row under "Also today".
            let row = app.buttons.containing(.staticText, identifier: "Thomas").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            row.press(forDuration: 1.2)
            let edit = app.buttons["Edit Thomas"].firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 5))
            shot(app, "today-menu-\(theme)")
            edit.tap()
            XCTAssertTrue(app.staticTexts["Edit Thomas"].waitForExistence(timeout: 5))
            shot(app, "today-edit-\(theme)")
            app.terminate()
        }
    }

    @MainActor func testTodayRowTapStillStartsSession() throws {
        let app = XCUIApplication()
        app.launchArguments = seed + ["-StartTab", "today"]
        app.launch()
        let row = app.buttons.containing(.staticText, identifier: "Thomas").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertFalse(app.staticTexts["Edit Thomas"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Today"].isHittable)
    }

    @MainActor func testCatechismCardNameOpensEdit() throws {
        do { // one launch, one appearance
            let app = XCUIApplication()
            app.launchArguments = seed + ["-StartTab", "catechism"]
            app.launch()
            let edit = app.buttons["Edit Samuel"].firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 20))
            shot(app, "catechism-card-\(theme)")
            edit.tap()
            XCTAssertTrue(app.staticTexts["Edit Samuel"].waitForExistence(timeout: 5))
            shot(app, "catechism-edit-\(theme)")
            app.terminate()
        }
    }

    /// Removing the child on the visible card leaves the tab on the next
    /// child's card, then on the empty state once the last one is removed.
    /// (It leaves no children, so the next test seeds afresh.)
    @MainActor func testCatechismRemoveLeavesASensibleCard() throws {
        let app = XCUIApplication()
        app.launchArguments = seed + ["-StartTab", "catechism"]
        app.launch()
        // Whichever child's card is in view (an earlier test may have changed the order).
        let edits = app.buttons.matching(identifier: "catechism.editChild")
        XCTAssertTrue(edits.firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        let shown = try XCTUnwrap(edits.allElementsBoundByIndex.first(where: \.isHittable)).label
        let first = shown.replacingOccurrences(of: "Edit ", with: "")
        let other = first == "Samuel" ? "Thomas" : "Samuel"
        remove(first, from: app)
        let next = app.buttons["Edit \(other)"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(next.isHittable)
        XCTAssertFalse(app.buttons["Edit \(first)"].exists)
        remove(other, from: app)
        XCTAssertTrue(app.staticTexts["Who are you catechizing?"].waitForExistence(timeout: 5))
    }

    @MainActor private func remove(_ name: String, from app: XCUIApplication) {
        app.buttons["Edit \(name)"].firstMatch.tap()
        let remove = app.buttons["editChild.remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let confirm = app.alerts.buttons["Remove \(name)"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        sleep(1)
    }

    private var theme: String { ProcessInfo.processInfo.environment["EDIT_THEME"] ?? "light" }

    private func shot(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        let png = app.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["EDIT_SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
