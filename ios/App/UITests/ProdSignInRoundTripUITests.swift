// TKL-1130: the prod sign-in round trip on a Release build, recorded with screenshots:
// signed in → force-quit → relaunched and still signed in → signed out and back to guest.
// It signs in for real against the configuration's pool, so it is opt-in and skipped unless
// these are set (the TEST_RUNNER_ prefix passes them to the runner):
//   TEST_RUNNER_PROD_SIGNIN_EMAIL      an address whose mail an agent can read
//                                      (e.g. a throwaway on cc-dev-mail.barbrabell.com)
//   TEST_RUNNER_PROD_SIGNIN_CODE_FILE  a host file the code is written to (infra/scripts/inbox-code.sh)
//   TEST_RUNNER_PROD_SIGNIN_SHOTS      a host directory for the PNGs
// Start from a fresh install (`xcrun simctl uninstall <dev> com.confessionalchristianity.app`)
// so the app opens on onboarding with no guest data to merge. Run with `-configuration Release`.
import XCTest

final class ProdSignInRoundTripUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testSignInSurvivesRelaunchThenSignsOutToGuest() throws {
        guard let email = env["PROD_SIGNIN_EMAIL"], let codeFile = env["PROD_SIGNIN_CODE_FILE"] else {
            throw XCTSkip("set TEST_RUNNER_PROD_SIGNIN_EMAIL and TEST_RUNNER_PROD_SIGNIN_CODE_FILE to run")
        }
        let shots = env["PROD_SIGNIN_SHOTS"]
        let app = XCUIApplication()
        app.launch()

        // Fresh install: onboarding → its sign-in link.
        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), "expected onboarding on a fresh install")
        skip.tap()
        let signInLink = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sign in'")).firstMatch
        XCTAssertTrue(signInLink.waitForExistence(timeout: 10), "onboarding Sign in link missing (guest mode?)")
        signInLink.tap()

        let emailField = app.textFields["Email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(email)
        let staleCode = try? String(contentsOfFile: codeFile, encoding: .utf8)
        app.buttons["Send code"].tap()

        let codeField = app.textFields["Code from the email"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 30), "code field did not appear (send failed?)")
        let code = try XCTUnwrap(waitForNewCode(in: codeFile, stale: staleCode, timeout: 150), "no code arrived")
        codeField.tap()
        codeField.typeText(code)
        app.buttons["Verify code"].tap()

        // Signed in: onboarding completes and Today opens; Settings shows the account.
        openSettings(app)
        let account = app.descendants(matching: .any)["settings.accountEmail"]
        XCTAssertTrue(account.waitForExistence(timeout: 30), "Settings shows no signed-in account")
        XCTAssertTrue(account.label.contains(email), "account row reads \(account.label)")
        save(app, "1-signed-in", to: shots)

        // Force-quit and relaunch: still signed in, from the Keychain.
        app.terminate()
        app.launch()
        openSettings(app)
        let restored = app.descendants(matching: .any)["settings.accountEmail"]
        XCTAssertTrue(restored.waitForExistence(timeout: 30), "signed out after relaunch")
        XCTAssertTrue(restored.label.contains(email), "account row reads \(restored.label)")
        save(app, "2-relaunched-signed-in", to: shots)

        // Sign out: back to guest.
        app.buttons["settings.signOut"].tap()
        let confirm = app.buttons["settings.signOutConfirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(app.buttons["settings.signIn"].waitForExistence(timeout: 30), "not a guest after sign-out")
        XCTAssertFalse(app.descendants(matching: .any)["settings.accountEmail"].exists)
        save(app, "3-signed-out-guest", to: shots)
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Today's Settings button missing")
        settings.tap()
    }

    private func waitForNewCode(in path: String, stale: String?, timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if code.count >= 6, code.allSatisfy(\.isNumber), text != stale { return code }
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return nil
    }

    @MainActor private func save(_ app: XCUIApplication, _ name: String, to dir: String?) {
        sleep(1)
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
