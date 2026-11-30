import Combine
import Foundation
import MediaPlayer
import SwiftUI   // move(fromOffsets:toOffset:) lo provee SwiftUI
import UIKit

/// Native facade that the SwiftUI layer talks to — the replacement for the Capacitor plugin.
/// Owns the same native services that power the shipping app and republishes their state as
/// `@Published` properties for SwiftUI. No Capacitor / WebView involved.
final class AudioService: ObservableObject {
    static let shared = AudioService()

    enum RepeatMode: String { case off, all, one }

    // Playback
    @Published private(set) var dsp = DSPConfiguration()
    @Published var customPath = false
    @Published var isPlaying = false
    @Published var title = "—"
    @Published var artist = ""
    @Published var artworkPath: String?
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var currentTrackId: String?
    @Published var repeatMode: RepeatMode = .off
    @Published var libraryCount = 0
    @Published var libraryRevision = 0   // sube al importar; las vistas recargan al cambiar

    // Cola (para la pantalla "Cola")
    @Published var queueTrackIds: [String] = []
    @Published var queueIndex: Int = 0

    // Epicenter / DSP
    @Published var epicenterEnabled = false
    @Published var headphonesMode = false          // true = Audífonos, false = Car Audio
    @Published var autoEpicenterEnabled = false    // ajuste automático (independiente del Auto-EQ)
    @Published var intensity: Double = 100
    @Published var sweepFreq: Double = 45
    @Published var width: Double = 50
    @Published var balance: Double = 100
    @Published var volume: Double = 100

    // EQ
    @Published var eqEnabled = false
    @Published var eqBands: [Double] = Array(repeating: 0, count: 31)
    @Published var autoEqEnabled = false
    @Published var autoEqStatus = "off"

    // Effects
    @Published var reverbEnabled = false
    @Published var reverbAmount: Double = 0
    @Published var concertHallEnabled = false
    @Published var concertHallAmount: Double = 0

    // Reproducción
    @Published var crossfadeEnabled = false
    @Published var crossfadeSeconds: Double = 5

    var hasTrack: Bool { currentTrackId != nil }

    private let repository = NativeTrackRepository()
    private lazy var importer = NativeTrackImporter(repository: repository)
    private let playback = NativePlaybackController.shared
    private var lastNativeRevision = -1

    private init() {
        #if DEBUG
        LocalAudioLifecycle.shared.note("audioService")
        #endif
        playback.setEventEmitter { [weak self] event, data in
            Task { @MainActor in self?.apply(event: event, data: data) }
        }
        refresh()
        loadDspState()
        refreshQueue()
        configureLikeCommand()
    }

    // MARK: Corazón "me gusta" en pantalla bloqueada / Control Center / CarPlay

    /// Registra el comando de feedback "me gusta" del sistema. iOS lo muestra como corazón
    /// donde soporte comandos de feedback (CarPlay/Apple Watch seguro; Lock Screen/Control
    /// Center según versión). Se sincroniza con Favoritos.
    private var likeCommandTarget: Any?
    #if DEBUG
    var hasLocalFeedbackTarget: Bool { likeCommandTarget != nil }
    #endif

    func setLocalFeedbackEnabled(_ enabled: Bool) {
        guard RoutingExperiment.active.usesLocalMedia else { return }
        let command = MPRemoteCommandCenter.shared().likeCommand
        if let target = likeCommandTarget {
            command.removeTarget(target)
            command.isEnabled = false
            likeCommandTarget = nil
        }
        if enabled { configureLikeCommand() }
    }

    private func configureLikeCommand() {
        guard RoutingExperiment.active.usesLocalMedia else { return }
        let like = MPRemoteCommandCenter.shared().likeCommand
        like.isEnabled = true
        like.localizedTitle = "Me gusta"
        like.localizedShortTitle = "Me gusta"
        likeCommandTarget = like.addTarget { [weak self] _ in
            guard let self = self, let id = self.currentTrackId else { return .noSuchContent }
            LibraryStore.shared.toggleFavorite(id)
            self.updateLikeCommandState()
            return .success
        }
        updateLikeCommandState()
    }

    /// Refleja en el sistema si la canción actual es favorita (corazón lleno / vacío).
    func updateLikeCommandState() {
        // Playback events already enqueued on the main queue can arrive after Local hands off.
        guard likeCommandTarget != nil else { return }
        let isFav = currentTrackId.map { LibraryStore.shared.isFavorite($0) } ?? false
        MPRemoteCommandCenter.shared().likeCommand.isActive = isFav
    }

    // MARK: Library

