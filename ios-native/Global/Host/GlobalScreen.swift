#if FUSION_GLOBAL
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct GlobalScreen: View {
    @ObservedObject private var audio = GlobalPlayback.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Activar Global", isOn: Binding(get: { audio.armed }, set: audio.setArmed))
                        .tint(Theme.red)
                    Label(audio.status, systemImage: audio.receiving ? "waveform" : "speaker.wave.2")
                        .foregroundStyle(audio.receiving ? Theme.red : Theme.textPrimary)
                    Text("Salida física · \(audio.physicalOutput)").foregroundStyle(Theme.textSecondary)
                    Text("Reproduce audio en otra app. Abre el selector de salida del Centro de control y elige EpicenterDSP Global.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }.padding().background(Theme.card, in: RoundedRectangle(cornerRadius: 14))

                Picker("Modo", selection: $audio.settings.headphones) {
                    Text("Classic").tag(false)
                    Text("Headphones").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Bypass A/B", isOn: $audio.settings.bypass).tint(Theme.red)
                KnobControl(label: "Epicenter", value: audio.settings.intensity, range: 0...100, unit: "%",
                            size: 144, featured: true) { audio.settings.intensity = $0 }
                HStack {
                    KnobControl(label: "Sweep", value: audio.settings.sweep, range: 27...63, unit: " Hz",
                                disabled: audio.settings.headphones) { audio.settings.sweep = $0 }
                    KnobControl(label: "Width", value: audio.settings.width, range: 0...100, unit: "%",
                                disabled: audio.settings.headphones) { audio.settings.width = $0 }
                    KnobControl(label: "Balance", value: audio.settings.balance, range: 0...100, unit: "%",
                                disabled: audio.settings.headphones) { audio.settings.balance = $0 }
                }
                HStack {
                    Text("Volumen")
                    Slider(value: $audio.settings.volume, in: 0...100, step: 1).tint(Theme.red)
                    Text("\(Int(audio.settings.volume)) %").monospacedDigit()
                }

                NavigationLink { GlobalEqualizer() } label: { Label("Ecualizador de 31 bandas y presets", systemImage: "slider.vertical.3") }
                NavigationLink { GlobalDiagnostics() } label: { Label("Diagnóstico de Global", systemImage: "waveform.path") }
            }.padding().padding(.bottom, 60)
        }
        .background { BrandBackground() }
    }
}

@MainActor
struct GlobalEqualizer: View {
    @ObservedObject private var audio = GlobalPlayback.shared

    var body: some View {
        List {
            Toggle("Ecualizador activo", isOn: $audio.settings.eqEnabled).tint(Theme.red)
            Menu("Presets") {
                ForEach(GlobalEQPreset.all, id: \.name) { preset in
                    Button(preset.name) {
                        var settings = audio.settings
                        settings.gains = preset.gains
                        settings.preamp = preset.preamp
                        settings.eqEnabled = true
                        audio.settings = settings
                    }
                }
                Button("Restablecer") {
                    var settings = audio.settings
                    settings.gains = Array(repeating: 0, count: 31)
                    settings.preamp = 0
                    audio.settings = settings
                }
            }
            Section("Curva en dB") {
                EQCurve(gains: audio.settings.gains, range: -8...8, enabled: audio.settings.eqEnabled).frame(height: 96)
                ForEach(EpicenterEqualizer.frequencies.indices, id: \.self) { i in
                    HStack {
                        Text("\(EpicenterEqualizer.frequencies[i], specifier: "%g") Hz").frame(width: 72, alignment: .leading)
                        Slider(value: $audio.settings.gains[i], in: -8...8, step: 0.5).tint(Theme.red)
                        Text("\(audio.settings.gains[i], specifier: "%+.1f")").monospacedDigit()
                    }
                }
            }
        }.navigationTitle("EQ Global")
    }
}

@MainActor
struct GlobalDiagnostics: View {
    @ObservedObject private var audio = GlobalPlayback.shared
    @State private var export = false

    private func value(_ key: String) -> Double? { (audio.stats[key] as? NSNumber)?.doubleValue }
    private func number(_ key: String, digits: Int = 0) -> String {
        value(key).map { String(format: "%.*f", digits, $0) } ?? "—"
    }
    private func db(_ power: Double) -> String { String(format: "%.1f", 10 * log10(max(power, 1e-16))) }

    private var lines: [String] {
        [
            "Extensión · \(audio.status)",
            "Salida · \(audio.physicalOutput)",
            "PCM · \(audio.receiving ? "Float32 intercalado · 48 kHz · 2 canales" : "Sin muestras recientes")",
            "Hardware · \(number("hardwareRate")) Hz",
            "Buffers recibidos / pasados por el DSP · \(number("buffersIn")) / \(number("processed"))",
            "Frames recibidos · \(number("framesIn")) · cola: \(number("queue"))",
            "RMS entrada → salida del núcleo · \(number("inputRMS", digits: 6)) → \(number("outputRMS", digits: 6))",
            "Pico de entrada → salida del núcleo · \(number("inputPeak", digits: 6)) → \(number("outputPeak", digits: 6))",
            "RMS de la diferencia · \(number("differenceRMS", digits: 6))",
            "Potencia 20–120 Hz · " + (value("inputBass").map { db($0) } ?? "—") + " → " + (value("outputBass").map { db($0) } ?? "—") + " dBFS",
            "Límite de pico de la etapa PCM · \(number("ceilingReduction", digits: 2)) dB",
            "Muestras limitadas · \(number("clipped"))",
            "E/S reportada · \(number("ioMs", digits: 2)) ms · salida: \(number("outputMs", digits: 2)) ms",
            "Cómputo del núcleo último / pico · \(number("lastUS")) / \(number("peakUS")) µs",
            "Underruns · \(number("underruns")) · frames descartados por overrun: \(number("overruns"))",
            "Bytes inválidos IPC · \(number("protocolErrors")) · muestras saneadas: \(number("invalidSamples"))",
            "Núcleo · \(value("active") == 1 ? (audio.settings.headphones ? "Headphones" : "Classic") : "Bypass o sin procesamiento")",
            "Envolvente Classic · \(number("synth", digits: 6))",
            "EQ y limitador de Apple están después del punto de medición PCM."
        ]
    }

    private var spectrum: [String] {
        let bands = audio.stats["bands"] as? [[Double]] ?? []
        return bands.filter { $0.count == 4 }.map {
            "\(Int($0[0]))–\(Int($0[1])) Hz · \(db($0[2])) → \(db($0[3])) dBFS"
        }
    }

    var body: some View {
        List {
            Section("Ruta y señal") { ForEach(lines, id: \.self) { Text($0).font(.footnote.monospacedDigit()) } }
            Section("Espectro antes y después del DSP") {
                ForEach(spectrum, id: \.self) { Text($0).font(.caption.monospacedDigit()) }
            }
            Button("Exportar diagnóstico") { export = true }
        }.navigationTitle("Diagnóstico Global")
        .fileExporter(isPresented: $export, document: GlobalReport((lines + spectrum).joined(separator: "\n")),
                      contentType: .plainText, defaultFilename: "EpicenterDSP-Global") { _ in }
    }
}
#endif
