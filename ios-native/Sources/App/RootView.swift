import Combine
import MusicKit
import SwiftUI

/// Shell de 5 pestañas + mini-reproductor.
/// Inicio · Música · Epicenter · EQ · Efectos. (Buscar y Ajustes viven dentro de Música.)
struct RootView: View {
    @ObservedObject private var audio = AudioService.shared
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var loc = LocalizationStore.shared
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var fusion = FusionPlayback.shared
    @State private var selection: Tab = .inicio
    @State private var showSplash = true
    @State private var showOnboarding = false
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    enum Tab { case inicio, musica, epicenter, eq, efectos }

    private var showMini: Bool { fusion.recording != nil && selection != .inicio }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selection) {
                PlayerScreen()
                    .tag(Tab.inicio)
                    .tabItem { Label(L("Inicio", "Home"), systemImage: "play.circle.fill") }

                LibraryScreen()
                    .tag(Tab.musica)
                    .tabItem { Label(L("Música", "Music"), systemImage: "music.note.list") }

                DspScreen().disabled(fusion.source == .apple).overlay(alignment:.center) { if fusion.source == .apple { Text("Apple Music gestiona el audio").padding().background(.regularMaterial,in:Capsule()) } }
                    .tag(Tab.epicenter)
                    .tabItem { Label("Epicenter", systemImage: "waveform") }

                EqScreen().disabled(fusion.source == .apple).overlay(alignment:.center) { if fusion.source == .apple { Text("Apple Music gestiona el audio").padding().background(.regularMaterial,in:Capsule()) } }
                    .tag(Tab.eq)
                    .tabItem { Label("EQ", systemImage: "slider.vertical.3") }

                EffectsScreen().disabled(fusion.source == .apple).overlay(alignment:.center) { if fusion.source == .apple { Text("Apple Music gestiona el audio").padding().background(.regularMaterial,in:Capsule()) } }
                    .tag(Tab.efectos)
                    .tabItem { Label(L("Efectos", "Effects"), systemImage: "wand.and.rays") }
            }
            .tint(Theme.red)

            // Mini-reproductor sobre la barra de pestañas (excepto en Inicio).
            if showMini {
                MiniPlayer { selection = .inicio }
                    .padding(.bottom, 52)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: showMini)
        .overlay {
            if showSplash {
                SplashView {
                    showSplash = false
                    showOnboarding = !hasOnboarded
                }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                hasOnboarded = true
                showOnboarding = false
            }
        }
        .onAppear {
            #if DEBUG && targetEnvironment(simulator)
            do { try FusionSimulatorFixture.prepareIfRequested() }
            catch { assertionFailure("Error al preparar audio de prueba: \(error)") }
            #endif
            if hasOnboarded { ReviewManager.registerUseAndMaybeAsk() }
        }
        .onReceive(fusion.apple.player.state.objectWillChange.receive(on: RunLoop.main)) { _ in
            if phase == .active && fusion.source == .apple { fusion.update() }
        }
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                fusion.update()
                LyricsEngine.shared.load(fusion.recording)
                do {try await Task.sleep(nanoseconds:200_000_000)} catch {break}
            }
        }
        .task(id:phase) {
            guard phase == .active, fusion.apple.linked else { return }
            await fusion.apple.refreshAccount()
        }
        .task {
            for await _ in MusicSubscription.subscriptionUpdates {
                if fusion.apple.linked { await fusion.apple.refreshAccount() }
            }
        }
        .preferredColorScheme(theme.colorScheme)
    }
}

#Preview {
    RootView()
}
