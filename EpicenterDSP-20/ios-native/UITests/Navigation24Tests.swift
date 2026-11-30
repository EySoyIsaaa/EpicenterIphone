import XCTest

final class Navigation24Tests: XCTestCase {
    func testSixVisibleTabsInSpanish() {
        let app = XCUIApplication()
        app.launchArguments = ["-appLanguage", "es", "-epicenter.tour.20.seen", "YES",
                               "-hasOnboarded", "YES", "-fusion-audio-regression"]
        app.launch()
        for name in ["inicio", "musica", "epicenter", "eq", "efectos", "live"] {
            let tab = app.buttons["tab." + name]
            XCTAssertTrue(tab.waitForExistence(timeout: 25))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
            XCTAssertTrue(app.frame.contains(tab.frame))
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            if name == "inicio" {
                let lyrics = app.buttons["fusion.lyrics.toggle"]
                if !lyrics.isHittable || lyrics.frame.maxY > tab.frame.minY {
                    app.scrollViews.firstMatch.swipeUp()
                }
                XCTAssertTrue(lyrics.isHittable)
                XCTAssertLessThan(lyrics.frame.maxY, tab.frame.minY)
                lyrics.tap()
                let close = app.buttons["lyrics.close"]
                XCTAssertTrue(close.waitForExistence(timeout: 8))
                close.tap()
            }
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = name
            capture.lifetime = .keepAlways
            add(capture)
        }
    }
}
