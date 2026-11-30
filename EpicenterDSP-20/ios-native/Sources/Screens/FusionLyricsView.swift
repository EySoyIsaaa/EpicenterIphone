import SwiftUI
import UniformTypeIdentifiers

struct FusionLyricsView: View {
    @ObservedObject var engine = LyricsEngine.shared
    @ObservedObject var playback = LocalPlayback.shared
    @State private var manualUntil = Date.distantPast
    @State private var editor = false
    @State private var importer = false
    @State private var draft = ""
    @State private var editID = ""
    @State private var feedback = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(engine.source).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if engine.recording != nil {
                    Menu {
                        ForEach(engine.choices) { choice in Button(choice.source) { engine.select(choice) } }
                        Button("Adelantar 100 ms") { engine.setOffset(engine.offset + 100) }
                        Button("Retrasar 100 ms") { engine.setOffset(engine.offset - 100) }
                        Button("Editar letra y tiempos") { editID = engine.recording?.id ?? ""; draft = engine.choices.first { $0.id == "manual" }?.raw ?? engine.choices.first { $0.source == engine.source }?.raw ?? ""; editor = true }
                        Button("Importar LRC, TTML o texto") { editID = engine.recording?.id ?? ""; importer = true }
                        Button("Volver a buscar") { engine.load(engine.recording, force: true, includeAlternates: true) }
                    } label: { Image(systemName: "ellipsis.circle").padding(8) }
                }
            }
            if !engine.status.isEmpty { Text(engine.status).foregroundStyle(.secondary) }
            if !feedback.isEmpty { Text(feedback).font(.caption) }
            if let doc = engine.document {
                if doc.mode == "static" {
                    Text(L("Letra sin sincronizar", "Unsynced lyrics")).font(.caption).foregroundStyle(Theme.textSecondary)
                }
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused:!playback.playing)) { _ in
                    let ms = Int(playback.displayPosition() * 1000) + engine.offset
                    let active = doc.active(ms)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(doc.lines.indices, id: \.self) { i in
                                    let line = doc.lines[i]
                                    let isActive = i == active
                                    Group {
                                        if isActive && !line.words.isEmpty {
                                            line.words.reduce(Text("")) { $0 + Text($1.text).foregroundColor($1.ms <= ms ? .white : .white.opacity(0.44)) }
                                        } else { Text(line.text.isEmpty ? "♪" : line.text) }
                                    }.font(.title.bold()).foregroundColor(isActive || doc.mode == "static" ? .white : .white.opacity(0.48))
                                        .frame(maxWidth: .infinity, alignment: .leading).id(i)
                                        .contentShape(Rectangle()).onTapGesture {
                                            if line.ms >= 0 { playback.seek(max(0, Double(line.ms - engine.offset) / 1000)); manualUntil = .distantPast }
                                        }
                                }
                            }.padding(.vertical, 16)
                        }.simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in manualUntil = Date().addingTimeInterval(3) })
                            .onChange(of: active) { i in if Date() > manualUntil, let i { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) }}}
                            .task(id: manualUntil) {
                                guard manualUntil != .distantPast else { return }
                                let delay = max(0, manualUntil.timeIntervalSinceNow)
                                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                                catch { return }
                                let position = Int(playback.displayPosition() * 1000) + engine.offset
                                if let line = doc.active(position) {
                                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(line, anchor: .center) }
                                }
                            }
                            .onAppear { if let active { proxy.scrollTo(active, anchor: .center) }}
                    }
                }
            }
            Spacer(minLength: 0)
        }.sheet(isPresented: $editor) {
            NavigationView { TextEditor(text: $draft).padding().navigationTitle("Letra propia o autorizada").toolbar {
                Button("Guardar") { do { try engine.save(draft, for: editID); feedback = ""; editor = false } catch { feedback = "No se pudo guardar la letra."; editor = false }}
            }}
        }.fileImporter(isPresented: $importer, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            let id = editID
            Task {
                do {
                    let text = try await Task.detached(priority: .utility) {
                        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() }}
                        return try LyricFiles.read(url)
                    }.value
                    try engine.save(text, for: id); feedback = ""
                } catch { feedback = "No se pudo importar la letra." }
            }
        }
    }
}

struct LyricsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var transport = LocalPlayback.shared

    var body: some View {
        NavigationView {
            ZStack {
                LyricsBackdrop(path: transport.recording?.art)
                FusionLyricsView().padding(.horizontal, 20)
            }
            .navigationTitle(transport.recording?.title ?? L("Letra", "Lyrics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cerrar", "Close")) { dismiss() }.accessibilityIdentifier("lyrics.close") } }
        }.navigationViewStyle(.stack).preferredColorScheme(.dark)
    }
}
