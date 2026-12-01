// TKL-1115: saving a sermon's details in the reel keeps the reel on that sermon's cover.
// Two sermons share last Sunday (the sample week, then an older note); the reel opens on
// the older one, its title is edited, and the reel must still show its cover afterwards,
// not a card of the other sermon. Seeded data only; sends no events.
import XCTest

final class LordsDayReelEditDetailsUITests: XCTestCase {
    private let shots = URL(fileURLWithPath: "/tmp/factory/TKL-1115/uitest", isDirectory: true)

    override func setUp() {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("\(name).png"))
    }

    @MainActor func testSavingDetailsInTheReelStaysOnThatSermonsCover() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES", "-SeedSameDaySermon", "YES",
                               "-StartTab", "lordsDay", "-LordsDayOpenReel", "1", "-SkipNotificationOffer", "YES", "-EsvOffline", "YES"]
        app.launch()

        let title = app.staticTexts["lordsDay.reel.title"]
        let subtitle = app.staticTexts["lordsDay.reel.subtitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the reel didn't open")
        XCTAssertEqual(title.label, "The Morning Lesson")
        XCTAssertTrue(subtitle.label.hasSuffix("1 OF 2"), "not on the cover: \(subtitle.label)")
        shot("before")

        let edit = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "lordsDay.cover.editDetails", "Edit sermon details")).firstMatch
        if edit.waitForExistence(timeout: 5) { edit.tap() }
        else { app.staticTexts["Edit details"].firstMatch.tap() }
        let field = app.textFields["sermonDetails.title"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the details sheet didn't open")
        field.tap()
        let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count + 2)
        field.typeText(clear + "Retitled at the Door")
        app.buttons["sermonDetails.done"].tap()

        let retitled = NSPredicate(format: "label == %@", "Retitled at the Door")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: retitled, object: title)], timeout: 5),
                       .completed, "the reel moved off the edited sermon; title is \(title.label)")
        sleep(1)
        shot("after")
        XCTAssertEqual(title.label, "Retitled at the Door")
        XCTAssertTrue(subtitle.label.hasSuffix("1 OF 2"), "left the cover: \(subtitle.label)")
    }
}

final class LordsDayDeleteSermonUITests: XCTestCase {
    @MainActor private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LordsDayDeletionFixture", "YES", "-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES", "-SeedSameDaySermon", "YES",
                               "-StartTab", "lordsDay", "-SkipNotificationOffer", "YES", "-EsvOffline", "YES"] + arguments
        app.launch()
        return app
    }

    @MainActor func testReelCancelKeepsTheSermonAndConfirmMovesToTheNeighbor() {
        let app = launch(["-LordsDayOpenReel", "1"])
        let title = app.staticTexts["lordsDay.reel.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "The Morning Lesson")
        // The pager's accessibility identifier is inherited by its cover controls.
        let actions = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ AND identifier == %@", "Sermon actions", "lordsDay.reel.page.7"
        )).firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        let alert = app.alerts["Delete sermon?"]

        actions.tap()
        app.buttons["Delete sermon"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let message = alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "The Morning Lesson")).firstMatch
        XCTAssertTrue(message.exists)
        XCTAssertTrue(message.label.contains("1 card"))
        alert.buttons["Cancel"].tap()
        XCTAssertEqual(title.label, "The Morning Lesson")

        actions.tap()
        app.buttons["Delete sermon"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Delete sermon"].tap()
        let neighbor = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Romans 8:28–30"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [neighbor], timeout: 5), .completed)
        XCTAssertTrue(app.staticTexts["lordsDay.reel.subtitle"].label.contains("1 OF"))
    }

    @MainActor func testJournalCanDeleteFromTheSermonPage() {
        let app = launch(["-OpenJournal", "YES", "-JournalOpenSermon", "first"])
        let actions = app.buttons["journal.sermon.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 20))
        actions.tap()
        app.buttons["Delete sermon"].tap()
        let alert = app.alerts["Delete sermon?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Delete sermon"].tap()
        XCTAssertTrue(app.buttons["journal.back"].waitForExistence(timeout: 5))
        XCTAssertFalse(actions.exists)
    }
}
