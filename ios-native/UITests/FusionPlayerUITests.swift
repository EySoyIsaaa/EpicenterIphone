import XCTest

final class FusionPlayerUITests: XCTestCase {
    func testLyricsPreserveLocalDSPTransport() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES", "-fusion-audio-regression"]
        app.launch()
        let toggle = app.buttons["fusion.lyrics.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 25))
        func observed() throws -> ([Substring], Int) {
            let value = try XCTUnwrap(toggle.value as? String)
            let parts = value.split(separator: "|")
            guard parts.count == 4 else { XCTFail("El transporte local debe estar inicializado"); throw NSError(domain: "FusionTransport", code: 1) }
            return (parts, try XCTUnwrap(parts.last.flatMap { Int($0) }))
        }
        let initial = try observed()
        toggle.tap()
        XCTAssertTrue(app.staticTexts["Segunda línea"].waitForExistence(timeout: 8))
        toggle.tap()
        let final = try observed()
        XCTAssertEqual(Array(initial.0.prefix(3)), Array(final.0.prefix(3)))
        XCTAssertEqual(final.0[1], "true")
        XCTAssertEqual(final.0[2], "true")
        XCTAssertGreaterThan(final.1, initial.1)
        XCTAssertEqual(app.tabBars.buttons.count, 5)
    }
}
