import SwiftUI
import MusicKit

/// A user-initiated edit of their own Apple Music library.
struct ApplePlaylistPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var song: Song?
    @State private var rows: [MusicResource] = []
    @State private var next: String?
    @State private var error = ""
    @State private var busy = false
    var body: some View {
        NavigationView {
            List {
                if let song { Text(song.title).font(.headline) }
                if busy { ProgressView() }
                if !error.isEmpty { Text(error) }
                ForEach(rows) { row in Button(row.name) { Task { await add(to: row) }}.disabled(song == nil || busy) }
                if let next { Button("Cargar más") { Task { await load(next) }}.disabled(busy) }
            }.navigationTitle("Agregar a playlist").toolbar { Button("Cerrar") { dismiss() }}
        }.task {
            if case .song(let current)? = AppleMusicProvider.shared.player.queue.currentEntry?.item { song = current }
            await load("/v1/me/library/playlists")
        }
    }
    @MainActor private func load(_ path: String) async {
        busy = true; defer { busy = false }
        do { let page = try await ApplePage.get(path); rows += page.rows; next = page.next }
        catch { self.error = "No se pudieron cargar tus playlists." }
    }
    @MainActor private func add(to row: MusicResource) async {
        guard let song, AppleMusicProvider.shared.linked, row.href.hasPrefix("/v1/me/library/playlists/"),
              let url = URL(string: "https://api.music.apple.com" + row.href + "/tracks") else { return }
        busy = true; defer { busy = false }
        do {
            var req = URLRequest(url: url); req.httpMethod = "POST"; req.timeoutInterval = 12
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let id = song.id.rawValue
            req.httpBody = try JSONSerialization.data(withJSONObject: ["data": [["id": id, "type": id.hasPrefix("i.") ? "library-songs" : "songs"]]])
            _ = try await MusicDataRequest(urlRequest: req).response()
            dismiss()
        } catch { self.error = "Apple Music no permitió añadir la canción a esta playlist." }
    }
}
