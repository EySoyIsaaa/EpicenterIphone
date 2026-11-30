import Foundation

enum RoutingExperiment: String, CaseIterable {
    case unified, isolated, prototype, localEngine, localObservers, withoutMedia, earlySession

    static let key = "epicenter.debug.routingVariant"
    static let active: Self = {
        #if DEBUG && FUSION_GLOBAL
        return Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .unified
        #else
        return .unified
        #endif
    }()

    var isolatedLaunch: Bool {
        [.isolated, .prototype, .localEngine, .localObservers].contains(self)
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
        case .earlySession: return "Preparar Global antes de elegir la ruta"
        }
    }
}
