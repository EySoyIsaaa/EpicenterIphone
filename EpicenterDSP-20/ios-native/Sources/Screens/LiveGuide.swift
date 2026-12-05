import SwiftUI

/// «Cómo funciona» de Tiempo real: tutorial interactivo con ilustraciones animadas del
/// iPhone y del Centro de control. Solo presentación; no toca audio ni rutas.
@available(iOS 27.0, *)
struct LiveGuide: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    private let steps = LiveGuideStep.allCases

    var body: some View {
        ZStack {
            BrandBackground()
            VStack(spacing: 0) {
                HStack {
                    Text(L("Cómo funciona", "How it works")).font(.headline)
                    Spacer()
                    Button(L("Cerrar", "Close")) { dismiss() }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("epicenter.live.guide.close")
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                TabView(selection: $page) {
                    ForEach(steps) { step in
                        LiveGuidePage(step: step, number: step.rawValue + 1, total: steps.count)
                            .tag(step.rawValue)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .interactive))

                Button {
                    if page == steps.count - 1 { dismiss() } else { withAnimation(.smooth) { page += 1 } }
                } label: {
                    Text(page == steps.count - 1 ? L("Entendido", "Got it") : L("Siguiente", "Next"))
                        .font(.headline)
                        .frame(maxWidth: 420)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.red)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
                .accessibilityIdentifier("epicenter.live.guide.next")
            }
        }
        .sensoryFeedback(.selection, trigger: page)
    }
}

@available(iOS 27.0, *)
private enum LiveGuideStep: Int, CaseIterable, Identifiable {
    case enable, controlCenter, chooseOutput, play
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .enable: return L("Activa Global", "Turn on Global")
        case .controlCenter: return L("Abre el Centro de control", "Open Control Center")
        case .chooseOutput: return L("Elige EpicenterDSP Global", "Choose EpicenterDSP Global")
        case .play: return L("Reproduce y disfruta", "Play and enjoy")
        }
    }

    var message: String {
        switch self {
        case .enable:
            return L("En Tiempo real, toca el interruptor. EpicenterDSP queda listo para recibir el audio de tus apps.",
                     "In Live, tap the switch. EpicenterDSP gets ready to receive audio from your apps.")
        case .controlCenter:
            return L("Reproduce música en tu app favorita y desliza hacia abajo desde la esquina superior derecha de la pantalla.",
                     "Start music in your favorite app and swipe down from the top-right corner of the screen.")
        case .chooseOutput:
            return L("Toca el icono de AirPlay en el control de música y selecciona «EpicenterDSP Global» como salida.",
                     "Tap the AirPlay icon on the music control and select “EpicenterDSP Global” as the output.")
        case .play:
            return L("Apple Music, Spotify, YouTube y muchas apps más suenan con Epicenter, EQ y efectos por tus audífonos, el auto o el altavoz.",
                     "Apple Music, Spotify, YouTube and many more apps play with Epicenter, EQ and effects through your headphones, car or speaker.")
        }
    }

    var illustrationLabel: String {
        switch self {
        case .enable: return L("Ilustración: un dedo activa el interruptor de Global.", "Illustration: a finger turns on the Global switch.")
        case .controlCenter: return L("Ilustración: deslizar desde la esquina superior derecha abre el Centro de control.",
                                      "Illustration: swiping from the top-right corner opens Control Center.")
        case .chooseOutput: return L("Ilustración: en la lista de salidas se marca EpicenterDSP Global.",
                                     "Illustration: EpicenterDSP Global gets checked in the output list.")
        case .play: return L("Ilustración: el audio de tus apps pasa por EpicenterDSP hasta tus audífonos.",
                             "Illustration: audio from your apps flows through EpicenterDSP to your headphones.")
        }
    }
}

@available(iOS 27.0, *)
private struct LiveGuidePage: View {
    let step: LiveGuideStep
    let number: Int
    let total: Int
    @State private var replay = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Group {
                    switch step {
                    case .enable: GuidePhone { EnableScreen() }
                    case .controlCenter: GuidePhone { ControlCenterScreen() }
                    case .chooseOutput: GuidePhone { OutputListScreen() }
                    case .play: SignalFlow()
                    }
                }
                .id(replay)  // tocar la ilustración la reinicia desde el principio
                .onTapGesture { replay += 1 }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(step.illustrationLabel)
                .accessibilityAddTraits(.isImage)

