import AVFoundation
import Foundation

/// Who may mutate the process-wide AVAudioSession right now.
enum AudioSessionOwner: String {
    case none, local, global, lab
}

/// Output port as seen by the routing rules (independent of AVAudioSession types so the
/// protocol can be exercised with a fake session in unit tests).
struct AudioRoutePort: Equatable {
    let type: String
    let name: String
    let uid: String

    init(type: String, name: String, uid: String) {
        self.type = type
        self.name = name
        self.uid = uid
    }

    init(_ port: AVAudioSessionPortDescription) {
        self.init(type: port.portType.rawValue, name: port.portName, uid: port.uid)
    }

    var isEpicenterVirtualDevice: Bool { EpicenterGlobalRoute.matches(name: name, uid: uid) }
}

/// The only seam through which EpicenterDSP touches AVAudioSession.
protocol AudioSessionControlling: AnyObject {
    var outputs: [AudioRoutePort] { get }
    var stateSummary: String { get }
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                     options: AVAudioSession.CategoryOptions) throws
    func setActive(_ active: Bool, notifyOthers: Bool) throws
    func setPreferredSampleRate(_ rate: Double) throws
    func setPreferredIOBufferDuration(_ duration: TimeInterval) throws
    func preferBuiltInMicrophone() throws
    func overrideOutputAudioPort(_ port: AVAudioSession.PortOverride) throws
}

extension AudioSessionControlling {
    func setActive(_ active: Bool) throws { try setActive(active, notifyOthers: false) }
}

final class SystemAudioSession: AudioSessionControlling {
    private var session: AVAudioSession { AVAudioSession.sharedInstance() }

    var outputs: [AudioRoutePort] { session.currentRoute.outputs.map(AudioRoutePort.init) }
    var stateSummary: String {
        let ports = outputs.map { "\($0.name)[\($0.type),\($0.uid)]" }
        return "\(session.category.rawValue)/\(session.mode.rawValue) options=\(session.categoryOptions.rawValue) policy=\(session.routeSharingPolicy.rawValue) outputs=\(ports)"
    }
    func setCategory(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                     options: AVAudioSession.CategoryOptions) throws {
        try session.setCategory(category, mode: mode, options: options)
    }
    func setActive(_ active: Bool, notifyOthers: Bool) throws {
        try session.setActive(active, options: notifyOthers ? [.notifyOthersOnDeactivation] : [])
    }
    func setPreferredSampleRate(_ rate: Double) throws { try session.setPreferredSampleRate(rate) }
    func setPreferredIOBufferDuration(_ duration: TimeInterval) throws { try session.setPreferredIOBufferDuration(duration) }
    func preferBuiltInMicrophone() throws {
        guard let builtin = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        try session.setPreferredInput(builtin)
    }
    func overrideOutputAudioPort(_ port: AVAudioSession.PortOverride) throws { try session.overrideOutputAudioPort(port) }
}

enum AudioSessionAuthorityError: Error, Equatable {
    /// The caller is not the current owner (for example a late Local callback after Global took over).
    case notOwner(requested: AudioSessionOwner, current: AudioSessionOwner)
    /// The caller captured an ownership epoch that has since been invalidated.
    case staleEpoch(requested: UInt64, current: UInt64)
}

/// Outcome of asking whether Local playback may touch the audio session.
enum LocalAdmission: Equatable {
    case admitted(epoch: UInt64)
    /// The user armed Tiempo real; Local must stay silent until it is turned off.
    case globalReserved
    /// Global or the PCM lab currently owns the session.
    case heldBy(AudioSessionOwner)
    /// The current host output is EpicenterDSP's own virtual device (feedback risk).
    case virtualOutput

    var epoch: UInt64? {
        if case .admitted(let epoch) = self { return epoch }
        return nil
    }
}

/// Single authority over AVAudioSession.
///
/// Ownership is explicit (`AudioSessionOwner`) and every claim starts a new epoch. Work
/// captures the epoch when it is created; any later mutation carrying an older epoch is
/// rejected, so a late Local or Global callback can never reconfigure the session that
/// the next owner is using. All mutations are serialized by one lock and recorded.
final class AudioSessionAuthority {
    static let shared = AudioSessionAuthority(session: SystemAudioSession())

    struct Entry: Equatable {
        let owner: AudioSessionOwner
        let epoch: UInt64
        let operation: String
        let result: String
    }

    private let lock = NSRecursiveLock()
    private let session: AudioSessionControlling
    private var currentOwner: AudioSessionOwner = .none
    private var currentEpoch: UInt64 = 0
    private var globalReservation = false
    private var entries: [Entry] = []
    private var detail: [String] = []

    init(session: AudioSessionControlling) {
        self.session = session
    }

    // MARK: State

    var owner: AudioSessionOwner { locked { currentOwner } }
    var epoch: UInt64 { locked { currentEpoch } }
    var isGlobalReserved: Bool { locked { globalReservation } }
    var outputs: [AudioRoutePort] { session.outputs }
    /// Ordered, categorical record of every ownership change and session mutation.
    var history: [Entry] { locked { entries } }
    var historyText: String { locked { detail.joined(separator: "\n") } }

    func isCurrent(_ owner: AudioSessionOwner, epoch: UInt64) -> Bool {
        locked { currentOwner == owner && currentEpoch == epoch }
    }

    // MARK: Ownership

