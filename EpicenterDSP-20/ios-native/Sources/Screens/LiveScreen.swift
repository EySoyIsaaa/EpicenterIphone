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
    @ObservedObject private var audio = AudioService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle(L("Activar Global", "Enable Global"), isOn: Binding(get: { global.armed }, set: global.setArmed))
            Label(status, systemImage: global.outputActive ? "waveform" : "antenna.radiowaves.left.and.right")
                .foregroundStyle(global.outputActive ? Theme.red : Theme.textPrimary)
                .accessibilityIdentifier("epicenter.live.status")
            if global.outputActive, !global.physicalOutput.isEmpty {
                Text(global.physicalOutput).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            #if DEBUG
            DisclosureGroup(L("Diagnóstico de audio", "Audio diagnostics")) {
                VStack(alignment: .leading, spacing: 10) {
                    Button(L("Copiar diagnóstico", "Copy diagnostics")) {
                        UIPasteboard.general.string = global.diagnosticText
                    }
                    Text(verbatim: global.diagnosticText)
                        .font(.caption.monospaced()).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            #endif
            Text(hint).font(.footnote).foregroundStyle(Theme.textSecondary)
        }.padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private var status: String {
        if global.outputActive {
            let dsp = audio.dsp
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
        if global.armed {
            return L("Reproduce en otra app. Abre el Centro de control y selecciona EpicenterDSP Global como salida.",
                     "Play audio in another app. Open Control Center and choose EpicenterDSP Global as the output.")
        }
        return L("Si Global sigue seleccionado, vuelve a elegir tus audífonos o altavoces en el Centro de control.",
                 "If Global is still selected, choose your headphones or speakers again in Control Center.")
    }
}
#endif