                VStack(spacing: 10) {
                    Text(L("Paso \(number) de \(total)", "Step \(number) of \(total)"))
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.red)
                        .textCase(.uppercase)
                    Text(step.title).font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(step.message).font(.body).foregroundStyle(Theme.textSecondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            }
            .padding(.top, 18)
            .padding(.bottom, 44)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Ilustraciones

/// Reloj de animación en bucle (0…1). Con Reducir movimiento muestra el fotograma final.
@available(iOS 27.0, *)
private struct LoopClock<Content: View>: View {
    let period: Double
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { context in
            let elapsed = context.date.timeIntervalSince(start)
            content(reduceMotion ? 0.8 : (elapsed / period).truncatingRemainder(dividingBy: 1))
        }
    }
}

/// 0 antes de `from`, 1 después de `to`, suavizado entre ambos.
private func ease(_ p: Double, _ from: Double, _ to: Double) -> Double {
    let x = min(1, max(0, (p - from) / (to - from)))
    return x * x * (3 - 2 * x)
}

/// iPhone con Dynamic Island y bordes de titanio.
@available(iOS 27.0, *)
private struct GuidePhone<Screen: View>: View {
    @ViewBuilder let screen: () -> Screen

    var body: some View {
        ZStack(alignment: .top) {
            screen()
                .frame(width: 204, height: 430)
                .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
            Capsule().fill(.black).frame(width: 66, height: 20).padding(.top, 10)
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 45, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.12), Color(white: 0.28)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 45, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
    }
}

/// Pulsación del dedo: punto con onda expansiva.
@available(iOS 27.0, *)
private struct TouchIndicator: View {
    let visible: Double
    let ripple: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.7 * (1 - ripple)), lineWidth: 2)
                .frame(width: 26 + 34 * ripple, height: 26 + 34 * ripple)
            Circle().fill(Color.white.opacity(0.55)).frame(width: 26, height: 26)
                .shadow(color: .black.opacity(0.3), radius: 4)
        }
        .opacity(visible)
    }
}

/// Paso 1: la pestaña Tiempo real con el interruptor activándose.
@available(iOS 27.0, *)
private struct EnableScreen: View {
    var body: some View {
        LoopClock(period: 3.2) { p in
            let on = ease(p, 0.38, 0.5)
            ZStack {
                LinearGradient(colors: [Color(white: 0.09), Color(white: 0.03)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.red.opacity(0.18 + 0.25 * on), .clear], center: .top, startRadius: 0, endRadius: 240)
                VStack(alignment: .leading, spacing: 16) {
                    Text(L("Tiempo real", "Live")).font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                        .padding(.top, 48)
                    ZStack {
                        ForEach(0..<3, id: \.self) { ring in
                            Circle().stroke(Theme.red.opacity(on * 0.4 / Double(ring + 1)), lineWidth: 1.2)
                                .frame(width: 70 + CGFloat(ring) * 26, height: 70 + CGFloat(ring) * 26)
                        }
                        Circle().fill(RadialGradient(colors: [Theme.red.opacity(0.25 + 0.5 * on), Theme.red.opacity(0.04)],
                                                     center: .center, startRadius: 2, endRadius: 40))
                            .frame(width: 70, height: 70)
                        Image(systemName: on > 0.5 ? "waveform" : "power")
                            .font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity).frame(height: 140)
                    HStack(spacing: 10) {
                        Image(systemName: "power").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(on > 0.5 ? Theme.red : Color.white.opacity(0.15)))
                        Text("Global").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.18)).frame(width: 44, height: 26)
                            Capsule().fill(Theme.red).frame(width: 44, height: 26).opacity(on)
                            Circle().fill(.white).frame(width: 22, height: 22).padding(2)
                                .offset(x: 18 * on)
                        }
                        .overlay(TouchIndicator(visible: ease(p, 0.15, 0.25) * (1 - ease(p, 0.6, 0.7)),
                                                ripple: ease(p, 0.36, 0.6)))
                    }
                    .padding(10)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
                    Text(on > 0.5 ? L("Esperando conexión", "Waiting for connection") : L("Desactivado", "Off"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                    Spacer()
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

/// Mosaico del Centro de control.
@available(iOS 27.0, *)
private struct ControlTile<Content: View>: View {
    var highlight = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(highlight ? Theme.red : Color.white.opacity(0.08), lineWidth: highlight ? 2 : 1))
    }
}

@available(iOS 27.0, *)
private struct ControlCircle: View {
    let symbol: String
    var active = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Circle().fill(active ? Color.blue : Color.white.opacity(0.2)))
    }
}

