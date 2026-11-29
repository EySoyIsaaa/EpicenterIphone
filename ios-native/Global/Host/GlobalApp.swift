import SwiftUI
import UniformTypeIdentifiers

@main
struct EpicenterGlobalApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                GlobalScreen().navigationTitle("EpicenterDSP Global")
            }.preferredColorScheme(.dark).tint(Theme.red)
        }
    }
}

struct GlobalReport: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
