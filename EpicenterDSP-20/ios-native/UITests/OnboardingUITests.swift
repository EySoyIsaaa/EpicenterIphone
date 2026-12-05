import XCTest

final class OnboardingUITests: XCTestCase {
    /// Existence is not enough after a relaunch: the splash overlay keeps the tab bar
    /// non-hittable for a moment, so a tap could land on the splash and be lost.
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval = 15,
                              file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"),
                                              object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed,
                       "\(element) never became hittable", file: file, line: line)
    }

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
        waitHittable(epicenterTab)
        XCTAssertFalse(button.exists)
        #if targetEnvironment(simulator)
        let liveTab = app.buttons["tab.live"]
        waitHittable(liveTab)
        liveTab.tap()
        let unavailable = app.descendants(matching: .any)
            .matching(identifier: "epicenter.live.unavailable").firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["tab.live"].isSelected)
        #endif
    }
}
