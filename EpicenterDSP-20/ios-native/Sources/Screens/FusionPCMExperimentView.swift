#if DEBUG || EPICENTER_LAB
import AVFoundation
import MediaPlayer
import SwiftUI
import UniformTypeIdentifiers

struct FusionPCMExperimentView: View {
    @Environment(\.scenePhase) private var phase
    @State private var experiment: FusionPCMExperiment?
    @State private var player: AVPlayer?
    @State private var scopedURL: URL?
    @State private var pending: Task<Void, Never>?
    @State private var source = ""
    @State private var systemStatus = ""
    @State private var libraryStatus = ""
    @State private var mediaItem: MPMediaItem?
    @State private var httpsURL = ""
    @State private var importing = false
    @State private var picking = false
    @State private var intensity: Float = 70
    @State private var effect = true
    @State private var running = false
    /// Exclusive lab ownership of the audio session (AudioSessionAuthority epoch).
    @State private var labEpoch: UInt64?
    @State private var snapshot: [String: Any] = [:]
    @State private var report = FusionReport("")
    @State private var exporting = false

    var body: some View {
        List {
            Section("Entradas autorizadas") {
                Button("Señal propia · AVAudioEngine") { playEngine() }
                Button("Señal propia · AVPlayer y tap clásico") {
                    startPlayer(url: nil, mixed: false, label: "Señal propia · AVPlayer / tap de pista")
                }
                Button("Archivo propio · AVPlayer y tap clásico") { importing = true }
                Button("Inspeccionar una pista de la biblioteca de iOS") { openLibraryPicker() }
                if !libraryStatus.isEmpty { Text(libraryStatus).font(.footnote) }
                if let item = mediaItem, !item.hasProtectedAsset, let url = item.assetURL {
                    Button("Probar este recurso sin DRM que puedo procesar") {
                        startPlayer(url: url, mixed: false, label: "Biblioteca de iOS · recurso sin DRM / tap de pista")
                    }
                }
            }
            Section("HLS sin FairPlay · iOS 27") {
                if FusionPCMExperiment.mixedTapAvailable {
                    TextField("URL HTTPS de un stream propio", text: $httpsURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Procesar mi stream HLS") { playHLS() }
                } else {
                    Text("El tap de mezcla HLS requiere SDK y dispositivo iOS 27 o posterior.")
                }
            }
            Section("Comparación A/B") {
                Picker("Salida", selection: $effect) {
                    Text("A · Directa").tag(false)
                    Text("B · Epicenter").tag(true)
                }.pickerStyle(.segmented)
                Slider(value: $intensity, in: 0...100, step: 1) {
                    Text("Intensidad de Epicenter")
                }.accessibilityValue("\(Int(intensity)) %")
                Text("Epicenter · \(Int(intensity)) %")
                Button("Detener", action: stop).disabled(!running)
            }
            Section("Mediciones") {
                ForEach(lines, id: \.self) { Text($0).font(.footnote.monospacedDigit()) }
                if let bands = snapshot["bands"] as? [[Double]], !bands.isEmpty {
                    ForEach(bands, id: \.first) { band in
                        if band.count == 4 {
                            Text("\(Int(band[0]))–\(Int(band[1])) Hz · \(power(band[2])) → \(power(band[3])) dBFS")
                                .font(.caption.monospacedDigit())
                        }
                    }
                    Text("Espectro de entrada → salida. Ventana Hann de 8192 muestras por canal.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Exportar mediciones") {
                    let bands = snapshot["bands"] as? [[Double]] ?? []
                    let spectrum = bands.filter { $0.count == 4 }.map {
                        "\(Int($0[0]))–\(Int($0[1])) Hz: \(power($0[2])) → \(power($0[3])) dBFS"
                    }
                    report = FusionReport((lines + spectrum).joined(separator: "\n"))
                    exporting = true
                }.disabled(source.isEmpty)
            }
        }
        .navigationTitle("Pruebas PCM")
        .fileExporter(isPresented: $exporting, document: report, contentType: .plainText,
                      defaultFilename: "Fusion-PCM") { _ in }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            do {
                startPlayer(url: try result.get(), mixed: false, label: "Archivo autorizado · AVPlayer / tap de pista")
            } catch { systemStatus = errorCode(error) }
        }
        .sheet(isPresented: $picking) {
            FusionMediaPicker { item in
                mediaItem = item
                libraryStatus = item.map {
                    "Biblioteca · protegido: \($0.hasProtectedAsset ? "sí" : "no") · " +
                    "URL de recurso: \($0.assetURL == nil ? "ausente" : "presente") · " +
                    "nube: \($0.isCloudItem ? "sí" : "no")"
                } ?? ""
                picking = false
            }
        }
        .onChange(of: effect) { _ in applyControls() }
        .onChange(of: intensity) { _ in applyControls() }
        .onChange(of: phase) { value in if value == .background && running { stop() } }
        .onDisappear(perform: stop)
        .task {
            while !Task.isCancelled {
                sample()
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            }
        }
    }

    private func number(_ key: String) -> Double { (snapshot[key] as? NSNumber)?.doubleValue ?? 0 }
    private func integer(_ key: String) -> Int { Int(number(key)) }
    private func power(_ value: Double) -> String { String(format: "%.1f", 10 * log10(max(value, 1e-16))) }
    private func measure(_ key: String) -> String { String(format: "%.6f", number(key)) }
    private func errorCode(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) (\(error.code))"
    }

