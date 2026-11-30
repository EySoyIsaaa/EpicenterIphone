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
