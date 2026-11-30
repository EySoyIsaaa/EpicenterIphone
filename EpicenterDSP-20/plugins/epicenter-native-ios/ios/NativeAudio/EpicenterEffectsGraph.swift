import AVFoundation
import AudioToolbox

final class EpicenterEffectsGraph {
    private let preampNode = AVAudioUnitEQ(numberOfBands: 1)
    let eqNode = AVAudioUnitEQ(numberOfBands: EpicenterEqualizer.frequencies.count)
    let reverbNode = AVAudioUnitReverb()
    let concertHallNode = AVAudioUnitReverb()
    let reverbReturnMixer = AVAudioMixerNode()
    let concertHallReturnMixer = AVAudioMixerNode()
    let fxSumMixer = AVAudioMixerNode()
    let peakLimiterNode: AVAudioUnitEffect = {
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: description)
    }()

    func attach(to engine: AVAudioEngine) {
        [preampNode, eqNode, reverbNode, concertHallNode, reverbReturnMixer,
         concertHallReturnMixer, fxSumMixer, peakLimiterNode].forEach { engine.attach($0) }
        preampNode.bypass = false
        preampNode.bands[0].bypass = true
        configureEQNode()
        reverbNode.loadFactoryPreset(.mediumRoom)
        concertHallNode.loadFactoryPreset(.largeHall)
        applyReverb(enabled: false, amount: 0)
        applyHall(enabled: false, amount: 0)
    }

    func applyPreamp(_ db: Float, animated: Bool) {
        if animated, let gain = preampNode.auAudioUnit.parameterTree?.parameter(withAddress: AUParameterAddress(kAUNBandEQParam_GlobalGain)) {
            preampNode.auAudioUnit.scheduleParameterBlock(AUEventSampleTimeImmediate, 256, gain.address, db)
        } else {
            preampNode.globalGain = db
        }
    }

    private func configureEQNode() {
        for (index, band) in eqNode.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = EpicenterEqualizer.frequencies[index]
            band.bandwidth = 1.0 / 3.0
            band.gain = 0
            band.bypass = false
        }
        eqNode.globalGain = 0
        eqNode.bypass = true
    }

    func applyEQ(enabled eqEnabled: Bool, gains eqGains: [Float]) {
        eqNode.bypass = !eqEnabled
        for (index, band) in eqNode.bands.enumerated() {
            band.gain = eqEnabled ? eqGains[index] : 0
        }
        eqNode.globalGain = eqEnabled ? -EpicenterEqualizer.headroom(for: eqGains) : 0
    }

    func applyReverb(enabled reverbEnabled: Bool, amount reverbAmount: Float) {
        let active = reverbEnabled && reverbAmount > 0
        reverbNode.wetDryMix = 100
        if active {
            reverbNode.bypass = false
            reverbReturnMixer.outputVolume = 0.42 * sqrtf(reverbAmount / 100)
        } else {
            reverbReturnMixer.outputVolume = 0
            reverbNode.bypass = true
        }
    }

    func applyHall(enabled concertHallEnabled: Bool, amount concertHallAmount: Float) {
        let active = concertHallEnabled && concertHallAmount > 0
        concertHallNode.wetDryMix = 100
        if active {
            concertHallNode.bypass = false
            concertHallReturnMixer.outputVolume = 0.75 * sqrtf(concertHallAmount / 100)
        } else {
            concertHallReturnMixer.outputVolume = 0
            concertHallNode.bypass = true
        }
    }

    func connect(_ inputNode: AVAudioNode, to engine: AVAudioEngine, format: AVAudioFormat) {
        let processingNodes: [AVAudioNode] = [
            preampNode,
            eqNode,
            reverbNode,
            concertHallNode,
            reverbReturnMixer,
            concertHallReturnMixer,
            fxSumMixer,
            peakLimiterNode,
        ]
        for node in processingNodes {
            engine.disconnectNodeOutput(node)
            engine.disconnectNodeInput(node)
        }

        engine.connect(inputNode, to: preampNode, format: format)
        engine.connect(preampNode, to: eqNode, format: format)
        engine.connect(
            eqNode,
            to: [
                AVAudioConnectionPoint(node: fxSumMixer, bus: 0),
                AVAudioConnectionPoint(node: reverbNode, bus: 0),
                AVAudioConnectionPoint(node: concertHallNode, bus: 0),
            ],
            fromBus: 0,
            format: format
        )
        engine.connect(reverbNode, to: reverbReturnMixer, format: format)
        engine.connect(concertHallNode, to: concertHallReturnMixer, format: format)
        engine.connect(reverbReturnMixer, to: fxSumMixer, fromBus: 0, toBus: 1, format: format)
        engine.connect(concertHallReturnMixer, to: fxSumMixer, fromBus: 0, toBus: 2, format: format)
        engine.connect(fxSumMixer, to: peakLimiterNode, format: format)
        engine.connect(peakLimiterNode, to: engine.mainMixerNode, format: format)
    }
}
