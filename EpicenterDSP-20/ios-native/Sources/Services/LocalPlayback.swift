import Combine
import Foundation

final class LocalPlayback: ObservableObject {
    static let shared = LocalPlayback()
    private let audio = AudioService.shared
    @Published private(set) var recording: Recording?
    @Published private(set) var position: Double = 0
    @Published private(set) var playing = false
    private var clock = PlaybackClock()
    private var trackID: String?

    func displayPosition() -> Double { clock.displayPosition(at: ProcessInfo.processInfo.systemUptime) }
    func update() {
        if trackID != audio.currentTrackId {
            trackID = audio.currentTrackId
            recording = trackID.flatMap { id in
                guard let track = audio.track(id: id) else { return nil }
                let path = track.localFilePath ?? track.playbackUrl ?? track.sourceUri
                let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
                return Recording(id: "local/" + track.stableId, title: track.title, artist: track.artist ?? "",
                    album: track.album ?? "", isrc: UserDefaults.standard.string(forKey: "fusion.isrc." + track.stableId) ?? "",
                    duration: Double(track.durationMs) / 1000, art: track.albumArtUri, file: url?.isFileURL == true ? url : nil)
            }
        }
        // Never constructs Local and never blocks main on the playback queue while idle.
        let next = audio.transportPosition()
        if position != next { position = next }
        if playing != audio.isPlaying { playing = audio.isPlaying }
        clock.sample(position: next, playing: playing, id: recording?.id, now: ProcessInfo.processInfo.systemUptime)
    }

    func toggle() { audio.togglePlayPause(); update() }
    func skip(_ forward: Bool) { if forward { audio.next() } else { audio.previous() } }
    func seek(_ seconds: Double) { audio.seek(to: seconds); update() }
}
