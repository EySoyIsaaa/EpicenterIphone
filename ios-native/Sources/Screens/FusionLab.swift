#if DEBUG
    import SwiftUI
    import Darwin
    import AVFoundation
    import UniformTypeIdentifiers

    struct FusionReport: FileDocument {
        static var readableContentTypes: [UTType] { [.plainText] }
        var text: String
        init(_ text: String) { self.text = text }
        init(configuration: ReadConfiguration) throws { text = "" }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
    }
    struct FusionLab: View {
        @ObservedObject var player = FusionPlayback.shared
        @ObservedObject var lyrics = LyricsEngine.shared
        @ObservedObject var account = AppleMusicProvider.shared
        @AppStorage("fusion.lrclib") var lrclib = false
        @State private var exporting = false
        @State private var report = FusionReport("")
        var metrics: [String] {
            let s = AVAudioSession.sharedInstance(), p = player.active
            let audio = player.local.audio
            var usage = rusage()
            let measured = getrusage(RUSAGE_SELF, &usage) == 0
            let userTime = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            let systemTime = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
            let cpu = measured ? String(format: "%.2f s", userTime + systemTime) : "—"
            let memory = measured ? String(format: "%.1f MiB", Double(usage.ru_maxrss) / 1_048_576) : "—"
            return ["CPU acumulada del proceso · " + cpu, "Pico de memoria del proceso · " + memory, "Fuente · " + p.source.rawValue, "Autorización MusicKit · \(account.authorized)", "Vinculado · \(account.linked)", "Suscripción de catálogo · \(account.subscribed)",
                    "Reproducción · \(p.playing)", "Posición · \(String(format: "%.2f", p.position)) s",
                    "Acceso PCM · \(p.capabilities.pcm)", "EpicenterDSPCore activo · \(p.capabilities.customDSP && p.playing && audio.epicenterEnabled)",
                    "Backend · " + (player.source == .apple ? "MusicKit" : (audio.customPath ? "AVAudioEngine · PCM" : "AVAudioEngine")),
                    "EQ / Reverb / Hall · \(player.source == .local && audio.eqEnabled) / \(player.source == .local && audio.reverbEnabled) / \(player.source == .local && audio.concertHallEnabled)",
                    "Salida del sistema · \(Int(s.sampleRate)) Hz · \(s.outputNumberOfChannels) canales",
                    "Búfer E/S · \(s.ioBufferDuration * 1000) ms", "Latencia de salida reportada · \(s.outputLatency * 1000) ms",
                    "Letras · \(lyrics.document?.mode ?? "—")", "Línea · \(lyrics.document?.active(Int(p.position * 1000) + lyrics.offset).map { String($0 + 1) } ?? "—")",
                    "Desfase · \(lyrics.offset) ms", "Entradas en caché · \(lyrics.cachedCount)"]
        }
        var body: some View { List {
            NavigationLink("Pruebas de procesamiento PCM") { FusionPCMExperimentView() }
            Text(player.recording?.title ?? "Sin pista")
            ForEach(metrics, id: \.self) { Text($0) }
            Text(lyrics.source); Text(lyrics.status); Text(account.message)
            Toggle("Buscar en LRCLIB", isOn: $lrclib).disabled(!FusionRights.lrclib).onChange(of: lrclib) { _ in lyrics.clearCache(); lyrics.load(lyrics.recording, force: true) }
            Button("Limpiar caché de letras") { lyrics.clearCache() }
            Button("Exportar diagnóstico") { report = FusionReport(metrics.joined(separator: "\n")); exporting = true }
        }.navigationTitle("Fusion Lab").fileExporter(isPresented: $exporting, document: report, contentType: .plainText, defaultFilename: "Fusion-diagnostico") { _ in }}
    }
#endif