    func refresh() {
        libraryCount = repository.loadTracks(limit: 5000).count
        libraryRevision += 1
    }
    func loadLibrary() -> [NativeTrack] { repository.loadTracks(limit: 5000) }

    func importTracks() {
        guard let presenter = UIApplication.shared.topViewController else { return }
        importer.importTracks(from: presenter) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: Playback

    func play(_ tracks: [NativeTrack], startAt index: Int) {
        guard tracks.indices.contains(index) else { return }
        _ = playback.setQueueAndPlay(trackIds: tracks.map { $0.id }, startIndex: index)
    }
    func shuffleLibrary() {
        let tracks = repository.loadTracks(limit: 5000).shuffled()
        guard !tracks.isEmpty else { return }
        _ = playback.setQueueAndPlay(trackIds: tracks.map { $0.id }, startIndex: 0)
    }
    /// Reproduce una colección concreta en orden aleatorio (artista, álbum, favoritos, playlist…).
    func playShuffled(_ tracks: [NativeTrack]) {
        let shuffled = tracks.shuffled()
        guard !shuffled.isEmpty else { return }
        _ = playback.setQueueAndPlay(trackIds: shuffled.map { $0.id }, startIndex: 0)
    }
    func track(id: String) -> NativeTrack? { repository.findTrack(id: id) }
    func togglePlayPause() { _ = isPlaying ? playback.pause() : playback.play() }
    func next() { _ = playback.next() }
    func previous() { _ = playback.previous() }
    func seek(to seconds: Double) { _ = playback.seek(seconds: seconds) }
    func cycleRepeat() {
        repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
        if let mode = NativeRepeatMode(rawValue: repeatMode.rawValue) { _ = playback.setRepeatMode(mode) }
    }

    // MARK: Cola

    /// Canciones de la cola actual, resueltas a modelos (puede omitir ids no encontrados).
    func queueTracks() -> [NativeTrack] { queueTrackIds.compactMap { repository.findTrack(id: $0) } }

    var queuedCurrentId: String? {
        queueTrackIds.indices.contains(queueIndex) ? queueTrackIds[queueIndex] : currentTrackId
    }

    var upcomingTrackIds: [String] {
        guard queueTrackIds.indices.contains(queueIndex) else { return [] }
        return Array(queueTrackIds.dropFirst(queueIndex + 1))
    }

    /// Sincroniza `queueTrackIds`/`queueIndex` desde el estado real del motor.
    func refreshQueue() {
        let state = playback.getPlaybackState()
        guard let queue = state["queue"] as? [String: Any] else { return }
        queueTrackIds = (queue["trackIds"] as? [String]) ?? []
        queueIndex = (queue["currentIndex"] as? Int) ?? 0
    }

    /// Salta a una canción que ya está en la cola sin reconstruirla.
    func playQueueTrack(id: String) { _ = playback.play(trackId: id) }

    func moveQueue(from source: IndexSet, to destination: Int) {
        var ids = upcomingTrackIds
        guard source.allSatisfy({ ids.indices.contains($0) }),
              destination >= 0, destination <= ids.count else { return }
        ids.move(fromOffsets: source, toOffset: destination)
        apply(event: "queueChanged", data: playback.reorderUpcomingTracks(ids))
    }

    func removeQueue(at offsets: IndexSet) {
        let upcoming = upcomingTrackIds
        let ids = offsets.compactMap { upcoming.indices.contains($0) ? upcoming[$0] : nil }
        removeFromQueue(ids: ids)
    }

    /// Agrega al final de la cola (o inicia reproducción si la cola está vacía).
    func addToQueue(_ ids: [String]) {
        let live = liveQueue()
        guard !live.ids.isEmpty else { play(ids.compactMap { track(id: $0) }, startAt: 0); return }
        apply(event: "queueChanged", data: playback.enqueueTracks(ids, playNext: false))
    }

    /// Inserta justo después de la canción actual.
    func playNext(_ ids: [String]) {
        let live = liveQueue()
        guard !live.ids.isEmpty else { play(ids.compactMap { track(id: $0) }, startAt: 0); return }
        apply(event: "queueChanged", data: playback.enqueueTracks(ids, playNext: true))
    }

    /// Quita canciones de la cola (nunca la que suena ahora).
    func removeFromQueue(ids: [String]) {
        apply(event: "queueChanged", data: playback.removeUpcomingTracks(ids))
    }

    /// Lee la cola viva del motor (fuente de verdad para las mutaciones).
    private func liveQueue() -> (ids: [String], index: Int) {
        let queue = playback.getPlaybackState()["queue"] as? [String: Any]
        return ((queue?["trackIds"] as? [String]) ?? queueTrackIds,
                (queue?["currentIndex"] as? Int) ?? queueIndex)
    }

    // MARK: Epicenter / DSP

    func setEpicenterEnabled(_ on: Bool) {
        epicenterEnabled = on
        updateDSP { $0.enabled = on }
        _ = playback.setEpicenterEnabled(on)
    }
    func setHeadphonesMode(_ on: Bool) {
        headphonesMode = on
        updateDSP { $0.headphones = on }
        UserDefaults.standard.set(on ? "headphones" : "car", forKey: "epicenterMode")
        _ = playback.setEpicenterMode(headphones: on)
    }
    func setIntensity(_ v: Double) {
        useManualEpicenter()
        intensity = v
        updateDSP { $0.intensity = v }
        _ = playback.setEpicenterParams(intensity: v, sweepFreq: nil, width: nil, balance: nil, volume: nil)
    }
    func setSweep(_ v: Double) {
        useManualEpicenter()
        sweepFreq = v
        updateDSP { $0.sweep = v }
        _ = playback.setEpicenterParams(intensity: nil, sweepFreq: v, width: nil, balance: nil, volume: nil)
    }
    func setWidth(_ v: Double) {
        useManualEpicenter()
        width = v
        updateDSP { $0.width = v }
        _ = playback.setEpicenterParams(intensity: nil, sweepFreq: nil, width: v, balance: nil, volume: nil)
    }
    func setBalance(_ v: Double) {
        useManualEpicenter()
        balance = v
        updateDSP { $0.balance = v }
        _ = playback.setEpicenterParams(intensity: nil, sweepFreq: nil, width: nil, balance: v, volume: nil)
    }
    func setVolume(_ v: Double) {
        useManualEpicenter()
        volume = v
        updateDSP { $0.volume = v }
        _ = playback.setEpicenterParams(intensity: nil, sweepFreq: nil, width: nil, balance: nil, volume: v)
    }

    private func useManualEpicenter() {
        if autoEpicenterEnabled { setAutoEpicenterEnabled(false) }
    }

    // MARK: EQ

    func setEqEnabled(_ on: Bool) {
        eqEnabled = on
        updateDSP { $0.eqEnabled = on }
        _ = playback.setEqEnabled(on)
    }
    func setEqBand(_ index: Int, _ gain: Double) {
        guard eqBands.indices.contains(index) else { return }
        if autoEqEnabled { setAutoEqEnabled(false) }
        eqBands[index] = gain
        updateDSP { $0.bands[index] = gain }
        _ = playback.setEqBand(index: index, gain: gain)
    }
    func resetEq() {
        if autoEqEnabled { setAutoEqEnabled(false) }
        eqBands = Array(repeating: 0, count: 31)
        _ = playback.resetEq()
        _ = playback.setPreamp(0)
        updateDSP { $0.bands = eqBands; $0.preamp = 0 }
    }
    func setPreamp(_ db: Double) {
        updateDSP { $0.preamp = db }
        _ = playback.setPreamp(dsp.preamp)
    }

    func selectPreset(_ preset: EQPreset) {
        if autoEqEnabled { setAutoEqEnabled(false) }
        guard preset.gains.count == 31 else { return }
        let gains = preset.gains.map { min(8, max(-8, $0)) }
        eqBands = gains
        eqEnabled = true
        updateDSP {
            $0.bands = gains
            $0.preamp = preset.effectivePreamp
            $0.eqEnabled = true
        }
        _ = playback.setEqPreset(name: preset.name, gains: gains)
        _ = playback.setPreamp(dsp.preamp)
        _ = playback.setEqEnabled(true)
    }

    private func updateDSP(_ edit: (inout DSPConfiguration) -> Void) {
        var next = dsp
        edit(&next)
        guard next != dsp else { return }
        dsp = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: DSPConfiguration.storageKey) }
    }

    /// Auto-EQ (pantalla Ecualizador): analiza cada canción y ajusta la curva. Independiente
    /// del ajuste automático de Epicenter. Nunca enciende el ecualizador por su cuenta.
    func setAutoEqEnabled(_ on: Bool) {
        autoEqEnabled = on
        UserDefaults.standard.set(on, forKey: "autoEqEnabled")
        apply(event: "playbackStateChanged", data: playback.setAutoEqEnabled(on))
    }

    func reanalyzeCurrentTrack() {
        apply(event: "playbackStateChanged", data: playback.reanalyzeCurrentTrack())
    }

    /// Ajuste automático (pantalla Epicenter): independiente del Auto-EQ del ecualizador.
    func setAutoEpicenterEnabled(_ on: Bool) {
        autoEpicenterEnabled = on
        UserDefaults.standard.set(on, forKey: "autoEpicenterEnabled")
        _ = playback.setAutoEpicenterEnabled(on)
        apply(event: "playbackStateChanged", data: playback.getPlaybackState())
    }

    /// Both switches share only the measured spectrum, never their processor controls.
    private func updateEngineAuto() {
        _ = playback.setAutoEqEnabled(autoEqEnabled)
        _ = playback.setAutoEpicenterEnabled(autoEpicenterEnabled)
    }

    // MARK: Effects

    func setReverbEnabled(_ on: Bool) {
        reverbEnabled = on
        updateDSP { $0.reverb = on }
        _ = playback.setReverbEnabled(on)
    }
    func setReverbAmount(_ v: Double) {
        reverbAmount = v
        updateDSP { $0.reverbAmount = v }
        _ = playback.setReverbAmount(v)
    }
    func setConcertHallEnabled(_ on: Bool) {
        concertHallEnabled = on
        updateDSP { $0.hall = on }
        _ = playback.setConcertHallEnabled(on)
    }
    func setConcertHallAmount(_ v: Double) {
        concertHallAmount = v
        updateDSP { $0.hallAmount = v }
        _ = playback.setConcertHallAmount(v)
    }

    // MARK: Reproducción (crossfade)

    func setCrossfadeEnabled(_ on: Bool) {
        crossfadeEnabled = on
        UserDefaults.standard.set(on, forKey: "crossfadeEnabled")
        updateCrossfade()
    }
    func setCrossfadeSeconds(_ s: Double) {
        crossfadeSeconds = s
        UserDefaults.standard.set(s, forKey: "crossfadeSeconds")
        updateCrossfade()
    }
    private func updateCrossfade() {
        _ = playback.setCrossfade(seconds: crossfadeEnabled ? crossfadeSeconds : 0)
    }

    // MARK: State loading

    private func loadDspState() {
        let s = playback.getPlaybackState()
        if let e = s["epicenter"] as? [String: Any] {
            epicenterEnabled = e["enabled"] as? Bool ?? false
            intensity = num(e["intensity"], 100); sweepFreq = num(e["sweepFreq"], 45)
            width = num(e["width"], 50); balance = num(e["balance"], 100); volume = num(e["volume"], 100)
        }
        if let q = s["eq"] as? [String: Any] {
            eqEnabled = q["enabled"] as? Bool ?? false
            if let bands = q["bands"] as? [Double], bands.count == 31 { eqBands = bands }
        }
        if let f = s["fx"] as? [String: Any] {
            reverbEnabled = f["reverbEnabled"] as? Bool ?? false; reverbAmount = num(f["reverbAmount"], 0)
            concertHallEnabled = f["concertHallEnabled"] as? Bool ?? false; concertHallAmount = num(f["concertHallAmount"], 0)
        }
        let defaults = UserDefaults.standard
        let stored = DSPConfiguration.load(defaults.data(forKey: DSPConfiguration.storageKey))
            ?? DSPConfiguration.fromGlobalPrototype(defaults.data(forKey: "fusion.global.controls"))
        if let stored {
            updateDSP { $0 = stored }
            epicenterEnabled = stored.enabled
            headphonesMode = stored.headphones
            intensity = stored.intensity
            sweepFreq = stored.sweep
            width = stored.width
            balance = stored.balance
            volume = stored.volume
            eqEnabled = stored.eqEnabled
            eqBands = stored.bands
            reverbEnabled = stored.reverb
            reverbAmount = stored.reverbAmount
            concertHallEnabled = stored.hall
            concertHallAmount = stored.hallAmount
        } else {
            headphonesMode = defaults.string(forKey: "epicenterMode") == "headphones"
            updateDSP {
                $0.enabled = epicenterEnabled
                $0.headphones = headphonesMode
                $0.intensity = intensity
                $0.sweep = sweepFreq
                $0.width = width
                $0.balance = balance
                $0.volume = volume
                $0.eqEnabled = eqEnabled
                $0.bands = eqBands
                $0.reverb = reverbEnabled
                $0.reverbAmount = reverbAmount
                $0.hall = concertHallEnabled
                $0.hallAmount = concertHallAmount
            }
        }
        _ = playback.setEpicenterMode(headphones: headphonesMode)
        _ = playback.setEpicenterParams(intensity: intensity, sweepFreq: sweepFreq, width: width, balance: balance, volume: volume)
        _ = playback.setEpicenterEnabled(epicenterEnabled)
        _ = playback.setEqBands(eqBands)
        _ = playback.setEqEnabled(eqEnabled)
        _ = playback.setPreamp(dsp.preamp)
        _ = playback.setReverbAmount(reverbAmount)
        _ = playback.setReverbEnabled(reverbEnabled)
        _ = playback.setConcertHallAmount(concertHallAmount)
        _ = playback.setConcertHallEnabled(concertHallEnabled)
        autoEqEnabled = UserDefaults.standard.bool(forKey: "autoEqEnabled")
        autoEpicenterEnabled = UserDefaults.standard.bool(forKey: "autoEpicenterEnabled")
        updateEngineAuto()
        crossfadeEnabled = UserDefaults.standard.bool(forKey: "crossfadeEnabled")
        if let s = UserDefaults.standard.object(forKey: "crossfadeSeconds") as? Double { crossfadeSeconds = s }
        updateCrossfade()
    }

    /// Canciones escuchadas recientemente (resueltas a modelos, en orden de recencia).
    func recentlyPlayedTracks() -> [NativeTrack] {
        LibraryStore.shared.recentlyPlayedIds.compactMap { repository.findTrack(id: $0) }
    }

    private func apply(event: String, data: [String: Any]) {
        if let revision = data["nativeRevision"] as? Int {
            guard revision >= lastNativeRevision else { return }
            lastNativeRevision = revision
        }
        if let status = data["autoEqStatus"] as? String { autoEqStatus = status }
        if let pcm = data["epicenterCustomProcessing"] as? Bool { customPath = pcm }
        let previousTrackId = currentTrackId
        if let value = data["isPlaying"] as? Bool { isPlaying = value }
        if let value = data["currentTime"] as? Double { currentTime = value }
        if let value = data["duration"] as? Double { duration = value }
        if let id = data["currentTrackId"] as? String { currentTrackId = id }
        if let track = (data["currentTrack"] ?? data["track"]) as? [String: Any] {
            title = track["title"] as? String ?? "—"
            artist = track["artist"] as? String ?? ""
            artworkPath = track["albumArtUri"] as? String
            if let id = track["id"] as? String { currentTrackId = id }
        }
        if let queue = data["queue"] as? [String: Any] {
            if let ids = queue["trackIds"] as? [String] { queueTrackIds = ids }
            if let idx = queue["currentIndex"] as? Int { queueIndex = idx }
            if let mode = queue["repeatMode"] as? String, let repeatValue = RepeatMode(rawValue: mode) { repeatMode = repeatValue }
        }
        // The native engine is also the source of truth for automatic changes.
        // Publish these values so the 31 faders and response curve move together.
        if let eq = data["eq"] as? [String: Any] {
            if let enabled = eq["enabled"] as? Bool { eqEnabled = enabled }
            if let bands = eq["bands"] as? [Double], bands.count == 31, bands != eqBands {
                eqBands = bands
            }
        }
        if event == "autoEqApplied", let gains = data["gains"] as? [Double], gains.count == 31 {
            eqBands = gains
        }
        if let epicenter = data["epicenter"] as? [String: Any] {
            if let enabled = epicenter["enabled"] as? Bool { epicenterEnabled = enabled }
            if let mode = epicenter["mode"] as? String { headphonesMode = mode == "headphones" }
            intensity = num(epicenter["intensity"], intensity)
            sweepFreq = num(epicenter["sweepFreq"], sweepFreq)
            width = num(epicenter["width"], width)
            balance = num(epicenter["balance"], balance)
            volume = num(epicenter["volume"], volume)
        }
        if let effects = data["fx"] as? [String: Any] {
            if let enabled = effects["reverbEnabled"] as? Bool { reverbEnabled = enabled }
            if let enabled = effects["concertHallEnabled"] as? Bool { concertHallEnabled = enabled }
            reverbAmount = num(effects["reverbAmount"], reverbAmount)
            concertHallAmount = num(effects["concertHallAmount"], concertHallAmount)
        }
        if let id = currentTrackId, id != previousTrackId {
            LibraryStore.shared.recordPlayed(id)
        }
        updateLikeCommandState()
    }

    private func num(_ v: Any?, _ d: Double) -> Double {
        (v as? Double) ?? (v as? NSNumber)?.doubleValue ?? d
    }
}

extension UIApplication {
    /// Top-most view controller of the active scene (used to present the import picker).
    var topViewController: UIViewController? {
        let scene = connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
