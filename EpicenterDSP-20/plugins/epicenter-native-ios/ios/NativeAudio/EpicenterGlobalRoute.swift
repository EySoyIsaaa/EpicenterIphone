import AVFoundation

enum EpicenterGlobalRoute {
    static func matches(name: String, uid: String) -> Bool {
        name.localizedCaseInsensitiveContains("EpicenterDSP Global") ||
        uid.localizedCaseInsensitiveContains("45504943-474C-4F42")
    }

    static var isSelected: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { matches(name: $0.portName, uid: $0.uid) }
    }
}
