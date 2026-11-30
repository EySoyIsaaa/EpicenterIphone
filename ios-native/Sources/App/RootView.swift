import SwiftUI

struct RootView: View {
    @ObservedObject private var playback = LocalPlayback.shared
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var locale = LocalizationStore.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var selection: Tab = .inicio
    @State private var visited: Set<Tab> = [.inicio]
    @State private var showSplash = true
    @State private var showTour = false
    @AppStorage("epicenter.tour.20.seen") private var tourSeen = false

    enum Tab: CaseIterable {
        case inicio, musica, epicenter, eq, efectos, live

        var label: String {
            switch self {
            case .inicio: return L("Inicio", "Home")
            case .musica: return L("Música", "Music")
            case .epicenter: return "Epicenter"
            case .eq: return "EQ"
            case .efectos: return L("Efectos", "Effects")
            case .live: return L("Tiempo real", "Live")
            }
        }

        var icon: String {
            switch self {
            case .inicio: return "play.circle.fill"
            case .musica: return "music.note.list"
            case .epicenter: return "waveform"
            case .eq: return "slider.vertical.3"
            case .efectos: return "wand.and.rays"
            case .live: return "antenna.radiowaves.left.and.right"
            }
        }
    }

    var body: some View {
        ZStack {
            ForEach(Tab.allCases.filter(visited.contains), id: \.self) { tab in
                content(for: tab)
                    .opacity(selection == tab ? 1 : 0)
                    .allowsHitTesting(selection == tab)
                    .accessibilityHidden(selection != tab)
            }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 4) {
                    if playback.recording != nil && selection != .inicio {
                        MiniPlayer { selection = .inicio }
                    }
                    HStack(spacing: 0) {
                        ForEach(Tab.allCases, id: \.self) { tab in
                            Button { visited.insert(tab); selection = tab } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: tab.icon).font(.system(size: 18, weight: .medium))
                                    if !textSize.isAccessibilitySize {
                                        Text(tab.label).font(.caption2).lineLimit(2).minimumScaleFactor(0.8)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .contentShape(Rectangle())
                                .foregroundStyle(selection == tab ? Theme.red : Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tab.label)
                            .accessibilityAddTraits(selection == tab ? .isSelected : [])
                            .accessibilityIdentifier("tab." + String(describing: tab))
                        }
                    }.background(.bar)
                    .accessibilityIdentifier("epicenter.tabs")
                }
            }
            .overlay {
                if showSplash {
                    SplashView {
                        showSplash = false
                        showTour = !tourSeen && !ProcessInfo.processInfo.arguments.contains("-fusion-audio-regression")
                    }
                    .transition(.opacity)
                }
            }
            .fullScreenCover(isPresented: $showTour, onDismiss: { tourSeen = true }) {
                UpdateTour { tourSeen = true; showTour = false }
            }
            .onAppear {
                #if DEBUG && targetEnvironment(simulator)
                do { try FusionSimulatorFixture.prepareIfRequested() }
                catch { assertionFailure("Audio fixture: \(error)") }
                #endif
            }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    playback.update()
                    LyricsEngine.shared.load(playback.recording)
                    do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
                }
            }
            .preferredColorScheme(theme.colorScheme)
            .tint(Theme.red)
    }

    @ViewBuilder private func content(for tab: Tab) -> some View {
        switch tab {
        case .inicio: PlayerScreen()
        case .musica: LibraryScreen()
        case .epicenter: DspScreen()
        case .eq: EqScreen()
        case .efectos: EffectsScreen()
        case .live: LiveScreen { showTour = true }
        }
    }
}
