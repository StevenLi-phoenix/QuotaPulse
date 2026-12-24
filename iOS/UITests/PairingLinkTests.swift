import XCTest

/// A `quotapulse://pair` link can come from any app or web page, so opening one must ask before it changes the hub.
/// Run: xcodebuild test -scheme QuotaPulse-iOS -destination 'id=<udid>' -only-testing:QuotaPulseUITests/PairingLinkTests
@MainActor final class PairingLinkTests: XCTestCase {
    let app = XCUIApplication()
    /// Nothing listens there: the test is about whether the app pairs, not about the connection.
    let hub = "http://127.0.0.1:9"

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        openSettings()
        let forget = app.buttons["Forget this hub"]
        if forget.waitForExistence(timeout: 2) { forget.tap() } else { app.buttons["Done"].tap() }
    }

    private func openSettings() {
        let gear = app.buttons["gearshape"].exists ? app.buttons["gearshape"] : app.navigationBars.buttons.firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
    }

    private func openLink() { app.open(URL(string: "quotapulse://pair?url=\(hub)&token=test&name=Mac")!) }

    func testDecliningTheLinkLeavesTheHubAlone() {
        openLink()
        let alert = app.alerts["Connect to this hub?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the link paired without asking")
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", hub)).firstMatch.exists, "the alert names the address")
        alert.buttons["Cancel"].tap()
        openSettings()
        XCTAssertFalse(app.buttons["Forget this hub"].waitForExistence(timeout: 2))
    }

    func testAcceptingTheLinkPairs() {
        openLink()
        app.alerts["Connect to this hub?"].buttons["Connect"].tap()
        openSettings()
        XCTAssertTrue(app.buttons["Forget this hub"].waitForExistence(timeout: 5))
    }

    /// The address on screen when Connect is tapped is the one that gets paired, even if another link arrives meanwhile.
    func testASecondLinkCannotSwapTheAddressBehindTheAlert() {
        let other = "http://127.0.0.2:9"
        openLink()
        let alert = app.alerts["Connect to this hub?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        // `app.open` relaunches the app; the system opens the link in the running one.
        XCUIDevice.shared.system.open(URL(string: "quotapulse://pair?url=\(other)&token=test&name=Mac")!)
        sleep(3)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let shown = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(shown.contains(hub) != shown.contains(other), shown)
        alert.buttons["Connect"].tap()
        openSettings()
        let paired = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", shown.contains(hub) ? hub : other, shown.contains(hub) ? hub : other)).firstMatch
        XCTAssertTrue(paired.waitForExistence(timeout: 5), "paired with an address the alert did not show")
    }

    func testTheLinkAsksWhileSettingsIsOpen() {
        openSettings()
        openLink()
        XCTAssertTrue(app.alerts["Connect to this hub?"].waitForExistence(timeout: 5))
    }
}
