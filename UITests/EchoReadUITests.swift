import XCTest
final class EchoReadUITests: XCTestCase {
    func testOpenTechnicalProbe() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-EchoReadShowProbe"]
        app.launch()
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
        app.buttons["sampleEPUB"].tap()
        let paragraph = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "建筑是人类感知世界的媒介", "建筑是人类感知世界的媒介")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 20), app.debugDescription)
        capture(app, name: "Rendered EPUB")
        app.buttons["samplePDF"].tap()
        let status = app.staticTexts["documentStatus"]
        let extracted = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "PDF：1 页", "PDF：1 页")
        expectation(for: extracted, evaluatedWith: status)
        waitForExpectations(timeout: 10)
        let text = app.textViews["speechText"]
        XCTAssertTrue((text.value as? String)?.contains("Architecture and light.") == true)
        capture(app, name: "PDF and extracted text")
    }
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
