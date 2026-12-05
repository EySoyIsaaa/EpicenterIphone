import AVFoundation

enum EpicenterGlobalRoute {
    static func matches(name: String, uid: String) -> Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("EpicenterDSP Global") == .orderedSame ||
        uid.localizedCaseInsensitiveContains("45504943-474C-4F42-8000-000000000001")
    }

    static func outputBlockReason(_ outputs: [(type: AVAudioSession.Port, name: String, uid: String)]) -> String? {
        if outputs.isEmpty { return "currentRoute.outputs is empty" }
        if outputs.contains(where: { matches(name: $0.name, uid: $0.uid) }) {
            return "host output matches the EpicenterDSP virtual device"
        }
        if outputs.contains(where: { $0.type == .airPlay }) {
            return "host AirPlay output has no confirmed physical sink"
        }
        let physicalTypes: Set<AVAudioSession.Port> = [.builtInSpeaker, .builtInReceiver, .headphones,
            .lineOut, .usbAudio, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .HDMI, .carAudio]
        if let unknown = outputs.first(where: { !physicalTypes.contains($0.type) }) {
            return "unverified host output: \(unknown.type.rawValue)"
        }
        return nil
    }

    static func outputBlockReason(ports: [AudioRoutePort]) -> String? {
        outputBlockReason(ports.map { (AVAudioSession.Port(rawValue: $0.type), $0.name, $0.uid) })
    }

    static var isSelected: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { matches(name: $0.portName, uid: $0.uid) }
    }
}
