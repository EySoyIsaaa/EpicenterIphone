import Foundation

/// How Local hands the shared audio session to Global.
///
/// Each step is an independent variable so the physical experiments can change one at a
/// time (consensus E3a–E3e):
///   S `stopIO`         close Local hardware I/O (AVAudioEngine.stop) keeping track and position.
///                      When false Local only pauses, exactly like build 25.
///   M `withdrawMedia`  remove Now Playing metadata, remote command targets and the like command.
///   D `deactivate`     AVAudioSession.setActive(false, .notifyOthersOnDeactivation) after S.
///   `atArm`            run the handoff when the user arms Tiempo real (before choosing the
///                      route). When false it runs when the MediaDevice peer connects (build 25).
///   `speakerOverride`  build 25 asks for the built-in speaker once if it was the only output.
///
/// None of these recipes is physically proven. `candidate` is the provisional production
/// default until the owner runs the matrix in BUILD26_PHYSICAL_TESTS.md.
struct HandoffRecipe: Equatable, Codable {
    var stopIO: Bool
    var withdrawMedia: Bool
    var deactivate: Bool
    var atArm: Bool
    var speakerOverride: Bool

    enum Variant: String, CaseIterable, Codable {
        case build25, stopOnly, stopDeactivate, stopMedia, stopMediaDeactivate

        /// Letters used by the owner's experiment matrix (D–G); build25 is the reference.
        var matrixLabel: String {
            switch self {
            case .build25: return "25"
            case .stopOnly: return "D"
            case .stopDeactivate: return "E"
            case .stopMedia: return "F"
            case .stopMediaDeactivate: return "G"
            }
        }

        var title: String {
            switch self {
            case .build25: return "25 · pausa + medios al llegar el peer, sin desactivar"
            case .stopOnly: return "D · detener E/S Local, sin desactivar sesión"
            case .stopDeactivate: return "E · detener E/S + desactivar sesión"
            case .stopMedia: return "F · detener E/S + retirar Now Playing/comandos"
            case .stopMediaDeactivate: return "G · detener E/S + retirar medios + desactivar"
            }
        }

        var recipe: HandoffRecipe {
            switch self {
            case .build25:
                return HandoffRecipe(stopIO: false, withdrawMedia: true, deactivate: false, atArm: false, speakerOverride: true)
            case .stopOnly:
                return HandoffRecipe(stopIO: true, withdrawMedia: false, deactivate: false, atArm: true, speakerOverride: true)
            case .stopDeactivate:
                return HandoffRecipe(stopIO: true, withdrawMedia: false, deactivate: true, atArm: true, speakerOverride: true)
            case .stopMedia:
                return HandoffRecipe(stopIO: true, withdrawMedia: true, deactivate: false, atArm: true, speakerOverride: true)
            case .stopMediaDeactivate:
                return HandoffRecipe(stopIO: true, withdrawMedia: true, deactivate: true, atArm: true, speakerOverride: true)
            }
        }
    }

    /// Provisional production recipe (G). Not physically validated yet.
    static let candidate = Variant.stopMediaDeactivate.recipe

    static let variantKey = "epicenter.lab.handoffVariant"
    static let speakerOverrideKey = "epicenter.lab.speakerOverride"

    /// Recipe in force. Release builds always use `candidate`; Debug and Lab builds read the
    /// selector in Tiempo real › Diagnóstico so each physical trial changes one variable.
    static var active: HandoffRecipe {
        #if DEBUG || EPICENTER_LAB
        let defaults = UserDefaults.standard
        var recipe = (Variant(rawValue: defaults.string(forKey: variantKey) ?? "") ?? .stopMediaDeactivate).recipe
        if defaults.object(forKey: speakerOverrideKey) != nil {
            recipe.speakerOverride = defaults.bool(forKey: speakerOverrideKey)
        }
        return recipe
        #else
        return candidate
        #endif
    }

    var summary: String {
        "S=\(stopIO ? 1 : 0) M=\(withdrawMedia ? 1 : 0) D=\(deactivate ? 1 : 0) " +
        "at=\(atArm ? "arm" : "peer") speakerOverride=\(speakerOverride ? 1 : 0)"
    }
}

/// Build 26 transport options that are compared one at a time (BUILD26_EXPERIMENTS.md).
/// Release uses the candidate values; Debug/Lab can switch them from the Live diagnostics.
enum TransportTuning {
    static let softUnderrunKey = "epicenter.lab.softUnderrun"

    /// Soft edges on PCM link underruns (fade-out before the gap, fade-in after re-prime).
    /// Off reproduces build 25's hard cut and hard re-entry exactly.
    static var softUnderrunRecovery: Bool {
        #if DEBUG || EPICENTER_LAB
        let defaults = UserDefaults.standard
        return defaults.object(forKey: softUnderrunKey) == nil ? true : defaults.bool(forKey: softUnderrunKey)
        #else
        return true
        #endif
    }
}
