#if FUSION_GLOBAL
import AVFoundation
import Combine
import Foundation
import UIKit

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
        observe(AVAudioSession.routeChangeNotification) { [weak self] _ in self?.refreshRoute() }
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
                self.interrupted = true
                self.outputActive = false
                self.interruptionNeedsResume = true
                self.stopEngine()
                self.status = "Interrupción de iOS"
            } else {
                let flags = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                self.interrupted = !AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume)
                self.interruptionNeedsResume = self.interrupted
                self.status = self.interrupted ? "Vuelve a activar Global para reanudar" : "Esperando PCM"
            }
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            guard let self, self.armed else { return }
            self.stopEngine()
            self.interrupted = false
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
        guard link.start() else {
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
        let ownRoute = outputs.contains { port in
            EpicenterGlobalRoute.matches(name: port.portName, uid: port.uid)
        }
        let approvedOutput = outputs.contains { $0.portType != .airPlay }
        safetyBlocked = ownRoute || !approvedOutput
        processor?.permitsOutput = !safetyBlocked
        physicalOutput = (ownRoute || !approvedOutput)
            ? "Sin salida física local segura"
            : outputs.map(\.portName).joined(separator: " · ")
    }

    private func startEngine() throws {
        stopEngine()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default,
            options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
        try? session.setPreferredSampleRate(48000)
        try? session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
        if let builtin = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtin)
        }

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
        try graph.start()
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
        AudioService.shared.setLocalFeedbackEnabled(false)
        NativePlaybackController.shared.setSourceSuspended(true, releaseSession: true)
    }

    private func releaseTransport() {
        guard ownsTransport else { return }
        ownsTransport = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        NativePlaybackController.shared.setSourceSuspended(false)
        AudioService.shared.setLocalFeedbackEnabled(true)
    }

    private func tick() {
        guard armed, !interrupted else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let received = link.receivedFrames
        if received != lastReceived {
            lastReceived = received
            lastPCMTime = now
        }
        receiving = link.hasPeer && now - lastPCMTime < 0.75
        if receiving, engine?.isRunning != true, now >= nextRetry {
            nextRetry = now + 1
            holdTransport()
            do { try startEngine(); connectionFailed = false }
            catch {
                stopEngine()
                releaseTransport()
                connectionFailed = true
                let error = error as NSError
                status = "\(error.domain) (\(error.code))"
                return
            }
        } else if !link.hasPeer, ownsTransport {
            stopEngine()
            releaseTransport()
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
        #if DEBUG
        var values = processor?.measurements() ?? [:]
        values["framesIn"] = received
        values["buffersIn"] = link.receivedBuffers
        values["queue"] = link.bufferedFrames
        values["overruns"] = link.overruns
        values["underruns"] = link.underruns
        values["protocolErrors"] = link.protocolErrors
        values["invalidSamples"] = link.invalidSamples
        let session = AVAudioSession.sharedInstance()
        if engine?.isRunning == true {
            values["hardwareRate"] = session.sampleRate
            values["ioMs"] = session.ioBufferDuration * 1000
            values["outputMs"] = session.outputLatency * 1000
        }
        stats = values
        #endif
    }
}

#endif
