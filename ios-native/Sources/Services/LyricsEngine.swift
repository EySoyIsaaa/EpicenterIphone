import Foundation
import CryptoKit
import AVFoundation
import Combine

struct LyricChoice: Identifiable {
    let id: String, source: String, raw: String
    var score = 100, instrumental = false
    var timed = false
}
protocol LyricsProvider {
    func lookup(_ recording: Recording) async throws -> [LyricChoice]
}
enum LyricFiles {
    static func key(_ r: Recording) -> String {
        SHA256.hash(data: Data([r.id, r.isrc, r.album, String(r.duration)].joined(separator: "|").utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func manual(_ r: Recording) throws -> URL {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("FusionLyrics", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(key(r) + ".txt")
    }
    static func read(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        let bytes = try h.read(upToCount: 1048577) ?? Data()
        guard bytes.count <= 1048576, let s = String(data: bytes, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return s
    }
}
struct ManualLyricsProvider: LyricsProvider {
    func lookup(_ r: Recording) async throws -> [LyricChoice] {
        let url = try LyricFiles.manual(r)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return [LyricChoice(id: "manual", source: "Manual", raw: try LyricFiles.read(url))]
    }
}
struct LocalLRCProvider: LyricsProvider {
    func lookup(_ r: Recording) async throws -> [LyricChoice] {
        guard let url = r.file else { return [] }
        for ext in ["lrc", "ttml", "txt"] {
            let side = url.deletingPathExtension().appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: side.path) { return [LyricChoice(id: ext, source: "Archivo " + ext.uppercased(), raw: try LyricFiles.read(side))] }
        }
        return []
    }
}
struct EmbeddedLyricsProvider: LyricsProvider {
    func lookup(_ r: Recording) async throws -> [LyricChoice] {
        guard let url = r.file else { return [] }
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        let data = try h.read(upToCount: 4 * 1024 * 1024) ?? Data()
        var text = FusionReadEmbedded(data)
        if text?.isEmpty != false { text = AVURLAsset(url: url).lyrics }
        return text.flatMap { $0.isEmpty ? nil : [LyricChoice(id: "embedded", source: "Metadatos", raw: $0)] } ?? []
    }
}
actor LyricsRequestBudget {
    static let shared = LyricsRequestBudget()
    private var next = Date.distantPast
    func reserve() async throws {
        let now = Date(), scheduled = max(now, next)
        guard scheduled.timeIntervalSince(now) < 12 else { throw URLError(.resourceUnavailable) }
        next = scheduled.addingTimeInterval(1)
        try await Task.sleep(nanoseconds: UInt64(max(0, scheduled.timeIntervalSince(now)) * 1_000_000_000))
    }
    func throttle(_ seconds: Double) { next = max(next, Date().addingTimeInterval(min(3600, max(1, seconds)))) }
}
struct LRCLibProvider: LyricsProvider {
    static func fetch(_ req: URLRequest, session: URLSession = .fusionEphemeral) async throws -> Data {
        for attempt in 0 ... 1 {
            try Task.checkCancellation()
            try await LyricsRequestBudget.shared.reserve()
            let (bytes, response) = try await session.bytes(for: req)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 429 {
                await LyricsRequestBudget.shared.throttle(Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60)
                throw URLError(.resourceUnavailable)
            }
            if http.statusCode == 404 { return Data() }
            if http.statusCode == 503 && attempt == 0 { continue }
            guard http.statusCode == 200, response.expectedContentLength <= 4_194_304 else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 4_194_304 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            return data
        }
        throw URLError(.resourceUnavailable)
    }
    static var available: Bool {
        #if EPICENTER_LRCLIB
        return true
        #else
        return false
        #endif
    }

    func lookup(_ recording: Recording) async throws -> [LyricChoice] {
        let title = recording.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = recording.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.available, UserDefaults.standard.bool(forKey: "fusion.lrclib"),
              !LyricsMatch.normalized(title).isEmpty, !LyricsMatch.normalized(artist).isEmpty else { return [] }
        let metadata = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]

        func lookupEndpoint(_ endpoint: String, _ query: [URLQueryItem]) async throws -> Data {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "lrclib.net"
            url.path = "/api/" + endpoint
            url.queryItems = query
            guard let address = url.url else { throw URLError(.badURL) }
            var request = URLRequest(url: address, timeoutInterval: 8)
            request.setValue("EpicenterDSP/20.0 (https://epicenterdsp.com)", forHTTPHeaderField: "User-Agent")
            return try await Self.fetch(request)
        }

        func choice(_ hit: LyricsMatch.Hit) -> LyricChoice {
            LyricChoice(id: "lrclib/\(hit.id)", source: "LRCLIB · \(hit.trackName) · \(hit.albumName ?? "")",
                raw: hit.syncedLyrics ?? hit.plainLyrics ?? "", score: LyricsMatch.score(recording, hit),
                instrumental: hit.instrumental, timed: hit.syncedLyrics?.isEmpty == false)
        }

        var plainExact: LyricChoice?
        if recording.duration.isFinite, recording.duration > 0, recording.duration < 172800 {
            let data = try await lookupEndpoint("get", metadata + [
                URLQueryItem(name: "album_name", value: recording.album.trimmingCharacters(in: .whitespacesAndNewlines)),
                URLQueryItem(name: "duration", value: String(Int(recording.duration.rounded())))
            ])
            if !data.isEmpty {
                let hit = choice(try JSONDecoder().decode(LyricsMatch.Hit.self, from: data))
                if hit.score >= 90 {
                    if hit.timed || hit.instrumental { return [hit] }
                    if !hit.raw.isEmpty { plainExact = hit }
                }
            }
        }
        let data = try await lookupEndpoint("search", metadata)
        guard !data.isEmpty else { return plainExact.map { [$0] } ?? [] }
        var results = try JSONDecoder().decode([LyricsMatch.Hit].self, from: data).prefix(20)
            .map(choice).filter { !$0.raw.isEmpty || $0.instrumental }
        if let plainExact, !results.contains(where: { $0.id == plainExact.id }) { results.append(plainExact) }
        return results.sorted { $0.score > $1.score }
    }
}

extension URLSession {
    static let fusionEphemeral: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.urlCache = nil; c.httpCookieStorage = nil; c.timeoutIntervalForResource = 15; return URLSession(configuration: c)
    }()
}

@MainActor final class LyricsEngine: ObservableObject {
    static let shared = LyricsEngine()
    @Published var choices: [LyricChoice] = []
    @Published var document: LyricDocument?
    @Published var source = ""
    @Published var status = ""
    @Published var offset = 0
    @Published private(set) var recording: Recording?
    private var request: Task<Void, Never>?, rendering: Task<Void, Never>?, generation = 0
    private var cache: [String: (Date, [LyricChoice])] = [:]
    func clearCache() { cache.removeAll() }
    var cachedCount: Int { cache.count }
    func load(_ r: Recording?, force: Bool = false, includeAlternates: Bool = false) {
        guard force || r != recording else { return }
        request?.cancel(); rendering?.cancel(); generation += 1; let token = generation
        recording = r; choices = []; document = nil; source = ""; status = ""; offset = 0
        guard let r else { return }
        let key = LyricFiles.key(r)
        offset = UserDefaults.standard.integer(forKey: "fusion.offset." + key)
        if !force, let hit = cache[key], Date().timeIntervalSince(hit.0) < 900 { apply(hit.1, key: key); return }
        status = L("Buscando letras…", "Looking for lyrics…")
        request = Task {
            var results: [LyricChoice] = [], failed = false
            let providers: [LyricsProvider] = [EmbeddedLyricsProvider(), LocalLRCProvider(), ManualLyricsProvider()]
            for provider in providers {
                do { try Task.checkCancellation(); results += try await provider.lookup(r) }
                catch { if Task.isCancelled { return }; failed = true }
            }
            let candidates = results
            results = await Task.detached(priority: .utility) {
                candidates.map { candidate in
                    var choice = candidate
                    if let data = FusionParseLyrics(choice.raw),
                       let parsed = try? JSONDecoder().decode(LyricDocument.self, from: data) {
                        choice.timed = parsed.mode != "static" && !parsed.lines.isEmpty
                    }
                    return choice
                }
            }.value
            if !results.contains(where: { $0.timed }) || includeAlternates {
                do { results += try await LRCLibProvider().lookup(r) }
                catch { if Task.isCancelled { return }; failed = true }
            }
            guard token == generation && !Task.isCancelled else { return }
            if !failed {
                if cache.count >= 12 { cache.removeAll() }
                cache[key] = (Date(), results)
            }
            apply(results, key: key)
            if failed && results.isEmpty { status = L("Sin conexión o sin respuesta de la fuente de letras.", "The lyrics source is offline or unreachable.") }
        }
    }
    private func apply(_ results: [LyricChoice], key: String) {
        choices = results
        let preferred = UserDefaults.standard.string(forKey: "fusion.choice." + key)
        let local = results.filter { !$0.id.hasPrefix("lrclib/") }
        let approved = results.filter { $0.id.hasPrefix("lrclib/") && $0.score >= 90 }
        let bestTimed = approved.filter { $0.timed || $0.instrumental }
        let strongest = bestTimed.isEmpty ? approved : bestTimed
        let bestRemote: LyricChoice? = strongest.first.flatMap { best in
            strongest.dropFirst().first.map { $0.score >= best.score - 5 } == true ? nil : best
        }
        let auto = local.first { $0.timed } ?? bestRemote ?? local.first
        guard let hit = results.first(where: { $0.id == preferred }) ?? auto else { status = results.isEmpty ? L("Sin letras", "No lyrics available") : L("Selecciona una coincidencia", "Choose a match"); return }
        select(hit, persist: false)
    }
    func select(_ hit: LyricChoice, persist: Bool = true) {
        guard let r = recording else { return }
        if persist { UserDefaults.standard.set(hit.id, forKey: "fusion.choice." + LyricFiles.key(r)) }
        source = hit.source
        rendering?.cancel(); document = nil
        let token = generation
        rendering = Task {
            let parsed = await Task.detached(priority: .userInitiated) {
                FusionParseLyrics(hit.raw).flatMap { try? JSONDecoder().decode(LyricDocument.self, from: $0) }
            }.value
            guard !Task.isCancelled && generation == token else { return }
            document = parsed
            status = hit.instrumental ? L("Canción instrumental", "Instrumental track") : parsed?.lines.isEmpty != false ? L("Sin letras válidas", "No valid lyrics") : ""
        }
    }
    func setOffset(_ value: Int) { guard let r = recording else { return }; offset = value; UserDefaults.standard.set(value, forKey: "fusion.offset." + LyricFiles.key(r)) }
    func save(_ text: String, for id: String) throws {
        guard let r = recording, r.id == id else { throw URLError(.cancelled) }
        guard text.utf8.count <= 1048576 else { throw CocoaError(.fileWriteOutOfSpace) }
        try text.write(to: LyricFiles.manual(r), atomically: true, encoding: .utf8)
        UserDefaults.standard.set("manual", forKey: "fusion.choice." + LyricFiles.key(r))
        load(r, force: true)
    }
}
