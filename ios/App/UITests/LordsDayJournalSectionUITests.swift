// TKL-1164: the landing page's "Your journal" section, on the real tab with the seeded week.
// Search opens the journal with its field focused, the Scripture tile opens the Scripture lens,
// a kept Sunday on the grid opens the reel, and the header has the camera only.
import XCTest

final class LordsDayJournalSectionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES", "-StartTab", "lordsDay", "-SkipNotificationOffer", "YES", "-EsvOffline", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["lordsDay.stackHeader"].waitForExistence(timeout: 20), "no sermon stack")
        return app
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable { app.scrollViews["lordsDay.landing"].firstMatch.swipeUp() }
        XCTAssertTrue(element.isHittable, "\(element) not on screen")
    }

    @MainActor func testTheShelfAndTheHeadersJournalIconAreGone() {
        let app = launch()
        XCTAssertTrue(app.buttons["lordsDay.capture"].exists)
        XCTAssertFalse(app.buttons["lordsDay.journal"].exists)
        XCTAssertFalse(app.buttons["lordsDay.shelfJournal"].exists)
        XCTAssertTrue(app.staticTexts["lordsDay.journalSection"].exists || app.staticTexts["YOUR JOURNAL"].exists)
    }

    @MainActor func testSearchOpensTheJournalWithSearchFocused() {
        let app = launch()
        let search = app.buttons["lordsDay.journalSearch"]
        reveal(search, in: app)
        search.tap()
        let field = app.textFields["journal.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "search isn't focused")
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true)
    }

    @MainActor func testScriptureOpensTheScriptureLens() {
        let app = launch()
        let tile = app.buttons["lordsDay.journalScripture"]
        reveal(tile, in: app)
        XCTAssertTrue(tile.label.contains("preached"), tile.label)
        tile.tap()
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journal.book.'"))
        XCTAssertTrue(books.firstMatch.waitForExistence(timeout: 5), "no canon")
        XCTAssertTrue(books.allElementsBoundByIndex.contains { $0.isHittable }, "the Scripture lens isn't showing")
    }

    @MainActor func testAKeptSundayOnTheGridOpensTheReel() {
        let app = launch()
        let open = app.buttons["lordsDay.openJournal"]
        reveal(open, in: app)
        let kept = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'lordsDay.journalSunday.'")).firstMatch
        XCTAssertTrue(kept.exists, "no kept Sunday on the grid")
        kept.tap()
        XCTAssertTrue(app.staticTexts["lordsDay.reel.title"].waitForExistence(timeout: 5), "the reel didn't open")
    }

    @MainActor func testOpenTheJournalOpensIt() {
        let app = launch()
        let open = app.buttons["lordsDay.openJournal"]
        reveal(open, in: app)
        open.tap()
        XCTAssertTrue(app.textFields["journal.search"].waitForExistence(timeout: 5), "the journal didn't open")
    }
}
