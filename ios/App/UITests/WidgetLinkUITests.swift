import XCTest

/// TKL-1158: each widget's link, opened the way a widget tap opens it (the system opens
/// the URL, as `xcrun simctl openurl` does), lands on its place. Not part of Verify.
/// The store must already hold the sample week and children; pass their ids:
///   TEST_RUNNER_WIDGET_NOTE=<note uuid> TEST_RUNNER_WIDGET_CHILD=<child uuid>
///   TEST_RUNNER_WIDGET_REVIEW_NOTE=<a note waiting on review, optional>
///   TEST_RUNNER_WIDGET_SHOTS=/tmp/dir   (screenshots, one per link)
final class WidgetLinkUITests: XCTestCase {
    @MainActor
    func testEachWidgetLinkOpensItsPlace() throws {
        let env = ProcessInfo.processInfo.environment
        let note = try XCTUnwrap(env["WIDGET_NOTE"])
        let child = try XCTUnwrap(env["WIDGET_CHILD"])
        let review = env["WIDGET_REVIEW_NOTE"] ?? note
        let shots = env["WIDGET_SHOTS"].map { URL(fileURLWithPath: $0) }
        let links: [(String, String)] = [
            ("lordsday-card", "confessionalchristianity://widget/lords-day/card?note=\(note)&card=3"),
            ("lordsday-review", "confessionalchristianity://widget/lords-day/review?note=\(review)"),
            ("lordsday-capture", "confessionalchristianity://widget/lords-day/capture"),
            ("catechism-child", "confessionalchristianity://widget/catechism/child?id=\(child)"),
            ("catechism-addchild", "confessionalchristianity://widget/catechism/add-child"),
        ]
        let app = XCUIApplication(bundleIdentifier: "com.confessionalchristianity.app")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Cold launches only: `system.open` doesn't reach an app already in front. Warm links
        // (a sheet or cover up) are checked with `xcrun simctl openurl` (TKL-1158 handoff).
        for prefix in ["cold"] {
            for (name, link) in links {
                app.terminate()
                XCUIDevice.shared.system.open(URL(string: link)!)
                let open = springboard.buttons["Open"]
                if open.waitForExistence(timeout: 5) { open.tap() }
                XCTAssertTrue(open.waitForNonExistence(timeout: 5), "\(name): the system's Open prompt stayed up")
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), name)
                sleep(4)
                if let shots {
                    try XCUIScreen.main.screenshot().pngRepresentation
                        .write(to: shots.appendingPathComponent("\(prefix)-\(name).png"))
                }
            }
        }
    }
}
