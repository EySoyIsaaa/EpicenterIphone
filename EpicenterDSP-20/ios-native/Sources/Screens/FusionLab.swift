#if DEBUG || EPICENTER_LAB
    import SwiftUI
    import AVFoundation
    import UniformTypeIdentifiers

    struct FusionReport: FileDocument {
        static var readableContentTypes: [UTType] { [.plainText] }
        var text: String
        init(_ text: String) { self.text = text }
        init(configuration: ReadConfiguration) throws { text = "" }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
    }
    struct FusionLab: View {
        @ObservedObject private var lyrics = LyricsEngine.shared

        var body: some View {
            List {
                NavigationLink("Pruebas de procesamiento PCM") { FusionPCMExperimentView() }
                #if FUSION_GLOBAL
                if #available(iOS 27, *) { NavigationLink("Diagnóstico de ruta Global") { GlobalRouteDiagnostics() } }
                #endif
                Button("Limpiar caché de letras") { lyrics.clearCache() }
            }.navigationTitle("Diagnóstico")
        }
    }

    #if FUSION_GLOBAL
    @available(iOS 27, *)
    private struct GlobalRouteDiagnostics: View {
        @ObservedObject private var global = GlobalPlayback.shared
        var body: some View {
            List {
                Text(global.status)
                Text(global.physicalOutput)
                ForEach(global.stats.keys.sorted(), id: \.self) { key in
                    if let value = global.stats[key] as? NSNumber {
                        LabeledContent(key) { Text(value.stringValue).monospacedDigit() }
                    }
                }
                if let bands = global.stats["bands"] as? [[Double]] {
                    ForEach(bands.indices, id: \.self) { i in
                        let band = bands[i]
                        if band.count == 4 {
                            Text("\(Int(band[0]))–\(Int(band[1])) Hz · \(band[2]) → \(band[3])")
                        }
                    }
                }
            }.navigationTitle("Global")
        }
    }
    #endif
#endif
