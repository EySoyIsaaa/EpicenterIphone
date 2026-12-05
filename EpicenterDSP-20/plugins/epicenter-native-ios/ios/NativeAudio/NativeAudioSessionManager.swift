import AVFoundation
import Foundation

/// Local's adapter to the shared session. It never decides ownership by itself: every
/// category/activation request goes through `AudioSessionAuthority` with the epoch Local
/// received when it was admitted, so a late Local request cannot touch Global's session.
final class NativeAudioSessionManager: NSObject {
    var onInterruptionBegan: (() -> Void)?
    var onInterruptionEnded: (() -> Void)?
    var onRouteChanged: ((String) -> Void)?
    var onMediaServicesReset: (() -> Void)?

    private let authority: AudioSessionAuthority
    private var isActive = false
    /// Ownership epoch granted by the authority; nil when Local does not own the session.
    private(set) var epoch: UInt64?

    init(authority: AudioSessionAuthority = .shared) {
        self.authority = authority
        super.init()
        #if DEBUG || EPICENTER_LAB
        LocalAudioLifecycle.shared.note("observers")
        #endif
        let session = AVAudioSession.sharedInstance()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: session
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var ownsSession: Bool {
        guard let epoch else { return false }
        return authority.isCurrent(.local, epoch: epoch)
    }

    /// Admission is checked and claimed atomically before any category or activation
    /// request. Throws `LocalSessionError` without touching AVAudioSession when Global is
    /// armed or active, the lab owns the session, or the output is the virtual device.
    func activate() throws {
        let admission = authority.admitLocal()
        guard let granted = admission.epoch else { throw LocalSessionError.rejected(admission) }
        if epoch != granted { isActive = false }
        epoch = granted
        try authority.perform("Local.setCategory(playback)", owner: .local, epoch: granted) {
            try $0.setCategory(.playback, mode: .default, options: [])
        }
        guard !isActive else { return }
        try authority.perform("Local.setActive(true)", owner: .local, epoch: granted) { try $0.setActive(true) }
        isActive = true
    }

    /// Ends Local's use of the session when the queue is empty.
    func deactivateIfPossible(keepActiveForQueue: Bool = false) {
        guard isActive, !keepActiveForQueue, let epoch else { return }
        do {
            try authority.perform("Local.setActive(false)", owner: .local, epoch: epoch) {
                try $0.setActive(false, notifyOthers: true)
            }
        } catch {
            NSLog("NativeAudioSessionManager deactivate failed: \(error.localizedDescription)")
        }
        isActive = false
        authority.release(.local, epoch: epoch, reason: "Local stopped")
        self.epoch = nil
    }

    /// Hands the session to Global. With `deactivate` (recipe step D) the session is set
    /// inactive first; the ownership is released in every case, even if iOS reports an
    /// error, so Global is never blocked by a Local that could not deactivate.
    func yieldOwnership(deactivate: Bool) -> String {
        guard let epoch else { return "session not owned" }
        var report = "released"
        if deactivate && isActive {
            do {
                try authority.perform("Local.setActive(false) for Global", owner: .local, epoch: epoch) {
                    try $0.setActive(false, notifyOthers: true)
                }
                report = "deactivated+released"
            } catch {
                let ns = error as NSError
                report = "deactivate failed \(ns.domain)(\(ns.code))+released"
            }
        }
        isActive = false
        authority.release(.local, epoch: epoch, reason: "yield to Global")
        self.epoch = nil
        return report
    }

    /// After a media services reset every epoch is stale; the next admitted request
    /// reconfigures from scratch.
    func forgetSession() {
        isActive = false
        epoch = nil
    }

    func configureForFuturePlayback() -> [String: Any] {
        do {
            try activate()
            return ["status": "ok", "category": "playback"]
        } catch {
            return ["status": "error", "message": error.localizedDescription]
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
            return
        }

        switch type {
        case .began:
            onInterruptionBegan?()
        case .ended:
            onInterruptionEnded?()
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        let reason: String
        if let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
           let routeReason = AVAudioSession.RouteChangeReason(rawValue: rawReason) {
            reason = routeReason.description
        } else {
            reason = "unknown"
        }
        onRouteChanged?(reason)
    }

    @objc private func handleMediaServicesReset(_ notification: Notification) {
        onMediaServicesReset?()
    }
}

enum LocalSessionError: LocalizedError, Equatable {
    case rejected(LocalAdmission)

    var errorDescription: String? {
        switch self {
        case .rejected(.globalReserved), .rejected(.heldBy(.global)):
            return "Tiempo real está activo. Desactívalo para reproducir tu biblioteca."
        case .rejected(.virtualOutput):
            return "Selecciona una salida física para usar el DSP local."
        case .rejected(.heldBy(.lab)):
            return "El laboratorio PCM está usando el audio."
        case .rejected:
            return "El audio local no está disponible ahora."
        }
    }

    var code: String {
        switch self {
        case .rejected(.globalReserved), .rejected(.heldBy(.global)): return "global_route_active"
        case .rejected(.virtualOutput): return "virtual_output"
        case .rejected(.heldBy(.lab)): return "lab_active"
        case .rejected: return "session_unavailable"
        }
    }
}

private extension AVAudioSession.RouteChangeReason {
    var description: String {
        switch self {
        case .unknown: return "unknown"
        case .newDeviceAvailable: return "newDeviceAvailable"
        case .oldDeviceUnavailable: return "oldDeviceUnavailable"
        case .categoryChange: return "categoryChange"
        case .override: return "override"
        case .wakeFromSleep: return "wakeFromSleep"
        case .noSuitableRouteForCategory: return "noSuitableRouteForCategory"
        case .routeConfigurationChange: return "routeConfigurationChange"
        @unknown default: return "unknown"
        }
    }
}
