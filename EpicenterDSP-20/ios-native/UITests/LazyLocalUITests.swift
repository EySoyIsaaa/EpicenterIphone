import XCTest

/// Build 26 (Global First): launching the app and visiting the six tabs must not create
/// the Local engine (AVAudioEngine, DSP, session observers, Now Playing, remote commands).
/// Only a transport intent (Play) may create it. Uses the DEBUG lifecycle probe in RootView.
final class LazyLocalUITests: XCTestCase {
    func testSixTabsNeverCreateTheLocalEngine() {
        let app = XCUIApplication()
        app.launchArguments = ["-appLanguage", "es", "-epicenter.tour.20.seen", "YES",
                               "-hasOnboarded", "YES", "-epicenter-lifecycle-probe"]
        app.launch()
        let probe = app.staticTexts["debug.localEngine"]
        XCTAssertTrue(probe.waitForExistence(timeout: 25))
        for name in ["inicio", "musica", "epicenter", "eq", "efectos", "live", "inicio"] {
            let tab = app.buttons["tab." + name]
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"),
                                                  object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, "tab.\(name) not hittable")
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            XCTAssertEqual(probe.label, "local=false", "visiting tab.\(name) created the Local engine")
        }
        // Give the 200 ms playback poll a few cycles: polling must not create Local either.
        let stillLazy = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'local=false'"), object: probe)
        XCTAssertEqual(XCTWaiter.wait(for: [stillLazy], timeout: 2), .completed)
    }
}