    private var lines: [String] {
        let received = integer("buffers") > 0
        let hasSpectrum = !(snapshot["bands"] as? [[Double]] ?? []).isEmpty
        return [
            "iOS · \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Salida · \(AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", "))",
            "E/S del sistema · \(String(format: "%.2f", AVAudioSession.sharedInstance().ioBufferDuration * 1000)) ms por búfer · \(String(format: "%.2f", AVAudioSession.sharedInstance().outputLatency * 1000)) ms de latencia de salida reportada",
            "Selección A/B · \(effect ? "B" : "A") · intensidad \(Int(intensity)) %",
            "Fuente de la prueba · \(source.isEmpty ? "—" : source)",
            "PCM observado · \(received ? "sí" : "aún sin muestras") · \(running ? "prueba iniciada" : "detenida")",
            "Transporte · \(systemStatus.isEmpty ? "—" : systemStatus)",
            "Formato PCM · \(received ? "\(integer("rate")) Hz · \(integer("channels")) canales" : "—")",
            "Callbacks · \(integer("callbacks"))",
            "Bloques PCM recibidos / procesados con DSP · \(integer("buffers")) / \(integer("processed"))",
            "Frames recibidos / omitidos del análisis · \(integer("frames")) / \(integer("droppedFrames"))",
            "Último bloque · \(integer("lastFrames")) frames",
            "RMS entrada / salida / diferencia · \(received ? "\(measure("inputRMS")) / \(measure("outputRMS")) / \(measure("differenceRMS"))" : "—")",
            "Potencia 20–120 Hz, entrada → salida · \(hasSpectrum ? "\(power(number("inputBassPower"))) → \(power(number("outputBassPower"))) dBFS" : "—")",
            "Sintetizador en último bloque · \(number("effectActive") > 0 ? "activo · puerta \(measure("gate")) · envolvente \(measure("synth"))" : "en bypass o sin señal medida")",
            "Tiempo de cómputo del núcleo último / pico · \(integer("lastMicroseconds")) / \(integer("peakMicroseconds")) µs",
            "Muestras limitadas · \(integer("clippedSamples"))",
            "Estado del callback (OSStatus o error de formato) · \(integer("error"))"
        ]
    }

    @MainActor private func newExperiment(_ label: String) throws -> FusionPCMExperiment {
        #if FUSION_GLOBAL
        if #available(iOS 27.0, *), GlobalPlayback.shared.armed { throw ProbeError.globalActive }
        #endif
        stop()
        // Exclusive: Local yields completely (never constructed if it does not exist).
        guard let epoch = AudioRouteCoordinator.shared.claimLab() else { throw ProbeError.globalActive }
        labEpoch = epoch
        running = true
        source = label
        systemStatus = "Preparando"
        snapshot = [:]
        let instance = FusionPCMExperiment()
        experiment = instance
        applyControls()
        try AudioSessionAuthority.shared.perform("PCM experiment.setCategory(playback)", owner: .lab, epoch: epoch) {
            try $0.setCategory(.playback, mode: .default, options: [])
        }
        try AudioSessionAuthority.shared.perform("PCM experiment.setActive(true)", owner: .lab, epoch: epoch) { try $0.setActive(true) }
        return instance
    }

    @MainActor private func playEngine() {
        do {
            let instance = try newExperiment("Señal propia · AVAudioSourceNode")
            try instance.startEngine(buffer: Self.fixture())
            systemStatus = "AVAudioEngine en marcha"
        } catch {
            systemStatus = errorCode(error)
            stop()
        }
    }

