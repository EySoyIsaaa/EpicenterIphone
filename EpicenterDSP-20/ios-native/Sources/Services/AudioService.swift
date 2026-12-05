import Combine
import Foundation
import MediaPlayer
import SwiftUI   // move(fromOffsets:toOffset:) lo provee SwiftUI
import UIKit

/// Presentation facade that the SwiftUI layer talks to.
///
/// Build 26 (Global First): constructing this facade, browsing the library, navigating the
/// six tabs or editing DSP controls never creates the Local engine. The Local
/// `NativePlaybackController` (AVAudioEngine, DSP, buffers, session observers, Now Playing
/// and remote commands) is created only by an admitted transport intent (Play, queue start,
/// CarPlay). DSP edits go to `DSPParameterStore`; each engine applies them independently.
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

    /// User-facing reason why Local playback was refused (Tiempo real active, virtual
    /// output, lab). Shown once by RootView; cleared by the view.
    @Published var localNotice: String?

    var hasTrack: Bool { currentTrackId != nil }

    private let repository = NativeTrackRepository()
    private lazy var importer = NativeTrackImporter(repository: repository)
    private let store = DSPParameterStore.shared
    private let coordinator = AudioRouteCoordinator.shared
    /// Local engine; nil until the first admitted transport intent.
    private var local: NativePlaybackController?
    private var lastNativeRevision = -1

    private init() {
        #if DEBUG || EPICENTER_LAB
        LocalAudioLifecycle.shared.note("audioService")
        #endif
        refresh()
        loadDspState()
        store.$manual.assign(to: &$dsp)
        coordinator.localHooks = LocalEngineHooks(
            yieldForGlobal: { [weak self] recipe in self?.yieldLocal(for: recipe) ?? "local not created" },
            resumeMediaServices: { [weak self] in self?.resumeLocalMediaServices() },
            describe: { [weak self] in self?.localDescription ?? "not initialized" }
        )
    }

    // MARK: Local engine on demand

    var localEngineCreated: Bool { local != nil }

    /// The only place that creates the Local engine. Call it only for a transport intent
    /// that `admitsLocalTransport()` accepted (or from CarPlay, which is one).
    func localControllerForTransport() -> NativePlaybackController {
        if let local { return local }
        let controller = NativePlaybackController()
        local = controller
        controller.setEventEmitter { [weak self] event, data in
            Task { @MainActor in self?.apply(event: event, data: data) }
        }
        applyManualSettings(to: controller)
        if coordinator.isGlobalArmed {
            // CarPlay (or a test) asked for Local while Tiempo real owns the audio: keep the
            // new engine silent and its Now Playing / remote commands withdrawn until disarm.
            _ = controller.yieldForGlobal(stopIO: false, withdrawMedia: true, deactivate: false)
        } else {
            configureLikeCommand()
        }
        return controller
    }

    /// Admission for user transport actions. Global armed/active wins; Local stays silent
    /// and the user gets a clear instruction instead of an accidental activation.
    private func admitsLocalTransport() -> Bool {
        if coordinator.isGlobalArmed {
            localNotice = L("Tiempo real está activo. Desactívalo en la pestaña Tiempo real para reproducir tu biblioteca.",
                            "Live is on. Turn it off in the Live tab to play your library.")
            return false
        }
        return true
    }

    private func yieldLocal(for recipe: HandoffRecipe) -> String {
        guard let local else { return "local not created" }
        let report = local.yieldForGlobal(stopIO: recipe.stopIO, withdrawMedia: recipe.withdrawMedia,
                                          deactivate: recipe.deactivate)
        if recipe.withdrawMedia { setLocalFeedbackEnabled(false) }
        isPlaying = false
        showManualValues()
        return report
    }

    private func resumeLocalMediaServices() {
        guard let local else { return }
        local.resumeMediaServices()
        setLocalFeedbackEnabled(true)
    }

    private var localDescription: String {
        guard let local else { return "not initialized" }
        #if DEBUG || EPICENTER_LAB
        return local.localTransportDescription + " · " + local.mediaDescription + " likeTarget=\(likeCommandTarget != nil)"
        #else
        return "created"
        #endif
    }

    /// While Global owns the audio the controls show the manual configuration it renders
    /// (AutoEQ / AutoEpicenter are per-track Local overlays).
    private func showManualValues() {
        let manual = store.manual
        epicenterEnabled = manual.enabled
        headphonesMode = manual.headphones
        intensity = manual.intensity
        sweepFreq = manual.sweep
        width = manual.width
        balance = manual.balance
        volume = manual.volume
        eqEnabled = manual.eqEnabled
        eqBands = manual.bands
        reverbEnabled = manual.reverb
        reverbAmount = manual.reverbAmount
        concertHallEnabled = manual.hall
        concertHallAmount = manual.hallAmount
    }

    /// Current Local position without a synchronous hop to the playback queue while
    /// nothing is playing (and none at all before Local exists).
    func transportPosition() -> Double {
        guard isPlaying, let local else { return currentTime }
        return local.transportPosition()
    }

    // MARK: Corazón "me gusta" en pantalla bloqueada / Control Center / CarPlay

    /// Registra el comando de feedback "me gusta" del sistema. iOS lo muestra como corazón
    /// donde soporte comandos de feedback (CarPlay/Apple Watch seguro; Lock Screen/Control
    /// Center según versión). Se sincroniza con Favoritos.
    private var likeCommandTarget: Any?

    func setLocalFeedbackEnabled(_ enabled: Bool) {
        guard RoutingExperiment.active.usesLocalMedia, local != nil else { return }
        let command = MPRemoteCommandCenter.shared().likeCommand
        if let target = likeCommandTarget {
            command.removeTarget(target)
            command.isEnabled = false
            likeCommandTarget = nil
        }
        if enabled { configureLikeCommand() }
    }

    private func configureLikeCommand() {
        guard RoutingExperiment.active.usesLocalMedia, local != nil, likeCommandTarget == nil else { return }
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
        guard tracks.indices.contains(index), admitsLocalTransport() else { return }
        _ = localControllerForTransport().setQueueAndPlay(trackIds: tracks.map { $0.id }, startIndex: index)
    }
    func shuffleLibrary() {
        let tracks = repository.loadTracks(limit: 5000).shuffled()
        guard !tracks.isEmpty, admitsLocalTransport() else { return }
        _ = localControllerForTransport().setQueueAndPlay(trackIds: tracks.map { $0.id }, startIndex: 0)
    }
    /// Reproduce una colección concreta en orden aleatorio (artista, álbum, favoritos, playlist…).
    func playShuffled(_ tracks: [NativeTrack]) {
        let shuffled = tracks.shuffled()
        guard !shuffled.isEmpty, admitsLocalTransport() else { return }
        _ = localControllerForTransport().setQueueAndPlay(trackIds: shuffled.map { $0.id }, startIndex: 0)
    }
    func track(id: String) -> NativeTrack? { repository.findTrack(id: id) }
    func togglePlayPause() {
        if isPlaying { _ = local?.pause(); return }
        guard let local, admitsLocalTransport() else { return }
        _ = local.play()
    }
    func next() { _ = local?.next() }
    func previous() { _ = local?.previous() }
    func seek(to seconds: Double) { _ = local?.seek(seconds: seconds) }
    func cycleRepeat() {
        repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
        if let mode = NativeRepeatMode(rawValue: repeatMode.rawValue) { _ = local?.setRepeatMode(mode) }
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
        guard let local else { return }
        let state = local.getPlaybackState()
        guard let queue = state["queue"] as? [String: Any] else { return }
        queueTrackIds = (queue["trackIds"] as? [String]) ?? []
        queueIndex = (queue["currentIndex"] as? Int) ?? 0
    }

    /// Salta a una canción que ya está en la cola sin reconstruirla.
    func playQueueTrack(id: String) {
        guard let local, admitsLocalTransport() else { return }
        _ = local.play(trackId: id)
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        var ids = upcomingTrackIds
        guard source.allSatisfy({ ids.indices.contains($0) }),
              destination >= 0, destination <= ids.count else { return }
        ids.move(fromOffsets: source, toOffset: destination)
        guard let local else { return }
        apply(event: "queueChanged", data: local.reorderUpcomingTracks(ids))
    }

    func removeQueue(at offsets: IndexSet) {
        let upcoming = upcomingTrackIds
        let ids = offsets.compactMap { upcoming.indices.contains($0) ? upcoming[$0] : nil }
        removeFromQueue(ids: ids)
    }

    /// Agrega al final de la cola (o inicia reproducción si la cola está vacía).
    func addToQueue(_ ids: [String]) {
        let live = liveQueue()
        guard let local, !live.ids.isEmpty else { play(ids.compactMap { track(id: $0) }, startAt: 0); return }
        apply(event: "queueChanged", data: local.enqueueTracks(ids, playNext: false))
    }

    /// Inserta justo después de la canción actual.
    func playNext(_ ids: [String]) {
        let live = liveQueue()
        guard let local, !live.ids.isEmpty else { play(ids.compactMap { track(id: $0) }, startAt: 0); return }
        apply(event: "queueChanged", data: local.enqueueTracks(ids, playNext: true))
    }

    /// Quita canciones de la cola (nunca la que suena ahora).
    func removeFromQueue(ids: [String]) {
        guard let local else { return }
        apply(event: "queueChanged", data: local.removeUpcomingTracks(ids))
    }

    /// Lee la cola viva del motor (fuente de verdad para las mutaciones).
    private func liveQueue() -> (ids: [String], index: Int) {
        let queue = local?.getPlaybackState()["queue"] as? [String: Any]
        return ((queue?["trackIds"] as? [String]) ?? queueTrackIds,
                (queue?["currentIndex"] as? Int) ?? queueIndex)
    }

    // MARK: Epicenter / DSP

    func setEpicenterEnabled(_ on: Bool) {
        epicenterEnabled = on
        store.update { $0.enabled = on }
        _ = local?.setEpicenterEnabled(on)
    }
    func setHeadphonesMode(_ on: Bool) {
        headphonesMode = on
        store.update { $0.headphones = on }
        _ = local?.setEpicenterMode(headphones: on)
    }
    func setIntensity(_ v: Double) {
        useManualEpicenter()
        intensity = v
        store.update { $0.intensity = v }
        _ = local?.setEpicenterParams(intensity: v, sweepFreq: nil, width: nil, balance: nil, volume: nil)
    }
    func setSweep(_ v: Double) {
        useManualEpicenter()
        sweepFreq = v
        store.update { $0.sweep = v }
        _ = local?.setEpicenterParams(intensity: nil, sweepFreq: v, width: nil, balance: nil, volume: nil)
    }
    func setWidth(_ v: Double) {
        useManualEpicenter()
        width = v
        store.update { $0.width = v }
        _ = local?.setEpicenterParams(intensity: nil, sweepFreq: nil, width: v, balance: nil, volume: nil)
    }
    func setBalance(_ v: Double) {
        useManualEpicenter()
        balance = v
        store.update { $0.balance = v }
        _ = local?.setEpicenterParams(intensity: nil, sweepFreq: nil, width: nil, balance: v, volume: nil)
    }
    func setVolume(_ v: Double) {
        useManualEpicenter()
        volume = v
        store.update { $0.volume = v }
        _ = local?.setEpicenterParams(intensity: nil, sweepFreq: nil, width: nil, balance: nil, volume: v)
    }

    private func useManualEpicenter() {
        if autoEpicenterEnabled { setAutoEpicenterEnabled(false) }
    }

    // MARK: EQ

    func setEqEnabled(_ on: Bool) {
        eqEnabled = on
        store.update { $0.eqEnabled = on }
        _ = local?.setEqEnabled(on)
    }
    func setEqBand(_ index: Int, _ gain: Double) {
        guard eqBands.indices.contains(index) else { return }
        if autoEqEnabled { setAutoEqEnabled(false) }
        eqBands[index] = gain
        store.update { $0.bands[index] = gain }
        _ = local?.setEqBand(index: index, gain: gain)
    }
    func resetEq() {
        if autoEqEnabled { setAutoEqEnabled(false) }
        eqBands = Array(repeating: 0, count: 31)
        _ = local?.resetEq()
        _ = local?.setPreamp(0)
        store.update { $0.bands = eqBands; $0.preamp = 0 }
    }
    func setPreamp(_ db: Double) {
        store.update { $0.preamp = db }
        _ = local?.setPreamp(store.manual.preamp)
    }

    func selectPreset(_ preset: EQPreset) {
        if autoEqEnabled { setAutoEqEnabled(false) }
        guard preset.gains.count == 31 else { return }
        let gains = preset.gains.map { min(8, max(-8, $0)) }
        eqBands = gains
        eqEnabled = true
        store.update {
            $0.bands = gains
            $0.preamp = preset.effectivePreamp
            $0.eqEnabled = true
        }
        _ = local?.setEqPreset(name: preset.name, gains: gains)
        _ = local?.setPreamp(store.manual.preamp)
        _ = local?.setEqEnabled(true)
    }

    /// Auto-EQ (pantalla Ecualizador): analiza cada canción y ajusta la curva. Independiente
    /// del ajuste automático de Epicenter. Nunca enciende el ecualizador por su cuenta.
    func setAutoEqEnabled(_ on: Bool) {
        autoEqEnabled = on
        UserDefaults.standard.set(on, forKey: "autoEqEnabled")
        guard let local else {
            autoEqStatus = on ? "waitingForTrack" : "off"
            return
        }
        apply(event: "playbackStateChanged", data: local.setAutoEqEnabled(on))
    }

    func reanalyzeCurrentTrack() {
        guard let local else { return }
        apply(event: "playbackStateChanged", data: local.reanalyzeCurrentTrack())
    }

    /// Ajuste automático (pantalla Epicenter): independiente del Auto-EQ del ecualizador.
    func setAutoEpicenterEnabled(_ on: Bool) {
        autoEpicenterEnabled = on
        UserDefaults.standard.set(on, forKey: "autoEpicenterEnabled")
        guard let local else { return }
        _ = local.setAutoEpicenterEnabled(on)
        apply(event: "playbackStateChanged", data: local.getPlaybackState())
    }

    /// Both switches share only the measured spectrum, never their processor controls.
    private func updateEngineAuto(_ controller: NativePlaybackController) {
        _ = controller.setAutoEqEnabled(autoEqEnabled)
        _ = controller.setAutoEpicenterEnabled(autoEpicenterEnabled)
    }

    // MARK: Effects

    func setReverbEnabled(_ on: Bool) {
        reverbEnabled = on
        store.update { $0.reverb = on }
        _ = local?.setReverbEnabled(on)
    }
    func setReverbAmount(_ v: Double) {
        reverbAmount = v
        store.update { $0.reverbAmount = v }
        _ = local?.setReverbAmount(v)
    }
    func setConcertHallEnabled(_ on: Bool) {
        concertHallEnabled = on
        store.update { $0.hall = on }
        _ = local?.setConcertHallEnabled(on)
    }
    func setConcertHallAmount(_ v: Double) {
        concertHallAmount = v
        store.update { $0.hallAmount = v }
        _ = local?.setConcertHallAmount(v)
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
        _ = local?.setCrossfade(seconds: crossfadeEnabled ? crossfadeSeconds : 0)
    }

    // MARK: State loading

    /// Reads persisted preferences only. Never touches an engine.
    private func loadDspState() {
        showManualValues()
        let defaults = UserDefaults.standard
        autoEqEnabled = defaults.bool(forKey: "autoEqEnabled")
        autoEpicenterEnabled = defaults.bool(forKey: "autoEpicenterEnabled")
        autoEqStatus = autoEqEnabled ? "waitingForTrack" : "off"
        crossfadeEnabled = defaults.bool(forKey: "crossfadeEnabled")
        if let seconds = defaults.object(forKey: "crossfadeSeconds") as? Double { crossfadeSeconds = seconds }
    }

    /// Full manual snapshot for a newly created Local engine (same order as 20.0's launch).
    private func applyManualSettings(to controller: NativePlaybackController) {
        let manual = store.manual
        _ = controller.setEpicenterMode(headphones: manual.headphones)
        _ = controller.setEpicenterParams(intensity: manual.intensity, sweepFreq: manual.sweep, width: manual.width,
                                          balance: manual.balance, volume: manual.volume)
        _ = controller.setEpicenterEnabled(manual.enabled)
        _ = controller.setEqBands(manual.bands)
        _ = controller.setEqEnabled(manual.eqEnabled)
        _ = controller.setPreamp(manual.preamp)
        _ = controller.setReverbAmount(manual.reverbAmount)
        _ = controller.setReverbEnabled(manual.reverb)
        _ = controller.setConcertHallAmount(manual.hallAmount)
        _ = controller.setConcertHallEnabled(manual.hall)
        if let mode = NativeRepeatMode(rawValue: repeatMode.rawValue) { _ = controller.setRepeatMode(mode) }
        updateEngineAuto(controller)
        _ = controller.setCrossfade(seconds: crossfadeEnabled ? crossfadeSeconds : 0)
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
        if event == "playbackError", let code = data["code"] as? String,
           ["global_route_active", "virtual_output", "lab_active"].contains(code) {
            localNotice = data["message"] as? String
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
        coordinator.localStateChanged()
        // Late Local events must not overwrite the manual values Global is rendering.
        if coordinator.isGlobalArmed { showManualValues() }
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
