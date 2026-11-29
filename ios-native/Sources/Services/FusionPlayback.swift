import SwiftUI
import Combine
import MusicKit

protocol MusicProvider {
    var source: MusicSource { get }
    var capabilities: SourceCapabilities { get }
    var recording: Recording? { get }
    var playing: Bool { get }
    var position: Double { get }
    @MainActor func connect() async
    func disconnect()
    func search(_ term: String, kind: String, offset: Int) async throws -> ApplePage
    func library(_ kind: String, offset: Int) async throws -> ApplePage
    func queueItems() -> [MusicResource]
    @MainActor func play(_ items: [MusicResource], index: Int) async throws
    func pause()
    @MainActor func resume() async throws
    @MainActor func advance(_ forward: Bool) async throws
    func seek(_ seconds: Double)
    func shuffle()
    func cycleRepeat()
}
struct LocalMusicProvider: MusicProvider {
    let source = MusicSource.local
    let audio = AudioService.shared
    var capabilities: SourceCapabilities {
        let pcm = audio.hasTrack && audio.customPath
        return SourceCapabilities(pcm: pcm, customDSP: pcm, systemEffects: true, staticLyrics: true, timedLyrics: true)
    }
    var recording: Recording? {
        guard let id = audio.currentTrackId, let t = audio.track(id: id) else { return nil }
        let path = t.localFilePath ?? t.playbackUrl ?? t.sourceUri
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
        return Recording(id: "local/" + t.stableId, title: t.title, artist: t.artist ?? "", album: t.album ?? "", isrc: UserDefaults.standard.string(forKey: "fusion.isrc." + t.stableId) ?? "", duration: Double(t.durationMs) / 1000, art: t.albumArtUri, file: url?.isFileURL == true ? url : nil)
    }
    @MainActor func connect() async {}
    func disconnect() { pause() }
    func queueItems() -> [MusicResource] { audio.queueTracks().map(resource) }
    private func resource(_ t: NativeTrack) -> MusicResource {
        MusicResource(id: t.id, kind: "songs", name: t.title, artist: t.artist ?? "", art: t.albumArtUri.flatMap(URL.init(string:)))
    }
    @MainActor func play(_ items: [MusicResource], index: Int) async throws {
        guard items.indices.contains(index), let selected = audio.track(id: items[index].id) else { throw URLError(.resourceUnavailable) }
        let tracks = items.compactMap { audio.track(id: $0.id) }
        if let i = tracks.firstIndex(where: { $0.id == selected.id }) { audio.play(tracks, startAt: i) }
    }
    func search(_ term: String, kind: String, offset: Int) async throws -> ApplePage {
        let page = await MainActor.run { audio.loadLibrary().filter { term.isEmpty || [$0.title, $0.artist ?? "", $0.album ?? ""].contains(where: { $0.localizedCaseInsensitiveContains(term) }) }}
        let start = max(0, min(offset, page.count)), end = min(start + 50, page.count)
        return ApplePage(rows: page[start ..< end].map(resource), next: end < page.count ? String(end) : nil)
    }
    func library(_ kind: String, offset: Int) async throws -> ApplePage {
        if kind == "playlists" {
            return await MainActor.run { ApplePage(rows: LibraryStore.shared.playlists.map { MusicResource(id: $0.id, kind: "playlists", name: $0.name, artist: "") }, next: nil) }
        }
        return try await search("", kind: kind, offset: offset)
    }
    var playing: Bool { audio.isPlaying }
    var position: Double { NativePlaybackController.shared.transportPosition() }
    func pause() { _ = NativePlaybackController.shared.pause() }
    @MainActor func resume() async throws { _ = NativePlaybackController.shared.play() }
    @MainActor func advance(_ forward: Bool) async throws { if forward { audio.next() } else { audio.previous() } }
    func seek(_ seconds: Double) { audio.seek(to: seconds) }
    func shuffle() { audio.shuffleLibrary() }
    func cycleRepeat() { audio.cycleRepeat() }
}

