import Foundation

enum EpicenterEqualizer {
    static let frequencies: [Float] = [
        20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630,
        800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000,
        12500, 16000, 20000,
    ]

    static func headroom(for eqGains: [Float]) -> Float {
        let positiveGains = eqGains.filter { $0 > 0 }
        guard !positiveGains.isEmpty else { return 0 }
        let maxBoost = positiveGains.max() ?? 0
        let averageBoost = positiveGains.reduce(0, +) / Float(positiveGains.count)
        let density = Float(positiveGains.count) / Float(eqGains.count)
        return min(8.0, (maxBoost * 0.45) + (averageBoost * density * 0.35))
    }
}
