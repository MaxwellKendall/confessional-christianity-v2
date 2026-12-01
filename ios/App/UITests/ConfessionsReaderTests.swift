import XCTest

final class ConfessionsReaderTests: XCTestCase {
    @MainActor
    func testCitationsInLightAppearance() {
        checkCitations(dark: false)
    }

    @MainActor
    func testCitationsInDarkAppearance() {
        checkCitations(dark: true)
    }

    @MainActor
    private func checkCitations(dark: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-VerseReaderFixture", "citations",
            "-VerseReaderFixtureAppearance", dark ? "dark" : "light",
            "-reader.dark", "NO",
            "-reader.showConfessionMarks", "YES"
        ]
        app.launch()

        let verse = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The Spirit himself bears witness'")).firstMatch
        app.swipeUp()
        XCTAssertTrue(verse.exists)
        let seal = app.buttons["Confessions, 4 citations"]
        XCTAssertTrue(seal.waitForExistence(timeout: 10))
        seal.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Romans 8:16 is a proof text for 4 clauses.'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["All"].exists)
        XCTAssertTrue(app.buttons["WCF"].exists)
        XCTAssertTrue(app.buttons["WLC"].exists)
        XCTAssertTrue(app.buttons["Heidelberg"].exists)
        capture("sheet", app: app)
        let first = app.buttons["reader-clause-WCoF-18-2"]
        XCTAssertTrue(first.isHittable)
        first.swipeLeft()
        let dots = app.descendants(matching: .any)["Clause 2 of 4"]
        XCTAssertTrue(dots.waitForExistence(timeout: 5))
        app.buttons["WLC"].tap()
        let card = app.buttons["reader-clause-WLC-80"]
        XCTAssertTrue(card.exists)
        card.tap()
        // The card opens the library's own entry page (TKL-1169), not a separate clause screen.
        XCTAssertTrue(app.staticTexts["library-entry-label"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["You came from Romans 8:16"].exists)
        let question = "Can true believers be infallibly assured that they are in the estate of grace, and that they shall persevere therein unto salvation?"
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "infallibly")).firstMatch.exists, question)
        capture("clause", app: app)
        app.buttons.matching(NSPredicate(format: "label ==[c] 'Library'")).firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        // Tap the dimmed reader above the sheet to dismiss it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)).tap()
        XCTAssertTrue(app.staticTexts["CITED IN THE CONFESSIONS"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(seal.waitForExistence(timeout: 5))
        XCTAssertTrue(verse.isHittable)
        capture("return", app: app)
    }

    @MainActor
    func testReadTheClauseOpensLibraryEntryWithCitingClauseActive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-VerseReaderFixture", "revelation",
            "-reader.dark", "NO",
            "-reader.showConfessionMarks", "YES",
            "-SkipNotificationOffer", "YES"
        ]
        app.launch()

        let verse = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'But I have a few things against you'")).firstMatch
        let seal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confessions,'")).firstMatch
        XCTAssertTrue(seal.waitForExistence(timeout: 10))
        seal.tap()
        let card = app.buttons["reader-clause-WCoF-20-4"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()

        // The library entry page, on WCoF 20.4, with footnote [b] (which cites
        // Rev 2:14-15) as the active clause and its verses in the panel.
        XCTAssertTrue(app.staticTexts["library-entry-label"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Of Christian Liberty, and Liberty of Conscience"].exists)
        let nowShowing = app.staticTexts["library-entry-now-showing"]
        XCTAssertTrue(nowShowing.exists)
        XCTAssertTrue(nowShowing.label.localizedCaseInsensitiveContains("And for their publishing"), nowShowing.label)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Revelation 2:14")).firstMatch.exists)
        capture("entry", app: app)

        // Back lands on the same card over the same verse.
        app.buttons.matching(NSPredicate(format: "label ==[c] 'Library'")).firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Clause 1 of 3"].exists)
        // Tap the dimmed reader above the sheet to dismiss it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)).tap()
        XCTAssertTrue(app.staticTexts["CITED IN THE CONFESSIONS"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(seal.waitForExistence(timeout: 5))
        XCTAssertTrue(verse.exists)
    }

    @MainActor
    func testBundledVerseCanOpenCitations() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-VerseReaderFixture", "bundled-citations",
            "-EsvOffline", "YES",
            "-reader.showConfessionMarks", "YES"
        ]
        app.launch()
        let seal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confessions,'")).firstMatch
        XCTAssertTrue(seal.waitForExistence(timeout: 10))
        seal.tap()
        XCTAssertTrue(app.staticTexts["CITED IN THE CONFESSIONS"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Proverbs 31:23 is a proof text for 1 clause.'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["All"].exists)
        app.buttons["reader-clause-WLC-127"].tap()
        XCTAssertTrue(app.staticTexts["library-entry-label"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["inferiors"].exists)
    }

    @MainActor
    func testUncitedVerseHasNoSeal() {
        let app = XCUIApplication()
        app.launchArguments = ["-VerseReaderFixture", "uncited"]
        app.launch()
        XCTAssertTrue(app.buttons["In context"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Confessions'")).firstMatch.exists)
    }

    @MainActor
    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
