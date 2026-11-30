import XCTest

final class OnboardingUITests: XCTestCase {
    func testVersion20TutorialAppearsOnce() {
        let app = XCUIApplication()
        app.launchArguments = ["-epicenter.tour.20.seen", "NO"]
        app.launch()
        let button = app.buttons["epicenter.tour.primary"]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        for _ in 0..<3 {
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        let epicenterTab = app.buttons["tab.epicenter"]
        let entered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: epicenterTab)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 8), .completed)
        XCTAssertFalse(button.exists)
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(epicenterTab.waitForExistence(timeout: 15))
        XCTAssertFalse(button.exists)
        #if targetEnvironment(simulator)
        app.buttons["tab.live"].tap()
        let unavailable = app.descendants(matching: .any)
            .matching(identifier: "epicenter.live.unavailable").firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["tab.live"].isSelected)
        #endif
    }
}
