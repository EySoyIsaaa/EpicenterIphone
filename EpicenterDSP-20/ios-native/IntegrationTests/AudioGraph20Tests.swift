import AVFoundation
import XCTest
@testable import EpicenterDSP

final class AudioGraph20Tests: XCTestCase {
    func testPreampAndEffectsUseTheSharedOutputGraph() throws {
        let neutral = try render(preamp: 0, eq: false, reverb: false, hall: false)
        let gain = try render(preamp: 6, eq: false, reverb: false, hall: false)
        let equalized = try render(preamp: 0, eq: true, reverb: false, hall: false)
        let room = try render(preamp: 0, eq: true, reverb: true, hall: false)
        let hall = try render(preamp: 0, eq: true, reverb: false, hall: true)
        let combined = try render(preamp: 0, eq: true, reverb: true, hall: true)
        XCTAssertEqual(neutral.rms, 0.01 / sqrt(2), accuracy: 0.001)
        XCTAssertEqual(gain.rms / neutral.rms, pow(10, 6.0 / 20), accuracy: 0.06)
        XCTAssertGreaterThan(abs(equalized.rms - neutral.rms), 0.0001)
        for result in [room, hall, combined] {
            XCTAssertFalse(zip(equalized.samples, result.samples).allSatisfy { abs($0.0 - $0.1) < 0.00001 })
        }
    }

    func testPreampClampAndLegacyPresets() throws {
        let legacy = Data(#"{"name":"Legacy","gains":[0,1]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(EQPreset.self, from: legacy).effectivePreamp, 0)
        XCTAssertEqual(DSPConfiguration().preamp, 0)
        var config = DSPConfiguration()
        config.preamp = 6.12
        let persisted = try JSONEncoder().encode(config)
        XCTAssertEqual(try XCTUnwrap(DSPConfiguration.load(persisted)).preamp, 6.1, accuracy: 0.0001)
        config.preamp = 30
        XCTAssertEqual(config.preamp, 12)
        config.preamp = -.infinity
        XCTAssertEqual(config.preamp, 0)
    }

    private func render(preamp: Float, eq: Bool, reverb: Bool, hall: Bool) throws -> (samples: [Float], rms: Double) {
        let rate = 48000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
        source.frameLength = 48000
        let input = try XCTUnwrap(source.floatChannelData)
        for i in 0..<48000 {
            let value = Float(0.01 * sin(2 * .pi * 100 * Double(i) / rate))
            input[0][i] = value
            input[1][i] = value
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let effects = EpicenterEffectsGraph()
        engine.attach(player)
        effects.attach(to: engine)
        effects.connect(player, to: engine, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        let gains = EpicenterEqualizer.frequencies.map { $0 == 100 ? Float(8) : Float(0) }
        effects.applyPreamp(preamp, animated: false)
        effects.applyEQ(enabled: eq, gains: gains)
        effects.applyReverb(enabled: reverb, amount: 100)
        effects.applyHall(enabled: hall, amount: 100)
        player.scheduleBuffer(source, at: nil, options: [.loops])
        try engine.start()
        defer { engine.stop() }
        player.play()
        let block = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        var samples: [Float] = []
        for index in 0..<70 {
            XCTAssertEqual(try engine.renderOffline(1024, to: block), .success)
            if index > 45, let channels = block.floatChannelData {
                samples.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: Int(block.frameLength)))
            }
        }
        XCTAssertFalse(samples.isEmpty)
        XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 1 })
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
        return (samples, rms)
    }
}