final class AppleMusicProvider: ObservableObject, MusicProvider {
    static let shared = AppleMusicProvider()
    let source = MusicSource.apple
    let player = ApplicationMusicPlayer.shared
    @Published private(set) var linked = UserDefaults.standard.bool(forKey: "fusion.apple.linked")
    @Published private(set) var authorized = MusicAuthorization.currentStatus == .authorized
    @Published private(set) var subscribed = false
    @Published private(set) var current: Recording?
    @Published var message = ""
    private let requestAuthorization: () async -> MusicAuthorization.Status
    init(requestAuthorization: @escaping () async -> MusicAuthorization.Status = { await MusicAuthorization.request() }) {
        self.requestAuthorization = requestAuthorization
    }
    private var accountRevision = 0
    private(set) var cloudLibrary = false
    var capabilities: SourceCapabilities { SourceCapabilities(library: linked && authorized && cloudLibrary, playlists: linked && authorized && cloudLibrary, fullPlayback: linked && authorized && subscribed, staticLyrics: FusionRights.appleLyrics, timedLyrics: FusionRights.appleLyrics) }
    var recording: Recording? { current }
    var playing: Bool { player.state.playbackStatus == .playing }
    var position: Double { player.playbackTime.isFinite ? max(0, player.playbackTime) : 0 }
    @MainActor func connect() async {
        accountRevision += 1
        let revision = accountRevision
        let status = await requestAuthorization()
        guard revision == accountRevision else { return }
        guard status == .authorized else {
            disconnect()
            authorized = false
            message = "Autoriza Apple Music en Ajustes del dispositivo."
            return
        }
        linked = true
        UserDefaults.standard.set(linked, forKey: "fusion.apple.linked")
        await refreshAccount()
    }
    @MainActor func refreshAccount() async {
        let revision = accountRevision
        authorized = MusicAuthorization.currentStatus == .authorized
        guard authorized && linked else {
            disconnect()
            message = authorized ? "" : "Autoriza Apple Music en Ajustes del dispositivo."
            return
        }
        do {
            let subscription = try await MusicSubscription.current
            guard revision == accountRevision else { return }
            cloudLibrary = subscription.hasCloudLibraryEnabled
            subscribed = subscription.canPlayCatalogContent
            message = subscribed ? "" : "Esta cuenta no permite reproducir el catálogo."
            if !subscribed { FusionPlayback.shared.returnToLocal() }
        } catch {
            guard revision == accountRevision else { return }
            subscribed = false; message = "No se pudo consultar la suscripción."
            FusionPlayback.shared.returnToLocal()
        }
    }
    func disconnect() {
        cloudLibrary = false
        authorized = MusicAuthorization.currentStatus == .authorized
        message = ""
        accountRevision += 1
        FusionPlayback.shared.returnToLocal()
        linked = false; subscribed = false; current = nil
        UserDefaults.standard.removeObject(forKey: "fusion.apple.linked")
    }
    func queueItems() -> [MusicResource] { player.queue.entries.map { entry in
        MusicResource(id: entry.id, kind: "songs", name: entry.title, artist: entry.subtitle ?? "", art: entry.artwork?.url(width: 240, height: 240))
    }}
    func library(_ kind: String, offset: Int) async throws -> ApplePage {
        guard ["songs", "albums", "artists", "playlists"].contains(kind) else { throw URLError(.badURL) }
        return try await ApplePage.get("/v1/me/library/" + kind + "?offset=" + String(max(0, offset)))
    }
    func search(_ term: String, kind: String, offset: Int) async throws -> ApplePage {
        let type: any MusicCatalogSearchable.Type
        switch kind { case "artists": type = Artist.self; case "albums": type = Album.self; case "playlists": type = MusicKit.Playlist.self; default: type = Song.self }
        var request = MusicCatalogSearchRequest(term: term, types: [type])
        request.limit = 25; request.offset = offset
        let response = try await request.response()
        let country = try await MusicDataRequest.currentCountryCode
        let prefix = "/v1/catalog/" + country + "/" + kind + "/"
        var rows: [MusicResource] = []
        switch kind {
        case "artists": rows = response.artists.map { MusicResource(id: $0.id.rawValue, kind: kind, name: $0.name, artist: "", href: prefix + $0.id.rawValue, art: $0.artwork?.url(width: 240, height: 240)) }
        case "albums": rows = response.albums.map { MusicResource(id: $0.id.rawValue, kind: kind, name: $0.title, artist: $0.artistName, href: prefix + $0.id.rawValue, art: $0.artwork?.url(width: 240, height: 240)) }
        case "playlists": rows = response.playlists.map { MusicResource(id: $0.id.rawValue, kind: kind, name: $0.name, artist: $0.curatorName ?? "", href: prefix + $0.id.rawValue, art: $0.artwork?.url(width: 240, height: 240)) }
        default: rows = response.songs.map { MusicResource(id: $0.id.rawValue, kind: kind, name: $0.title, artist: $0.artistName, href: prefix + $0.id.rawValue, art: $0.artwork?.url(width: 240, height: 240), song: $0) }
        }
        return ApplePage(rows: rows, next: rows.count == 25 ? String(offset + 25) : nil)
    }
    @MainActor func play(_ items: [MusicResource], index: Int) async throws {
        guard capabilities.fullPlayback, items.indices.contains(index) else { throw URLError(.userAuthenticationRequired) }
        let epoch = FusionPlayback.shared.epoch
        var songs: [Song] = []
        for item in items[index...] where item.songs {
            try Task.checkCancellation()
            if let song = try? await item.song() { songs.append(song) } else if songs.isEmpty { throw URLError(.resourceUnavailable) }
        }
        try Task.checkCancellation()
        guard !songs.isEmpty && capabilities.fullPlayback else { throw URLError(.resourceUnavailable) }
        guard epoch == FusionPlayback.shared.epoch else { throw CancellationError() }
        FusionPlayback.shared.playApple(songs, index: 0)
    }
    func readEntry() {
        guard let entry = player.queue.currentEntry else { current = nil; return }
        var item = Recording(id: "apple/" + entry.id, title: entry.title, artist: entry.subtitle ?? "", art: entry.artwork?.url(width: 800, height: 800)?.absoluteString)
        if case .song(let song)? = entry.item {
            item = Recording(id: "apple/" + song.id.rawValue, title: song.title, artist: song.artistName, album: song.albumTitle ?? "", isrc: song.isrc ?? "", duration: song.duration ?? 0, art: song.artwork?.url(width: 800, height: 800)?.absoluteString, hasLyrics: song.hasLyrics)
        }
        if current != item { current = item }
    }
    func pause() { player.pause() }
    @MainActor func resume() async throws { try await player.play() }
    @MainActor func advance(_ forward: Bool) async throws {
        if forward { try await player.skipToNextEntry() } else { try await player.skipToPreviousEntry() }
    }
    func seek(_ seconds: Double) { player.playbackTime = max(0, seconds) }
    func shuffle() { player.state.shuffleMode = player.state.shuffleMode == .songs ? .off : .songs }
    func cycleRepeat() {
        switch player.state.repeatMode { case .all: player.state.repeatMode = .one
        case .one: player.state.repeatMode = MusicPlayer.RepeatMode.none
        default: player.state.repeatMode = .all }
    }
}

