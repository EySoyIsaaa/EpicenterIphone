import SwiftUI

struct UpdateTour: View {
    let done: () -> Void
    @State private var page = 0

    var body: some View {
        ZStack {
            BrandBackground()
            VStack(spacing: 16) {
                HStack {
                    Text("EpicenterDSP 20.0").font(.headline)
                    Spacer()
                    Button(L("Omitir", "Skip"), action: done)
                }.padding(.horizontal, 22)
                TabView(selection: $page) {
                    panel("waveform", L("Tu música. Sin límites.", "Your music. More ways to listen."),
                          LiveSupport.available
                            ? L("Disfruta los graves de Epicenter en Spotify, Apple Music, YouTube y YouTube Music cuando iOS permita la salida Global.",
                                "Enjoy Epicenter bass in Spotify, Apple Music, YouTube and YouTube Music when iOS allows the Global route.")
                            : L("Reproduce tus archivos y controla el sonido con Epicenter, EQ y efectos.",
                                "Play your files and shape the sound with Epicenter, EQ and effects.")).tag(0)
                    panel("speaker.wave.2", L("Conéctate en segundos", "Connect in seconds"),
                          LiveSupport.available
                            ? L("En Tiempo real, activa Global. Reproduce audio en otra app. Abre el selector de salida en el Centro de control y elige EpicenterDSP Global.",
                                "Enable Global in Live. Play audio in another app. Open the output picker in Control Center and choose EpicenterDSP Global.")
                            : L("Tiempo real requiere iOS 27 y una instalación compatible. Puedes seguir usando Música para abrir archivos.",
                                "Live requires iOS 27 and a compatible installation. You can still open files from Music.")).tag(1)
                    panel("slider.vertical.3", L("Tu sonido, tus reglas", "Your sound, your way"),
                          L("Usa la perilla en Epicenter y ajusta el EQ, el Preamp y los efectos desde sus pestañas.",
                            "Use the Epicenter knob and adjust EQ, Preamp and effects from their tabs.")).tag(2)
                }.tabViewStyle(.page(indexDisplayMode: .always))
                Button(page == 2 ? L("Empezar a escuchar", "Start listening") : L("Continuar", "Continue")) {
                    if page == 2 { done() } else { withAnimation { page += 1 } }
                }.buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("epicenter.tour.primary")
                    .padding(.bottom, 20)
            }.padding(.top, 12)
        }
    }

    private func panel(_ icon: String, _ title: String, _ message: String) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: icon).font(.system(size: 72, weight: .thin)).foregroundStyle(Theme.red)
                    .accessibilityHidden(true)
                Text(title).font(.largeTitle.bold())
                Text(message).font(.title3).foregroundStyle(Theme.textSecondary)
            }.multilineTextAlignment(.center).padding(30).frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
        }
    }
}
