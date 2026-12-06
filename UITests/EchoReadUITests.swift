import XCTest
final class EchoReadUITests: XCTestCase {
    func testOpenTechnicalProbe() {
        let app = XCUIApplication(); app.launch()
        let button = app.buttons["openProbe"]
        XCTAssertTrue(button.waitForExistence(timeout: 10)); button.tap()
        XCTAssertTrue(app.staticTexts["probeTitle"].waitForExistence(timeout: 5))
    }
}
