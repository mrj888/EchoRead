import XCTest
final class EchoReadUITests: XCTestCase {
    func testOpenTechnicalProbe() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        let button = app.buttons["openProbe"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, name: "Bookshelf")
        button.tap()
        XCTAssertTrue(app.staticTexts["probeTitle"].waitForExistence(timeout: 5))
        capture(app, name: "Technical probe")
    }
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
