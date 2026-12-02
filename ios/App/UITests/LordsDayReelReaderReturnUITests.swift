// TKL-1161: going back from the Bible reader leaves the reel on the card you read from. The reader is
// pushed on the reel's own NavigationStack, so coming back re-ran the reel's first-appearance scroll and
// jumped to the page the reel opened at. Seeded data only; sends no events.
import XCTest

final class LordsDayReelReaderReturnUITests: XCTestCase {
    @MainActor func testBackFromTheReaderStaysOnTheVerseCard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-FreshLordsDayStore", "YES", "-SeedSermonWeek", "YES", "-StartTab", "lordsDay",
                               "-LordsDayOpenReel", "0", "-SkipNotificationOffer", "YES", "-EsvOffline", "YES"]
        app.launch()

        let subtitle = app.staticTexts["lordsDay.reel.subtitle"]
        XCTAssertTrue(subtitle.waitForExistence(timeout: 30), "the reel didn't open")
        let opened = subtitle.label

        // Swipe down the sermon until a verse card's Read is on screen.
        // The pager's identifier overrides its controls' own (see LordsDayDeleteSermonUITests), so match the label too.
        let reads = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "lordsDay.read", "Read"))
        var read: XCUIElement?
        for _ in 0..<12 {
            read = reads.allElementsBoundByIndex.first { $0.isHittable }
            if read != nil { break }
            app.swipeUp()
            sleep(1)
        }
        let verseRead = try XCTUnwrap(read, "no verse card with Read in the sample sermon")
        let onVerse = subtitle.label
        XCTAssertNotEqual(onVerse, opened, "the verse card must not be the page the reel opened at")

        verseRead.tap()
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), "the reader didn't open")
        back.tap()

        XCTAssertTrue(subtitle.waitForExistence(timeout: 10), "the reel didn't come back")
        sleep(1)
        XCTAssertEqual(subtitle.label, onVerse, "the reel moved after coming back from the reader")
    }
}