/// Centro de control con el mosaico de música (y su botón AirPlay).
@available(iOS 27.0, *)
private struct ControlCenterPanel: View {
    let airPlayPulse: Double

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ControlTile {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) { ControlCircle(symbol: "airplane"); ControlCircle(symbol: "antenna.radiowaves.left.and.right", active: true) }
                        HStack(spacing: 8) { ControlCircle(symbol: "wifi", active: true); ControlCircle(symbol: "bolt.horizontal.fill", active: true) }
                    }
                }
                ControlTile(highlight: airPlayPulse > 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [Theme.red, .purple], startPoint: .top, endPoint: .bottom))
                                .frame(width: 22, height: 22)
                            Spacer()
                            Image(systemName: "airplayaudio").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(airPlayPulse > 0 ? Theme.red : .white)
                                .scaleEffect(1 + 0.25 * airPlayPulse)
                        }
                        Text(L("Reproduciendo", "Now Playing")).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white)
                        HStack(spacing: 10) {
                            Image(systemName: "backward.fill"); Image(systemName: "pause.fill"); Image(systemName: "forward.fill")
                        }
                        .font(.system(size: 10)).foregroundStyle(.white)
                    }
                    .padding(10)
                }
            }
            .frame(height: 96)
            HStack(spacing: 10) {
                ControlTile { Image(systemName: "lock.rotation").foregroundStyle(.white) }
                ControlTile { Image(systemName: "rectangle.on.rectangle").foregroundStyle(.white) }
                ControlTile { Image(systemName: "sun.max.fill").foregroundStyle(.white) }
                ControlTile { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.white) }
            }
            .font(.system(size: 13))
            .frame(height: 44)
            HStack(spacing: 10) {
                ControlTile { Image(systemName: "flashlight.on.fill").foregroundStyle(.white) }
                ControlTile { Image(systemName: "timer").foregroundStyle(.white) }
                ControlTile { Image(systemName: "plus.forwardslash.minus").foregroundStyle(.white) }
                ControlTile { Image(systemName: "camera.fill").foregroundStyle(.white) }
            }
            .font(.system(size: 13))
            .frame(height: 44)
        }
        .padding(.horizontal, 14)
    }
}

/// Paso 2: deslizar desde la esquina superior derecha abre el Centro de control.
@available(iOS 27.0, *)
private struct ControlCenterScreen: View {
    var body: some View {
        LoopClock(period: 3.6) { p in
            let swipe = ease(p, 0.12, 0.42)
            let panel = ease(p, 0.3, 0.5)
            ZStack(alignment: .top) {
                HomeScreen()
                Rectangle().fill(.black.opacity(0.55 * panel))
                ControlCenterPanel(airPlayPulse: ease(p, 0.62, 0.72) * (1 - ease(p, 0.9, 1)))
                    .padding(.top, 52)
                    .offset(y: -380 * (1 - panel))
                    .opacity(panel)
                TouchIndicator(visible: ease(p, 0.05, 0.12) * (1 - ease(p, 0.42, 0.5)), ripple: 0)
                    .position(x: 176, y: 14 + 150 * swipe)
                TouchIndicator(visible: ease(p, 0.6, 0.64) * (1 - ease(p, 0.8, 0.88)), ripple: ease(p, 0.62, 0.8))
                    .position(x: 172, y: 78)
            }
        }
    }
}