    @MainActor private func playHLS() {
        guard let url = URL(string: httpsURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, url.pathExtension.lowercased() == "m3u8" else {
            systemStatus = "Se requiere una URL HTTPS a un .m3u8 propio sin credenciales."
            return
        }
        startPlayer(url: url, mixed: true, label: "HLS propio · AVPlayer / tap de mezcla")
    }

    @MainActor private func startPlayer(url: URL?, mixed: Bool, label: String) {
        do {
            let instance = try newExperiment(label)
            pending = Task { @MainActor in
                do {
                    let target: URL
                    if let url { target = url }
                    else { target = try Self.fixtureFile() }
                    let scoped = target.startAccessingSecurityScopedResource()
                    let asset = AVURLAsset(url: target)
                    // Keep the security scope as long as the player can read the file.
                    if scoped { scopedURL = target }
                    if try await asset.load(.hasProtectedContent) { throw ProbeError.protectedContent }
                    let track: AVAssetTrack?
                    if mixed { track = nil }
                    else {
                        guard let audio = try await asset.loadTracks(withMediaType: .audio).first else {
                            throw ProbeError.noTrack
                        }
                        track = audio
                    }
                    try Task.checkCancellation()
                    let item = AVPlayerItem(asset: asset)
                    try instance.attach(item: item, track: track)
                    player = AVPlayer(playerItem: item)
                    player?.play()
                } catch {
                    guard !Task.isCancelled else { return }
                    systemStatus = errorCode(error)
                    stop()
                }
            }
        } catch {
            systemStatus = errorCode(error)
            stop()
        }
    }

    private enum ProbeError: Int, Error { case protectedContent = 1, noTrack = 2, invalidFixture = 3, globalActive = 4 }

    @MainActor private func openLibraryPicker() {
        MPMediaLibrary.requestAuthorization { status in
            Task { @MainActor in
                if status == .authorized { picking = true }
                else { libraryStatus = "Permiso de biblioteca · \(status.rawValue)" }
            }
        }
    }

    private func applyControls() { experiment?.configure(enabled: effect, intensity: intensity) }

    private func sample() {
        guard running else { return }
        if let experiment { snapshot = experiment.measurements() }
        if let player {
            if let error = player.currentItem?.error { systemStatus = errorCode(error); return }
            switch player.timeControlStatus {
            case .playing: systemStatus = "AVPlayer reproduciendo · \(Int(player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0)) s"
            case .waitingToPlayAtSpecifiedRate:
                systemStatus = player.reasonForWaitingToPlay?.rawValue ?? "AVPlayer esperando"
            case .paused: systemStatus = "AVPlayer pausado o fin de pista"
            @unknown default: systemStatus = "AVPlayer · estado desconocido"
            }
        }
    }

    private func stop() {
        let heldTransport = running
        pending?.cancel()
        pending = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        experiment?.stop()
        if let scopedURL { scopedURL.stopAccessingSecurityScopedResource() }
        scopedURL = nil
        running = false
        if heldTransport, let epoch = labEpoch {
            try? AudioSessionAuthority.shared.perform("PCM experiment.setActive(false)", owner: .lab, epoch: epoch) {
                try $0.setActive(false, notifyOthers: true)
            }
            AudioRouteCoordinator.shared.releaseLab(epoch: epoch)
        }
        labEpoch = nil
    }

    static func fixture() throws -> AVAudioPCMBuffer {
        let rate = 48000.0
        let count = AVAudioFrameCount(2 * rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let channels = buffer.floatChannelData else { throw ProbeError.invalidFixture }
        buffer.frameLength = count
        for i in 0..<Int(count) {
            let phase = 2 * Double.pi * Double(i) / rate
            let bass = 0.15 * sin(84 * phase)
            let harmonics = 0.035 * sin(168 * phase)
            let reference = 0.025 * sin(660 * phase)
            channels[0][i] = Float(bass + harmonics + reference)
            channels[1][i] = Float(bass + harmonics - reference)
        }
        return buffer
    }

    static func fixtureFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Fusion-PCM-control.wav")
        let pcm = try fixture()
        let file = try AVAudioFile(forWriting: url, settings: pcm.format.settings)
        for _ in 0..<15 { try file.write(from: pcm) }
        return url
    }
}

private struct FusionMediaPicker: UIViewControllerRepresentable {
    let result: (MPMediaItem?) -> Void
    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.showsCloudItems = true
        picker.showsItemsWithProtectedAssets = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: MPMediaPickerController, context: Context) {}
    func makeCoordinator() -> Delegate { Delegate(result: result) }
    final class Delegate: NSObject, MPMediaPickerControllerDelegate {
        let result: (MPMediaItem?) -> Void
        init(result: @escaping (MPMediaItem?) -> Void) { self.result = result }
        func mediaPicker(_ sender: MPMediaPickerController, didPickMediaItems collection: MPMediaItemCollection) {
            result(collection.items.first)
        }
        func mediaPickerDidCancel(_ sender: MPMediaPickerController) { result(nil) }
    }
}
#endif
