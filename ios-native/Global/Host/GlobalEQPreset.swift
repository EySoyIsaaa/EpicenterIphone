#if FUSION_GLOBAL
// Presets from client/src/audio/autoPresetSelector.ts with the existing 120 Hz cap.
struct GlobalEQPreset {
    let name: String
    let preamp: Double
    let gains: [Double]
    static let all: [Self] = [
        .init(name: "HiFi Neutral", preamp: -3, gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        .init(name: "Warm", preamp: -4, gains: [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -1, -2, -2, -2, -2, -2, -1, 0]),
        .init(name: "Clarity Bright", preamp: -4, gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 2, 1, 0, 0]),
        .init(name: "Vocal Forward", preamp: -4, gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 2, 2, 1, 0, 0, 0, -1, -1, -1, 0, 0, 0]),
        .init(name: "Rock Punch", preamp: -5, gains: [0, 0, 0, 0, 0, 1, 2, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 2, 2, 1, 0, 0, 0, 0, 0, 0, 0]),
        .init(name: "Bass Party", preamp: -6, gains: [2, 2, 2, 2.5, 2.5, 2.5, 2.5, 2.5, 3, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        .init(name: "Banda Regional", preamp: -5, gains: [1, 1, 1, 2, 2.5, 2.5, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 0, -1, -2, -2, -2, -2, -1, 0, 0, 0]),
        .init(name: "Electrónica", preamp: -6, gains: [2, 2, 2.5, 2.5, 2.5, 2.5, 2.5, 2.5, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 2, 2, 2, 2, 1, 0, 0]),
        .init(name: "Loudness", preamp: -5, gains: [2, 2, 2, 2, 2, 2, 2, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0, 1, 1, 1, 0, 0]),
    ]
}
#endif
