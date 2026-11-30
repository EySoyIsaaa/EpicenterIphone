import XCTest

final class ColdLaunchRoutingTests: XCTestCase {
    func testColdLaunchConstructsOnlyRequestedServices() {
        for (variant, expected) in [("isolated", "none"), ("prototype", "none"), ("multiRoute", "none"), ("localEngine", "engine=1"),
                                    ("localObservers", "engine=1 observers=1")] {
            let app = XCUIApplication()
            app.launchArguments = ["-epicenter.debug.routingVariant", variant]
            app.launch()
            let objects = app.staticTexts["routing.localObjects"]
            XCTAssertTrue(objects.waitForExistence(timeout: 20), variant)
            XCTAssertEqual(objects.label, expected, variant)
            XCTAssertFalse(app.buttons["tab.inicio"].exists, variant)
            app.terminate()
        }
    }
}
