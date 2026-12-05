import AVFoundation
import Foundation

final class NativePlaybackController {
    /// Single Local playback controller. The phone UI and the CarPlay scene must drive the
    /// SAME engine, queue and Epicenter state. Build 26: it is created on demand by the
    /// presentation facade for a transport intent; reading this property IS such an intent
    /// (CarPlay, integration tests). Views never touch it.
    static var shared: NativePlaybackController { AudioService.shared.localControllerForTransport() }

    /// Recreated after a media services reset (the old AVAudioEngine is invalid then).
    private var engine = NativeAudioEngine()
    private let sessionManager = NativeAudioSessionManager()
    private let queueManager = NativeQueueManager()
    private let nowPlayingManager = RoutingExperiment.active.usesLocalMedia ? NowPlayingManager() : nil
    private let remoteCommandManager = RoutingExperiment.active.usesLocalMedia ? RemoteCommandManager.shared : nil
    private let repository: NativeTrackRepository
    private let queue = DispatchQueue(label: "com.epicenter.hifi.native-playback-controller")
    private var progressTimer: Timer?
    private var wasPlayingBeforeInterruption = false
    private var temporarilyFailedTrackIds = Set<String>()
    private var nativeRequestCounter = 0
    private var transitionCounter = 0
    private var isTransitioningTrack = false
    private var activeTransitionRequestId: String?
    private var activeTransitionSource: String?
    private var activeTransitionStartedAt: Date?
    private let analysisQueue = DispatchQueue(label: "com.epicenter.hifi.auto-eq", qos: .utility)
    private var autoEqEnabled = false
    private var autoEpicenterEnabled = false
    private var manualEqGains: [Double]?
    private var manualEpicenterParams: [String: Any]?
    private var analysisInFlight: [String: UUID] = [:]
    private var autoEqStatus = "off"
    private var eventRevision = 0
    private var crossfadeSeconds: Double = 0
    private var didFadeOutForCurrentTrack = false

    var eventEmitter: ((String, [String: Any]) -> Void)?

    /// Analysis and cache used by AutoEQ / AutoEpicenter. Injectable so the decision logic
    /// can be tested deterministically (no real analysis time, no shared cache). Set it
    /// before the first track is loaded.
    struct AutoAnalysisDependencies {
        var analyzeWindows: (AVAudioPCMBuffer) -> NativeAudioAnalysis?
        var analyzeFile: (URL) -> NativeAudioAnalysis?
        var cached: (String) -> NativeAudioAnalysis?
        var save: (NativeAudioAnalysis, String) -> Void

        static let live = AutoAnalysisDependencies(
            analyzeWindows: { EpicenterAutoEQAnalyzer.analyze(sampledWindows: $0) },
            analyzeFile: { EpicenterAutoEQAnalyzer.analyze(fileURL: $0) },
            cached: { AutoEQStore.shared.analysis(forStableId: $0) },
            save: { AutoEQStore.shared.save(analysis: $0, forStableId: $1) }
        )
    }
    var autoAnalysis = AutoAnalysisDependencies.live

    init(repository: NativeTrackRepository = NativeTrackRepository()) {
        self.repository = repository
        #if DEBUG || EPICENTER_LAB
        LocalAudioLifecycle.shared.note("controller")
        #endif
        installEngineCallbacks()
        sessionManager.onInterruptionBegan = { [weak self] in
            self?.handleInterruptionBegan()
        }
        sessionManager.onInterruptionEnded = { [weak self] in
            self?.handleInterruptionEnded()
        }
        sessionManager.onRouteChanged = { [weak self] reason in
            self?.handleRouteChanged(reason: reason)
        }
        sessionManager.onMediaServicesReset = { [weak self] in
            self?.handleMediaServicesReset()
        }
        configureRemoteCommands()
    }

    private func installEngineCallbacks() {
        engine.onTrackFinished = { [weak self] track in
            self?.handleTrackFinished(track)
        }
    }

    private var sourceSuspended = false
    var isTransportSuspended: Bool { queue.sync { sourceSuspended } }
    var ownsAudioSession: Bool { queue.sync { sessionManager.ownsSession } }

    /// Hands audio to Global (or the PCM lab) following the handoff recipe. Track, queue,
    /// position, repeat mode and pause state are preserved; nothing resumes by itself.
    /// S: stop hardware I/O (else pause only, as build 25). M: withdraw Now Playing and
    /// remote commands. D: deactivate the session. Ownership is always released.
    func yieldForGlobal(stopIO: Bool, withdrawMedia: Bool, deactivate: Bool) -> String {
        queue.sync {
            var steps: [String] = []
            sourceSuspended = true
            let position = engine.currentTimeSeconds()
            if stopIO {
                engine.stopIO()
                steps.append("S:stopIO")
            } else {
                engine.pause()
                steps.append("pause")
            }
            stopProgressTimer()
            wasPlayingBeforeInterruption = false
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            if withdrawMedia {
                remoteCommandManager?.detach()
                nowPlayingManager?.clear()
                steps.append("M:withdrawn")
            }
            steps.append((deactivate ? "D:" : "noD:") + sessionManager.yieldOwnership(deactivate: deactivate))
            steps.append(String(format: "position=%.2f", position))
            return steps.joined(separator: " ")
        }
    }

    /// Global or the lab released the session: reattach Local media services for the
    /// paused track. Never resumes audio; the next Play goes through admission again.
    func resumeMediaServices() {
        queue.sync {
            guard sourceSuspended else { return }
            sourceSuspended = false
            configureRemoteCommands()
            if let id = engine.currentTrackId, let track = repository.findTrack(id: id) {
                updateNowPlayingMetadata(for: track, from: engine.playbackState(), playbackRate: 0)
            }
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
        }
    }

    func setEventEmitter(_ emitter: @escaping (String, [String: Any]) -> Void) {
        eventEmitter = emitter
    }

    func setQueue(trackIds: [String], startIndex: Int) -> [String: Any] {
        queue.sync {
            print("[NativeQueue] setQueue count=\(trackIds.count) startIndex=\(startIndex)")
            queueManager.setQueue(trackIds: trackIds, startIndex: startIndex)
            temporarilyFailedTrackIds.removeAll()
            print("[NativeQueue] currentIndex=\(self.queueManager.currentIndex) currentTrackId=\(self.queueManager.currentTrackId ?? "nil")")
            let response: [String: Any] = [
                "status": "ok",
                "queue": queueManager.dictionary,
            ]
            emit("queueChanged", response)
            return response
        }
    }

    func enqueueTracks(_ trackIds: [String], playNext: Bool) -> [String: Any] {
        queue.sync {
            queueManager.enqueue(trackIds, playNext: playNext)
            temporarilyFailedTrackIds.subtract(trackIds)
            let state = engine.playbackState(queue: queueManager.dictionary)
            emit("queueChanged", state)
            return state
        }
    }

