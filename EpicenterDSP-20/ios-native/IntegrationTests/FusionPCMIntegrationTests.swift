import AVFoundation
import XCTest
@testable import EpicenterDSP

final class FusionPCMIntegrationTests: XCTestCase {
    @MainActor func testEngineRendersEpicenterAndBypass() async throws {
        let experiment = FusionPCMExperiment()
        experiment.configure(enabled: true, intensity: 80)
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        try experiment.startEngine(buffer: FusionPCMExperimentView.fixture())
        defer { experiment.stop() }
        let wet = try await wait(experiment) {
            Self.count($0, "processed") > 10 && Self.count($0, "differenceRMS") > 0.001
        }
        XCTAssertGreaterThan(Self.count(wet, "synth"), 0)
        experiment.configure(enabled: false, intensity: 80)
        let dry = try await wait(experiment) {
            Self.count($0, "buffers") > Self.count(wet, "buffers") + 10 && Self.count($0, "differenceRMS") == 0
        }
        XCTAssertGreaterThan(Self.count(dry, "inputRMS"), 0)
    }

    @MainActor func testClassicAVPlayerTapReceivesAndChangesPCM() async throws {
        let asset = AVURLAsset(url: try FusionPCMExperimentView.fixtureFile())
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let item = AVPlayerItem(asset: asset)
        let experiment = FusionPCMExperiment()
        experiment.configure(enabled: true, intensity: 80)
        try experiment.attach(item: item, track: XCTUnwrap(tracks.first))
        let player = AVPlayer(playerItem: item)
        player.play()
        defer { player.pause() }
        let data = try await wait(experiment) {
            Self.count($0, "processed") > 0 && Self.count($0, "differenceRMS") > 0.001
        }
        XCTAssertGreaterThan(Self.count(data, "inputRMS"), 0)
        XCTAssertEqual(Self.count(data, "error"), 0)
    }

    private static func count(_ data: [String: Any], _ key: String) -> Double {
        (data[key] as? NSNumber)?.doubleValue ?? 0
    }

    @MainActor private func wait(_ probe: FusionPCMExperiment, until predicate: ([String: Any]) -> Bool) async throws -> [String: Any] {
        var latest: [String: Any] = [:]
        for _ in 0..<80 {
            latest = probe.measurements()
            if predicate(latest) { return latest }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("El callback no produjo la medición esperada: \(latest)")
        return latest
    }
}
