import XCTest
@testable import EpicenterDSP

final class FusionLyricsIntegrationTests: XCTestCase {
    @MainActor func testManualLyricsOffsetAndStaleEdits() async throws {
        let engine = LyricsEngine()
        let r = Recording(id: UUID().uuidString, title: "Fixture", artist: "Test", duration: 5)
        let file = try LyricFiles.manual(r), key = LyricFiles.key(r)
        defer { try? FileManager.default.removeItem(at: file)
            for name in ["fusion.offset.", "fusion.choice."] { UserDefaults.standard.removeObject(forKey: name + key) }
        }
        engine.load(r)
        try engine.save("[00:01.00]Primera\n[00:03.00]Segunda", for: r.id)
        engine.setOffset(250)
        let done = expectation(for: NSPredicate { _, _ in engine.document?.lines.count == 2 }, evaluatedWith: nil)
        await fulfillment(of: [done], timeout: 4)
        XCTAssertEqual(engine.document?.active(750 + engine.offset), 0)
        let other = Recording(id: "other", title: "Second")
        engine.load(other)
        XCTAssertThrowsError(try engine.save("stale", for: r.id))
        XCTAssertNil(engine.document)
        engine.load(r)
        XCTAssertEqual(engine.offset, 250)
        XCTAssertTrue(try LyricFiles.read(file).contains("Segunda"))
    }

    func testLocalCommandsCannotStartWhileGlobalOwnsTransport() {
        let controller = NativePlaybackController.shared
        _ = controller.yieldForGlobal(stopIO: false, withdrawMedia: false, deactivate: false)
        defer { controller.resumeMediaServices() }
        XCTAssertTrue(controller.isTransportSuspended)
        XCTAssertEqual(controller.play()["status"] as? String, "ignored")
        XCTAssertEqual(controller.next()["status"] as? String, "ignored")
        XCTAssertEqual(controller.previous()["status"] as? String, "ignored")
    }

    func testUnsuccessfulNetworkResponseNeverBecomesLyrics() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnavailableLyricsResponse.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do { _ = try await LRCLibProvider.fetch(URLRequest(url: URL(string: "https://lrclib.net/api/search")!), session: session); XCTFail("Unexpected success") } catch { XCTAssertEqual((error as? URLError)?.code, .badServerResponse) }
    }
}

private final class UnavailableLyricsResponse: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
