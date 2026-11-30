import SwiftUI

/// Ecualizador de 31 bandas (pestaña EQ). Curva de respuesta + faders verticales,
/// igual que el visualizador del web, con Auto-EQ independiente.
struct EqScreen: View {
    @ObservedObject private var audio = AudioService.shared
    @ObservedObject private var loc = LocalizationStore.shared

    private static let range: ClosedRange<Double> = -8...8
    private static let freqs = EpicenterEqualizer.frequencies.map(Double.init)
    @State private var bandPosition = 0.0
    @State private var scrollSerial = 0
    @State private var scrollTarget = 0.0

    var body: some View {
        NavigationView {
            ZStack {
                BrandBackground()
                ScrollView(.vertical) {
                    VStack(spacing: 14) {
                        autoEqBanner.padding(.horizontal)
                        if audio.autoEqEnabled {
                            HStack(spacing: 10) {
                                if audio.autoEqStatus == "analyzing" { ProgressView().tint(Theme.red) }
                                Text(autoEqStatusText)
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                                    .accessibilityIdentifier("auto-eq-status")
                                Spacer()
                                Button(L("Reanalizar", "Reanalyze")) { audio.reanalyzeCurrentTrack() }
                                    .font(.caption.bold()).foregroundStyle(Theme.red)
                                    .disabled(!audio.eqEnabled || !audio.hasTrack || audio.autoEqStatus == "analyzing")
                            }
                            .padding(.horizontal)
                        }
                        Toggle(isOn: Binding(get: { audio.eqEnabled }, set: { audio.setEqEnabled($0) })) {
                            Text(L("Ecualizador activo", "Equalizer on")).font(.subheadline).foregroundStyle(Theme.textPrimary)
                        }
                        .tint(Theme.red)
                        .padding(.horizontal)

                        // Curva de respuesta (como el web).
                        VStack(spacing: 6) {
                            HStack {
                                Text(L("RESPUESTA", "RESPONSE")).font(.system(size: 10, weight: .black)).kerning(1.5)
                                Spacer()
                                Text(audio.eqEnabled ? "Live" : "Bypass").font(.system(size: 10, weight: .black)).kerning(1.5)
                            }
                            .foregroundStyle(Theme.textMuted)
                            EQCurve(gains: audio.eqBands, range: EqScreen.range, enabled: audio.eqEnabled)
                                .frame(height: 96)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)

                        HStack {
                            Text("+8 dB"); Spacer(); Text("0"); Spacer(); Text("-8 dB")
                        }
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Theme.textMuted)
                        .padding(.horizontal)

                        EQBandScroll(content: bandControls,
                            command: scrollSerial > 0 ? .init(serial: scrollSerial, fraction: scrollTarget) : nil
                        ) { position in
                            if abs(position - bandPosition) > 0.001 { bandPosition = position }
                        }
                        .frame(height: 226)
                        .opacity(audio.eqEnabled ? 1 : 0.5)
                        EQScrollRail(position: bandPosition) { position in
                            bandPosition = position
                            scrollTarget = position
                            scrollSerial += 1
                        }.padding(.horizontal)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Preamp").font(.headline)
                                Spacer()
                                Text(String(format: "%+.1f dB", audio.dsp.preamp)).monospacedDigit()
                            }
                            Slider(value: Binding(get: { audio.dsp.preamp }, set: audio.setPreamp),
                                   in: -12...12, step: 0.1).accessibilityLabel("Preamp")
                            HStack {
                                Button(L("Restablecer Preamp", "Reset Preamp")) { audio.setPreamp(0) }
                                Spacer()
                                Menu(L("Presets", "Presets")) {
                                    ForEach(EQPreset.all, id: \.name) { preset in
                                        Button(preset.name) { audio.selectPreset(preset) }
                                    }
                                }
                            }.font(.subheadline)
                        }.padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal)

                        Button(L("Restablecer", "Reset")) { audio.resetEq() }
                            .foregroundStyle(Theme.textSecondary)

                        Spacer(minLength: 0)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 96)   // deja libre la barra + mini-reproductor
                }
            }
            .navigationTitle(L("Ecualizador", "Equalizer"))
        }
        .navigationViewStyle(.stack)
    }

    private var bandControls: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Self.freqs.indices, id: \.self) { i in
                VerticalFader(label: freqLabel(Self.freqs[i]), value: audio.eqBands[i],
                              range: Self.range, enabled: audio.eqEnabled) { audio.setEqBand(i, $0) }
            }
        }
        .padding(.horizontal)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var autoEqBanner: some View {
        AutoAdjustmentCard(
            description: L("Ajusta las 31 bandas y muestra la curva de cada canción. Requiere el ecualizador activo; al apagarlo recuperas tu ajuste manual.",
                           "Adjusts all 31 bands and displays each song's curve. Requires the equalizer to be on; turning auto off restores your manual settings."),
            isOn: Binding(get: { audio.autoEqEnabled }, set: { audio.setAutoEqEnabled($0) })
        )
    }

    private var autoEqStatusText: String {
        switch audio.autoEqStatus {
        case "analyzing": return L("Analizando la canción actual…", "Analyzing the current song…")
        case "applied": return L("Curva aplicada a la canción actual", "Curve applied to the current song")
        case "waitingForEQ": return L("Activa «Ecualizador activo» para aplicar Auto EQ", "Turn on the equalizer to apply Auto EQ")
        case "failed": return L("No se pudo analizar esta canción. Puedes reintentar.", "Could not analyze this song. You can retry.")
        default: return L("Reproduce una canción para analizarla", "Play a song to analyze it")
        }
    }

    private func freqLabel(_ f: Double) -> String {
        f < 1000 ? "\(Int(f))" : String(format: "%gk", (f / 1000))
    }
}

/// Fader vertical estilizado (arrastre o toque para posicionar), como el del web.
struct VerticalFader: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    var enabled: Bool
    let onChange: (Double) -> Void

    private let height: CGFloat = 180

    private var normalized: CGFloat {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? CGFloat((value - range.lowerBound) / span) : 0.5
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [Color(white: 0.10), Color(white: 0.03)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.20), lineWidth: 1))
                // Fill desde el centro sería ideal; para simplicidad, barra desde abajo.
                RoundedRectangle(cornerRadius: 6)
                    .fill(Theme.red.opacity(enabled ? 0.9 : 0.22))
                    .frame(height: max(6, height * normalized))
                    .padding(.horizontal, 6)
                // Perilla del fader.
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 30, height: 12)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(white: 0.33), lineWidth: 1))
                    .offset(y: -(height * normalized) + 6)
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
            }
            .frame(width: 36, height: height)
            .contentShape(Rectangle())
            // simultaneousGesture deja que el ScrollView horizontal siga desplazándose;
            // solo ajustamos el fader cuando el arrastre es vertical (o un toque).
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard enabled else { return }
                        // Si el gesto es claramente horizontal, es scroll: no cambiar el valor.
                        if abs(g.translation.width) > abs(g.translation.height), abs(g.translation.width) > 10 { return }
                        let frac = 1 - min(max(g.location.y / height, 0), 1)
                        let span = range.upperBound - range.lowerBound
                        let raw = range.lowerBound + Double(frac) * span
                        let stepped = (raw / 0.5).rounded() * 0.5
                        onChange(min(max(stepped, range.lowerBound), range.upperBound))
                    }
            )

            Text(label)
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(enabled ? Theme.textSecondary : Theme.textMuted)
            Text((value > 0 ? "+" : "") + String(format: "%.1f", value))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(enabled ? Theme.red : Theme.textMuted)
        }
    }
}
