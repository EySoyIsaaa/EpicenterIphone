#import "EpicenterDSPBridge.h"
#import "EpicenterDSPCore.hpp"
#import "RealtimeEpicenter.hpp"

@implementation EpicenterDSPBridge {
    epicenter::RealtimeEpicenter _processor;
    epicenter::PlaybackDSPParameters _parameters;
    epicenter::EpicenterDSPCore _calibration;
}

- (void)prepareWithSampleRate:(double)sampleRate channelCount:(NSInteger)channelCount maxFrames:(NSInteger)maxFrames {
    _processor.prepare(sampleRate, (int)channelCount, (std::size_t)MAX(128, maxFrames));
    _processor.configure(_parameters);
}

- (void)reset {
    _processor.requestReset();
}

- (void)setEnabled:(BOOL)enabled {
    _parameters.enabled = enabled;
    _processor.configure(_parameters);
}

- (void)setHeadphonesMode:(BOOL)enabled {
    _parameters.headphones = enabled;
    _processor.configure(_parameters);
}

- (void)setIntensity:(float)intensity sweepFreq:(float)sweepFreq width:(float)width balance:(float)balance volume:(float)volume {
    _parameters.intensity = std::clamp(intensity, 0.0f, 100.0f);
    _parameters.sweep = std::clamp(sweepFreq, 27.0f, 63.0f);
    _parameters.width = std::clamp(width, 0.0f, 100.0f);
    _parameters.balance = std::clamp(balance, 0.0f, 100.0f);
    _parameters.volume = std::clamp(volume, 0.0f, 100.0f);
    _processor.configure(_parameters);
}

- (void)processLeft:(float *)left right:(nullable float *)right frameCount:(NSInteger)frameCount {
    if (frameCount > 0) _processor.render(left, right, (std::size_t)frameCount);
}

- (NSDictionary<NSString *, id> *)stateDictionary {
    const auto params = _parameters;
    return @{
        @"enabled": @(params.enabled),
        @"mode": params.headphones ? @"headphones" : @"car",
        @"intensity": @(params.intensity),
        @"sweepFreq": @(params.sweep),
        @"width": @(params.width),
        @"balance": @(params.balance),
        @"volume": @(params.volume)
    };
}

- (NSDictionary<NSString *, id> *)calibrationDictionary {
    const auto calibration = _calibration.calibration();
    return @{
        @"subDepth": @(calibration.subDepth),
        @"deepExtensionAmount": @(calibration.deepExtensionAmount),
        @"synthDepthGain": @(calibration.synthDepthGain),
        @"gateDetectorFloor": @(calibration.gateDetectorFloor),
        @"gateDetectorAuthority": @(calibration.gateDetectorAuthority),
        @"outputDcHighpassHz": @(calibration.outputDcHighpassHz),
        @"deepExtensionSubsonicHighpassHz": @(calibration.deepExtensionSubsonicHighpassHz),
        @"deepExtensionMixBase": @(calibration.deepExtensionMixBase),
        @"deepExtensionMixVoice": @(calibration.deepExtensionMixVoice)
    };
}

@end
