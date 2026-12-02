// TKL-1209: editing a kept verse card's reference in the reel updates both the
// citation and verse text shown on the card, and the journal sermon page reflects
// the edit when the reel closes.
import XCTest

final class LordsDayVerseCardEditUITests: XCTestCase {
    private let shots = URL(fileURLWithPath: "/tmp/factory/TKL-1209/uitest", isDirectory: true)

    override func setUp() {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("\(name).png"))
    }

    @MainActor func testEditingKeptVerseCardInReelUpdatesCitationAndVerseText() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES",
            "-StartTab", "lordsDay", "-LordsDayOpenReel", "0", "-LordsDayOpenReelPage", "1",
            "-SkipNotificationOffer", "YES", "-EsvOffline", "YES",
        ]
        app.launch()

        // Page 1 of SampleSermonWeek is Psalm 118:24 (bundled).
        let psalmRef = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Psalm 118:24")).firstMatch
        XCTAssertTrue(psalmRef.waitForExistence(timeout: 30), "expected initial Psalm 118:24 verse card")
        shot("reel-before-edit")

        let edit = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "lordsDay.card.edit", "Edit this card"
        )).firstMatch
        if edit.waitForExistence(timeout: 5) { edit.tap() }
        else { app.staticTexts["Edit"].firstMatch.tap() }

        let field = app.textFields["review.edit.verseRef"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the card editor sheet didn't open")
        field.tap()
        let existing = field.value as? String ?? ""
        let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 4)
        field.typeText(clear + "John 3:16")

        let save = app.buttons["reel.edit.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5) && save.isEnabled, "save button not enabled")
        save.tap()

        let johnRef = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "John 3:16")).firstMatch
        let johnWords = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "For God so loved the world")).firstMatch
        XCTAssertTrue(johnRef.waitForExistence(timeout: 5), "card didn't show updated citation John 3:16")
        XCTAssertTrue(johnWords.waitForExistence(timeout: 5), "card still showed old verse text instead of John 3:16")
        let oldPsalmWords = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "day that the LORD has made")).firstMatch
        XCTAssertFalse(oldPsalmWords.exists, "old Psalm 118:24 text must not remain on the card")
        sleep(1)
        shot("reel-after-edit")
    }

    @MainActor func testEditingKeptVerseCardUpdatesJournalSermonPageAfterClosingReel() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES",
            "-StartTab", "lordsDay", "-OpenJournal", "YES", "-JournalOpenSermon", "first",
            "-SkipNotificationOffer", "YES", "-EsvOffline", "YES",
        ]
        app.launch()

        // The journal sermon page opens with the first verse card (Psalm 118:24).
        let readCards = app.buttons["journal.sermon.readCards"]
        XCTAssertTrue(readCards.waitForExistence(timeout: 30), "journal sermon page didn't open")
        let psalmSummary = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Psalm 118:24")).firstMatch
        XCTAssertTrue(psalmSummary.waitForExistence(timeout: 5), "expected Psalm 118:24 on journal sermon page")
        readCards.tap()

        // Swipe from cover (page 0) to page 1 (Psalm 118:24).
        let reelTitle = app.staticTexts["lordsDay.reel.title"]
        XCTAssertTrue(reelTitle.waitForExistence(timeout: 10), "reel didn't open from journal")
        app.swipeUp()

        let edit = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "lordsDay.card.edit", "Edit this card"
        )).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "edit button not visible on verse card")
        edit.tap()

        let field = app.textFields["review.edit.verseRef"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let existing = field.value as? String ?? ""
        let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 4)
        field.typeText(clear + "Revelation 2:10")
        app.buttons["reel.edit.save"].tap()

        let revWords = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Do not fear what you are about to suffer")).firstMatch
        XCTAssertTrue(revWords.waitForExistence(timeout: 5), "reel didn't update verse text to Revelation 2:10")

        // Close the reel and confirm the journal sermon page refreshed to Revelation 2:10.
        app.buttons["lordsDay.reel.close"].tap()
        XCTAssertTrue(readCards.waitForExistence(timeout: 10), "didn't return to journal sermon page")
        let revSummary = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Revelation 2:10")).firstMatch
        let revSummaryWords = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Do not fear what you are about to suffer")).firstMatch
        XCTAssertTrue(revSummary.waitForExistence(timeout: 5), "journal sermon page still showed old citation")
        XCTAssertTrue(revSummaryWords.waitForExistence(timeout: 5), "journal sermon page didn't show updated verse text")
        shot("journal-after-edit")
    }

    /// Opt-in live sync check (TKL-1209): edits sermon 0, page 1 on the signed-in account to the
    /// requested reference (`TEST_RUNNER_SYNC_EDIT_VERSE`, e.g. "Romans 8:37") with network on so
    /// ESV text fetches live and the edit pushes to AppSync for a second simulator to pull.
    @MainActor func testLiveSignedInEditForTwoSimulatorSync() throws {
        guard let target = ProcessInfo.processInfo.environment["SYNC_EDIT_VERSE"], !target.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_SYNC_EDIT_VERSE to run the signed-in live sync check")
        }
        let expectedWords = ProcessInfo.processInfo.environment["SYNC_EDIT_WORDS"] ?? "more than conquerors"
        let app = XCUIApplication()
        app.launchArguments = [
            "-StartTab", "lordsDay", "-LordsDayOpenReel", "0", "-LordsDayOpenReelPage", "1",
            "-SkipNotificationOffer", "YES",
        ]
        app.launch()

        let edit = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "lordsDay.card.edit", "Edit this card"
        )).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 30), "edit button not visible on signed-in verse card")
        edit.tap()

        let field = app.textFields["review.edit.verseRef"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let existing = field.value as? String ?? ""
        let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 6)
        field.typeText(clear + target)
        let save = app.buttons["reel.edit.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5) && save.isEnabled)
        save.tap()

        let refLabel = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", target)).firstMatch
        let verseWords = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", expectedWords)).firstMatch
        XCTAssertTrue(refLabel.waitForExistence(timeout: 15), "card didn't show citation \(target)")
        XCTAssertTrue(verseWords.waitForExistence(timeout: 15), "card didn't fetch verse text containing \(expectedWords)")
        // Wait for SyncScheduler's 2s debounce + push to complete before terminating.
        sleep(6)
        try? FileManager.default.createDirectory(atPath: "/tmp/factory/TKL-1209/sync", withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/tmp/factory/TKL-1209/sync/sim1-after-edit.png")
        )
    }
}
