import Combine
import Foundation

/// Single manual DSP configuration shared by the Local and Global engines.
///
/// It owns persistence (`epicenter.dsp`) and migration from earlier versions, and knows
/// nothing about engines: the UI writes here, each engine applies complete snapshots on its
/// own serial writer (Local: controller queue; Global: main actor → render seqlock).
/// Automatic per-track adjustments (AutoEQ / AutoEpicenter) are a Local overlay and are
/// never written here, so Global always uses the user's manual configuration.
/// Main thread only.
final class DSPParameterStore: ObservableObject {
    static let shared = DSPParameterStore(defaults: .standard)

    @Published private(set) var manual: DSPConfiguration
    /// Monotonic revision, bumped once per effective change.
    @Published private(set) var revision: UInt64 = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        manual = Self.loadManual(from: defaults)
    }

    /// 20.0 key first, then the Global prototype key, then the only DSP preference 12.0
    /// persisted (`epicenterMode`). 12.0 restarted every other control from defaults.
    static func loadManual(from defaults: UserDefaults) -> DSPConfiguration {
        if let stored = DSPConfiguration.load(defaults.data(forKey: DSPConfiguration.storageKey)) { return stored }
        if let prototype = DSPConfiguration.fromGlobalPrototype(defaults.data(forKey: "fusion.global.controls")) { return prototype }
        var legacy = DSPConfiguration()
        legacy.headphones = defaults.string(forKey: "epicenterMode") == "headphones"
        return legacy
    }

    /// Applies one edit atomically and persists it. No-op if nothing changed.
    func update(_ edit: (inout DSPConfiguration) -> Void) {
        var next = manual
        edit(&next)
        guard next != manual else { return }
        manual = next
        revision &+= 1
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: DSPConfiguration.storageKey) }
        defaults.set(next.headphones ? "headphones" : "car", forKey: "epicenterMode")
    }
}
