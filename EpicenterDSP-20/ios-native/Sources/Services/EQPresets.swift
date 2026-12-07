// Presets from client/src/audio/autoPresetSelector.ts (Capacitor app, tag legacy-capacitor).
extension EQPreset {
    static let all: [Self] = [
        .init(name: "HiFi Neutral", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], preamp: -3),
        .init(name: "Warm", gains: [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -1, -2, -2, -2, -2, -2, -1, 0], preamp: -4),
        .init(name: "Clarity Bright", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 2, 1, 0, 0], preamp: -4),
        .init(name: "Vocal Forward", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 2, 2, 1, 0, 0, 0, -1, -1, -1, 0, 0, 0], preamp: -4),
        .init(name: "Rock Punch", gains: [0, 0, 0, 0, 0, 1, 2, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 2, 2, 1, 0, 0, 0, 0, 0, 0, 0], preamp: -5),
        .init(name: "Bass Party", gains: [2, 2, 2, 2.5, 2.5, 2.5, 2.5, 2.5, 3, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], preamp: -6),
        .init(name: "Banda Regional", gains: [1, 1, 1, 2, 2.5, 2.5, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 0, -1, -2, -2, -2, -2, -1, 0, 0, 0], preamp: -5),
        .init(name: "Electrónica", gains: [2, 2, 2.5, 2.5, 2.5, 2.5, 2.5, 2.5, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 2, 2, 2, 2, 1, 0, 0], preamp: -6),
        .init(name: "Loudness", gains: [2, 2, 2, 2, 2, 2, 2, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0, 1, 1, 1, 0, 0], preamp: -5),
    ]
}
