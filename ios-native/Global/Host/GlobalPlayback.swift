#if FUSION_GLOBAL
import AVFoundation
import Combine
import Foundation
import UIKit

@MainActor
final class GlobalPlayback: ObservableObject {
    static let shared = GlobalPlayback()

    @Published private(set) var armed = false
    @Published private(set) var status = "Desactivado"
    @Published private(set) var physicalOutput = "—"
    @Published private(set) var receiving = false
    @Published private(set) var stats: [String: Any] = [:]
    @Published var settings: GlobalSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
            applySettings()
        }
    }

    private static let defaultsKey = "fusion.global.controls"
    private let link = MDPLinkReceiver.shared
    private var engine: AVAudioEngine?
    private var processor: GlobalAudio?
    private var eq: AVAudioUnitEQ?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var activationWindow = UIBackgroundTaskIdentifier.invalid
    private var interrupted = false
    private var lastReceived: UInt64 = 0
    private var lastPCMTime = -Double.infinity
    private var nextRetry = 0.0

    private init() {
        let stored = UserDefaults.standard.data(forKey: Self.defaultsKey)
        var initial = stored.flatMap { try? JSONDecoder().decode(GlobalSettings.self, from: $0) } ?? GlobalSettings()
        if initial.gains.count != EpicenterEqualizer.frequencies.count { initial.gains = GlobalSettings().gains }
        settings = initial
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
                self.stopEngine()
                self.status = "Interrupción de iOS"
            } else {
                let flags = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                self.interrupted = !AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume)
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
        guard link.start() else {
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
        receiving = false
        status = "Desactivado"
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopEngine() {
        processor?.permitsOutput = false
        engine?.stop()
        engine = nil
        processor = nil
        eq = nil
    }

    private func refreshRoute() {
        guard armed else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let ownRoute = outputs.contains { port in
            EpicenterGlobalRoute.matches(name: port.portName, uid: port.uid)
        }
        let approvedOutput = outputs.contains { $0.portType != .airPlay }
        processor?.permitsOutput = !ownRoute && approvedOutput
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
        let equalizer = AVAudioUnitEQ(numberOfBands: EpicenterEqualizer.frequencies.count)
        for (band, frequency) in zip(equalizer.bands, EpicenterEqualizer.frequencies) {
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 1.0 / 3.0
            band.bypass = false
        }
        let protection = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)
        graph.attach(source.source)
        graph.attach(equalizer)
        graph.attach(protection)
        graph.connect(source.source, to: equalizer, format: format)
        graph.connect(equalizer, to: protection, format: format)
        graph.connect(protection, to: graph.mainMixerNode, format: format)
        graph.prepare()
        // AVAudioEngine negotiates the device rate at the physical output.
        try graph.start()
        engine = graph
        processor = source
        eq = equalizer
        applySettings()
        refreshRoute()
    }

    private func applySettings() {
        processor?.configure(enabled: !settings.bypass, headphones: settings.headphones,
            intensity: Float(settings.intensity), sweep: Float(settings.sweep),
            width: Float(settings.width), balance: Float(settings.balance), volume: Float(settings.volume))
        guard let eq else { return }
        let active = settings.eqEnabled && !settings.bypass
        eq.bypass = !active
        let gains = Array((settings.gains + Array(repeating: 0, count: 31)).prefix(31)).map(Float.init)
        for (band, gain) in zip(eq.bands, gains) { band.gain = active ? min(8, max(-8, gain)) : 0 }
        let preamp = settings.preamp == 0 ? -EpicenterEqualizer.headroom(for: gains) : Float(settings.preamp)
        eq.globalGain = active ? preamp : 0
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
        if link.hasPeer, engine?.isRunning != true, now >= nextRetry {
            nextRetry = now + 1
            do { try startEngine() }
            catch {
                let error = error as NSError
                status = "\(error.domain) (\(error.code))"
                return
            }
        } else if !link.hasPeer, engine != nil {
            stopEngine()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        refreshRoute()
        if receiving, processor?.permitsOutput == true {
            status = "PCM recibido · salida activa"
            endActivationWindow()
        }
        else if receiving { status = "PCM recibido · salida física bloqueada" }
        else if link.hasPeer { status = "Enlace localhost abierto · esperando PCM" }
        else { status = "Escuchando · Elige EpicenterDSP Global en el Centro de control" }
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
    }
}

struct GlobalSettings: Codable {
    var bypass = true
    var headphones = false
    var eqEnabled = false
    var intensity = 70.0
    var sweep = 45.0
    var width = 50.0
    var balance = 100.0
    var volume = 100.0
    var gains = Array(repeating: 0.0, count: 31)
    var preamp = 0.0
}
#endif