    func reorderUpcomingTracks(_ trackIds: [String]) -> [String: Any] {
        queue.sync {
            queueManager.reorderUpcoming(trackIds)
            let state = engine.playbackState(queue: queueManager.dictionary)
            emit("queueChanged", state)
            return state
        }
    }

    func removeUpcomingTracks(_ trackIds: [String]) -> [String: Any] {
        queue.sync {
            queueManager.removeUpcoming(trackIds)
            let state = engine.playbackState(queue: queueManager.dictionary)
            emit("queueChanged", state)
            return state
        }
    }

    /// Atomically installs a queue and starts its selected track on the controller's
    /// serial queue. This prevents a bridge race where `play(trackId:)` could run before
    /// a large library queue had finished crossing from JavaScript.
    func setQueueAndPlay(trackIds: [String], startIndex: Int) -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            let requestId = nextRequestId(prefix: "native-queue-play")
            let previousTrackIds = queueManager.trackIds
            let previousCurrentIndex = queueManager.currentIndex
            let previousFailedTrackIds = temporarilyFailedTrackIds

            // Normalize and resolve the requested entry without touching the active
            // queue. A missing/unready file must not replace the queue that may still
            // be playing while JavaScript correctly keeps its previous snapshot.
            let proposedQueue = NativeQueueManager()
            proposedQueue.setQueue(trackIds: trackIds, startIndex: startIndex)
            guard let selectedTrackId = proposedQueue.currentTrackId else {
                return playbackErrorResponse(
                    code: "empty_queue",
                    message: "No track is queued",
                    requestId: requestId,
                    shouldEmit: false
                )
            }

            temporarilyFailedTrackIds.removeAll()
            guard let selectedTrack = repository.findTrack(id: selectedTrackId),
                  validateStandaloneTrack(selectedTrack, requestId: requestId) else {
                temporarilyFailedTrackIds = previousFailedTrackIds
                return playbackErrorResponse(
                    code: "no_playable_tracks",
                    message: "Selected track is not playable",
                    trackId: selectedTrackId,
                    requestId: requestId,
                    shouldEmit: false
                )
            }

            queueManager.setQueue(
                trackIds: proposedQueue.trackIds,
                startIndex: proposedQueue.currentIndex
            )

            beginTransition(requestId: requestId, source: "set-queue-and-play")
            defer { endTransition(requestId: requestId, reason: "set-queue-and-play-finished") }
            let result = loadTrack(
                selectedTrack,
                at: queueManager.currentIndex,
                requestId: requestId,
                shouldRestartLoadedTrack: true,
                skipOnFailure: true
            )

            if isSuccessfulPlaybackResponse(result) {
                emit("queueChanged", [
                    "status": "ok",
                    "queue": queueManager.dictionary,
                ])
                return result
            }

