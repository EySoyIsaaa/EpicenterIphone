import Foundation

enum RoutingExperiment: String, CaseIterable {
    case unified, isolated, prototype, localEngine, localObservers, withoutMedia, earlySession, multiRoute

    static let key = "epicenter.debug.routingVariant"
    static let active: Self = {
        #if (DEBUG || EPICENTER_LAB) && FUSION_GLOBAL
        return Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .unified
        #else
        return .unified
        #endif
    }()

    var isolatedLaunch: Bool {
        [.isolated, .prototype, .localEngine, .localObservers, .multiRoute].contains(self)
    }
    var usesLocalMedia: Bool { !isolatedLaunch && self != .withoutMedia }
    var title: String {
        switch self {
        case .unified: return "Unificado (control)"
        case .isolated: return "Global aislado"
        case .prototype: return "Sesión y grafo del prototipo"
        case .localEngine: return "Aislado + motor local preparado"
        case .localObservers: return "Motor local + observadores de sesión"
        case .withoutMedia: return "Unificado sin servicios multimedia"
        case .multiRoute: return "Aislado · multiruta física"
        case .earlySession: return "Preparar Global antes de elegir la ruta"
        }
    }
}

#if DEBUG || EPICENTER_LAB
/// An empty snapshot is meaningful: reading it never constructs any of the observed services.
final class LocalAudioLifecycle {
    static let shared = LocalAudioLifecycle()
    private let lock = NSLock()
    private var created: [String: Int] = [:]
    func note(_ service: String) {
        lock.lock()
        defer { lock.unlock() }
        created[service, default: 0] += 1
    }
    var snapshot: String {
        lock.lock()
        defer { lock.unlock() }
        return created.isEmpty ? "none" : created.keys.sorted().map { "\($0)=\(created[$0]!)" }.joined(separator: " ")
    }
}
#endif
