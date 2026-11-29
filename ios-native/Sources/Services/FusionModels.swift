import Foundation

enum MusicSource: String, CaseIterable { case local = "Música local", apple = "Apple Music" }
struct SourceCapabilities {
    var library = true, playlists = true, fullPlayback = true
    var pcm = false, customDSP = false, systemEffects = false
    var staticLyrics = false, timedLyrics = false
}
struct Recording: Equatable, Identifiable {
    let id: String
    let title: String
    var artist = "", album = "", isrc = ""
    var duration: Double = 0
    var art: String?
    var file: URL?
    var hasLyrics: Bool?
}

struct PlaybackClock {
    private var anchorTime = 0.0, anchorPosition = 0.0
    private var advancing = false
    private var clockID: String?
    func displayPosition(at now: Double) -> Double {
        let dt = advancing ? min(0.30, max(0, now - anchorTime)) : 0
        return anchorPosition + dt
    }
    mutating func sample(position: Double, playing: Bool, id: String?, now: Double) {
        advancing = playing && clockID == id && position > anchorPosition
        clockID = id
        anchorTime = now
        anchorPosition = position
    }
}

struct LyricDocument: Decodable {
    struct Word: Decodable { let ms: Int, text: String }
    struct Line: Decodable { let ms: Int, end: Int, text: String, words: [Word] }
    let mode: String, lines: [Line]
    func active(_ t: Int) -> Int? {
        guard mode != "static" else { return nil }
        var a = 0, b = lines.count
        while a < b { let m = (a + b) / 2; if lines[m].ms <= t { a = m + 1 } else { b = m }}
        return a > 0 && (lines[a - 1].end < 0 || t < lines[a - 1].end) ? a - 1 : nil
    }
}

enum LyricsMatch {
    struct Hit: Decodable { let id: Int, trackName: String, artistName: String, albumName: String?, duration: Double, instrumental: Bool, plainLyrics: String?, syncedLyrics: String? }
    static func normalized(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func score(_ r: Recording, _ h: Hit) -> Int {
        guard normalized(r.artist) == normalized(h.artistName), normalized(r.title) == normalized(h.trackName) else { return 0 }
        let tags: Set<String> = ["remix", "live", "vivo", "acoustic", "acustico", "instrumental", "extended", "remaster", "remastered"]
        func versions(_ album: String) -> Set<String> { Set(normalized(album).split(separator: " ").map(String.init)).intersection(tags) }
        if versions(r.album) != versions(h.albumName ?? "") { return 0 }
        let years = normalized(r.album).split(separator: " ").filter { $0.count == 4 && Int($0) != nil }
        if !versions(r.album).isEmpty && !years.allSatisfy({ normalized(h.albumName ?? "").contains($0) }) { return 0 }
        var score = 65
        if r.duration > 0 && abs(h.duration - r.duration) <= 2 { score += 25 }
        if !r.album.isEmpty && normalized(r.album) == normalized(h.albumName ?? "") { score += 10 }
        return score
    }
}
