import AVFoundation
import XCTest
@testable import EpicenterDSP

final class AutoEQIntegrationTests: XCTestCase {
    func testDecodedAndFileWindowsProduceIdenticalAutoEQ() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512_345))
        buffer.frameLength = buffer.frameCapacity
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<Int(buffer.frameLength) {
            let time = Double(frame) / format.sampleRate
            channels[0][frame] = Float(0.3 * sin(2 * .pi * (55 + 6 * time) * time))
            channels[1][frame] = Float(0.1 * sin(2 * .pi * 300 * time))
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let windows = try XCTUnwrap(EpicenterAutoEQAnalyzer.sampleWindows(from: buffer))
        XCTAssertLessThan(windows.frameLength, buffer.frameLength)
        let fromPCM = try XCTUnwrap(EpicenterAutoEQAnalyzer.analyze(sampledWindows: windows))
        let fromFile = try XCTUnwrap(EpicenterAutoEQAnalyzer.analyze(fileURL: url))
        XCTAssertEqual(fromPCM.gains, fromFile.gains)
        XCTAssertEqual(fromPCM.bassRelativeDb, fromFile.bassRelativeDb)
        XCTAssertEqual(fromPCM.deepBassRatio, fromFile.deepBassRatio)
        XCTAssertEqual(fromPCM.bassCentroidHz, fromFile.bassCentroidHz)
    }

    /// Deterministic variant (build 26): same decision path, but the analysis and the cache
    /// are injected, so the result does not depend on analysis time, the shared AutoEQ
    /// cache or the facade singleton. The real end-to-end test below is kept.
    func testAutoEQDecisionIsDeterministicWithInjectedAnalysis() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let synthetic = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480_000))
        synthetic.frameLength = synthetic.frameCapacity
        for frame in 0..<Int(synthetic.frameLength) {
            let time = Double(frame) / 48000
            let value = Float(0.3 * sin(2 * .pi * 60 * time) + 0.05 * sin(2 * .pi * 2000 * time))
            synthetic.floatChannelData![0][frame] = value
            synthetic.floatChannelData![1][frame] = value
        }
        let fixed = try XCTUnwrap(EpicenterAutoEQAnalyzer.analyze(
            sampledWindows: try XCTUnwrap(EpicenterAutoEQAnalyzer.sampleWindows(from: synthetic))))
        XCTAssertTrue(fixed.isValid)

        let repository = NativeTrackRepository()
        let id = "auto-eq-deterministic-" + UUID().uuidString
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(id + ".caf")
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let short = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000))
            short.frameLength = short.frameCapacity
            try file.write(from: short)
        }
        _ = try repository.save(Self.track(id: id, url: url, sampleRate: 48000, durationMs: 2000))

        let controller = NativePlaybackController(repository: repository)
        let lock = NSLock()
        var analyses = 0, saves = 0
        controller.autoAnalysis = .init(
            analyzeWindows: { _ in lock.lock(); analyses += 1; lock.unlock(); return fixed },
            analyzeFile: { _ in lock.lock(); analyses += 1; lock.unlock(); return fixed },
            cached: { _ in nil },
            save: { _, _ in lock.lock(); saves += 1; lock.unlock() }
        )
        let applied = expectation(description: "autoEqApplied")
        applied.assertForOverFulfill = false
        controller.setEventEmitter { event, _ in if event == "autoEqApplied" { applied.fulfill() } }
        defer {
            _ = controller.stop()
            _ = controller.setQueue(trackIds: [], startIndex: 0)
            _ = try? repository.deleteTrack(id: id)
            try? FileManager.default.removeItem(at: url)
        }

        var manual = [Double](repeating: 0, count: 31)
        manual[12] = 1.5
        _ = controller.setEqBands(manual)
        _ = controller.setEqEnabled(true)
        let started = controller.setQueueAndPlay(trackIds: [id], startIndex: 0)
        XCTAssertNotEqual(started["status"] as? String, "error", "\(started)")
        _ = controller.setAutoEqEnabled(true)
        wait(for: [applied], timeout: 5)

        let bands = try XCTUnwrap((controller.getPlaybackState()["eq"] as? [String: Any])?["bands"] as? [Double])
        XCTAssertEqual(bands.count, 31)
        for (band, gain) in zip(bands, fixed.gains) { XCTAssertEqual(band, Double(gain), accuracy: 1e-4) }
        lock.lock()
        XCTAssertEqual(analyses, 1)
        XCTAssertEqual(saves, 1)
        lock.unlock()

        _ = controller.setAutoEqEnabled(false)
        let restored = try XCTUnwrap((controller.getPlaybackState()["eq"] as? [String: Any])?["bands"] as? [Double])
        XCTAssertEqual(restored, manual, "turning AutoEQ off restores the manual curve")
    }

    private static func track(id: String, url: URL, sampleRate: Int, durationMs: Int) -> NativeTrack {
        NativeTrack(
            id: id, stableId: id, title: "Auto EQ deterministic", artist: "Test", album: nil,
            durationMs: Int64(durationMs), fileName: url.lastPathComponent, fileExtension: "caf", codec: "pcm",
            qualityClass: "lossless", sourceUri: url.path, originalUrl: url.path, playbackUrl: url.path,
            optimizedUrl: nil, optimizedForPlayback: false, optimizationStatus: "ready", optimizationError: nil,
            originalBitDepth: 32, originalSampleRate: sampleRate, originalBitrate: nil, originalFormat: "caf",
            bookmarkData: nil, localFilePath: url.path, sourceType: "manual-ios", addedAt: Date(), updatedAt: Date(),
            sizeBytes: 1_000_000, sampleRate: sampleRate, bitDepth: 32, bitrate: nil, channelCount: 2,
            albumArtUri: nil, isAvailable: true, playCount: 0, lastPlayedAt: nil
        )
    }

    @MainActor
    func testEnablingAutoEQChangesAlreadyPlayingTrackAndRestoresManualCurve() async throws {
        let audio = AudioService.shared
        let repository = NativeTrackRepository()
        let id = "auto-eq-test-" + UUID().uuidString
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(id + ".caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100 * 20)!
            buffer.frameLength = buffer.frameCapacity
            for frame in 0..<Int(buffer.frameLength) {
                let time = Double(frame) / 44100
                let value = Float(0.03 * sin(2 * .pi * 80 * time) + 0.01 * sin(2 * .pi * 1200 * time))
                for channel in 0..<2 { buffer.floatChannelData![channel][frame] = value }
            }
            try file.write(from: buffer)
        }
        let track = NativeTrack(
            id: id, stableId: id, title: "Auto EQ regression", artist: "Test", album: nil,
            durationMs: 20000, fileName: url.lastPathComponent, fileExtension: "caf", codec: "pcm",
            qualityClass: "lossless", sourceUri: url.path, originalUrl: url.path, playbackUrl: url.path,
            optimizedUrl: nil, optimizedForPlayback: false, optimizationStatus: "ready", optimizationError: nil,
            originalBitDepth: 32, originalSampleRate: 44100, originalBitrate: nil, originalFormat: "caf",
            bookmarkData: nil, localFilePath: url.path, sourceType: "manual-ios", addedAt: Date(), updatedAt: Date(),
            sizeBytes: 7000000, sampleRate: 44100, bitDepth: 32, bitrate: nil, channelCount: 2,
            albumArtUri: nil, isAvailable: true, playCount: 0, lastPlayedAt: nil
        )
        _ = try repository.save(track)
        defer {
            _ = NativePlaybackController.shared.setQueue(trackIds: [], startIndex: 0)
            _ = NativePlaybackController.shared.stop()
            _ = try? repository.deleteTrack(id: id)
            try? FileManager.default.removeItem(at: url)
        }
        audio.setAutoEqEnabled(false)
        audio.resetEq()
        audio.setEqBand(12, 1.5)
        let manual = audio.eqBands
        audio.setEqEnabled(true)
        audio.play([track], startAt: 0)
        // Enable only AFTER this same track has been loaded and started.
        audio.setAutoEqEnabled(true)
        let applied = expectation(for: NSPredicate { _, _ in
            audio.autoEqStatus == "applied" && audio.eqBands != manual
        }, evaluatedWith: nil)
        await fulfillment(of: [applied], timeout: 15)
        print("[AutoEQ test] UI status=\(audio.autoEqStatus) bands=\(audio.eqBands)")
        XCTAssertTrue(audio.autoEqEnabled)
        XCTAssertEqual(NativePlaybackController.shared.getPlaybackState()["currentTrackId"] as? String, id)
        audio.setAutoEqEnabled(false)
        XCTAssertEqual(audio.eqBands, manual)
        XCTAssertEqual(audio.autoEqStatus, "off")
    }
}
