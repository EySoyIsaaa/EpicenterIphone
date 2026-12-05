import Combine
import Foundation

/// Hooks the presentation facade installs so the coordinator can reach Local without ever
/// constructing it. All of them are cheap no-ops while Local does not exist.
struct LocalEngineHooks {
    /// Stops Local for Global following `recipe` and releases its session ownership.
    /// Returns a categorical report for diagnostics (no titles, paths or user data).
    var yieldForGlobal: (HandoffRecipe) -> String
    /// Reattaches Now Playing / remote commands after Global or the lab released the
    /// session. Never resumes audio by itself.
    var resumeMediaServices: () -> Void
    /// Categorical description for diagnostics.
    var describe: () -> String
}

/// Explicit state machine for "who is audible".
///
/// Intent (Global armed) is separate from the confirmed session owner, which lives in
/// `AudioSessionAuthority`. Only one graph is audible at a time:
///   idle ─play─▶ local ─arm─▶ globalArmed ─peer─▶ globalActive ⇄ globalBlocked
///     ▲                         │  ▲                 │ peer lost / interruption / reset
///     └──────── disarm ─────────┘  └─────────────────┘
/// Main thread only (it is an ObservableObject read by SwiftUI). Local talks to the
/// thread-safe authority from its own queue; this object never blocks the render thread.
final class AudioRouteCoordinator: ObservableObject {
    enum Phase: String {
        case idle, local, globalArmed, globalActive, globalBlocked, interrupted, failed
    }

    static let shared = AudioRouteCoordinator(authority: .shared)

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var handoffReport = ""
    let authority: AudioSessionAuthority
    var localHooks: LocalEngineHooks?
    /// Recipe captured when Tiempo real is armed, so a trial cannot change mid-handoff.
    private(set) var recipe = HandoffRecipe.active
    private var yieldedForCurrentArm = false

    init(authority: AudioSessionAuthority) {
        self.authority = authority
    }

    var isGlobalArmed: Bool { authority.isGlobalReserved }
    var localDescription: String { localHooks?.describe() ?? "not initialized" }

    // MARK: Global

    /// The user turned Tiempo real on (after the localhost listener started).
    /// From here on Local cannot claim the session.
    @discardableResult
    func globalWillArm(recipe override: HandoffRecipe? = nil) -> Bool {
        assertMain()
        guard authority.owner != .lab else {
            handoffReport = "arm rejected: PCM lab owns the session"
            return false
        }
        recipe = override ?? HandoffRecipe.active
        authority.reserveGlobal()
        yieldedForCurrentArm = false
        handoffReport = "armed · \(recipe.summary)"
        phase = .globalArmed
        if recipe.atArm { yieldLocal(stage: "arm") }
        return true
    }

    /// The MediaDevice peer connected. Returns the Global session epoch, or nil if Global
    /// may not own the session (not armed, or Local could not yield).
    func globalPeerArrived() -> UInt64? {
        assertMain()
        guard authority.isGlobalReserved else { return nil }
        if !yieldedForCurrentArm { yieldLocal(stage: "peer") }
        guard let epoch = authority.claimGlobal() else {
            phase = .failed
            handoffReport += " · claimGlobal rejected (owner=\(authority.owner.rawValue))"
            return nil
        }
        phase = .globalActive
        return epoch
    }

    /// Output gate state while Global owns the session.
    func globalGateChanged(blocked: Bool) {
        assertMain()
        guard authority.owner == .global else { return }
        let next: Phase = blocked ? .globalBlocked : .globalActive
        if phase != next { phase = next }
    }

    /// Global stopped its graph and gave the session back (peer lost, error, reset).
    /// The user's intent is unchanged: Tiempo real stays armed and Local stays silent.
    func globalReleased(epoch: UInt64, reason: String) {
        assertMain()
        authority.release(.global, epoch: epoch, reason: reason)
        phase = authority.isGlobalReserved ? .globalArmed : .idle
    }

    /// The user turned Tiempo real off. Local media services return; audio does not.
    func globalDisarmed() {
        assertMain()
        authority.cancelGlobalReservation()
        yieldedForCurrentArm = false
        localHooks?.resumeMediaServices()
        phase = authority.owner == .local ? .local : .idle
    }

    func globalInterrupted() { assertMain(); phase = .interrupted }
    func globalFailed() { assertMain(); phase = .failed }

    /// Media services were reset: every outstanding epoch is invalid. Owners rebuild on
    /// their next admitted intent; Tiempo real stays armed if it was.
    func mediaServicesWereReset() {
        assertMain()
        authority.invalidateAll(reason: "mediaServicesWereReset")
        phase = authority.isGlobalReserved ? .globalArmed : .idle
    }

    // MARK: Local

    /// Local reports a change of its own session state (admitted, stopped, failed).
    func localStateChanged() {
        assertMain()
        guard !authority.isGlobalReserved else { return }
        let next: Phase = authority.owner == .local ? .local : .idle
        if phase != next { phase = next }
    }

    // MARK: PCM laboratory

    /// The PCM lab is exclusive: Local yields completely and Global must be off.
    func claimLab() -> UInt64? {
        assertMain()
        guard !authority.isGlobalReserved else { return nil }
        if authority.owner == .local {
            handoffReport = "lab: " + (localHooks?.yieldForGlobal(HandoffRecipe.Variant.stopMediaDeactivate.recipe) ?? "")
        }
        return authority.claimLab()
    }

    func releaseLab(epoch: UInt64) {
        assertMain()
        authority.release(.lab, epoch: epoch, reason: "lab finished")
        localHooks?.resumeMediaServices()
        localStateChanged()
    }

    // MARK: Private

    private func yieldLocal(stage: String) {
        yieldedForCurrentArm = true
        let report = localHooks?.yieldForGlobal(recipe) ?? "local not created"
        handoffReport = "\(stage) · \(recipe.summary) · \(report) · owner=\(authority.owner.rawValue)"
    }

    private func assertMain() {
        assert(Thread.isMainThread, "AudioRouteCoordinator is main-thread only")
    }
}
