import Foundation

@main enum FusionModelChecks {
    static func main() throws {
        let r = Recording(id: "local/1", title: "Corazón", artist: "A", album: "Sesión Live 2024", duration: 180)
        func hit(_ title: String, _ artist: String, _ album: String, _ seconds: Double) -> LyricsMatch.Hit {
            .init(id: 1, trackName: title, artistName: artist, albumName: album, duration: seconds, instrumental: false, plainLyrics: nil, syncedLyrics: nil)
        }
        precondition(LyricsMatch.score(r, hit("CORAZON", "A", "Sesion Live 2024", 181)) == 100)
        precondition(LyricsMatch.score(r, hit("Corazón", "B", "Sesión Live 2024", 180)) == 0)
        precondition(LyricsMatch.score(r, hit("Corazón", "A", "Studio", 180)) == 0)
        precondition(LyricsMatch.score(r, hit("Corazón", "A", "Sesión Live 2022", 180)) == 0)
        precondition(LyricsMatch.score(r, hit("Corazón (remix)", "A", "Sesión Live 2024", 180)) == 0)
        precondition(LyricsMatch.score(r, hit("Corazón", "A", "Sesión Live 2024", 237)) < 90)
        var clock = PlaybackClock()
        clock.sample(position: 4, playing: true, id: "a", now: 0)
        clock.sample(position: 4.2, playing: true, id: "a", now: 0.2)
        precondition(abs(clock.displayPosition(at: 0.3) - 4.3) < 0.0001)
        precondition(abs(clock.displayPosition(at: 100) - 4.5) < 0.0001)
        clock.sample(position: 2, playing: true, id: "a", now: 1)
        precondition(clock.displayPosition(at: 1) == 2)
        clock.sample(position: 2, playing: false, id: "a", now: 2)
        precondition(clock.displayPosition(at: 9) == 2)
        clock.sample(position: 2, playing: true, id: "a", now: 10)
        precondition(clock.displayPosition(at: 11) == 2)
        clock.sample(position: 0, playing: true, id: "b", now: 12)
        precondition(clock.displayPosition(at: 13) == 0)
        let l = LyricDocument(mode: "line", lines: [.init(ms: 200, end: 350, text: "one", words: []), .init(ms: 600, end: -1, text: "two", words: [])])
        precondition(l.active(100) == nil && l.active(200) == 0 && l.active(351) == nil && l.active(601) == 1)
        let queue = NativeQueueManager()
        queue.setQueue(trackIds: ["a", "b", "c"], startIndex: 1)
        queue.enqueue(["a"], playNext: true)
        precondition(queue.currentTrackId == "b" && queue.trackIds == ["b", "a", "c"])
        var settings = DSPConfiguration()
        precondition(settings.preamp == 0)
        settings.preamp = 5.98
        settings.bands[7] = 3
        let data = try JSONEncoder().encode(settings)
        let restored = DSPConfiguration.load(data)
        precondition(restored?.preamp == 6 && restored?.bands[7] == 3)
        var old = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        old.removeValue(forKey: "storedPreamp")
        let legacy = try JSONSerialization.data(withJSONObject: old)
        precondition(DSPConfiguration.load(legacy)?.preamp == 0)
        let preset = try JSONDecoder().decode(EQPreset.self, from: Data(#"{"name":"Older preset","gains":[0,1]}"#.utf8))
        precondition(preset.effectivePreamp == 0)
        settings.preamp = 90
        precondition(settings.preamp == 12)
        print("20.0 Preamp limits, persistence and legacy defaults passed.")
        print("Swift recording match, version, clock, buffering, pause, resume, seek, song change, line selection and native queue checks passed.")
    }
}
