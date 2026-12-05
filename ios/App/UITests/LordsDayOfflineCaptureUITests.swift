// TKL-1085 pass 3: captured notes queue while offline and are read later.
// Offline, typed notes are captured and saved; drafting can't reach the model, so the
// review waits for a connection. The app is then killed and relaunched online: the
// saved note drafts by itself, with no tap, and its cards wait for review.
// `-LordsDayReplayDrafts YES` stands in for the cards endpoint only (it replays the
// Smyrna draft, and like the live generator refuses while offline); the capture,
// the saved review state, the kill and the retry are the app's own.
import XCTest

final class LordsDayOfflineCaptureUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["OFFLINE_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    @MainActor func testNotesCapturedOfflineAreReadByThemselvesAfterARelaunchOnline() throws {
        let base = ["-StartTab", "lordsDay", "-SkipNotificationOffer", "YES", "-LordsDayReplayDrafts", "YES"]
        let app = XCUIApplication()
        app.launchArguments = base + ["-FreshLordsDayStore", "YES", "-OfflineMode", "YES"]
        app.launch()

        let type = app.buttons["lordsDay.type"]
        XCTAssertTrue(type.waitForExistence(timeout: 20), "no Type instead on the empty Lord's Day tab")
        type.tap()

        // The landing's "Type them instead" opens the typing sheet directly, with no second tap (TKL-1241).
        let notes = app.textViews["Sermon notes"]
        if !notes.waitForExistence(timeout: 3) { shot(app, "0-no-typing-sheet.png") }
        XCTAssertTrue(notes.exists, "Type them instead did not open the typing sheet within 3 s")
        notes.tap()
        notes.typeText("Revelation 2:8-11. Do not fear: Christ walks among his lampstands.")
        app.buttons["Done"].firstMatch.tap()

        let done = app.buttons["capture.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done on the capture")
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 10)
        done.tap()

        // Offline: the note is kept and said to wait; nothing is drafted.
        XCTAssertTrue(app.otherElements["lordsDay.offline"].waitForExistence(timeout: 15)
            || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'read when you'")).firstMatch.waitForExistence(timeout: 5),
            "the landing page doesn't say it's offline")
        XCTAssertFalse(app.buttons["lordsDay.review"].exists, "cards were drafted while offline")
        // TKL-1242: waiting for the network is not a failure, so no red error card says so.
        XCTAssertTrue(app.descendants(matching: .any)["lordsDay.waitingForNetwork"].waitForExistence(timeout: 10),
                      "the landing doesn't show the notes as saved and waiting")
        let couldntRead = NSPredicate(format: "label CONTAINS[c] %@", "Couldn't read")
        XCTAssertEqual(app.descendants(matching: .any).matching(couldntRead).count, 0,
                       "an error card says the notes couldn't be read while they only wait for the network")
        XCTAssertFalse(app.buttons["lordsDay.retry"].exists, "Try again shows while the notes wait for the network")
        shot(app, "1-offline-after-capture.png")

        // Kill it, then come back online.
        app.terminate()
        app.launchArguments = base
        app.launch()

        let review = app.buttons["lordsDay.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 30), "the saved note was not read once back online")
        XCTAssertTrue(app.staticTexts["4 cards"].waitForExistence(timeout: 10), "the replayed draft's 4 cards are not waiting for review")
        shot(app, "2-online-read-later.png")
    }
}