/// Pantalla de inicio genérica (fondo y cuadrícula de apps).
@available(iOS 27.0, *)
private struct HomeScreen: View {
    private let colors: [Color] = [.orange, .green, .blue, .pink, .teal, .indigo, .yellow, .mint,
                                   .red, .cyan, .purple, .brown, .gray, .orange, .blue, .green]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.25, green: 0.12, blue: 0.35), Color(red: 0.05, green: 0.08, blue: 0.2)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 12), count: 4), spacing: 16) {
                ForEach(colors.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(colors[index].gradient.opacity(0.85))
                        .frame(width: 36, height: 36)
                }
            }
            .padding(.top, 70)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// Paso 3: lista de salidas de audio con EpicenterDSP Global seleccionándose.
@available(iOS 27.0, *)
private struct OutputListScreen: View {
    var body: some View {
        LoopClock(period: 3.8) { p in
            let chosen = ease(p, 0.5, 0.56)
            ZStack(alignment: .top) {
                HomeScreen().blur(radius: 8)
                Rectangle().fill(.black.opacity(0.6))
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Image(systemName: "airplayaudio").foregroundStyle(Theme.red)
                        Text(L("Audio", "Audio")).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    }
                    .padding(.bottom, 10)
                    outputRow("iphone", "iPhone", checked: chosen < 0.5)
                    divider
                    outputRow("headphones", L("Audífonos", "Headphones"), checked: false)
                    divider
                    outputRow("waveform", "EpicenterDSP Global", checked: chosen >= 0.5, accent: true)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.red.opacity(0.22 * chosen)).padding(-4))
                        .overlay(TouchIndicator(visible: ease(p, 0.3, 0.38) * (1 - ease(p, 0.66, 0.74)),
                                                ripple: ease(p, 0.48, 0.66)))
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.16).opacity(0.95)))
                .padding(.horizontal, 12)
                .padding(.top, 90)
            }
        }
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 8) }

    private func outputRow(_ symbol: String, _ name: String, checked: Bool, accent: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent ? Theme.red : .white).frame(width: 20)
            Text(name).font(.system(size: 12, weight: accent ? .bold : .regular)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15)).foregroundStyle(checked ? (accent ? Theme.red : .blue) : .white.opacity(0.35))
        }
    }
}

/// Paso 4: apps → EpicenterDSP → tus audífonos.
@available(iOS 27.0, *)
private struct SignalFlow: View {
    var body: some View {
        LoopClock(period: 2.4) { p in
            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    source("Apple Music")
                    source("Spotify")
                    source("YouTube")
                }
                FlowDots(phase: p)
                ZStack {
                    Circle().fill(RadialGradient(colors: [Theme.red.opacity(0.7), Theme.red.opacity(0.08)],
                                                 center: .center, startRadius: 4, endRadius: 46))
                        .frame(width: 92, height: 92)
                        .scaleEffect(1 + 0.05 * sin(p * 2 * .pi))
                    VStack(spacing: 4) {
                        Image(systemName: "waveform").font(.system(size: 26, weight: .semibold))
                        Text("EpicenterDSP").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.white)
                }
                FlowDots(phase: (p + 0.5).truncatingRemainder(dividingBy: 1))
                VStack(spacing: 6) {
                    Image(systemName: "headphones").font(.system(size: 30, weight: .semibold))
                    Text(L("Tu salida", "Your output")).font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(Theme.textPrimary)
            }
            .padding(.vertical, 40)
            .padding(.horizontal, 16)
            .frame(maxWidth: 380)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 20)
        }
    }

    private func source(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "music.note").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.red.gradient))
            Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 104, alignment: .leading)
    }
}

@available(iOS 27.0, *)
private struct FlowDots: View {
    let phase: Double

    var body: some View {
        GeometryReader { geometry in
            ForEach(0..<3, id: \.self) { index in
                let progress = (phase + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                Circle().fill(Theme.red).frame(width: 6, height: 6)
                    .position(x: CGFloat(progress) * geometry.size.width, y: geometry.size.height / 2)
                    .opacity(sin(Double.pi * progress))
            }
        }
        .frame(width: 34, height: 20)
    }
}
