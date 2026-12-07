#if FUSION_GLOBAL
import AVFoundation
import Combine
import Foundation
import UIKit
import os

@available(iOS 27.0, *)
@MainActor
final class GlobalPlayback: ObservableObject {
    static let shared = GlobalPlayback()

    @Published private(set) var armed = false
    @Published private(set) var status = "Desactivado"
    @Published private(set) var physicalOutput = "—"
    @Published private(set) var receiving = false
    #if DEBUG || EPICENTER_LAB
    @Published private(set) var stats: [String: Any] = [:]
    #endif
    @Published private(set) var outputActive = false
    @Published private(set) var connectionFailed = false
    @Published private(set) var interruptionNeedsResume = false
    private var rendered: UInt64 = 0
    private var lastRenderTime = -Double.infinity
    @Published private(set) var safetyBlocked = false
    private let logger = Logger(subsystem: "com.epicenterdsp.player", category: "GlobalPlayback")
    private var lastPhysicalRoute = "—"
    private var lastPhysicalType: AVAudioSession.Port?
    private var triedSpeakerRecovery = false
    private var blockReason = ""
    private var sessionStage = "idle"
    private var sessionActivation = "not requested"
    private var lastFailure = ""
    private var routeEvents: [String] = []
    /// Event counters since the last arm (route changes, interruptions, engine starts…).
    private var counters: [String: Int] = [:]
    /// Producer/consumer clock comparison while output is active: frames received from
    /// the extension vs frames rendered by the host graph over the same wall time.
    private var driftBaseline: (time: Double, received: UInt64, rendered: UInt64)?
    private func count(_ event: String) { counters[event, default: 0] += 1 }

    private func record(_ message: String) {
        logger.info("\(message, privacy: .private)")
        #if DEBUG || EPICENTER_LAB
        routeEvents.append("\(Date().formatted(date: .omitted, time: .standard)) \(message)")
        if routeEvents.count > 20 { routeEvents.removeFirst() }
        #endif
    }

    private let variant = RoutingExperiment.active
    private let authority = AudioSessionAuthority.shared
    private let coordinator = AudioRouteCoordinator.shared
    /// Session epoch granted when Global took the session; every mutation carries it.
    private var sessionEpoch: UInt64?
    private var admitting = false
    private var peerConnected = false
    #if DEBUG || EPICENTER_LAB
    private var referenceEQ: AVAudioUnitEQ?
    private var probeLocalEngine: NativeAudioEngine?
    private var probeObservers: NativeAudioSessionManager?
    #endif
    @Published private(set) var controls = DSPConfiguration()
    private var ownsTransport = false
    private var settingsSubscription: AnyCancellable?
    private var appliedSettings: DSPConfiguration?
    private let link = MDPLinkReceiver.shared
    private var engine: AVAudioEngine?
    private var processor: GlobalAudio?
    private var effects: EpicenterEffectsGraph?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var activationWindow = UIBackgroundTaskIdentifier.invalid
    private var interrupted = false
    private var lastReceived: UInt64 = 0
    private var lastPCMTime = -Double.infinity
    private var nextRetry = 0.0

