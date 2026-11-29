#if DEBUG && targetEnvironment(simulator)
    import AVFoundation

    enum FusionSimulatorFixture {
        private static let identifier = "fusion-simulator-regression"
        private static var prepared = false
        static func prepareIfRequested() throws {
            guard !prepared, ProcessInfo.processInfo.arguments.contains("-fusion-audio-regression") else { return }
            prepared = true
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(identifier, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("fixture.caf")
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
            do {
                let output = try AVAudioFile(forWriting: url, settings: format.settings)
                let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
                block.frameLength = 44100
                for frame in 0 ..< 44100 {
                    let value = Float(0.005 * sin(2 * Double.pi * 80 * Double(frame) / 44100))
                    for channel in 0 ..< 2 { block.floatChannelData![channel][frame] = value }
                }
                for _ in 0 ..< 90 { try output.write(from: block) }
            }
            try "[00:00.00]Inicio\n[00:03.00]Segunda línea\n[00:45.00]Salto".write(to: url.deletingPathExtension().appendingPathExtension("lrc"), atomically: true, encoding: .utf8)
            let repo = NativeTrackRepository()
            let t = NativeTrack(id: identifier, stableId: identifier, title: "Fusion Test", artist: "Regression", album: nil, durationMs: 90000, fileName: "fixture.caf", fileExtension: "caf", codec: "pcm", qualityClass: nil, sourceUri: url.path, originalUrl: url.path, playbackUrl: url.path, optimizedUrl: nil, optimizedForPlayback: false, optimizationStatus: "ready", optimizationError: nil, originalBitDepth: 32, originalSampleRate: 44100, originalBitrate: nil, originalFormat: "caf", bookmarkData: nil, localFilePath: url.path, sourceType: "manual-ios", addedAt: Date(), updatedAt: Date(), sizeBytes: 31752000, sampleRate: 44100, bitDepth: 32, bitrate: nil, channelCount: 2, albumArtUri: nil, isAvailable: true, playCount: 0, lastPlayedAt: nil)
            let saved = try repo.save(t)
            let audio = AudioService.shared; audio.refresh(); audio.setEpicenterEnabled(true); audio.play([saved], startAt: 0)
        }
        static func observation() -> String? {
            guard prepared else { return nil }
            let s = NativePlaybackController.shared.getPlaybackState(), dsp = s["epicenter"] as? [String: Any]
            return [s["currentTrackId"] as? String ?? "", String(s["isPlaying"] as? Bool ?? false), String(dsp?["enabled"] as? Bool ?? false), String(Int((s["currentTime"] as? Double ?? 0) * 1000))].joined(separator: "|")
        }
    }
#endif
