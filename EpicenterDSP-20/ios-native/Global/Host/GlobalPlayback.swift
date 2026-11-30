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
    #if DEBUG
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

    private func record(_ message: String) {
        logger.info("\(message, privacy: .private)")
        #if DEBUG
        routeEvents.append("\(Date().formatted(date: .omitted, time: .standard)) \(message)")
        if routeEvents.count > 20 { routeEvents.removeFirst() }
        #endif
    }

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
        settingsSubscription = AudioService.shared.$dsp
            .sink { [weak self] _ in
                Task { @MainActor in self?.applySettings(AudioService.shared.dsp) }
            }
        observe(AVAudioSession.routeChangeNotification) { [weak self] note in
            guard let self, self.armed else { return }
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            if let previous { self.rememberPhysical(previous.outputs) }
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
            self.stopEngine()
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
        if NativePlaybackController.shared.isTransportSuspended {
            connectionFailed = true
            sessionStage = "local transport held by PCM experiment"
            #if DEBUG
            updateDiagnostics()
            #endif
            return
        }
        lastFailure = ""
        routeEvents.removeAll()
        lastPhysicalRoute = "—"
        lastPhysicalType = nil
        triedSpeakerRecovery = false
        sessionStage = "listener"
        guard link.start() else {
            rememberFailure(NSError(domain: NSPOSIXErrorDomain, code: Int(link.lastListenErrno)))
            #if DEBUG
            updateDiagnostics()
            #endif
            connectionFailed = true
            status = "No se pudo escuchar en localhost. Consulta Console."
            return
        }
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
        releaseTransport()
        receiving = false
        outputActive = false
        safetyBlocked = false
        status = "Desactivado"
        #if DEBUG
        updateDiagnostics()
        #endif
    }

    private func stopEngine() {
        processor?.permitsOutput = false
        engine?.stop()
        engine = nil
        processor = nil
        effects = nil
        appliedSettings = nil
        rendered = 0
        lastRenderTime = -Double.infinity
        outputActive = false
    }

    private func refreshRoute() {
        guard armed else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        rememberPhysical(outputs)
        let nextReason = EpicenterGlobalRoute.outputBlockReason(outputs.map { ($0.portType, $0.portName, $0.uid) }) ?? ""
        if blockReason != nextReason {
            record("gate=\(nextReason.isEmpty ? "open" : nextReason) outputs=\(ports(outputs))")
        }
        blockReason = nextReason
        safetyBlocked = !nextReason.isEmpty
        processor?.permitsOutput = ownsTransport && engine?.isRunning == true && !safetyBlocked
        physicalOutput = outputs.map(\.portName).joined(separator: " · ")
        // Only restore the speaker if it was the actual single output before takeover.
        // Never redirect disconnected headphones to a loudspeaker.
        if EpicenterGlobalRoute.isSelected, ownsTransport, engine?.isRunning == true,
           lastPhysicalType == .builtInSpeaker, !triedSpeakerRecovery {
            triedSpeakerRecovery = true
            do {
                try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
                record("requested previous built-in speaker")
            } catch { rememberFailure(error) }
        }
    }

    private func ports(_ ports: [AVAudioSessionPortDescription]) -> String {
        ports.map { "\($0.portName) [\($0.portType.rawValue), \($0.uid)]" }.joined(separator: ", ")
    }

    private func rememberPhysical(_ outputs: [AVAudioSessionPortDescription]) {
        guard !outputs.isEmpty, outputs.allSatisfy({
            $0.portType != .airPlay && !EpicenterGlobalRoute.matches(name: $0.portName, uid: $0.uid)
        }) else { return }
        lastPhysicalRoute = ports(outputs)
        lastPhysicalType = outputs.count == 1 ? outputs[0].portType : nil
    }

    private func rememberFailure(_ error: Error) {
        let ns = error as NSError
        lastFailure = "\(sessionStage): \(ns.domain) (\(ns.code)) \(ns.localizedDescription) \(ns.userInfo)"
        logger.error("\(self.lastFailure, privacy: .private)")
    }

    private func startEngine() throws {
        stopEngine()
        let session = AVAudioSession.sharedInstance()
        sessionStage = "setCategory"
        try session.setCategory(.playAndRecord, mode: .default,
            options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
        sessionStage = "setPreferredSampleRate"
        do { try session.setPreferredSampleRate(48000) } catch { rememberFailure(error) }
        sessionStage = "setPreferredIOBufferDuration"
        do { try session.setPreferredIOBufferDuration(0.005) } catch { rememberFailure(error) }
        sessionStage = "setActive"
        try session.setActive(true)
        sessionActivation = "setActive(true) succeeded"
        sessionStage = "active"
        if let builtin = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            sessionStage = "setPreferredInput"
            do { try session.setPreferredInput(builtin) } catch { rememberFailure(error) }
        }

        sessionStage = "prepare audio graph"
        let graph = AVAudioEngine()
        let source = GlobalAudio()
        let effects = EpicenterEffectsGraph()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else {
            throw CocoaError(.featureUnsupported)
        }
        graph.attach(source.source)
        effects.attach(to: graph)
        effects.connect(source.source, to: graph, format: format)
        self.effects = effects
        processor = source
        applySettings(AudioService.shared.dsp)
        graph.prepare()
        // AVAudioEngine negotiates the device rate at the physical output.
        sessionStage = "AVAudioEngine.start"
        try graph.start()
        sessionStage = "running"
        engine = graph
        refreshRoute()
    }

    private func applySettings(_ configuration: DSPConfiguration) {
        guard let processor, let effects, configuration != appliedSettings else { return }
        processor.configure(enabled: configuration.enabled, headphones: configuration.headphones,
            intensity: Float(configuration.intensity), sweep: Float(configuration.sweep),
            width: Float(configuration.width), balance: Float(configuration.balance), volume: Float(configuration.volume))
        if appliedSettings?.eqEnabled != configuration.eqEnabled || appliedSettings?.bands != configuration.bands {
            effects.applyEQ(enabled: configuration.eqEnabled, gains: configuration.bands.map(Float.init))
        }
        if appliedSettings?.preamp != configuration.preamp {
            effects.applyPreamp(Float(configuration.preamp), animated: engine?.isRunning == true)
        }
        if appliedSettings?.reverb != configuration.reverb || appliedSettings?.reverbAmount != configuration.reverbAmount {
            effects.applyReverb(enabled: configuration.reverb, amount: Float(configuration.reverbAmount))
        }
        if appliedSettings?.hall != configuration.hall || appliedSettings?.hallAmount != configuration.hallAmount {
            effects.applyHall(enabled: configuration.hall, amount: Float(configuration.hallAmount))
        }
        appliedSettings = configuration
    }

    private func holdTransport() {
        guard !ownsTransport else { return }
        ownsTransport = true
        record("Local → Global")
        AudioService.shared.setLocalFeedbackEnabled(false)
        NativePlaybackController.shared.setSourceSuspended(true, handoffToGlobal: true)
    }

    private func releaseTransport() {
        guard ownsTransport else { return }
        ownsTransport = false
        record("Global → Local")
        sessionStage = "deactivate"
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActivation = "setActive(false) succeeded"
            sessionStage = "released"
        } catch { rememberFailure(error) }
        triedSpeakerRecovery = false
        NativePlaybackController.shared.setSourceSuspended(false)
        AudioService.shared.setLocalFeedbackEnabled(true)
    }

    private func tick() {
        guard armed else { return }
        #if DEBUG
        defer { updateDiagnostics() }
        #endif
        if !link.hasPeer, ownsTransport {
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
        if link.hasPeer, engine?.isRunning != true, now >= nextRetry {
            nextRetry = now + 1
            holdTransport()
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
        if outputActive {
            status = "PCM recibido · salida activa"
            endActivationWindow()
        }
        else if receiving { status = "PCM recibido · salida física bloqueada" }
        else if link.hasPeer { status = "Enlace localhost abierto · esperando PCM" }
        else { status = "Escuchando · Elige EpicenterDSP Global en el Centro de control" }
    }

    #if DEBUG
    var diagnosticText: String {
        stats.keys.sorted().map { "\($0): \(stats[$0]!)" }.joined(separator: "\n")
    }

    private func updateDiagnostics() {
        var values = processor?.measurements() ?? [:]
        values["listener"] = link.listening
        values["localhostPort"] = MDP_LINK_PORT
        values["peer"] = link.hasPeer
        values["lastPacketUnixMs"] = link.lastPacketMilliseconds
        values["renderedSourceFrames"] = processor?.renderedFrames ?? 0
        values["wireSampleRate"] = 48000
        values["wireChannels"] = 2
        values["transportFormat"] = "48000 Hz · stereo Float32"
        values["sessionStage"] = sessionStage
        values["sessionActivation"] = sessionActivation
        if processor == nil {
            for metric in ["inputRMS", "outputRMS", "inputPeak", "outputPeak", "buffers", "processed"] {
                values[metric] = "—"
            }
        }
        values["interrupted"] = interrupted
        values["transportOwner"] = ownsTransport ? "Global" : "Local"
        values["engineRunning"] = engine?.isRunning == true
        values["local"] = NativePlaybackController.shared.localTransportDescription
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
