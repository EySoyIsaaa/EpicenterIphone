import MusicKit
import SwiftUI
import UIKit

/// Reproductor (pestaña Inicio): carátula con glow, info de calidad (bit/kHz/kbps + Hi-Res),
/// barra de tiempo, transporte y controles (favorito, playlist, cola).
struct PlayerScreen: View {
    @ObservedObject private var audio = AudioService.shared
    @ObservedObject private var favorites = LibraryStore.shared
    @ObservedObject private var loc = LocalizationStore.shared
    @ObservedObject private var fusion = FusionPlayback.shared
    @ObservedObject private var lyrics = LyricsEngine.shared
    @State private var mode = NowPlayingMode.normal
    @Namespace private var artTransition
    @State private var seeking = false
    @State private var seekValue: Double = 0
    @State private var infoLyrics = false
    @State private var applePlaylist = false
    @State private var showingQueue = false
    @State private var addTarget: TrackIdSelection?
    @State private var trackInfo: NativeTrack?

    private var isCurrentFavorite: Bool {
        (fusion.source == .apple ? fusion.recording?.id : audio.currentTrackId).map { favorites.isFavorite($0) } ?? false
    }

    private var isHiRes: Bool { fusion.source == .local && (trackInfo?.isHiRes ?? false) }

    var body: some View {
        ZStack {
            BrandBackground()

            if mode == .lyrics && (fusion.source == .local || FusionRights.appleLyrics) {
                LyricsBackdrop(path: fusion.recording?.art)
            }
            if fusion.recording == nil {
                emptyState
            } else {
                // En Hi-Res el reproductor lleva la insignia grande; se reduce ~4% para que quepa.
                GeometryReader { geo in content(artSize: min(370, max(38, min(geo.size.width - 56, geo.size.height - 320)))).frame(width: geo.size.width, height: geo.size.height) }.scaleEffect(isHiRes ? 0.96 : 1.0, anchor: .center)
            }
        }
        .onChange(of: fusion.source) { source in if source == .apple && !FusionRights.appleLyrics { mode = .normal } }
        .sheet(isPresented: $showingQueue) { if fusion.source == .local { QueueScreen() } else { NavigationView { List(Array(fusion.apple.player.queue.entries), id: \.id) { entry in Button(entry.title) { fusion.apple.player.queue.currentEntry = entry }}.navigationTitle("Cola · Apple Music") } } }
        .alert("Letras en Apple Music", isPresented: $infoLyrics) { Button("OK") {}} message: { Text("MusicKit no entrega el texto de las letras. La sincronización externa requiere autorización.") }
        .sheet(isPresented: $applePlaylist) { ApplePlaylistPicker() }
        .sheet(item: $addTarget) { selection in AddToPlaylistSheet(trackIds: selection.ids) }
        .onChange(of: audio.currentTrackId) { id in
            trackInfo = id.flatMap { audio.track(id: $0) }
            seeking = false
            seekValue = fusion.active.position
        }
        .onAppear {
            trackInfo = audio.currentTrackId.flatMap { audio.track(id: $0) }
            seekValue = fusion.active.position
        }
    }

    private func content(artSize: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 6)
            Text(L("REPRODUCIENDO", "NOW PLAYING"))
                .font(.system(size: 11, weight: .black)).kerning(2.5)
                .foregroundStyle(Theme.red)