enum FusionRights {
    // Enable at build time only after the corresponding written rights are in place.
    #if DEBUG && FUSION_APPLE_LYRICS_GRANTED
        static let appleLyrics = true
    #else
        static let appleLyrics = false
    #endif
    #if DEBUG && FUSION_LRCLIB_GRANTED
        static let lrclib = true
    #else
        static let lrclib = false
    #endif
}

final class FusionPlayback: ObservableObject {
    static let shared = FusionPlayback()
    let local = LocalMusicProvider()
    let apple = AppleMusicProvider.shared
    @Published private(set) var source = MusicSource.local
    @Published private(set) var recording: Recording?
    @Published private(set) var revision = 0
    private var previousLocalID: String?
    private var task: Task<Void, Never>?
    private(set) var epoch = 0
    private var clock = PlaybackClock()
    func displayPosition() -> Double { clock.displayPosition(at: ProcessInfo.processInfo.systemUptime) }
    var active: MusicProvider { source == .apple ? apple as MusicProvider : local as MusicProvider }
    func update() {
        if source == .apple {
            if MusicAuthorization.currentStatus != .authorized { apple.disconnect(); return }
            apple.readEntry()
            if recording != apple.current { recording = apple.current }
        }
        else if local.audio.currentTrackId != previousLocalID || recording == nil {
            previousLocalID = local.audio.currentTrackId; recording = local.recording
        }
        clock.sample(position: active.position, playing: active.playing, id: recording?.id, now: ProcessInfo.processInfo.systemUptime)
        revision &+= 1
    }
    func returnToLocal() {
        epoch += 1; task?.cancel()
        guard source == .apple else { return }
        apple.player.stop(); source = .local; previousLocalID = nil
        NativePlaybackController.shared.setSourceSuspended(false)
        local.audio.setLocalFeedbackEnabled(true)
        update()
    }
    @MainActor func playAppleQueue(_ queue: ApplicationMusicPlayer.Queue) {
        guard apple.capabilities.fullPlayback else { return }
        epoch += 1; task?.cancel()
        local.audio.setLocalFeedbackEnabled(false)
        NativePlaybackController.shared.setSourceSuspended(true)
        source = .apple; apple.player.queue = queue
        command {
            do { try await self.apple.resume() }
            catch {
                if !Task.isCancelled && self.source == .apple { self.returnToLocal(); self.apple.message = "No se pudo iniciar la reproducción de Apple Music." }
                throw error
            }
        }
    }
    @MainActor func playApple(_ songs: [Song], index: Int) {
        guard songs.indices.contains(index), apple.capabilities.fullPlayback else { return }
        playAppleQueue(ApplicationMusicPlayer.Queue(for: songs, startingAt: songs[index]))
    }
    func command(_ action: @escaping @MainActor () async throws -> Void) {
        let expected = epoch; task?.cancel()
        task = Task { @MainActor in
            guard !Task.isCancelled, expected == epoch else { return }
            do { try await action(); if expected == epoch { update() } }
            catch { if expected == epoch && !Task.isCancelled { apple.message = "No se pudo completar la reproducción." } }
        }
    }
    func toggle() { if active.playing { active.pause(); update() } else { let p = active; command { try await p.resume() } } }
    func skip(_ forward: Bool) { let p = active; command { try await p.advance(forward) } }
}
