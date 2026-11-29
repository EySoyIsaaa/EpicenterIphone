import SwiftUI
import MusicKit

struct MusicResource: Identifiable {
    let id: String, kind: String, name: String, artist: String, href: String
    var art: URL?, catalogID: String?
    var resolvedSong: Song?
    init(id: String, kind: String, name: String, artist: String, href: String = "", art: URL? = nil, song: Song? = nil) {
        self.id = id; self.kind = kind; self.name = name; self.artist = artist; self.href = href; self.art = art; resolvedSong = song
    }
    init?(_ raw: [String: Any]) {
        guard let id = raw["id"] as? String, let kind = raw["type"] as? String else { return nil }
        self.id = id; self.kind = kind; href = raw["href"] as? String ?? ""
        let a = raw["attributes"] as? [String: Any] ?? [:]
        name = a["name"] as? String ?? (a["title"] as? [String: String])?["stringForDisplay"] ?? kind
        artist = a["artistName"] as? String ?? a["curatorName"] as? String ?? ""
        let url = (a["artwork"] as? [String: Any])?["url"] as? String
        art = url.flatMap { URL(string: $0.replacingOccurrences(of: "{w}", with: "240").replacingOccurrences(of: "{h}", with: "240")) }
        catalogID = (a["playParams"] as? [String: Any])?["catalogId"] as? String
    }
    var songs: Bool { kind == "songs" || kind == "library-songs" }
    @MainActor func playCollection() async throws {
        let epoch = FusionPlayback.shared.epoch
        let queue: ApplicationMusicPlayer.Queue
        let key = MusicItemID(id)
        switch kind {
        case "albums":
            guard let album = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: key).response().items.first else { throw URLError(.resourceUnavailable) }
            queue = .init(for: [album])
        case "playlists":
            guard let playlist = try await MusicCatalogResourceRequest<MusicKit.Playlist>(matching: \.id, equalTo: key).response().items.first else { throw URLError(.resourceUnavailable) }
            queue = .init(for: [playlist])
        case "library-albums":
            guard #available(iOS 16,*) else { throw URLError(.unsupportedURL) }
            var request = MusicLibraryRequest<Album>(); request.filter(matching: \.id, equalTo: key)
            guard let album = try await request.response().items.first else { throw URLError(.resourceUnavailable) }
            queue = .init(for: [album])
        case "library-playlists":
            guard #available(iOS 16,*) else { throw URLError(.unsupportedURL) }
            var request = MusicLibraryRequest<MusicKit.Playlist>(); request.filter(matching: \.id, equalTo: key)
            guard let playlist = try await request.response().items.first else { throw URLError(.resourceUnavailable) }
            queue = .init(for: [playlist])
        default: throw URLError(.unsupportedURL)
        }
        try Task.checkCancellation()
        guard epoch == FusionPlayback.shared.epoch else { throw CancellationError() }
        FusionPlayback.shared.playAppleQueue(queue)
    }
    var children: String { href + (kind.contains("artist") ? "/albums" : "/tracks") }
    func song() async throws -> Song {
        if let resolvedSong { return resolvedSong }
        let musicID = MusicItemID(catalogID ?? id)
        if kind == "library-songs" && catalogID == nil {
            if #available(iOS 16.0,*) {
                var request = MusicLibraryRequest<Song>(); request.filter(matching: \.id, equalTo: musicID)
                if let s = try await request.response().items.first { return s }
            }
        } else if let s = try await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: musicID).response().items.first { return s }
        throw URLError(.resourceUnavailable)
    }
}
struct ApplePage {
    var rows: [MusicResource]; var next: String?
    static func get(_ path: String, group: String? = nil) async throws -> ApplePage {
        guard path.hasPrefix("/v1/"), let url = URL(string: "https://api.music.apple.com" + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url); request.timeoutInterval = 15
        let result = try await MusicDataRequest(urlRequest: request).response()
        try Task.checkCancellation()
        guard let doc = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
        if doc["errors"] != nil { throw URLError(.badServerResponse) }
        let page = group.flatMap { (doc["results"] as? [String: Any])?[$0] as? [String: Any] } ?? doc
        var rows: [MusicResource] = []
        for raw in page["data"] as? [[String: Any]] ?? [] {
            if raw["type"] as? String == "personal-recommendation" {
                let content = (raw["relationships"] as? [String: Any])?["contents"] as? [String: Any]
                rows += (content?["data"] as? [[String: Any]] ?? []).compactMap(MusicResource.init)
            } else if let item = MusicResource(raw) { rows.append(item) }
        }
        return ApplePage(rows: rows, next: page["next"] as? String)
    }
}
struct AppleMusicBrowser: View {
    @ObservedObject private var account = AppleMusicProvider.shared
    @State private var scope = "Catálogo"
    @State private var kind = "songs"
    @State private var term = ""
    @State private var rows: [MusicResource] = []
    @State private var next: String?
    @State private var loading = false
    @State private var error = ""
    @State private var trail: [String] = []
    @State private var revision = 0
    @State private var follow: Task<Void, Never>?
    @State private var playback: Task<Void, Never>?
    private var key: String { [scope, kind, term, trail.last ?? "", String(revision), String(account.linked)].joined(separator: "|") }
    var body: some View {
        VStack {
            if !account.linked { AppleAccountView() }
            else {
                Picker("Explorar", selection: $scope) { ForEach(["Catálogo", "Biblioteca", "Para ti", "Historial"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
                if scope == "Catálogo" || scope == "Biblioteca" {
                    Picker("Tipo", selection: $kind) { Text("Canciones").tag("songs"); Text("Artistas").tag("artists"); Text("Álbumes").tag("albums"); Text("Playlists").tag("playlists") }
                    if scope == "Catálogo" { TextField("Buscar en Apple Music", text: $term).textFieldStyle(.roundedBorder) }
                }
                if !trail.isEmpty { Button("Volver") { trail.removeLast() }}
                if loading { ProgressView() }
                if !error.isEmpty { Text(error).font(.footnote); Button("Reintentar") { revision += 1 } }
                if !account.message.isEmpty { Text(account.message).font(.footnote) }
                List {
                    ForEach(rows.indices, id: \.self) { i in
                        let row = rows[i]
                        Button { if row.songs { start(i) } else if !row.href.isEmpty { trail.append(row.children) } } label: {
                            HStack { AsyncImage(url: row.art) { image in image.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }.frame(width: 44, height: 44).clipped()
                                VStack(alignment: .leading) { Text(row.name); Text(row.artist).font(.caption) }
                            }
                        }
                        .contextMenu {
                            if row.kind.contains("album") || row.kind.contains("playlist") {
                                Button("Reproducir todo") { playback?.cancel(); playback = Task { do { try await row.playCollection() } catch { if !Task.isCancelled { self.error = "No se pudo reproducir la colección." }}}}
                            }
                            if row.kind == "songs" {
                                Button("Ver álbumes de la canción") { trail.append(row.href + "/albums") }
                                Button("Ver artistas de la canción") { trail.append(row.href + "/artists") }
                            }
                        }
                    }
                    if let next { Button("Cargar más") { follow?.cancel(); let expected = key
                        follow = Task {
                            if scope == "Catálogo" && trail.isEmpty, let offset = Int(next) { await searchPage(offset: offset, expected: expected) }
                            else { await fetch(next, append: true, expected: expected) }
                        }
                    }.disabled(loading) }
                }.listStyle(.plain)
            }
        }.padding(.horizontal, 12)
            .task(id: key) {
                follow?.cancel(); playback?.cancel(); rows = []; next = nil; error = ""; loading = false
                guard account.linked else { return }
                let expected = key
                do {
                    if let path = trail.last { await fetch(path, expected: expected); return }
                    if scope == "Biblioteca" {
                        loading = true; defer { if expected == key { loading = false }}
                        let page = try await account.library(kind, offset: 0)
                        guard !Task.isCancelled, expected == key else { return }
                        rows = page.rows; next = page.next; return
                    }
                    if scope == "Para ti" { await fetch("/v1/me/recommendations", expected: expected); return }
                    if scope == "Historial" { await fetch("/v1/me/recent/played/tracks", expected: expected); return }
                    guard !term.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    try await Task.sleep(nanoseconds: 350_000_000)
                    await searchPage(offset: 0, expected: expected)

                } catch { if !Task.isCancelled { self.error = "No se pudo consultar Apple Music." } }
            }
            .onChange(of: scope) { _ in trail = [] }.onChange(of: kind) { _ in trail = [] }.onChange(of: term) { _ in trail = [] }
            .onDisappear { follow?.cancel(); playback?.cancel() }
    }
    @MainActor private func searchPage(offset: Int, expected: String) async {
        loading = true
        defer { if !Task.isCancelled && expected == key { loading = false }}
        do {
            let page = try await account.search(term, kind: kind, offset: offset)
            guard !Task.isCancelled && expected == key else { return }
            rows = (offset == 0 ? [] : rows) + page.rows; next = page.next
        } catch { if !Task.isCancelled && expected == key { self.error = "No se pudo buscar en el catálogo." }}
    }
    @MainActor private func fetch(_ path: String, group: String? = nil, append: Bool = false, expected: String) async {
        loading = true
        defer { if !Task.isCancelled && expected == key { loading = false }}
        do { let page = try await ApplePage.get(path, group: group)
            guard expected == key && !Task.isCancelled else { return }
            rows = (append ? rows : []) + page.rows; next = page.next; error = ""
        } catch { if !Task.isCancelled && expected == key { self.error = "No se pudo cargar el contenido." }}
    }
    private func start(_ index: Int) {
        playback?.cancel()
        let queue = Array(rows[index...].filter(\.songs)), expected = key
        playback = Task { @MainActor in
            do {
                guard account.capabilities.fullPlayback else { throw URLError(.userAuthenticationRequired) }
                guard expected == key else { return }
                try await account.play(queue, index: 0)
            } catch { if !Task.isCancelled { self.error = "No se pudo abrir esta selección para reproducción." }}
        }
    }
}

struct AppleAccountView: View {
    @ObservedObject var account = AppleMusicProvider.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Apple Music", systemImage: "music.note")
            Text(account.linked ? (account.subscribed ? "Conectado · Reproducción de catálogo" : "Conectado · Catálogo no disponible") : "Desconectado")
            if !account.message.isEmpty { Text(account.message).font(.footnote) }
            if account.linked { Button("Desconectar de EpicenterDSP") { account.disconnect() }}
            else { Button("Conectar Apple Music") { Task { await account.connect() }}}
            Text("MusicKit gestiona el audio. DSP personalizado y efectos de Epicenter no disponibles.").font(.footnote)
        }.padding().task { if account.linked { await account.refreshAccount() }}
    }
}
