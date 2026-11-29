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

    func testLocalCommandsCannotStartWhileMusicKitOwnsTransport() {
        let controller = NativePlaybackController.shared
        controller.setSourceSuspended(true)
        defer { controller.setSourceSuspended(false) }
        XCTAssertEqual(controller.play()["status"] as? String, "ignored")
        XCTAssertEqual(controller.next()["status"] as? String, "ignored")
        XCTAssertEqual(controller.previous()["status"] as? String, "ignored")
    }

    @MainActor func testDeniedAuthorizationStopsBeforeSubscriptionLookup() async {
        let provider = AppleMusicProvider(requestAuthorization: { .denied })
        await provider.connect()
        XCTAssertFalse(provider.linked)
        XCTAssertFalse(provider.authorized)
        XCTAssertFalse(provider.capabilities.fullPlayback)
        XCTAssertFalse(provider.message.isEmpty)
    }

    @MainActor func testAppleRightsAndDisconnect() {
        let apple = AppleMusicProvider.shared
        apple.disconnect()
        XCTAssertFalse(apple.capabilities.fullPlayback)
        XCTAssertFalse(apple.capabilities.customDSP)
        let engine = LyricsEngine()
        engine.load(Recording(id: "apple/test", title: "Test"))
        if !FusionRights.appleLyrics { XCTAssertTrue(engine.choices.isEmpty); XCTAssertNil(engine.document) }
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
