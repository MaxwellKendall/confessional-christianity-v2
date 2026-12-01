// TKL-1096: the Lord's Day landing stack swipes sideways between sermons in place,
// while a vertical drag still scrolls the page. Fixture data only; sends no events.
import XCTest

final class LordsDayStackSwipeUITests: XCTestCase {
    private let shots = URL(fileURLWithPath: "/tmp/factory/TKL-1096/uitest", isDirectory: true)

    override func setUp() {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("\(name).png"))
    }

    @MainActor func testSwipingTheStackMovesBetweenSermonsAndVerticalDragStillScrolls() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SkipNotificationOffer", "YES", "-StartTab", "lordsDay", "-LordsDayLandingFixture", "week"]
        app.launch()

        let header = app.staticTexts["lordsDay.stackHeader"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        let thisWeek = NSPredicate(format: "label == %@", "THIS WEEK'S SERMON")
        func headerIs(_ predicate: NSPredicate, _ message: String) {
            let met = XCTNSPredicateExpectation(predicate: predicate, object: header)
            XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: 5), .completed, "\(message); header is \(header.label)")
        }
        headerIs(thisWeek, "opens on this week")
        let deck = app.descendants(matching: .any)["lordsDay.deck"]
        XCTAssertTrue(deck.exists)

        // Right at the newest sermon: it resists, nothing changes and nothing opens.
        deck.swipeRight()
        headerIs(thisWeek, "swiping past the newest sermon moved the stack")

        // Left: the previous sermon, in place.
        deck.swipeLeft()
        sleep(1)
        shot("swiped-left")
        headerIs(NSPredicate(format: "label == %@", Self.previousSundayCaps()), "swiping left didn't move to the previous sermon")
        XCTAssertTrue(app.descendants(matching: .any)["lordsDay.landing"].exists, "the swipe left the landing page")

        // And back.
        deck.swipeRight()
        headerIs(thisWeek, "swiping right didn't come back to this week")
        shot("swiped-back")

        // A vertical drag on the stack scrolls the page instead of moving the stack.
        let before = deck.frame.minY
        deck.swipeUp()
        XCTAssertLessThan(deck.frame.minY, before - 40, "vertical drag on the stack did not scroll the page")
        headerIs(thisWeek, "a vertical drag moved the stack to another sermon")
        shot("scrolled")
    }

    /// The `week` fixture dates its sermons from today (TKL-1162): this week's is last Sunday, the
    /// previous one a week before, and "today" is that Sunday plus four days. Its header is the
    /// sermon's `dateCaps`: "NOV 22", with ", 2025" only when the year differs from the fixture's today.
    static func previousSundayCaps(now: Date = Date(), calendar: Calendar = .current) -> String {
        let start = calendar.startOfDay(for: now)
        let thisSunday = calendar.date(byAdding: .day, value: -(calendar.component(.weekday, from: start) - 1), to: start)!
        let previous = calendar.date(byAdding: .day, value: -7, to: thisSunday)!
        let today = calendar.date(byAdding: .day, value: 4, to: thisSunday)!
        let parts = calendar.dateComponents([.year, .month, .day], from: previous)
        let month = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"][parts.month! - 1]
        let sameYear = calendar.component(.year, from: today) == parts.year!
        return "\(month) \(parts.day!)" + (sameYear ? "" : ", \(parts.year!)")
    }
}