    private init() {
        if variant.isolatedLaunch {
            controls = DSPConfiguration.load(UserDefaults.standard.data(forKey: DSPConfiguration.storageKey))
                ?? DSPConfiguration.fromGlobalPrototype(UserDefaults.standard.data(forKey: "fusion.global.controls")) ?? DSPConfiguration()
            #if DEBUG || EPICENTER_LAB
            if variant == .localEngine || variant == .localObservers { probeLocalEngine = NativeAudioEngine() }
            if variant == .localObservers { probeObservers = NativeAudioSessionManager() }
            #endif
        } else {
            // Global reads the shared manual configuration directly; it never touches the
            // presentation facade or the Local engine.
            controls = DSPParameterStore.shared.manual
            settingsSubscription = DSPParameterStore.shared.$manual.removeDuplicates()
                .sink { [weak self] value in
                    Task { @MainActor in
                        self?.controls = value
                        self?.applySettings(value)
                    }
                }
        }
        observe(AVAudioSession.routeChangeNotification) { [weak self] note in
            guard let self, self.armed else { return }
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            if let previous { self.rememberPhysical(previous.outputs) }
            self.count("routeChanges")
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            self.record("routeChange reason=\(reason.map { String($0) } ?? "?") previous=\(self.ports(previous?.outputs ?? [])) current=\(self.ports(AVAudioSession.sharedInstance().currentRoute.outputs))")
            self.refreshRoute()
        }
        observe(.AVAudioEngineConfigurationChange) { [weak self] note in
            guard let self, self.armed, let active = self.engine, (note.object as? AVAudioEngine) === active, !active.isRunning else { return }
            self.stopEngine()
            self.refreshRoute()
        }
        observe(AVAudioSession.interruptionNotification) { [weak self] note in
            guard let self, self.armed,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.count("interruptions")
                self.coordinator.globalInterrupted()
                self.sessionActivation = "interrupted"
                self.record("interruption began")
                self.interrupted = true
                self.outputActive = false
                self.interruptionNeedsResume = true
                self.stopEngine()
                self.status = "Interrupción de iOS"
            } else {
                let flags = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                self.interrupted = !AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume)
                self.record("interruption ended options=\(flags)")
                self.interruptionNeedsResume = self.interrupted
                self.status = self.interrupted ? "Vuelve a activar Global para reanudar" : "Esperando PCM"
            }
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            guard let self, self.armed else { return }
            self.count("mediaServicesResets")
            self.stopEngine()
            // Every session epoch is invalid now; the next peer tick claims a fresh one.
            self.ownsTransport = false
            self.sessionEpoch = nil
            self.coordinator.mediaServicesWereReset()
            self.interrupted = false
            self.interruptionNeedsResume = false
            self.sessionActivation = "media services reset"
            self.record("mediaServicesWereReset")
        }
    }

    private func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
            Task { @MainActor in handler(notification) }
        })
    }

    func setArmed(_ on: Bool) {
        guard on != armed else { return }
        if !on { stop(); return }
        connectionFailed = false
        interruptionNeedsResume = false
        if authority.owner == .lab {
            connectionFailed = true
            sessionStage = "audio session held by the PCM experiment"
            #if DEBUG || EPICENTER_LAB
            updateDiagnostics()
            #endif
            return
        }
        lastFailure = ""
        routeEvents.removeAll()
        counters.removeAll()
        driftBaseline = nil
        lastPhysicalRoute = "—"
        lastPhysicalType = nil
        triedSpeakerRecovery = false
        sessionStage = "listener"
        guard link.start() else {
            rememberFailure(NSError(domain: NSPOSIXErrorDomain, code: Int(link.lastListenErrno)))
            #if DEBUG || EPICENTER_LAB
            updateDiagnostics()
            #endif
            connectionFailed = true
            status = "No se pudo escuchar en localhost. Consulta Console."
            return
        }
        // Reserve the session for Global before the user picks the route. Depending on
        // the handoff recipe Local stops, withdraws its media services and deactivates now.
        guard coordinator.globalWillArm() else {
            link.stop()
            connectionFailed = true
            sessionStage = "arm rejected: \(coordinator.handoffReport)"
            return
        }
        link.softUnderrunRecovery = TransportTuning.softUnderrunRecovery
        record("arm · \(coordinator.handoffReport) · softUnderrun=\(link.softUnderrunRecovery)")
        lastReceived = 0
        lastPCMTime = -Double.infinity
        nextRetry = 0
        interrupted = false
        armed = true
        activationWindow = UIApplication.shared.beginBackgroundTask(withName: "Global Route Activation") { [weak self] in
            DispatchQueue.main.async { self?.endActivationWindow() }
        }
        status = "Esperando que selecciones la salida en el Centro de control"
        let timer = Timer(timeInterval: 0.20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refreshRoute()
        if variant == .earlySession { tick() }
    }

    private func endActivationWindow() {
        guard activationWindow != .invalid else { return }
        UIApplication.shared.endBackgroundTask(activationWindow)
        activationWindow = .invalid
    }

    private func stop() {
        endActivationWindow()
        armed = false
        timer?.invalidate()
        timer = nil
        stopEngine()
        link.stop()
        peerConnected = false
        releaseTransport()
        coordinator.globalDisarmed()
        receiving = false
        outputActive = false
        safetyBlocked = false
        status = "Desactivado"
        #if DEBUG || EPICENTER_LAB
        updateDiagnostics()
        #endif
    }

    private func stopEngine() {
        engine?.mainMixerNode.outputVolume = 0
        processor?.permitsOutput = false
        if admitting { link.setRouteAdmission(false); admitting = false }
        #if DEBUG || EPICENTER_LAB
        referenceEQ = nil
        #endif
        if let engine { engine.stop(); record("graph stopped") }
        engine = nil
        processor = nil
        effects = nil
        appliedSettings = nil
        rendered = 0
        lastRenderTime = -Double.infinity
        outputActive = false
        driftBaseline = nil
    }

    private func refreshRoute() {
        guard armed else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        rememberPhysical(outputs)
        var nextReason = EpicenterGlobalRoute.outputBlockReason(outputs.map { ($0.portType, $0.portName, $0.uid) }) ?? ""
        if variant == .multiRoute, nextReason.isEmpty, outputs.count != 1 {
            nextReason = "multiRoute experiment requires exactly one physical output"
        }
        if blockReason != nextReason {
            record("gate=\(nextReason.isEmpty ? "open" : nextReason) outputs=\(ports(outputs))")
        }
        blockReason = nextReason
        safetyBlocked = !nextReason.isEmpty
        coordinator.globalGateChanged(blocked: safetyBlocked)
        let allow = ownsTransport && engine?.isRunning == true && !safetyBlocked && link.hasPeer
        if allow != admitting {
            if !allow { engine?.mainMixerNode.outputVolume = 0 }
            processor?.permitsOutput = allow
            link.setRouteAdmission(allow)
            if allow { engine?.mainMixerNode.outputVolume = 1 }
            admitting = allow
        }
        physicalOutput = outputs.map(\.portName).joined(separator: " · ")
        // Only restore the speaker if it was the actual single output before takeover.
        // Never redirect disconnected headphones to a loudspeaker.
        if coordinator.recipe.speakerOverride, variant != .prototype, variant != .multiRoute, EpicenterGlobalRoute.isSelected,
           ownsTransport, engine?.isRunning == true, lastPhysicalType == .builtInSpeaker, !triedSpeakerRecovery {
            triedSpeakerRecovery = true
            do {
                try perform("Global.overrideOutputAudioPort(speaker)") { try $0.overrideOutputAudioPort(.speaker) }
                record("requested previous built-in speaker")
            } catch { rememberFailure(error) }
        }
    }

    private func ports(_ ports: [AVAudioSessionPortDescription]) -> String {
        ports.map { "\($0.portName) [\($0.portType.rawValue), \($0.uid)]" }.joined(separator: ", ")
    }

    private func rememberPhysical(_ outputs: [AVAudioSessionPortDescription]) {
        guard EpicenterGlobalRoute.outputBlockReason(outputs.map { ($0.portType, $0.portName, $0.uid) }) == nil else { return }
        lastPhysicalRoute = ports(outputs)
        lastPhysicalType = outputs.count == 1 ? outputs[0].portType : nil
    }

    private func rememberFailure(_ error: Error) {
        let ns = error as NSError
        lastFailure = "\(sessionStage): \(ns.domain) (\(ns.code)) \(ns.localizedDescription) \(ns.userInfo)"
        logger.error("\(self.lastFailure, privacy: .private)")
    }

    /// Every Global session mutation carries the epoch granted by the authority. A late
    /// call after Global released (or after a media services reset) is rejected.
    private func perform(_ operation: String, _ change: (AudioSessionControlling) throws -> Void) throws {
        guard let epoch = sessionEpoch else {
            throw AudioSessionAuthorityError.notOwner(requested: .global, current: authority.owner)
        }
        try authority.perform(operation, owner: .global, epoch: epoch, change)
    }

    private func configureReferenceCategory() throws {
        try perform("Global.setCategory(playAndRecord)") {
            try $0.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
        }
    }

    private func startEngine() throws {
        stopEngine()
        let session = AVAudioSession.sharedInstance()
        sessionStage = "setCategory"
        #if DEBUG || EPICENTER_LAB
        if variant == .multiRoute {
            try perform("Global.setCategory(multiRoute)") {
                try $0.setCategory(.multiRoute, mode: .default, options: [.mixWithOthers])
            }
        } else {
            try configureReferenceCategory()
        }
        #else
        try configureReferenceCategory()
        #endif
        sessionStage = "setPreferredSampleRate"
        do { try perform("Global.setPreferredSampleRate(48000)") { try $0.setPreferredSampleRate(48000) } } catch { rememberFailure(error) }
        sessionStage = "setPreferredIOBufferDuration"
        do { try perform("Global.setPreferredIOBufferDuration(0.005)") { try $0.setPreferredIOBufferDuration(0.005) } } catch { rememberFailure(error) }
        sessionStage = "setActive"
        try perform("Global.setActive(true)") { try $0.setActive(true) }
        sessionActivation = "setActive(true) succeeded"
        sessionStage = "active"
        if variant != .multiRoute {
            sessionStage = "setPreferredInput"
            do { try perform("Global.setPreferredInput(builtInMic)") { try $0.preferBuiltInMicrophone() } } catch { rememberFailure(error) }
        }

        record("create AVAudioEngine and source · \(ports(session.currentRoute.outputs))")
        sessionStage = "prepare audio graph"
        let graph = AVAudioEngine()
        let source = GlobalAudio()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else {
            throw CocoaError(.featureUnsupported)
        }
        graph.attach(source.source)
        #if DEBUG || EPICENTER_LAB
        if variant == .prototype {
            let eq = AVAudioUnitEQ(numberOfBands: EpicenterEqualizer.frequencies.count)
            for (band, frequency) in zip(eq.bands, EpicenterEqualizer.frequencies) {
                band.filterType = .parametric
                band.frequency = frequency
                band.bandwidth = 1.0 / 3.0
                band.bypass = false
            }
            let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
                componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
                componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
            graph.attach(eq)
            graph.attach(limiter)
            graph.connect(source.source, to: eq, format: format)
            graph.connect(eq, to: limiter, format: format)
            graph.connect(limiter, to: graph.mainMixerNode, format: format)
            referenceEQ = eq
        } else {
            connectEffects(source, graph, format)
        }
        #else
        connectEffects(source, graph, format)
        #endif
        processor = source
        if variant != .prototype { applySettings(controls) }
        graph.mainMixerNode.outputVolume = 0
        graph.prepare()
        record("graph prepared · \(ports(session.currentRoute.outputs))")
        // AVAudioEngine negotiates the device rate at the physical output.
        sessionStage = "AVAudioEngine.start"
        try graph.start()
        sessionStage = "running"
        engine = graph
        record("graph started · \(ports(session.currentRoute.outputs))")
        if variant == .prototype { applySettings(controls) }
        refreshRoute()
    }

    private func connectEffects(_ source: GlobalAudio, _ graph: AVAudioEngine, _ format: AVAudioFormat) {
        let effects = EpicenterEffectsGraph()
        effects.attach(to: graph)
        effects.connect(source.source, to: graph, format: format)
        self.effects = effects
    }

    private func applySettings(_ configuration: DSPConfiguration) {
        guard let processor, configuration != appliedSettings else { return }
        processor.configure(enabled: configuration.enabled, headphones: configuration.headphones,
            intensity: Float(configuration.intensity), sweep: Float(configuration.sweep),
            width: Float(configuration.width), balance: Float(configuration.balance), volume: Float(configuration.volume))
        #if DEBUG || EPICENTER_LAB
        if let eq = referenceEQ {
            let active = configuration.enabled && configuration.eqEnabled
            let gains = configuration.bands.map(Float.init)
            eq.bypass = !active
            for (band, gain) in zip(eq.bands, gains) { band.gain = active ? gain : 0 }
            eq.globalGain = active ? (configuration.preamp == 0 ? -EpicenterEqualizer.headroom(for: gains) : Float(configuration.preamp)) : 0
            appliedSettings = configuration
            return
        }
        #endif
        guard let effects else { return }
        if appliedSettings?.eqEnabled != configuration.eqEnabled || appliedSettings?.bands != configuration.bands {
            effects.applyEQ(enabled: configuration.eqEnabled, gains: configuration.bands.map(Float.init))
        }
        if appliedSettings?.preamp != configuration.preamp {
            effects.applyPreamp(Float(configuration.preamp))
        }
        if appliedSettings?.reverb != configuration.reverb || appliedSettings?.reverbAmount != configuration.reverbAmount {
            effects.applyReverb(enabled: configuration.reverb, amount: Float(configuration.reverbAmount))
        }
        if appliedSettings?.hall != configuration.hall || appliedSettings?.hallAmount != configuration.hallAmount {
            effects.applyHall(enabled: configuration.hall, amount: Float(configuration.hallAmount))
        }
        appliedSettings = configuration
    }

    /// Takes the session through the coordinator (Local yields first if the recipe runs at
    /// peer time). Returns false if the authority refused, leaving the graph stopped.
    private func holdTransport() -> Bool {
        if ownsTransport { return true }
        guard let epoch = coordinator.globalPeerArrived() else {
            record("transport claim rejected · \(coordinator.handoffReport)")
            return false
        }
        sessionEpoch = epoch
        ownsTransport = true
        record("Global acquired transport #\(epoch) · \(coordinator.handoffReport)")
        return true
    }

    /// Deactivates with Global's epoch and gives the session back. Local media services
    /// return only when the user turns Tiempo real off (coordinator.globalDisarmed).
    private func releaseTransport() {
        guard ownsTransport else { return }
        ownsTransport = false
        record("Global released transport")
        sessionStage = "deactivate"
        do {
            try perform("Global.setActive(false)") { try $0.setActive(false, notifyOthers: true) }
            sessionActivation = "setActive(false) succeeded"
            sessionStage = "released"
        } catch { rememberFailure(error) }
        triedSpeakerRecovery = false
        if let epoch = sessionEpoch { coordinator.globalReleased(epoch: epoch, reason: armed ? "peer lost" : "disarmed") }
        sessionEpoch = nil
    }

    private func tick() {
        guard armed else { return }
        #if DEBUG || EPICENTER_LAB
        defer { updateDiagnostics() }
        #endif
        let connected = link.hasPeer
        if connected != peerConnected {
            record(connected ? "peer connected" : "peer disconnected")
            peerConnected = connected
        }
        if !connected, ownsTransport, variant != .earlySession {
            connectionFailed = false
            lastPCMTime = -Double.infinity
            stopEngine()
            releaseTransport()
            receiving = false
        }
        guard !interrupted else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let received = link.receivedFrames
        if received != lastReceived {
            lastReceived = received
            lastPCMTime = now
        }
        receiving = link.hasPeer && now - lastPCMTime < 0.75
        if connected || variant == .earlySession, engine?.isRunning != true, now >= nextRetry {
            nextRetry = now + 1
            guard holdTransport() else {
                connectionFailed = true
                status = "La sesión de audio no está disponible"
                return
            }
            count("engineStarts")
            do { try startEngine(); connectionFailed = false }
            catch {
                rememberFailure(error)
                stopEngine()
                connectionFailed = true
                let error = error as NSError
                status = "\(error.domain) (\(error.code))"
                return
            }
        }
        refreshRoute()
        if let processor, processor.renderedFrames != rendered {
            rendered = processor.renderedFrames
            lastRenderTime = now
        }
        outputActive = receiving && !safetyBlocked && now - lastRenderTime < 0.75
        if !outputActive { driftBaseline = nil }
        else if driftBaseline == nil { driftBaseline = (now, link.receivedFrames, rendered) }
        if outputActive {
            status = "PCM recibido · salida activa"
            endActivationWindow()
        }
        else if receiving { status = "PCM recibido · salida física bloqueada" }
        else if link.hasPeer { status = "Enlace localhost abierto · esperando PCM" }
        else { status = "Escuchando · Elige EpicenterDSP Global en el Centro de control" }
    }

    #if DEBUG || EPICENTER_LAB
    func changeLabControls(_ update: (inout DSPConfiguration) -> Void) {
        guard variant.isolatedLaunch else { return }
        var value = controls
        update(&value)
        controls = value
        applySettings(value)
    }

    var diagnosticText: String {
        stats.keys.sorted().map { "\($0): \(stats[$0]!)" }.joined(separator: "\n")
    }

    func updateDiagnostics() {
        var values = processor?.measurements() ?? [:]
        values["listener"] = link.listening
        values["localhostPort"] = MDP_LINK_PORT
        values["peer"] = link.hasPeer
        values["linkAuthFailures"] = link.authFailures
        values["lastPacketUnixMs"] = link.lastPacketMilliseconds
        values["renderedSourceFrames"] = processor?.renderedFrames ?? 0
        values["wireSampleRate"] = 48000
        values["wireChannels"] = 2
        values["transportFormat"] = "48000 Hz · stereo Float32"
        values["sessionStage"] = sessionStage
        values["sessionActivation"] = sessionActivation
        if processor == nil {
            for metric in ["inputRMS", "outputRMS", "inputPeak", "outputPeak", "buffers", "processed", "processedFrames"] {
                values[metric] = "—"
            }
        }
        values["interrupted"] = interrupted
        values["transportOwner"] = ownsTransport ? "Global" : (variant.isolatedLaunch ? "Idle" : "Local")
        values["engineRunning"] = engine?.isRunning == true
        values["variant"] = variant.rawValue
        values["localObjectsCreated"] = LocalAudioLifecycle.shared.snapshot
        values["routeSharingPolicy"] = AVAudioSession.sharedInstance().routeSharingPolicy.rawValue
        values["sessionCalls"] = authority.historyText
        values["sessionOwner"] = "\(authority.owner.rawValue)#\(authority.epoch) reserved=\(authority.isGlobalReserved)"
        values["coordinatorPhase"] = coordinator.phase.rawValue
        values["handoffRecipe"] = coordinator.recipe.summary
        values["handoff"] = coordinator.handoffReport
        values["nonzeroPacketsBeforeGate"] = link.nonzeroPackets
        values["packetRMSBeforeGate"] = link.packetRMS
        values["packetPeakBeforeGate"] = link.packetPeak
        values["routeDiscardedFrames"] = link.routeDiscardedFrames
        if variant.isolatedLaunch {
            values["local"] = probeLocalEngine == nil ? "not initialized" : "engine prepared only"
            values["localMedia"] = "not initialized; observers=\(probeObservers != nil)"
        } else {
            values["local"] = coordinator.localDescription
        }
        values["lastPhysical"] = lastPhysicalRoute
        values["status"] = status
        values["routeGate"] = blockReason.isEmpty ? "clear" : blockReason
        values["lastError"] = lastFailure
        values["recentEvents"] = routeEvents.joined(separator: "\n")
        values["framesIn"] = link.receivedFrames
        values["buffersIn"] = link.receivedBuffers
        values["queue"] = link.bufferedFrames
        values["overruns"] = link.overruns
        values["underruns"] = link.underruns
        values["protocolErrors"] = link.protocolErrors
        values["partialUnderruns"] = link.partialUnderruns
        values["reprimes"] = link.reprimes
        values["softUnderrunRecovery"] = link.softUnderrunRecovery
        values["bufferLowWaterFrames"] = link.lowWaterFrames
        values["receiveGapMaxUS"] = link.maxReceiveGapMicroseconds
        values["receiveGapsOver20ms"] = link.receiveGapsOver20ms
        values["peerConnections"] = link.peerConnections
        values["events"] = counters.keys.sorted().map { "\($0)=\(counters[$0]!)" }.joined(separator: " ")
        if let baseline = driftBaseline, let processor {
            let elapsed = ProcessInfo.processInfo.systemUptime - baseline.time
            let received = Double(link.receivedFrames &- baseline.received)
            let renderedNow = Double(processor.renderedFrames &- baseline.rendered)
            if elapsed >= 5, renderedNow > 0 {
                // Positive: the extension delivers faster than the host renders (the queue
                // grows into overruns); negative: slower (it drains into underruns).
                values["clockDriftPPM"] = Int(((received / renderedNow) - 1) * 1_000_000)
                values["clockDriftWindowS"] = Int(elapsed)
            }
        }
        values["invalidSamples"] = link.invalidSamples
        let session = AVAudioSession.sharedInstance()
        values["category"] = session.category.rawValue
        values["mode"] = session.mode.rawValue
        values["categoryOptions"] = session.categoryOptions.rawValue
        values["hostOutputs"] = ports(session.currentRoute.outputs)
        if engine?.isRunning == true {
            values["outputNodeChannels"] = engine?.outputNode.outputFormat(forBus: 0).channelCount
            values["outputNodeRate"] = engine?.outputNode.outputFormat(forBus: 0).sampleRate
            values["hardwareRate"] = session.sampleRate
            values["ioMs"] = session.ioBufferDuration * 1000
            values["outputMs"] = session.outputLatency * 1000
        }
        stats = values
    }
    #endif
}

#endif