    /// Local may only claim the session when Tiempo real is not armed, nobody else owns
    /// it and the host output is not EpicenterDSP's own virtual device. Checked and
    /// claimed atomically, before any category or activation request.
    func admitLocal() -> LocalAdmission {
        locked {
            if globalReservation { record(.local, currentEpoch, "admitLocal", "rejected: global reserved"); return .globalReserved }
            if currentOwner == .global || currentOwner == .lab {
                record(.local, currentEpoch, "admitLocal", "rejected: held by \(currentOwner.rawValue)")
                return .heldBy(currentOwner)
            }
            if session.outputs.contains(where: { $0.isEpicenterVirtualDevice }) {
                record(.local, currentEpoch, "admitLocal", "rejected: virtual output")
                return .virtualOutput
            }
            if currentOwner == .local { return .admitted(epoch: currentEpoch) }
            return .admitted(epoch: transfer(to: .local, reason: "admitLocal"))
        }
    }

    /// Marks the user's intent to use Global. From this moment Local cannot claim the
    /// session, even if Local is still the confirmed owner while it yields.
    func reserveGlobal() {
        locked {
            guard !globalReservation else { return }
            globalReservation = true
            record(currentOwner, currentEpoch, "reserveGlobal", "ok")
        }
    }

    func cancelGlobalReservation() {
        locked {
            guard globalReservation else { return }
            globalReservation = false
            record(currentOwner, currentEpoch, "cancelGlobalReservation", "ok")
        }
    }

    /// Global becomes owner only while reserved and after Local has yielded.
    func claimGlobal() -> UInt64? {
        locked {
            guard globalReservation else { record(.global, currentEpoch, "claimGlobal", "rejected: not reserved"); return nil }
            if currentOwner == .global { return currentEpoch }
            guard currentOwner == .none else {
                record(.global, currentEpoch, "claimGlobal", "rejected: held by \(currentOwner.rawValue)")
                return nil
            }
            return transfer(to: .global, reason: "claimGlobal")
        }
    }

    /// The PCM laboratory is exclusive: never while Global is armed or another owner is active.
    func claimLab() -> UInt64? {
        locked {
            guard !globalReservation, currentOwner == .none || currentOwner == .lab else {
                record(.lab, currentEpoch, "claimLab", "rejected: owner=\(currentOwner.rawValue) reserved=\(globalReservation)")
                return nil
            }
            if currentOwner == .lab { return currentEpoch }
            return transfer(to: .lab, reason: "claimLab")
        }
    }

    /// Gives the session back. Ignored (and recorded) when the epoch is stale.
    @discardableResult
    func release(_ owner: AudioSessionOwner, epoch: UInt64, reason: String) -> Bool {
        locked {
            guard currentOwner == owner, currentEpoch == epoch else {
                record(owner, epoch, "release(\(reason))", "ignored: current=\(currentOwner.rawValue)#\(currentEpoch)")
                return false
            }
            _ = transfer(to: .none, reason: "release(\(reason))")
            return true
        }
    }

    /// Media services reset or an unrecoverable error: nobody owns the session and every
    /// outstanding epoch becomes stale. The Global reservation (user intent) is kept.
    func invalidateAll(reason: String) {
        locked { _ = transfer(to: .none, reason: "invalidateAll(\(reason))") }
    }

    // MARK: Mutations

    /// Applies a session mutation for `owner` holding `epoch`. Throws without touching
    /// the session if the caller is not the current owner or its epoch is stale.
    func perform(_ operation: String, owner: AudioSessionOwner, epoch: UInt64,
                 _ change: (AudioSessionControlling) throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        guard currentOwner == owner else {
            record(owner, epoch, operation, "rejected: owner=\(currentOwner.rawValue)")
            throw AudioSessionAuthorityError.notOwner(requested: owner, current: currentOwner)
        }
        guard currentEpoch == epoch else {
            record(owner, epoch, operation, "rejected: stale epoch (current \(currentEpoch))")
            throw AudioSessionAuthorityError.staleEpoch(requested: epoch, current: currentEpoch)
        }
        let before = session.stateSummary
        do {
            try change(session)
            record(owner, epoch, operation, "ok", before: before, after: session.stateSummary)
        } catch {
            let ns = error as NSError
            record(owner, epoch, operation, "\(ns.domain)(\(ns.code))", before: before, after: session.stateSummary)
            throw error
        }
    }

    // MARK: Private

    @discardableResult
    private func transfer(to next: AudioSessionOwner, reason: String) -> UInt64 {
        let previous = currentOwner
        currentOwner = next
        currentEpoch &+= 1
        record(next, currentEpoch, reason, "owner \(previous.rawValue) → \(next.rawValue)")
        return currentEpoch
    }

    private func record(_ owner: AudioSessionOwner, _ epoch: UInt64, _ operation: String, _ result: String,
                        before: String? = nil, after: String? = nil) {
        entries.append(Entry(owner: owner, epoch: epoch, operation: operation, result: result))
        if entries.count > 256 { entries.removeFirst(entries.count - 256) }
        #if DEBUG || EPICENTER_LAB
        let time = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        var line = "\(time) [\(owner.rawValue)#\(epoch)] \(operation) \(result)"
        if let before, let after { line += " | \(before) → \(after)" }
        detail.append(line)
        if detail.count > 128 { detail.removeFirst(detail.count - 128) }
        #endif
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