            if mode == .lyrics {
                HStack {
                    AlbumArtwork(path: fusion.recording?.art, size: 50).matchedGeometryEffect(id: "art", in: artTransition)
                    VStack(alignment: .leading) { Text(fusion.recording?.title ?? "").font(.headline); Text(fusion.recording?.artist ?? "").font(.subheadline) }
                    Spacer()
                }.padding(.vertical, 8)
                FusionLyricsView().frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 22)
                AlbumArtwork(path: fusion.recording?.art, size: artSize).matchedGeometryEffect(id: "art", in: artTransition)
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1))
                    .shadow(color: .black.opacity(0.6), radius: 28, y: 16)

                Spacer(minLength: 24)
                VStack(spacing: 10) {
                    Text(fusion.recording?.title ?? "").font(.title.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center).lineLimit(2)
                    Text(fusion.recording?.artist ?? "")
                        .font(.title3)
                        .foregroundStyle(Theme.textSecondary).lineLimit(1)
                    if fusion.source == .apple { Text("Apple Music").font(.caption) } else if let track = trackInfo {
                        QualityChips(track: track).padding(.top, 4)
                    }
                }

                Spacer(minLength: 24)
            }
            seekBar

            Spacer(minLength: 20)
            transport

            Spacer(minLength: 18)
            secondaryControls
            Spacer(minLength: 8)
        }
        .frame(maxHeight: .infinity)
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button { fusion.active.cycleRepeat() } label: {
                Image(systemName: (fusion.source == .apple ? fusion.apple.player.state.repeatMode == .one : audio.repeatMode == .one) ? "repeat.1" : "repeat")
                    .font(.system(size: 21))
                    .foregroundStyle((fusion.source == .apple ? (fusion.apple.player.state.repeatMode ?? MusicPlayer.RepeatMode.none) == MusicPlayer.RepeatMode.none : audio.repeatMode == .off) ? Theme.textMuted : Theme.red)
            }
            Spacer(minLength: 2)
            Button { fusion.skip(false) } label: {
                Image(systemName: "backward.fill").font(.system(size: 30))
            }
            Spacer(minLength: 2)
            Button { fusion.toggle() } label: {
                Image(systemName: fusion.active.playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 86))
            }
            Spacer(minLength: 2)
            Button { fusion.skip(true) } label: {
                Image(systemName: "forward.fill").font(.system(size: 30))
            }
            Spacer(minLength: 2)
            Button { fusion.active.shuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 21)).foregroundStyle(Theme.textMuted)
            }
        }
        .foregroundStyle(Theme.textPrimary)
    }

    private var secondaryControls: some View {
        HStack(spacing: 30) {
            Button {
                if let id = (fusion.source == .apple ? fusion.recording?.id : audio.currentTrackId) {
                    favorites.toggleFavorite(id)
                    if fusion.source == .local { audio.updateLikeCommandState() }
                }
            } label: {
                Image(systemName: isCurrentFavorite ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(isCurrentFavorite ? Theme.red : Theme.textMuted)
                    .scaleEffect(isCurrentFavorite ? 1.12 : 1.0)
                    .animation(.spring(response: 0.3, dampingFraction: 0.5), value: isCurrentFavorite)
            }
            Button {
                if fusion.source == .apple { applePlaylist = true; return }
                if let id = audio.currentTrackId { addTarget = TrackIdSelection(ids: [id]) }
            } label: {
                Image(systemName: "plus.circle").font(.title2).foregroundStyle(Theme.textMuted)
            }
            Button {
                guard fusion.source == .local || FusionRights.appleLyrics else { infoLyrics = true; return }; withAnimation(.easeInOut(duration: 0.32)) { mode = mode == .normal ? .lyrics : .normal }
            } label: {
                Image(systemName: lyrics.status.hasPrefix("Buscando") ? "ellipsis.bubble" : "quote.bubble")
                    .font(.title2).foregroundStyle(mode == .lyrics ? Theme.red : Theme.textMuted.opacity(lyrics.document == nil ? 0.65 : 1))
            }.accessibilityLabel("Letras").accessibilityIdentifier("fusion.lyrics.toggle")
            #if DEBUG && targetEnvironment(simulator)
                .accessibilityValue(FusionSimulatorFixture.observation() ?? "")
            #endif
            Button { showingQueue = true } label: {
                Image(systemName: "list.bullet").font(.title2).foregroundStyle(Theme.textMuted)
            }
        }
    }

    private var seekBar: some View {
        VStack(spacing: 4) {
            Slider(
                value: $seekValue,
                in: 0 ... max((fusion.recording?.duration ?? 0), 1),
                onEditingChanged: { editing in
                    if editing {
                        seeking = true
                    } else {
                        fusion.active.seek(seekValue); fusion.update()
                        seeking = false
                    }
                }
            )
            .tint(Theme.red)
            HStack {
                Text(fmt(seekValue))
                Spacer()
                Text(fmt((fusion.recording?.duration ?? 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.textMuted)
        }
        // El tiempo avanza solo cuando NO estás arrastrando (arregla el congelamiento tras seek).
        .onChange(of: fusion.active.position) { newValue in
            if !seeking { seekValue = newValue }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "play.circle").font(.system(size: 54)).foregroundStyle(Theme.textMuted)
            Text(L("Nada sonando", "Nothing playing")).font(.headline).foregroundStyle(Theme.textPrimary)
            Text(L("Elige una canción en Música", "Pick a song in Music")).font(.footnote).foregroundStyle(Theme.textSecondary)
        }
    }

    private func fmt(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
