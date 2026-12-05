import SwiftUI

struct RootView: View {
    @ObservedObject private var playback = LocalPlayback.shared
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var locale = LocalizationStore.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabSelection
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @State private var countedLaunch = false
    @State private var selection: Tab = .inicio
    @State private var visited: Set<Tab> = [.inicio]
    @State private var showSplash = true
    @State private var showTour = false
    /// Local playback refused while Tiempo real owns the audio (or the output is virtual).
    /// Observed through the publisher only, so RootView does not re-render on every
    /// AudioService change.
    @State private var localNotice: String?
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
                        MiniPlayer { select(.inicio) }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    navigationBar
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("epicenter.tabs")
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: playback.recording != nil && selection != .inicio)
            .allowsHitTesting(!showSplash)
            .accessibilityHidden(showSplash)
            .overlay {
                if showSplash {
                    SplashView {
                        showSplash = false
                        showTour = !tourSeen && !ProcessInfo.processInfo.arguments.contains("-fusion-audio-regression")
                    }
                    .transition(.opacity)
                }
            }
            .fullScreenCover(isPresented: $showTour, onDismiss: { tourSeen = true; hasOnboarded = true }) {
                UpdateTour { tourSeen = true; showTour = false }
            }
            .onAppear {
                if hasOnboarded && !countedLaunch {
                    countedLaunch = true
                    ReviewManager.registerUseAndMaybeAsk()
                }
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
            #if DEBUG
            .overlay(alignment: .topLeading) {
                // UI-test probe (launch argument only): proves that launching and visiting
                // the six tabs never creates the Local engine (build 26, Global First).
                if ProcessInfo.processInfo.arguments.contains("-epicenter-lifecycle-probe") {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        Text(verbatim: "local=\(AudioService.shared.localEngineCreated)")
                            .font(.system(size: 6)).opacity(0.05)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("debug.localEngine")
                    }
                }
            }
            #endif
            .onReceive(AudioService.shared.$localNotice) { localNotice = $0 }
            .alert(L("Audio en uso", "Audio in use"), isPresented: Binding(
                get: { localNotice != nil },
                set: { if !$0 { AudioService.shared.localNotice = nil } }
            )) {
                if LiveSupport.available {
                    Button(L("Ir a Tiempo real", "Go to Live")) {
                        AudioService.shared.localNotice = nil
                        select(.live)
                    }
                }
                Button(L("Aceptar", "OK"), role: .cancel) { AudioService.shared.localNotice = nil }
            } message: {
                Text(localNotice ?? "")
            }
            .preferredColorScheme(theme.colorScheme)
            .tint(Theme.red)
    }

    private func select(_ tab: Tab) {
        visited.insert(tab)
        selection = tab
    }

    @ViewBuilder private var navigationBar: some View {
        if #available(iOS 26.0, *) {
            tabButtons.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            tabButtons
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
        }
    }

    private var tabButtons: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { tab in
                Button { select(tab) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 18, weight: .medium))
                            .fixedSize()
                        if !textSize.isAccessibilitySize {
                            Text(tab.label)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(2).minimumScaleFactor(0.75)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .foregroundStyle(selection == tab ? Theme.red : Theme.textPrimary)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background {
                        if selection == tab {
                            Capsule().fill(.primary.opacity(0.09))
                                .matchedGeometryEffect(id: "selection", in: tabSelection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.label)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
                .accessibilityIdentifier("tab." + String(describing: tab))
            }
        }
        .padding(4)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: selection)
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
