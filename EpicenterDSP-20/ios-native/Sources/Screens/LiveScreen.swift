import SwiftUI
import UIKit

enum LiveSupport {
    static var available: Bool {
        #if FUSION_GLOBAL
        if #available(iOS 27.0, *) { return true }
        #endif
        return false
    }
}

struct LiveScreen: View {
    let showTutorial: () -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    #if FUSION_GLOBAL
                    if #available(iOS 27.0, *) {
                        LiveConnection()
                    } else {
                        unavailableCard
                    }
                    #else
                    unavailableCard
                    #endif
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background { BrandBackground() }
            .navigationTitle(L("Tiempo real", "Live"))
        }.navigationViewStyle(.stack)
    }

    private var unavailableCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("Tiempo real requiere iOS 27 y una instalación compatible.",
                    "Live requires iOS 27 and a compatible installation."), systemImage: "info.circle")
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("epicenter.live.unavailable")
            Button(action: showTutorial) {
                Label(L("Ver tutorial", "View guide"), systemImage: "questionmark.circle")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Theme.card, Theme.card.opacity(0.35)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

#if FUSION_GLOBAL
/// Estado visible de Global, derivado solo de lo que publica `GlobalPlayback`.
private enum LivePhase: Equatable {
    case off, waiting, receiving, connected, processing, interrupted, blocked, failed

    var tint: Color {
        switch self {
        case .off: return Theme.textMuted
        case .waiting, .receiving: return Theme.red.opacity(0.75)
        case .connected, .processing: return Theme.red
        case .interrupted, .blocked: return .orange
        case .failed: return .yellow
        }
    }

    var symbol: String {
        switch self {
        case .off: return "power"
        case .waiting: return "antenna.radiowaves.left.and.right"
        case .receiving, .connected, .processing: return "waveform"
        case .interrupted: return "pause.fill"
        case .blocked, .failed: return "exclamationmark.triangle.fill"
        }
    }

    var isLive: Bool { self == .connected || self == .processing }
}

@available(iOS 27.0, *)
private struct LiveConnection: View {
    @ObservedObject private var global = GlobalPlayback.shared
    @State private var showGuide = false
    #if DEBUG || EPICENTER_LAB
    /// Diagnóstico solo para desarrollo: mantener pulsado el título del estado 2 s.
    @State private var developerTools = false
    #endif

    var body: some View {
        VStack(spacing: 18) {
            hero
            indicators
            platforms
            Text(hint)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .accessibilityIdentifier("epicenter.live.hint")
                .animation(.smooth, value: hint)
            Button { showGuide = true } label: {
                Label(L("Cómo funciona", "How it works"), systemImage: "sparkles")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            .accessibilityIdentifier("epicenter.live.howItWorks")
            #if DEBUG || EPICENTER_LAB
            if developerTools { diagnostics }
            #endif
        }
        .sheet(isPresented: $showGuide) { LiveGuide() }
        .sensoryFeedback(trigger: global.armed) { _, armed -> SensoryFeedback? in
            armed ? SensoryFeedback.impact(weight: .heavy) : SensoryFeedback.impact(weight: .light)
        }
        .sensoryFeedback(.success, trigger: phase.isLive) { _, live in live }
        .sensoryFeedback(.warning, trigger: phase) { _, now in now == .blocked || now == .failed }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: phase)
        #if DEBUG || EPICENTER_LAB
        .onAppear { global.updateDiagnostics() }
        #endif
    }

    // MARK: Interruptor y estado

    private var hero: some View {
        VStack(spacing: 18) {
            ZStack {
                StatusRings(phase: phase)
                Button { global.setArmed(!global.armed) } label: {
                    Image(systemName: phase.symbol)
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(global.armed ? .white : Theme.textPrimary)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.variableColor.iterative, isActive: phase == .processing)
                        .frame(width: 108, height: 108)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(global.armed ? phase.tint.opacity(0.55) : nil).interactive(), in: Circle())
                .shadow(color: global.armed ? phase.tint.opacity(0.45) : .clear, radius: 24)
                .accessibilityLabel(L("Activar Global", "Enable Global"))
                .accessibilityValue(global.armed ? L("Activado", "On") : L("Desactivado", "Off"))
                .accessibilityAddTraits(.isToggle)
                .accessibilityIdentifier("epicenter.live.toggle")
            }
            .frame(height: 210)

            VStack(spacing: 6) {
                Text(status)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(phase == .off ? Theme.textPrimary : phase.tint)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                    .accessibilityIdentifier("epicenter.live.status")
                    #if DEBUG || EPICENTER_LAB
                    .onLongPressGesture(minimumDuration: 2) { withAnimation(.smooth) { developerTools.toggle() } }
                    #endif
                Text(global.armed ? L("Toca para desactivar", "Tap to turn off") : L("Toca para activar Global", "Tap to turn on Global"))
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: Indicadores

    private var indicators: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            StatusChip(title: "Global", value: global.armed ? L("Activado", "On") : L("Desactivado", "Off"),
                       symbol: "power", tint: global.armed ? Theme.red : Theme.textMuted)
            StatusChip(title: L("Conexión", "Connection"), value: connectionText,
                       symbol: "antenna.radiowaves.left.and.right", tint: connectionTint)
            StatusChip(title: L("Salida", "Output"), value: outputText, symbol: "headphones", tint: outputTint)
            StatusChip(title: L("Procesamiento", "Processing"), value: processingText,
                       symbol: "waveform", tint: phase == .processing ? Theme.red : Theme.textMuted)
        }
    }

    private var connectionText: String {
        switch phase {
        case .off: return "—"
        case .waiting: return L("Esperando", "Waiting")
        case .failed: return L("Error", "Error")
        case .interrupted: return L("Interrumpida", "Interrupted")
        default: return L("Conectada", "Connected")
        }
    }

    private var connectionTint: Color {
        switch phase {
        case .off: return Theme.textMuted
        case .waiting: return Theme.red.opacity(0.75)
        case .failed: return .yellow
        case .interrupted: return .orange
        default: return .green
        }
    }

    private var outputName: String? {
        let name = global.physicalOutput.trimmingCharacters(in: .whitespaces)
        return global.outputActive && !name.isEmpty && name != "—" ? name : nil
    }

    private var outputText: String {
        if phase == .blocked { return L("No disponible", "Unavailable") }
        return outputName ?? "—"
    }

    private var outputTint: Color {
        if phase == .blocked { return .orange }
        return outputName == nil ? Theme.textMuted : .green
    }

    private var processingText: String {
        switch phase {
        case .processing: return "Epicenter"
        case .connected: return L("Directo", "Direct")
        default: return "—"
        }
    }

    // MARK: Plataformas

    private var platforms: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Funciona con", "Works with"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textMuted)
                .textCase(.uppercase)
            HStack(spacing: 8) {
                ForEach(["Apple Music", "Spotify", "YouTube"], id: \.self) { name in
                    Text(name)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .glassEffect(.regular, in: Capsule())
                }
            }
            Text(L("Y muchas más", "And many more"))
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Textos

    private var effectApplied: Bool {
        let dsp = global.controls
        return (dsp.enabled && dsp.intensity > 0) || dsp.eqEnabled || dsp.preamp != 0
            || (dsp.reverb && dsp.reverbAmount > 0) || (dsp.hall && dsp.hallAmount > 0)
    }

    private var phase: LivePhase {
        if global.outputActive { return effectApplied ? .processing : .connected }
        if global.safetyBlocked && global.receiving && !global.connectionFailed { return .blocked }
        if global.connectionFailed { return .failed }
        if global.interruptionNeedsResume { return .interrupted }
        if global.receiving { return .receiving }
        if global.armed { return .waiting }
        return .off
    }

    private var status: String {
        switch phase {
        case .processing: return L("Procesando audio en tiempo real", "Processing audio in real time")
        case .connected: return L("Conectado · Audio en reproducción", "Connected · Playing audio")
        case .blocked: return L("Salida física no disponible", "Physical output unavailable")
        case .failed: return L("No se pudo conectar el audio", "Audio couldn’t connect")
        case .interrupted: return L("Audio interrumpido", "Audio interrupted")
        case .receiving: return L("Audio recibido", "Receiving audio")
        case .waiting: return L("Esperando conexión", "Waiting for connection")
        case .off: return L("Desactivado", "Off")
        }
    }

    private var hint: String {
        if global.armed && global.safetyBlocked && global.receiving {
            return L("EpicenterDSP no reproduce nada mientras no haya una salida física segura. Conecta tus audífonos, el auto o un altavoz, o desconecta AirPlay, y vuelve a intentarlo.",
                     "EpicenterDSP stays silent until there is a safe physical output. Connect headphones, your car or a speaker, or disconnect AirPlay, then try again.")
        }
        if global.armed {
            return L("Reproduce en otra app. Abre el Centro de control y selecciona EpicenterDSP Global como salida. Mientras Tiempo real esté activo, tu biblioteca local queda en pausa.",
                     "Play audio in another app. Open Control Center and choose EpicenterDSP Global as the output. While Live is on, your local library stays paused.")
        }
        return L("Si Global sigue seleccionado, vuelve a elegir tus audífonos o altavoces en el Centro de control.",
                 "If Global is still selected, choose your headphones or speakers again in Control Center.")
    }

    // MARK: Solo desarrollo

    #if DEBUG || EPICENTER_LAB
    private var diagnostics: some View {
        DisclosureGroup(L("Diagnóstico de audio", "Audio diagnostics")) {
            VStack(alignment: .leading, spacing: 10) {
                HandoffRecipePicker()
                RoutingVariantPicker()
                Button(L("Copiar diagnóstico", "Copy diagnostics")) {
                    UIPasteboard.general.string = global.diagnosticText
                }
                Text(verbatim: global.diagnosticText)
                    .font(.caption.monospaced()).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .onAppear { global.updateDiagnostics() }
    }
    #endif
}

/// Ondas alrededor del interruptor; su ritmo y color siguen el estado.
@available(iOS 27.0, *)
private struct StatusRings: View {
    let phase: LivePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var period: Double {
        switch phase {
        case .processing: return 1.6
        case .connected, .receiving: return 2.4
        default: return 3.2
        }
    }

    var body: some View {
        let animated = phase != .off && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animated)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [phase.tint.opacity(phase == .off ? 0.08 : 0.32), .clear],
                                         center: .center, startRadius: 10, endRadius: 105))
                    .frame(width: 210, height: 210)
                ForEach(0..<3, id: \.self) { ring in
                    let progress = animated ? (time / period + Double(ring) / 3).truncatingRemainder(dividingBy: 1) : 0.35 + 0.2 * Double(ring)
                    Circle()
                        .stroke(phase.tint.opacity((phase == .off ? 0.18 : 0.55) * (1 - progress)), lineWidth: 1.5)
                        .frame(width: 112 + 96 * progress, height: 112 + 96 * progress)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Indicador compacto de cristal: icono, nombre y valor con punto de estado.
@available(iOS 27.0, *)
private struct StatusChip: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(Theme.textMuted)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            Circle().fill(tint).frame(width: 7, height: 7)
                .shadow(color: tint.opacity(0.8), radius: 4)
        }
        .padding(12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }
}

#if DEBUG || EPICENTER_LAB
/// Build 26 handoff matrix (BUILD26_EXPERIMENTS.md). Read at every arm, so a new variant
/// applies the next time Global is enabled; no relaunch needed.
@available(iOS 27.0, *)
private struct HandoffRecipePicker: View {
    @AppStorage(HandoffRecipe.variantKey) private var variant = HandoffRecipe.Variant.stopMediaDeactivate.rawValue
    @AppStorage(HandoffRecipe.speakerOverrideKey) private var speakerOverride = true
    @AppStorage(TransportTuning.softUnderrunKey) private var softUnderrun = true
    @ObservedObject private var coordinator = AudioRouteCoordinator.shared
    var body: some View {
        Picker("Receta de traspaso Local → Global", selection: $variant) {
            ForEach(HandoffRecipe.Variant.allCases, id: \.rawValue) { item in
                Text("\(item.matrixLabel) · \(item.title)").tag(item.rawValue)
            }
        }
        Toggle("Forzar altavoz si la ruta es el dispositivo virtual", isOn: $speakerOverride)
        Toggle("Recuperación suave de underruns (apagado = build 25)", isOn: $softUnderrun)
        Text(verbatim: "Fase: \(coordinator.phase.rawValue) · receta: \(coordinator.recipe.summary)")
            .font(.caption.monospaced())
            .accessibilityIdentifier("epicenter.live.coordinator")
        if !coordinator.handoffReport.isEmpty {
            Text(verbatim: "Traspaso: " + coordinator.handoffReport).font(.caption.monospaced())
        }
        Text("Desactiva y vuelve a activar Global para aplicar otra receta o el modo de underrun.").font(.footnote)
    }
}

@available(iOS 27.0, *)
private struct RoutingVariantPicker: View {
    @AppStorage(RoutingExperiment.key) private var next = RoutingExperiment.active.rawValue
    var body: some View {
        Text("Activa · " + RoutingExperiment.active.title)
        Picker("Variante al abrir", selection: $next) {
            ForEach(RoutingExperiment.allCases, id: \.rawValue) { variant in
                Text(variant.title).tag(variant.rawValue)
            }
        }
        if next != RoutingExperiment.active.rawValue {
            Text("Desactiva Global, cierra la app desde el selector de apps y ábrela de nuevo para aplicar la variante.")
                .font(.footnote)
        }
    }
}

@available(iOS 27.0, *)
struct GlobalIsolationView: View {
    @ObservedObject private var global = GlobalPlayback.shared
    var body: some View {
        NavigationStack {
            Form {
                LiveConnection()
                Section("Servicios locales inicializados") {
                    Text(verbatim: LocalAudioLifecycle.shared.snapshot)
                        .accessibilityIdentifier("routing.localObjects")
                }
                Section("Controles de la prueba") {
                    Toggle("Epicenter", isOn: Binding(get: { global.controls.enabled }, set: { on in
                        global.changeLabControls { $0.enabled = on }
                    }))
                    Toggle("Headphones", isOn: Binding(get: { global.controls.headphones }, set: { on in
                        global.changeLabControls { $0.headphones = on }
                    }))
                    Text("Intensidad · \(Int(global.controls.intensity)) %")
                    Slider(value: Binding(get: { global.controls.intensity }, set: { level in
                        global.changeLabControls { $0.intensity = level }
                    }), in: 0...100, step: 1)
                }
            }.navigationTitle("Tiempo real · Debug")
        }
    }
}
#endif
#endif
