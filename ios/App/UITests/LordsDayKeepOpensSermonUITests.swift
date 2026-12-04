// TKL-1237: finishing a review opens the sermon just kept, on its cover, whatever its
// service date; before, Done returned to a landing page that looked unchanged.
// The real capture, review and keep run on the tab; `-LordsDayReplayDrafts YES` stands in
// for the cards endpoint (it replays the Smyrna draft, titled "To the Church at Smyrna").
// `-SeedSermonWeek YES` keeps last Sunday's sample sermon (Romans 8:28-30) first.
// Screenshots go to `TEST_RUNNER_KEEP_SHOTS=<dir>`.
import XCTest

final class LordsDayKeepOpensSermonUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["KEEP_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    /// This week's keep: the same Sunday as the sermon already there.
    @MainActor func testKeepingThisWeeksSermonOpensIt() throws {
        try keepTypedNotes(sundaysBack: 0, prefix: "this-week")
    }

    /// Catching up: the kept sermon is two Sundays before the one already kept, so it is
    /// neither this week's stack nor the top of the reel.
    @MainActor func testKeepingAnEarlierSundayOpensIt() throws {
        try keepTypedNotes(sundaysBack: 2, prefix: "earlier")
    }

    @MainActor private func keepTypedNotes(sundaysBack: Int, prefix: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-StartTab", "lordsDay", "-SkipNotificationOffer", "YES", "-EsvOffline", "YES",
                               "-LordsDayReplayDrafts", "YES", "-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES",
                               "-CaptureSundaysBack", "\(sundaysBack)"]
        app.launch()

        let capture = app.buttons["lordsDay.capture"].firstMatch
        let type = app.buttons["lordsDay.type"].firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 20) || type.waitForExistence(timeout: 5), "no capture on the Lord's Day tab")
        (capture.exists ? capture : type).tap()

        let notes = app.textViews["Sermon notes"]
        if !notes.waitForExistence(timeout: 4) {
            let captureType = app.buttons["capture.type"]
            XCTAssertTrue(captureType.waitForExistence(timeout: 10), "the capture did not open")
            captureType.tap()
        }
        XCTAssertTrue(notes.waitForExistence(timeout: 10), "the typing sheet did not open")
        notes.tap()
        notes.typeText("Revelation 2:8-11. Do not fear: Christ walks among his lampstands.")
        app.buttons["Done"].firstMatch.tap()

        let done = app.buttons["capture.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done on the capture")
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 10)
        done.tap()

        let review = app.buttons["lordsDay.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 30), "the replayed draft is not waiting for review")
        review.tap()

        let finish = app.buttons["review.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 20), "the review did not open")
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: finish)], timeout: 30)
        shot("\(prefix)-1-before-done.png")
        finish.tap()

        // Done opens the reel on the kept sermon's cover, not the unchanged landing page.
        let title = app.staticTexts["lordsDay.reel.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "Done did not open the kept sermon")
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "To the Church at Smyrna"), evaluatedWith: title)], timeout: 10)
        // On the cover the top bar ends "1 OF N" (page one is the cover).
        let subtitle = app.staticTexts["lordsDay.reel.subtitle"]
        XCTAssertTrue(subtitle.label.contains(" · 1 OF "), "the reel is not on the cover: \(subtitle.label)")
        sleep(1)
        shot("\(prefix)-2-after-done.png")
    }
}
