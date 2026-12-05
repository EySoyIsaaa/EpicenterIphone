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
                VStack(alignment: .leading, spacing: 18) {
                    #if FUSION_GLOBAL
                    if #available(iOS 27.0, *) {
                        LiveConnection()
                    } else {
                        unavailable
                    }
                    #else
                    unavailable
                    #endif
                    Button(action: showTutorial) {
                        Label(L("Ver tutorial", "View guide"), systemImage: "questionmark.circle")
                    }
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background { BrandBackground() }
            .navigationTitle(L("Tiempo real", "Live"))
        }.navigationViewStyle(.stack)
    }

    private var unavailable: some View {
        Label(L("Tiempo real requiere iOS 27 y una instalación compatible.",
                "Live requires iOS 27 and a compatible installation."), systemImage: "info.circle")
            .foregroundStyle(Theme.textSecondary)
            .accessibilityIdentifier("epicenter.live.unavailable")
    }
}

#if FUSION_GLOBAL
@available(iOS 27.0, *)
private struct LiveConnection: View {
    @ObservedObject private var global = GlobalPlayback.shared


    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle(L("Activar Global", "Enable Global"), isOn: Binding(get: { global.armed }, set: global.setArmed))
                .accessibilityIdentifier("epicenter.live.toggle")
            Label(status, systemImage: global.outputActive ? "waveform" : "antenna.radiowaves.left.and.right")
                .foregroundStyle(global.outputActive ? Theme.red : Theme.textPrimary)
                .accessibilityIdentifier("epicenter.live.status")
            if global.outputActive, !global.physicalOutput.isEmpty {
                Text(global.physicalOutput).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            #if DEBUG || EPICENTER_LAB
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
            #endif
            Text(hint).font(.footnote).foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("epicenter.live.hint")
        }.padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        #if DEBUG || EPICENTER_LAB
        .onAppear { global.updateDiagnostics() }
        #endif
    }

    private var status: String {
        if global.outputActive {
            let dsp = global.controls
            let effect = (dsp.enabled && dsp.intensity > 0) || dsp.eqEnabled || dsp.preamp != 0
                || (dsp.reverb && dsp.reverbAmount > 0) || (dsp.hall && dsp.hallAmount > 0)
            return effect ? L("Procesando audio en tiempo real", "Processing audio in real time")
                : L("Conectado · Audio en reproducción", "Connected · Playing audio")
        }
        if global.safetyBlocked && global.receiving && !global.connectionFailed { return L("Salida física no disponible", "Physical output unavailable") }
        if global.connectionFailed { return L("No se pudo conectar el audio", "Audio couldn’t connect") }
        if global.interruptionNeedsResume { return L("Audio interrumpido", "Audio interrupted") }
        if global.receiving { return L("Audio recibido", "Receiving audio") }
        if global.armed { return L("Esperando conexión", "Waiting for connection") }
        return L("Desactivado", "Off")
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
