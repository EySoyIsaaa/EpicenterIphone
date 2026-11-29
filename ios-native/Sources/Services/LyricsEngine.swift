import Foundation
import CryptoKit
import AVFoundation
import Combine

struct LyricChoice: Identifiable {
    let id: String, source: String, raw: String
    var score = 100, instrumental = false
}
protocol LyricsProvider {
    func lookup(_ recording: Recording) async throws -> [LyricChoice]
}
// A contracted adapter must supply genuine results and enforce its agreement.
protocol LicensedLyricsProvider: LyricsProvider {}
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
    func lookup(_ r: Recording) async throws -> [LyricChoice] {
        guard FusionRights.lrclib, UserDefaults.standard.bool(forKey: "fusion.lrclib"),!r.artist.isEmpty else { return [] }
        var u = URLComponents(string: "https://lrclib.net/api/search")!
        u.queryItems = [URLQueryItem(name: "track_name", value: r.title), URLQueryItem(name: "artist_name", value: r.artist)]
        var req = URLRequest(url: u.url!); req.timeoutInterval = 8
        req.setValue("EpicenterDSP Fusion DEV/1 (https://epicenterdsp.com)", forHTTPHeaderField: "User-Agent")
        let data = try await Self.fetch(req)

        return try JSONDecoder().decode([LyricsMatch.Hit].self, from: data).prefix(20).map { h in
            LyricChoice(id: "lrclib/\(h.id)", source: "LRCLIB · \(h.trackName) · \(h.albumName ?? "")", raw: h.syncedLyrics ?? h.plainLyrics ?? "", score: LyricsMatch.score(r, h), instrumental: h.instrumental)
        }.sorted { $0.score > $1.score }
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
    private let licensed: [LicensedLyricsProvider]
    init(licensed: [LicensedLyricsProvider] = []) { self.licensed = licensed }
    private var cache: [String: [LyricChoice]] = [:]
    func clearCache() { cache.removeAll() }
    var cachedCount: Int { cache.count }
    func load(_ r: Recording?, force: Bool = false, includeAlternates: Bool = false) {
        guard force || r != recording else { return }
        request?.cancel(); rendering?.cancel(); generation += 1; let token = generation
        recording = r; choices = []; document = nil; source = ""; status = ""; offset = 0
        guard let r else { return }
        guard !r.id.hasPrefix("apple/") || FusionRights.appleLyrics else { status = "Letras externas sin autorización para Apple Music."; return }
        let key = LyricFiles.key(r)
        offset = UserDefaults.standard.integer(forKey: "fusion.offset." + key)
        if !force, let hit = cache[key] { apply(hit, key: key); return }
        status = "Buscando letras…"
        request = Task {
            var results: [LyricChoice] = [], failed = false
            let providers: [LyricsProvider] = [ManualLyricsProvider(), LocalLRCProvider(), EmbeddedLyricsProvider()]
            for provider in providers {
                do { try Task.checkCancellation(); results += try await provider.lookup(r) }
                catch { if Task.isCancelled { return }; failed = true }
            }
            if results.isEmpty || includeAlternates {
                let online: [LyricsProvider] = licensed.map { $0 as LyricsProvider } + [LRCLibProvider()]
                for provider in online {
                    do { try Task.checkCancellation(); results += try await provider.lookup(r) }
                    catch { if Task.isCancelled { return }; failed = true }
                }
            }
            guard token == generation && !Task.isCancelled else { return }
            if !failed && !results.isEmpty { if cache.count >= 12 { cache.removeAll() }; cache[key] = results }
            apply(results, key: key)
            if failed && results.isEmpty { status = "No se pudo consultar la fuente de letras." }
        }
    }
    private func apply(_ results: [LyricChoice], key: String) {
        choices = results
        let preferred = UserDefaults.standard.string(forKey: "fusion.choice." + key)
        let auto = results.first { !$0.id.hasPrefix("lrclib/") } ?? (results.filter { $0.score >= 90 }.count == 1 ? results.first { $0.score >= 90 } : nil)
        guard let hit = results.first(where: { $0.id == preferred }) ?? auto else { status = results.isEmpty ? "Sin letras" : "Selecciona una coincidencia"; return }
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
            status = hit.instrumental ? "Instrumental" : parsed?.lines.isEmpty != false ? "Sin letras válidas" : ""
        }
    }
    func setOffset(_ value: Int) { guard let r = recording else { return }; offset = value; UserDefaults.standard.set(value, forKey: "fusion.offset." + LyricFiles.key(r)) }
    func save(_ text: String, for id: String) throws {
        guard let r = recording, r.id == id,!id.hasPrefix("apple/") || FusionRights.appleLyrics else { throw URLError(.cancelled) }
        guard text.utf8.count <= 1048576 else { throw CocoaError(.fileWriteOutOfSpace) }
        try text.write(to: LyricFiles.manual(r), atomically: true, encoding: .utf8)
        UserDefaults.standard.set("manual", forKey: "fusion.choice." + LyricFiles.key(r))
        load(r, force: true)
    }
}