            // Loading may fail after AVAudioEngine has already stopped the previous
            // decoder. Restore the controller queue anyway so native and JavaScript
            // never disagree about its contents; the emitted state truthfully reports
            // that playback is now stopped and can be retried.
            queueManager.setQueue(
                trackIds: previousTrackIds,
                startIndex: previousCurrentIndex
            )
            temporarilyFailedTrackIds = previousFailedTrackIds
            emit("queueChanged", [
                "status": "ok",
                "queue": queueManager.dictionary,
            ])
            let restoredState = engine.playbackState(queue: queueManager.dictionary)
            emit("playbackStateChanged", restoredState)
            return result
        }
    }

    func play(trackId: String? = nil) -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            let requestId = nextRequestId(prefix: "native-play")
            if isTransitioningTrack, !transitionLockExpired() {
                let active = activeTransitionRequestId ?? "nil"
                print("[NativeQueue] ignored play while transitioning requestId=\(requestId) activeRequestId=\(active)")
                return ["status": "ignored", "requestId": requestId, "activeRequestId": active]
            }
            beginTransition(requestId: requestId, source: "play")
            defer { endTransition(requestId: requestId, reason: "play-finished") }

            if let trackId = trackId?.nilIfBlank {
                if let queuedIndex = queueManager.trackIds.firstIndex(of: trackId) {
                    guard let track = validateCandidate(index: queuedIndex, requestId: requestId) else {
                        return playbackErrorResponse(code: "no_playable_tracks", message: "Requested track is not playable", trackId: trackId, requestId: requestId)
                    }
                    return loadTrack(track, at: queuedIndex, requestId: requestId, shouldRestartLoadedTrack: false, skipOnFailure: true)
                }
                guard let track = repository.findTrack(id: trackId) else {
                    print("[NativePlaybackController] reject reason=track_not_found requestId=\(requestId) trackId=\(trackId)")
                    return playbackErrorResponse(code: "track_not_found", message: "Track was not found", trackId: trackId, requestId: requestId)
                }
                guard validateStandaloneTrack(track, requestId: requestId) else {
                    return playbackErrorResponse(code: "no_playable_tracks", message: "Requested track is not playable", trackId: trackId, requestId: requestId)
                }
                return loadTrack(track, at: 0, requestId: requestId, shouldRestartLoadedTrack: false, skipOnFailure: true, replaceQueueOnSuccess: [track.id])
            }

            guard let requestedTrackId = queueManager.currentTrackId,
                  let index = queueManager.trackIds.firstIndex(of: requestedTrackId) else {
                return playbackErrorResponse(code: "empty_queue", message: "No track is queued", requestId: requestId)
            }
            guard let track = validateCandidate(index: index, requestId: requestId) else {
                return playbackErrorResponse(code: "no_playable_tracks", message: "Queued track is not playable", trackId: requestedTrackId, requestId: requestId)
            }
            return loadTrack(track, at: index, requestId: requestId, shouldRestartLoadedTrack: false, skipOnFailure: true)
        }
    }

    func pause() -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            engine.pause()
            stopProgressTimer()
            let state = engine.playbackState(queue: queueManager.dictionary)
            updateNowPlayingPlayback(from: state, playbackRate: 0, force: true)
            emit("playbackStateChanged", state)
            return state
        }
    }

    func seek(seconds: Double) -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            do {
                try engine.seek(to: seconds)
                let state = engine.playbackState(queue: queueManager.dictionary)
                updateNowPlayingPlayback(from: state, playbackRate: engine.isCurrentlyPlaying ? 1 : 0, force: true)
                emit("progressChanged", state)
                emit("playbackStateChanged", state)
                startProgressTimerIfNeeded()
                return state
            } catch {
                return playbackErrorResponse(code: "seek_failed", message: error.localizedDescription)
            }
        }
    }

    func stop() -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            engine.stop(clearTrack: false)
            sessionManager.deactivateIfPossible(keepActiveForQueue: queueManager.currentTrackId != nil)
            stopProgressTimer()
            let state = engine.playbackState(queue: queueManager.dictionary)
            nowPlayingManager?.updateStopped(elapsedTime: state["currentTime"] as? Double ?? 0)
            emit("playbackStateChanged", state)
            return state
        }
    }

    func next(source: String = "bridge", requestId suppliedRequestId: String? = nil) -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            let requestId = suppliedRequestId?.nilIfBlank ?? nextRequestId(prefix: "native-next")
            print("[NativeQueue] manual next requested requestId=\(requestId) source=\(source)")
            return performManualTransition(direction: .next, source: source, requestId: requestId)
        }
    }

    func previous(source: String = "bridge", requestId suppliedRequestId: String? = nil) -> [String: Any] {
        queue.sync {
            guard !sourceSuspended else { return ["status":"ignored"] }
            let requestId = suppliedRequestId?.nilIfBlank ?? nextRequestId(prefix: "native-previous")
            print("[NativeQueue] manual previous requested requestId=\(requestId) source=\(source)")
            return performManualTransition(direction: .previous, source: source, requestId: requestId)
        }
    }

    #if DEBUG || EPICENTER_LAB
    var mediaDescription: String {
        queue.sync {
            "remote=\(remoteCommandManager?.registered == true) nowPlaying=\(nowPlayingManager?.hasPublishedInfo == true) observers=installed"
        }
    }
    var localTransportDescription: String {
        queue.sync { "suspended=\(sourceSuspended) playing=\(engine.isCurrentlyPlaying) running=\(engine.graphRunning)" }
    }
    #endif

    func transportPosition() -> Double { queue.sync {engine.currentTimeSeconds()} }

    func getPlaybackState() -> [String: Any] {
        queue.sync {
            automaticPlaybackState()
        }
    }

    private func automaticPlaybackState() -> [String: Any] {
        var state = engine.playbackState(queue: queueManager.dictionary)
        state["autoEqStatus"] = autoEqStatus
        state["nativeRevision"] = eventRevision
        return state
    }

    func setRepeatMode(_ mode: NativeRepeatMode) -> [String: Any] {
        queue.sync {
            queueManager.setRepeatMode(mode)
            let state = engine.playbackState(queue: queueManager.dictionary)
            emit("queueChanged", state)
            emit("playbackStateChanged", state)
            return state
        }
    }

    func setEpicenterEnabled(_ enabled: Bool) -> [String: Any] {
        queue.sync {
            if !enabled { restoreManualEpicenter() }
            let response = engine.setEpicenterEnabled(enabled)
            if enabled { triggerAutoEQIfEnabled() }
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setEpicenterMode(headphones: Bool) -> [String: Any] {
        queue.sync {
            restoreManualEpicenter()
            let response = engine.setEpicenterMode(headphones: headphones)
            triggerAutoEQIfEnabled()
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setEpicenterParams(intensity: Double?, sweepFreq: Double?, width: Double?, balance: Double?, volume: Double?) -> [String: Any] {
        queue.sync {
            let response = engine.setEpicenterParams(
                intensity: intensity,
                sweepFreq: sweepFreq,
                width: width,
                balance: balance,
                volume: volume
            )
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }


    func setPreamp(_ db: Double) -> [String: Any] {
        queue.sync {
            let result = engine.setPreamp(db)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return result
        }
    }

    func setEqEnabled(_ enabled: Bool) -> [String: Any] {
        queue.sync {
            if !enabled { restoreManualEQ() }
            let response = engine.setEqEnabled(enabled)
            triggerAutoEQIfEnabled(forceRefresh: enabled && autoEqEnabled)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setEqBand(index: Int, gain: Double) -> [String: Any] {
        queue.sync {
            let response = engine.setEqBand(index: index, gain: gain)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setEqBands(_ gains: [Double]) -> [String: Any] {
        queue.sync {
            let response = engine.setEqBands(gains)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setEqPreset(name: String?, gains: [Double]) -> [String: Any] {
        queue.sync {
            let response = engine.setEqPreset(name: name, gains: gains)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func resetEq() -> [String: Any] {
        queue.sync {
            let response = engine.resetEq()
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setAutoEqEnabled(_ enabled: Bool) -> [String: Any] {
        queue.sync {
            autoEqEnabled = enabled
            print("[AutoEQ] enabled=\(enabled)")
            if enabled {
                // Applying to the currently loaded song must not depend on the
                // next track transition or an old cached result.
                triggerAutoEQIfEnabled(forceRefresh: true)
            } else {
                restoreManualEQ()
                updateAutoEQStatus("off")
            }
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return automaticPlaybackState()
        }
    }

    func setAutoEpicenterEnabled(_ enabled: Bool) -> [String: Any] {
        queue.sync {
            autoEpicenterEnabled = enabled
            if enabled { triggerAutoEQIfEnabled(forceRefresh: true) }
            else { restoreManualEpicenter() }
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return ["status": "ok", "autoEpicenterEnabled": enabled]
        }
    }

    func reanalyzeCurrentTrack() -> [String: Any] {
        queue.sync {
            triggerAutoEQIfEnabled(forceRefresh: true)
            return automaticPlaybackState()
        }
    }

    /// Crossfade: fundido del volumen maestro entre canciones. 0 = desactivado (sin tocar nada).
    func setCrossfade(seconds: Double) -> [String: Any] {
        queue.sync {
            crossfadeSeconds = max(0, seconds)
            if crossfadeSeconds <= 0 { engine.resetMasterVolume() }
            print("[Crossfade] seconds=\(crossfadeSeconds)")
            return ["status": "ok", "crossfadeSeconds": crossfadeSeconds]
        }
    }

    func setReverbEnabled(_ enabled: Bool) -> [String: Any] {
        queue.sync {
            let response = engine.setReverbEnabled(enabled)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setReverbAmount(_ amount: Double) -> [String: Any] {
        queue.sync {
            let response = engine.setReverbAmount(amount)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setConcertHallEnabled(_ enabled: Bool) -> [String: Any] {
        queue.sync {
            let response = engine.setConcertHallEnabled(enabled)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func setConcertHallAmount(_ amount: Double) -> [String: Any] {
        queue.sync {
            let response = engine.setConcertHallAmount(amount)
            emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
            return response
        }
    }

    func notImplementedResponse(_ method: String) -> [String: Any] {
        ["status": NativeAudioStubStatus.notImplemented.rawValue, "method": method]
    }

    private enum TransitionDirection: String {
        case next
        case previous
    }

    private func playCurrentTrack(requestedTrackId: String, shouldRestartLoadedTrack: Bool, skipOnFailure: Bool = true, requestId: String? = nil) -> [String: Any] {
        guard let track = repository.findTrack(id: requestedTrackId) else {
            print("[NativePlaybackController] reject reason=track_not_found id=\(requestedTrackId)")
            return playbackErrorResponse(code: "track_not_found", message: "Track was not found", trackId: requestedTrackId, requestId: requestId)
        }
        let index = queueManager.trackIds.firstIndex(of: requestedTrackId) ?? queueManager.currentIndex
        let id = requestId ?? nextRequestId(prefix: "native-play")
        return loadTrack(track, at: index, requestId: id, shouldRestartLoadedTrack: shouldRestartLoadedTrack, skipOnFailure: skipOnFailure)
    }

    private func performManualTransition(direction: TransitionDirection, source: String, requestId: String) -> [String: Any] {
        if isTransitioningTrack, !transitionLockExpired() {
            let active = activeTransitionRequestId ?? "nil"
            print("[NativeQueue] ignored \(direction.rawValue) while transitioning requestId=\(requestId) activeRequestId=\(active)")
            return ["status": "ignored", "requestId": requestId, "activeRequestId": active]
        }
        beginTransition(requestId: requestId, source: source)
        defer { endTransition(requestId: requestId, reason: "manual-transition-finished") }

        print("[NativeQueue] \(direction.rawValue) ENTER requestId=\(requestId) source=\(source) transitionCounter=\(transitionCounter) currentIndex=\(queueManager.currentIndex) currentTrackId=\(queueManager.currentTrackId ?? "nil") queueCount=\(queueManager.trackIds.count)")
        guard !queueManager.trackIds.isEmpty else {
            print("[NativeQueue] abort queue empty")
            return playbackErrorResponse(code: "empty_queue", message: "No track is queued", requestId: requestId)
        }
        guard queueManager.currentIndex >= 0, queueManager.currentIndex < queueManager.trackIds.count else {
            print("[NativeQueue] abort index out of range currentIndex=\(queueManager.currentIndex) count=\(queueManager.trackIds.count)")
            return playbackErrorResponse(code: "queue_index_out_of_range", message: "Queue index is out of range", requestId: requestId)
        }

        let indices: [Int]
        switch direction {
        case .next:
            // Repeat-one affects natural completion only. A manual skip must still
            // advance, just like the controls in full-size music players.
            indices = queueManager.nextCandidateIndices(wrapping: queueManager.repeatMode != .off)
        case .previous:
            indices = queueManager.previousCandidateIndices(wrapping: queueManager.repeatMode != .off)
        }

        guard !indices.isEmpty else {
            if direction == .previous {
                do {
                    try engine.seek(to: 0)
                    let state = engine.playbackState(queue: queueManager.dictionary)
                    updateNowPlayingPlayback(from: state, playbackRate: engine.isCurrentlyPlaying ? 1 : 0, force: true)
                    emit("progressChanged", state)
                    print("[NativeQueue] previous EXIT requestId=\(requestId)")
                    return state
                } catch {
                    return playbackErrorResponse(code: "queue_start", message: "No previous track is available", requestId: requestId)
                }
            }
            print("[NativeQueue] next reached queue end requestId=\(requestId)")
            var state = engine.playbackState(queue: queueManager.dictionary)
            state["requestId"] = requestId
            state["queueBoundary"] = "end"
            return state
        }

        for index in indices {
            let candidateId = queueManager.trackIds[index]
            print("[NativeQueue] \(direction.rawValue) candidate requestId=\(requestId) nextIndex=\(index) candidateId=\(candidateId)")
            guard let track = validateCandidate(index: index, requestId: requestId) else { continue }
            let result = loadTrack(track, at: index, requestId: requestId, shouldRestartLoadedTrack: true, skipOnFailure: true)
            print("[NativeQueue] \(direction.rawValue) EXIT requestId=\(requestId)")
            return result
        }

        return playbackErrorResponse(code: "no_playable_tracks", message: "No playable track candidate is available", requestId: requestId)
    }

    private func validateCandidate(index: Int, requestId: String) -> NativeTrack? {
        guard index >= 0, index < queueManager.trackIds.count else {
            print("[NativePlaybackController] reject reason=queue_index_out_of_range requestId=\(requestId) index=\(index)")
            return nil
        }
        let trackId = queueManager.trackIds[index]
        guard !temporarilyFailedTrackIds.contains(trackId) else {
            print("[NativeQueue] skipping failed track id=\(trackId)")
            return nil
        }
        guard let track = repository.findTrack(id: trackId) else {
            print("[NativePlaybackController] reject reason=track_not_found requestId=\(requestId) trackId=\(trackId)")
            temporarilyFailedTrackIds.insert(trackId)
            return nil
        }
        guard track.optimizationStatus == "ready" else {
            print("[NativePlaybackController] reject reason=optimization_not_ready requestId=\(requestId) trackId=\(trackId) status=\(track.optimizationStatus) error=\(track.optimizationError ?? "nil")")
            temporarilyFailedTrackIds.insert(trackId)
            return nil
        }
        guard let playbackUrl = track.playbackUrl, !playbackUrl.isEmpty else {
            print("[NativePlaybackController] reject reason=playback_url_missing requestId=\(requestId) trackId=\(trackId)")
            temporarilyFailedTrackIds.insert(trackId)
            return nil
        }
        let info = playbackFileInfo(path: playbackUrl)
        guard info.exists, info.size > 0 else {
            print("[NativePlaybackController] reject reason=playback_file_missing requestId=\(requestId) trackId=\(trackId) path=\(playbackUrl) exists=\(info.exists) size=\(info.size)")
            temporarilyFailedTrackIds.insert(trackId)
            return nil
        }
        return track
    }

    private func validateStandaloneTrack(_ track: NativeTrack, requestId: String) -> Bool {
        guard !temporarilyFailedTrackIds.contains(track.id) else {
            print("[NativeQueue] skipping failed standalone track id=\(track.id)")
            return false
        }
        guard track.optimizationStatus == "ready" else {
            print("[NativePlaybackController] reject reason=optimization_not_ready requestId=\(requestId) trackId=\(track.id) status=\(track.optimizationStatus) error=\(track.optimizationError ?? "nil")")
            temporarilyFailedTrackIds.insert(track.id)
            return false
        }
        guard let playbackUrl = track.playbackUrl, !playbackUrl.isEmpty else {
            print("[NativePlaybackController] reject reason=playback_url_missing requestId=\(requestId) trackId=\(track.id)")
            temporarilyFailedTrackIds.insert(track.id)
            return false
        }
        let info = playbackFileInfo(path: playbackUrl)
        guard info.exists, info.size > 0 else {
            print("[NativePlaybackController] reject reason=playback_file_missing requestId=\(requestId) trackId=\(track.id) path=\(playbackUrl) exists=\(info.exists) size=\(info.size)")
            temporarilyFailedTrackIds.insert(track.id)
            return false
        }
        return true
    }

    private func loadTrack(_ track: NativeTrack, at index: Int, requestId: String, shouldRestartLoadedTrack: Bool, skipOnFailure: Bool, replaceQueueOnSuccess: [String]? = nil) -> [String: Any] {
        print("[NativePlaybackController] will load id=\(track.id) title=\(track.title) optimizationStatus=\(track.optimizationStatus) playbackUrl=\(track.playbackUrl ?? "nil") optimizedUrl=\(track.optimizedUrl ?? "nil") originalUrl=\(track.originalUrl ?? track.sourceUri)")
        print("[NativePlaybackController] load requestId=\(requestId) trackId=\(track.id)")
        let info = playbackFileInfo(path: track.playbackUrl)
        print("[NativePlaybackController] playback file exists \(info.exists) size=\(info.size)")

        guard track.optimizationStatus == "ready" else {
            print("[NativePlaybackController] reject reason=optimization_not_ready requestId=\(requestId) trackId=\(track.id)")
            return handlePlaybackFailure(code: "optimization_not_ready", message: track.optimizationError ?? "Track optimization is not ready", trackId: track.id, originalRequestId: requestId, skipOnFailure: skipOnFailure)
        }
        guard let playbackUrl = track.playbackUrl, !playbackUrl.isEmpty else {
            print("[NativePlaybackController] reject reason=playback_url_missing requestId=\(requestId) trackId=\(track.id)")
            return handlePlaybackFailure(code: "playback_url_missing", message: "Track playbackUrl is missing", trackId: track.id, originalRequestId: requestId, skipOnFailure: skipOnFailure)
        }
        guard info.exists, info.size > 0 else {
            print("[NativePlaybackController] reject reason=playback_file_missing requestId=\(requestId) trackId=\(track.id)")
            return handlePlaybackFailure(code: "playback_file_missing", message: "Track playback file is missing", trackId: track.id, originalRequestId: requestId, skipOnFailure: skipOnFailure)
        }

        // Ownership and route safety are decided by the session authority BEFORE any
        // category or activation request (build 25 activated first and checked after).
        // A rejection is not a track failure: never mark the track failed or skip.
        do {
            try sessionManager.activate()
        } catch let rejection as LocalSessionError {
            print("[NativePlaybackController] reject reason=\(rejection.code) requestId=\(requestId)")
            return playbackErrorResponse(code: rejection.code, message: rejection.localizedDescription,
                                         trackId: track.id, requestId: requestId)
        } catch {
            print("[NativePlaybackController] session activation failed requestId=\(requestId) error=\(error.localizedDescription)")
            return playbackErrorResponse(code: "session_activation_failed", message: error.localizedDescription,
                                         trackId: track.id, requestId: requestId)
        }
        // iOS may change the port while activating: re-verify before rendering anything.
        guard !EpicenterGlobalRoute.isSelected else {
            sessionManager.deactivateIfPossible()
            return playbackErrorResponse(code: "virtual_output",
                message: "Selecciona una salida física para usar el DSP local.",
                trackId: track.id, requestId: requestId)
        }

        do {
            let shouldLoadTrack = shouldRestartLoadedTrack || engine.currentTrackId != track.id || replaceQueueOnSuccess != nil
            if shouldLoadTrack {
                restoreManualEQ()
                restoreManualEpicenter()
                try engine.load(track: track)
                if let replacementQueue = replaceQueueOnSuccess {
                    queueManager.setQueue(trackIds: replacementQueue, startIndex: index)
                } else {
                    queueManager.setCurrentIndex(index)
                }
                let loadedState = engine.playbackState(queue: queueManager.dictionary)
                updateNowPlayingMetadata(for: track, from: loadedState, playbackRate: 0)
                print("[NativePlaybackController] currentTrackChanged requestId=\(requestId) trackId=\(track.id) index=\(index)")
                emit("currentTrackChanged", ["status": "ok", "requestId": requestId, "track": track.dictionary])
            }
            // Actually start playback. Without this, load() leaves the engine paused
            // (isPlaying == false) and the source node renders silence, so a skipped
            // track is "selected" but never audible.
            try engine.play()
            didFadeOutForCurrentTrack = false
            if crossfadeSeconds > 0 {
                engine.fadeInMaster(seconds: min(crossfadeSeconds, 2.0))
            } else {
                engine.resetMasterVolume()
            }
            temporarilyFailedTrackIds.remove(track.id)
            var state = engine.playbackState(queue: queueManager.dictionary)
            state["requestId"] = requestId
            updateNowPlayingPlayback(from: state, playbackRate: 1, force: true)
            emit("playbackStateChanged", state.merging(["requestId": requestId]) { current, _ in current })
            startProgressTimerIfNeeded()
            triggerAutoEQIfEnabled()
            return state.merging(["requestId": requestId]) { current, _ in current }
        } catch let error as NativeAudioEngine.EngineError {
            stopProgressTimer()
            print("[NativePlaybackController] reject reason=\(error.errorCode) requestId=\(requestId) trackId=\(track.id) error=\(error.localizedDescription)")
            return handlePlaybackFailure(code: error.errorCode, message: error.localizedDescription, trackId: track.id, originalRequestId: requestId, skipOnFailure: skipOnFailure)
        } catch {
            stopProgressTimer()
            print("[NativePlaybackController] reject reason=decode_failed requestId=\(requestId) trackId=\(track.id) error=\(error.localizedDescription)")
            return handlePlaybackFailure(code: "decode_failed", message: error.localizedDescription, trackId: track.id, originalRequestId: requestId, skipOnFailure: skipOnFailure)
        }
    }

    private func handlePlaybackFailure(code: String, message: String, trackId: String, originalRequestId: String, skipOnFailure: Bool) -> [String: Any] {
        temporarilyFailedTrackIds.insert(trackId)
        let failureResponse = playbackErrorResponse(code: code, message: message, trackId: trackId, requestId: originalRequestId)
        guard skipOnFailure else { return failureResponse }
        print("[NativeQueue] failure skip requested originalRequestId=\(originalRequestId) failedTrackId=\(trackId)")
        while let recovery = recoveryCandidate(
            after: trackId,
            originalRequestId: originalRequestId,
            wrapping: queueManager.repeatMode == .all,
            allowSameTrack: false
        ) {
            print("[NativeQueue] skip failed track originalRequestId=\(originalRequestId) failedTrackId=\(trackId) nextCandidateId=\(recovery.track.id)")
            let state = loadTrack(recovery.track, at: recovery.index, requestId: originalRequestId, shouldRestartLoadedTrack: true, skipOnFailure: false)
            if isSuccessfulPlaybackResponse(state) {
                print("[NativeQueue] recovery ended requestId=\(originalRequestId)")
                var skipped = state
                skipped["skippedFailedTrackId"] = trackId
                return skipped
            }
        }
        print("[NativeQueue] recovery ended requestId=\(originalRequestId)")
        temporarilyFailedTrackIds.removeAll()
        return failureResponse
    }

    private func recoveryCandidate(
        after failedTrackId: String,
        originalRequestId: String,
        wrapping: Bool,
        allowSameTrack: Bool
    ) -> (index: Int, track: NativeTrack)? {
        for candidateIndex in queueManager.nextCandidateIndices(wrapping: wrapping) {
            let candidateId = queueManager.trackIds[candidateIndex]
            if !allowSameTrack, candidateId == failedTrackId { continue }
            print("[NativeQueue] recovery candidate selected index=\(candidateIndex) trackId=\(candidateId)")
            if let track = validateCandidate(index: candidateIndex, requestId: originalRequestId) {
                return (candidateIndex, track)
            }
        }
        return nil
    }

    // MARK: - Independent per-song EQ and Epicenter analysis
    private func triggerAutoEQIfEnabled(forceRefresh: Bool = false) {
        let state = engine.playbackState()
        let eqOn = (state["eq"] as? [String: Any])?["enabled"] as? Bool == true
        let epicenterOn = (state["epicenter"] as? [String: Any])?["enabled"] as? Bool == true
        print("[AutoEQ] request auto=\(autoEqEnabled) eq=\(eqOn) force=\(forceRefresh) track=\(engine.currentTrackId ?? "nil")")
        if !autoEqEnabled { updateAutoEQStatus("off") }
        else if !eqOn { updateAutoEQStatus("waitingForEQ") }
        else if engine.analysisTrackSnapshot() == nil { updateAutoEQStatus("waitingForTrack") }
        guard (autoEqEnabled && eqOn) || (autoEpicenterEnabled && epicenterOn),
              let snapshot = engine.analysisTrackSnapshot() else { return }
        let stableId = snapshot.stableId

        let dependencies = autoAnalysis
        if !forceRefresh, let cached = dependencies.cached(stableId), cached.isValid {
            applyAutomaticAdjustments(analysis: cached, stableId: stableId, cached: true)
            return
        }
        if !forceRefresh, analysisInFlight[stableId] != nil { return }
        let request = UUID()
        analysisInFlight[stableId] = request
        if autoEqEnabled && eqOn { updateAutoEQStatus("analyzing") }

        let windows = engine.decodedTrackSnapshot().flatMap { EpicenterAutoEQAnalyzer.sampleWindows(from: $0.buffer) }
        analysisQueue.async(qos: forceRefresh ? .userInitiated : .utility) { [weak self] in
            guard let self = self else { return }
            let started = ProcessInfo.processInfo.systemUptime
            let analysis: NativeAudioAnalysis?
            if let windows = windows {
                analysis = dependencies.analyzeWindows(windows)
            } else {
                analysis = dependencies.analyzeFile(snapshot.fileURL)
            }
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            print("[AutoEQ] analysis complete valid=\(analysis?.isValid == true) source=\(windows == nil ? "file" : "decoded") elapsedMs=\(elapsed) stableId=\(stableId)")
            self.queue.async {
                guard self.analysisInFlight[stableId] == request else { return }
                self.analysisInFlight.removeValue(forKey: stableId)
                guard self.engine.analysisTrackSnapshot()?.stableId == stableId else { return }
                guard let analysis = analysis, analysis.isValid else {
                    if self.autoEqEnabled {
                        let eq = self.engine.playbackState()["eq"] as? [String: Any]
                        self.updateAutoEQStatus(eq?["enabled"] as? Bool == true ? "failed" : "waitingForEQ")
                    }
                    return
                }
                dependencies.save(analysis, stableId)
                // Re-check both switches here: the user may have disabled one while
                // the analysis was running. A late result must never reapply it.
                self.applyAutomaticAdjustments(analysis: analysis, stableId: stableId, cached: false)
            }
        }
    }

    private func applyAutomaticAdjustments(analysis: NativeAudioAnalysis, stableId: String, cached: Bool) {
        guard analysis.isValid else { return }
        let before = engine.playbackState()
        let eq = before["eq"] as? [String: Any] ?? [:]
        let epicenter = before["epicenter"] as? [String: Any] ?? [:]
        let doubleGains = analysis.gains.map { Double($0) }
        if autoEqEnabled, eq["enabled"] as? Bool == true {
            if manualEqGains == nil { manualEqGains = eq["bands"] as? [Double] }
            _ = engine.setEqBands(doubleGains)
            updateAutoEQStatus("applied")
            emit("autoEqApplied", ["status": "ok", "stableId": stableId, "cached": cached, "gains": doubleGains])
        }
        let headphones = epicenter["mode"] as? String == "headphones"
        if autoEpicenterEnabled, epicenter["enabled"] as? Bool == true,
           engine.canApplyCustomEpicenter,
           let settings = NativeAutoAdjustment.epicenter(analysis: analysis, headphones: headphones) {
            if manualEpicenterParams == nil { manualEpicenterParams = epicenter }
            _ = engine.setEpicenterParams(
                intensity: settings.intensity,
                sweepFreq: headphones ? nil : settings.sweep,
                width: headphones ? nil : settings.width,
                balance: headphones ? nil : settings.balance,
                volume: nil
            )
            emit("autoEpicenterApplied", ["status": "ok", "stableId": stableId, "mode": headphones ? "headphones" : "car"])
        }
        emit("playbackStateChanged", engine.playbackState(queue: queueManager.dictionary))
    }

    private func updateAutoEQStatus(_ value: String) {
        guard autoEqStatus != value else { return }
        autoEqStatus = value
        print("[AutoEQ] status=\(value)")
        emit("autoEqStatusChanged", ["status": "ok", "autoEqStatus": value])
    }

    private func restoreManualEQ() {
        guard let gains = manualEqGains else { return }
        manualEqGains = nil
        _ = engine.setEqBands(gains)
    }

    private func restoreManualEpicenter() {
        guard let params = manualEpicenterParams else { return }
        manualEpicenterParams = nil
        _ = engine.setEpicenterParams(
            intensity: params["intensity"] as? Double,
            sweepFreq: params["sweepFreq"] as? Double,
            width: params["width"] as? Double,
            balance: params["balance"] as? Double,
            volume: params["volume"] as? Double
        )
    }

    private func playbackFileInfo(path: String?) -> (exists: Bool, size: Int64) {
        guard let path = path, !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            return (false, 0)
        }
        let size = ((try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return (true, Int64(size))
    }

    private func beginTransition(requestId: String, source: String) {
        transitionCounter += 1
        isTransitioningTrack = true
        activeTransitionRequestId = requestId
        activeTransitionSource = source
        activeTransitionStartedAt = Date()
    }

    private func endTransition(requestId: String, reason: String) {
        guard activeTransitionRequestId == requestId else { return }
        isTransitioningTrack = false
        activeTransitionRequestId = nil
        activeTransitionSource = nil
        activeTransitionStartedAt = nil
        print("[NativeQueue] transition ended requestId=\(requestId) reason=\(reason)")
    }

    private func transitionLockExpired() -> Bool {
        guard let started = activeTransitionStartedAt else { return true }
        if Date().timeIntervalSince(started) > 2.0 {
            print("[NativeQueue] transition timeout activeRequestId=\(activeTransitionRequestId ?? "nil") source=\(activeTransitionSource ?? "nil")")
            isTransitioningTrack = false
            activeTransitionRequestId = nil
            activeTransitionSource = nil
            activeTransitionStartedAt = nil
            return true
        }
        return false
    }

    private func handleTrackFinished(_ track: NativeTrack) {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard !self.sourceSuspended else { return }
            self.emit("progressChanged", self.engine.playbackState(queue: self.queueManager.dictionary))
            let requestId = self.nextRequestId(prefix: "auto-next")
            if self.isTransitioningTrack, !self.transitionLockExpired() {
                print("[NativeTransition] auto-next ignored while busy requestId=\(requestId) activeRequestId=\(self.activeTransitionRequestId ?? "nil")")
                return
            }
            self.beginTransition(requestId: requestId, source: "auto-next")
            defer { self.endTransition(requestId: requestId, reason: "auto-next-finished") }

            if self.queueManager.repeatMode == .one,
               let repeatedTrack = self.validateCandidate(index: self.queueManager.currentIndex, requestId: requestId) {
                print("[NativeQueue] repeat-one requestId=\(requestId) trackId=\(repeatedTrack.id)")
                let result = self.loadTrack(
                    repeatedTrack,
                    at: self.queueManager.currentIndex,
                    requestId: requestId,
                    shouldRestartLoadedTrack: true,
                    skipOnFailure: true
                )
                if self.isSuccessfulPlaybackResponse(result) {
                    return
                }
                self.finishCompletedTrack(track)
                return
            }

            let shouldWrap = self.queueManager.repeatMode == .all
            if let candidate = self.recoveryCandidate(
                after: track.id,
                originalRequestId: requestId,
                wrapping: shouldWrap,
                allowSameTrack: shouldWrap && self.queueManager.trackIds.count == 1
            ) {
                print("[NativeQueue] next requested source=auto-next requestId=\(requestId)")
                let result = self.loadTrack(candidate.track, at: candidate.index, requestId: requestId, shouldRestartLoadedTrack: true, skipOnFailure: true)
                if !self.isSuccessfulPlaybackResponse(result),
                   !self.restartCurrentTrackForRepeatAll(requestId: requestId) {
                    self.finishCompletedTrack(track)
                }
            } else if shouldWrap,
                      self.restartCurrentTrackForRepeatAll(requestId: requestId) {
                return
            } else {
                self.finishCompletedTrack(track)
            }
        }
    }

    /// Repeat-all should remain continuous even when every other queue entry is
    /// unavailable. The just-finished, known-good current track is the final fallback.
    private func restartCurrentTrackForRepeatAll(requestId: String) -> Bool {
        guard queueManager.repeatMode == .all,
              let repeatedTrack = validateCandidate(
                  index: queueManager.currentIndex,
                  requestId: requestId
              ) else {
            return false
        }
        let result = loadTrack(
            repeatedTrack,
            at: queueManager.currentIndex,
            requestId: requestId,
            shouldRestartLoadedTrack: true,
            skipOnFailure: false
        )
        return isSuccessfulPlaybackResponse(result)
    }

    private func finishCompletedTrack(_ track: NativeTrack) {
        stopProgressTimer()
        let state = engine.playbackState(queue: queueManager.dictionary)
        nowPlayingManager?.updateStopped(elapsedTime: state["currentTime"] as? Double ?? 0)
        emit("playbackStateChanged", state)
        emit("trackEnded", ["status": "ok", "track": track.dictionary])
    }

    private func handleInterruptionBegan() {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard !self.sourceSuspended else { return }
            self.wasPlayingBeforeInterruption = self.engine.isCurrentlyPlaying
            self.engine.pause()
            self.stopProgressTimer()
            let state = self.engine.playbackState(queue: self.queueManager.dictionary)
            self.updateNowPlayingPlayback(from: state, playbackRate: 0, force: true)
            self.emit("playbackStateChanged", state)
        }
    }

    private func handleInterruptionEnded() {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard !self.sourceSuspended else { return }
            let shouldRemainPaused = self.wasPlayingBeforeInterruption
            self.wasPlayingBeforeInterruption = false
            let state = self.engine.playbackState(queue: self.queueManager.dictionary)
            if shouldRemainPaused {
                self.updateNowPlayingPlayback(from: state, playbackRate: 0, force: true)
            }
            self.emit("playbackStateChanged", state)
        }
    }

    /// AVAudioSession.mediaServicesWereReset: the AVAudioEngine and every session
    /// epoch are invalid. Rebuild the engine, restore the DSP state and reload the current
    /// track paused at the same position. Playback resumes only on an explicit request.
    private func handleMediaServicesReset() {
        queue.async { [weak self] in
            guard let self = self else { return }
            let trackId = self.engine.currentTrackId
            let position = self.engine.currentTimeSeconds()
            let settings = self.engine.playbackState()
            self.sessionManager.forgetSession()
            self.stopProgressTimer()
            self.engine = NativeAudioEngine()
            self.installEngineCallbacks()
            self.restoreEngineSettings(from: settings)
            if let trackId = trackId, let track = self.repository.findTrack(id: trackId) {
                do { try self.engine.load(track: track, startAt: position) }
                catch { print("[NativePlaybackController] reload after reset failed error=\(error.localizedDescription)") }
            }
            let state = self.engine.playbackState(queue: self.queueManager.dictionary)
            self.updateNowPlayingPlayback(from: state, playbackRate: 0, force: true)
            self.emit("playbackStateChanged", state)
            self.emit("mediaServicesReset", ["status": "ok"])
        }
    }

    private func restoreEngineSettings(from state: [String: Any]) {
        if let epicenter = state["epicenter"] as? [String: Any] {
            _ = engine.setEpicenterMode(headphones: epicenter["mode"] as? String == "headphones")
            _ = engine.setEpicenterParams(
                intensity: (epicenter["intensity"] as? NSNumber)?.doubleValue,
                sweepFreq: (epicenter["sweepFreq"] as? NSNumber)?.doubleValue,
                width: (epicenter["width"] as? NSNumber)?.doubleValue,
                balance: (epicenter["balance"] as? NSNumber)?.doubleValue,
                volume: (epicenter["volume"] as? NSNumber)?.doubleValue
            )
            _ = engine.setEpicenterEnabled(epicenter["enabled"] as? Bool ?? false)
        }
        if let eq = state["eq"] as? [String: Any] {
            if let bands = eq["bands"] as? [Double], bands.count == 31 { _ = engine.setEqBands(bands) }
            if let preamp = (eq["preampDb"] as? NSNumber)?.doubleValue { _ = engine.setPreamp(preamp) }
            _ = engine.setEqEnabled(eq["enabled"] as? Bool ?? false)
        }
        if let fx = state["fx"] as? [String: Any] {
            if let amount = (fx["reverbAmount"] as? NSNumber)?.doubleValue { _ = engine.setReverbAmount(amount) }
            _ = engine.setReverbEnabled(fx["reverbEnabled"] as? Bool ?? false)
            if let amount = (fx["concertHallAmount"] as? NSNumber)?.doubleValue { _ = engine.setConcertHallAmount(amount) }
            _ = engine.setConcertHallEnabled(fx["concertHallEnabled"] as? Bool ?? false)
        }
    }

    private func handleRouteChanged(reason: String) {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard !self.sourceSuspended else { return }
            if self.engine.isCurrentlyPlaying && (reason == "oldDeviceUnavailable" || EpicenterGlobalRoute.isSelected) {
                self.engine.pause()
                self.stopProgressTimer()
                let state = self.engine.playbackState(queue: self.queueManager.dictionary)
                self.updateNowPlayingPlayback(from: state, playbackRate: 0, force: true)
                self.emit("audioRouteChanged", ["reason": reason])
                self.emit("playbackStateChanged", state)
                return
            }
            self.emit("audioRouteChanged", ["reason": reason])
            self.emit("playbackStateChanged", self.engine.playbackState(queue: self.queueManager.dictionary))
        }
    }

    private func emitPlaybackEvent(_ eventName: String) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.emit(eventName, self.engine.playbackState(queue: self.queueManager.dictionary))
        }
    }


    private func configureRemoteCommands() {
        _ = remoteCommandManager?.configure(
            handlers: RemoteCommandManager.Handlers(
                play: { [weak self] in self?.isSuccessfulPlaybackResponse(self?.play()) == true },
                pause: { [weak self] in self?.isSuccessfulPlaybackResponse(self?.pause()) == true },
                togglePlayPause: { [weak self] in
                    guard let self = self else { return false }
                    return self.engine.isCurrentlyPlaying
                        ? self.isSuccessfulPlaybackResponse(self.pause())
                        : self.isSuccessfulPlaybackResponse(self.play())
                },
                next: { [weak self] requestId in self?.isAcceptableRemoteResponse(self?.next(source: "remote", requestId: requestId)) == true },
                previous: { [weak self] requestId in self?.isAcceptableRemoteResponse(self?.previous(source: "remote", requestId: requestId)) == true },
                seek: { [weak self] seconds in self?.isSuccessfulPlaybackResponse(self?.seek(seconds: seconds)) == true }
            )
        )
    }

    private func nextRequestId(prefix: String = "native") -> String {
        nativeRequestCounter += 1
        return "\(prefix)-\(nativeRequestCounter)"
    }

    private func updateNowPlayingMetadata(for track: NativeTrack, from state: [String: Any], playbackRate: Double) {
        nowPlayingManager?.updateMetadata(
            for: track,
            duration: state["duration"] as? Double ?? Double(track.durationMs) / 1000.0,
            elapsedTime: state["currentTime"] as? Double ?? 0,
            playbackRate: playbackRate
        )
    }

    private func updateNowPlayingPlayback(from state: [String: Any], playbackRate: Double, force: Bool) {
        nowPlayingManager?.updatePlayback(
            elapsedTime: state["currentTime"] as? Double ?? 0,
            playbackRate: playbackRate,
            force: force
        )
    }

    private func isSuccessfulPlaybackResponse(_ response: [String: Any]?) -> Bool {
        response?["status"] as? String == "ok"
    }

    /// A remote (lock screen / Control Center) command is considered handled when the
    /// controller either succeeded or deliberately ignored it because a transition is
    /// already in flight. Reporting `.commandFailed`/`.noSuchContent` for a transient
    /// "ignored" makes the system controls flicker during rapid skips.
    private func isAcceptableRemoteResponse(_ response: [String: Any]?) -> Bool {
        let status = response?["status"] as? String
        return status == "ok" || status == "ignored"
    }

    private func playbackErrorResponse(
        code: String,
        message: String,
        trackId: String? = nil,
        requestId: String? = nil,
        shouldEmit: Bool = true
    ) -> [String: Any] {
        var response: [String: Any] = [
            "status": "error",
            "code": code,
            "message": message,
        ]
        if let trackId = trackId {
            response["trackId"] = trackId
        }
        if let requestId = requestId {
            response["requestId"] = requestId
        }
        if shouldEmit {
            emit("playbackError", response)
        }
        return response
    }

    private func startProgressTimerIfNeeded() {
        guard eventEmitter != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.progressTimer == nil else { return }
            self.progressTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self = self else { return }
                    let state = self.engine.playbackState(queue: self.queueManager.dictionary)
                    self.emit("progressChanged", state)
                    self.maybeCrossfadeOut(state: state)
                    if (state["isPlaying"] as? Bool) != true {
                        self.stopProgressTimer()
                    }
                }
            }
        }
    }

    /// Dispara el fundido de salida cuando faltan `crossfadeSeconds` para el final. Debe llamarse en `queue`.
    private func maybeCrossfadeOut(state: [String: Any]) {
        guard crossfadeSeconds > 0, !didFadeOutForCurrentTrack,
              (state["isPlaying"] as? Bool) == true else { return }
        let currentTime = state["currentTime"] as? Double ?? 0
        let duration = state["duration"] as? Double ?? 0
        guard duration > crossfadeSeconds + 0.5, currentTime > 0 else { return }
        let remaining = duration - currentTime
        if remaining <= crossfadeSeconds {
            didFadeOutForCurrentTrack = true
            engine.fadeOutMaster(seconds: max(0.2, remaining))
        }
    }

    private func stopProgressTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.progressTimer?.invalidate()
            self?.progressTimer = nil
        }
    }

    private func emit(_ eventName: String, _ data: [String: Any]) {
        guard let eventEmitter = eventEmitter else { return }
        eventRevision += 1
        var payload = data
        payload["nativeRevision"] = eventRevision
        payload["autoEqStatus"] = autoEqStatus
        if eventName == "currentTrackChanged", let track = data["track"] as? [String: Any] {
            print("[Bridge] event currentTrackChanged requestId=\(data["requestId"] as? String ?? "none") trackId=\(track["id"] as? String ?? "nil")")
        }
        DispatchQueue.main.async {
            eventEmitter(eventName, payload)
        }
    }
}


private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
