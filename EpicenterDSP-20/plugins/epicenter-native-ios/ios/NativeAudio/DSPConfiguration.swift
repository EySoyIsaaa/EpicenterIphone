import Foundation

struct DSPConfiguration: Codable, Equatable {
    static let storageKey = "epicenter.dsp"
    var enabled = false
    var headphones = false
    var intensity = 100.0
    var sweep = 45.0
    var width = 50.0
    var balance = 100.0
    var volume = 100.0
    var eqEnabled = false
    var bands = Array(repeating: 0.0, count: 31)
    var reverb = false
    var reverbAmount = 35.0
    var hall = false
    var hallAmount = 45.0
    private var storedPreamp: Double?
    var preamp: Double {
        get { Double(Self.clampedPreamp(storedPreamp ?? 0)) }
        set { storedPreamp = Double(Self.clampedPreamp(newValue)) }
    }

    static func clampedPreamp(_ db: Double) -> Float {
        db.isFinite ? Float((min(12, max(-12, db)) * 10).rounded() / 10) : 0
    }

    static func load(_ data: Data?) -> DSPConfiguration? {
        guard let data, var value = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        value.bands = normalizedBands(value.bands)
        return value
    }
    static func fromGlobalPrototype(_ data: Data?) -> DSPConfiguration? {
        guard let data, let legacy = try? JSONDecoder().decode(GlobalSettingsV1.self, from: data) else { return nil }
        var config = DSPConfiguration()
        config.enabled = !legacy.bypass
        config.headphones = legacy.headphones
        config.intensity = legacy.intensity
        config.sweep = legacy.sweep
        config.width = legacy.width
        config.balance = legacy.balance
        config.volume = legacy.volume
        config.eqEnabled = legacy.eqEnabled
        config.bands = normalizedBands(legacy.gains)
        config.preamp = legacy.preamp
        return config
    }

    private static func normalizedBands(_ gains: [Double]) -> [Double] {
        (0..<31).map { index in
            guard gains.indices.contains(index), gains[index].isFinite else { return 0 }
            return min(8, max(-8, gains[index]))
        }
    }

    private struct GlobalSettingsV1: Decodable {
        let bypass, headphones, eqEnabled: Bool
        let intensity, sweep, width, balance, volume, preamp: Double
        let gains: [Double]
    }
}

struct EQPreset: Codable {
    let name: String
    let gains: [Double]
    let preamp: Double?

    var effectivePreamp: Double { preamp ?? 0 }
}
