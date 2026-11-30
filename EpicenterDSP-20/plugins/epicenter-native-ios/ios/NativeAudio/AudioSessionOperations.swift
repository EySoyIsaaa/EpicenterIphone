import AVFoundation
import Foundation

/// All host session mutations enter through this lock. Local transport ownership is
/// still decided on its playback queue; Global owns its lifecycle on the main actor.
final class AudioSessionOperations {
    static let shared = AudioSessionOperations()
    private let lock = NSRecursiveLock()
    #if DEBUG
    private var entries: [String] = []
    private func snapshot(_ session: AVAudioSession) -> String {
        let outputs = session.currentRoute.outputs.map { "\($0.portName)[\($0.portType.rawValue),\($0.uid)]" }
        return "\(session.category.rawValue)/\(session.mode.rawValue) options=\(session.categoryOptions.rawValue) policy=\(session.routeSharingPolicy.rawValue) outputs=\(outputs)"
    }
    var history: String {
        lock.lock()
        defer { lock.unlock() }
        return entries.joined(separator: "\n")
    }
    #endif

    func perform(_ operation: String, _ change: (AVAudioSession) throws -> Void) rethrows {
        lock.lock()
        defer { lock.unlock() }
        let session = AVAudioSession.sharedInstance()
        #if DEBUG
        let before = snapshot(session)
        let time = Date().timeIntervalSince1970
        var result = "ok"
        defer {
            entries.append("\(String(format: "%.3f", time)) \(operation) \(result) | \(before) → \(snapshot(session))")
            if entries.count > 96 { entries.removeFirst() }
        }
        #endif
        do { try change(session) }
        catch {
            #if DEBUG
            let ns = error as NSError
            result = "\(ns.domain)(\(ns.code)) \(ns.userInfo)"
            #endif
            throw error
        }
    }
}
