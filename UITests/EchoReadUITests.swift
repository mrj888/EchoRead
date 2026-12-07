import XCTest
final class EchoReadUITests: XCTestCase {
    func testOpenTechnicalProbe() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        let detail = app.buttons["openProbe"]
        let sidebar = app.buttons["openProbeSidebar"]
        let deadline = Date().addingTimeInterval(10)
        var button: XCUIElement?
        while Date() < deadline {
            if detail.exists, detail.isHittable { button = detail; break }
            if sidebar.exists, sidebar.isHittable { button = sidebar; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        guard let button else { XCTFail(app.debugDescription); return }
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
