#import "GlobalAudio.h"
#import "../Shared/LocalLink.h"
#import "../Shared/GlobalLinkFormat.h"
#include "../../../fusion/pcm/PCMExperiment.hpp"
#include <algorithm>
#include <mach/mach_time.h>
#include <cmath>
#include <memory>

namespace {
constexpr uint32_t framesPerSlice = fusion::PCMExperiment::blockSize;
#if DEBUG || EPICENTER_LAB
constexpr bool trackMetrics = true;
#else
constexpr bool trackMetrics = false;
#endif
struct RenderState {
    fusion::PCMExperiment processor;
    std::atomic_bool permitsOutput{false};
    std::atomic<uint64_t> gateGeneration{0};
    uint64_t observedGeneration = 0;
    uint32_t fadeFrame = 0;
    std::atomic<uint64_t> renderedFrames{0};
    // Build 26 render-callback timing (DEBUG/Lab only): the gap between callbacks against
    // the duration of the previous callback's frames reveals scheduling stalls.
    double ticksToMicros = 0;
    uint64_t lastCallbackTicks = 0;
    uint32_t lastCallbackFrames = 0;
    std::atomic<uint64_t> maxCallbackGapMicros{0};
    std::atomic<uint64_t> lateCallbacks{0};
    std::atomic<uint64_t> callbacks{0};
    std::array<float, framesPerSlice * 2> interleaved{};
};
}

@implementation GlobalAudio {
    std::shared_ptr<RenderState> _state;
    AVAudioSourceNode *_source;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _state = std::make_shared<RenderState>();
    _state->processor.prepare(GLOBAL_LINK_RATE, GLOBAL_LINK_CHANNELS);
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    _state->ticksToMicros = static_cast<double>(timebase.numer) / timebase.denom / 1000.0;
    auto state = _state;
    MDPLinkReceiver *receiver = MDPLinkReceiver.shared;
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:GLOBAL_LINK_RATE channels:GLOBAL_LINK_CHANNELS];
    _source = [[AVAudioSourceNode alloc] initWithFormat:format
        renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *, AVAudioFrameCount frames, AudioBufferList *output) {
        if (output->mNumberBuffers != 2) return kAudio_ParamError;
        auto *left = static_cast<float *>(output->mBuffers[0].mData);
        auto *right = static_cast<float *>(output->mBuffers[1].mData);
        if (!left || !right) return kAudio_ParamError;
        if constexpr (trackMetrics) {
            const uint64_t now = mach_absolute_time();
            if (state->lastCallbackTicks) {
                const auto gap = static_cast<uint64_t>((now - state->lastCallbackTicks) * state->ticksToMicros);
                const uint64_t expected = uint64_t(state->lastCallbackFrames) * 1000000u / GLOBAL_LINK_RATE;
                if (gap > state->maxCallbackGapMicros.load(std::memory_order_relaxed))
                    state->maxCallbackGapMicros.store(gap, std::memory_order_relaxed);
                if (expected && gap > 2 * expected) state->lateCallbacks.fetch_add(1, std::memory_order_relaxed);
            }
            state->lastCallbackTicks = now;
            state->lastCallbackFrames = frames;
            state->callbacks.fetch_add(1, std::memory_order_relaxed);
        }
        const bool enabled = state->permitsOutput.load(std::memory_order_relaxed) && receiver.hasPeer;
        const auto generation = state->gateGeneration.load(std::memory_order_acquire);
        if (state->observedGeneration != generation) {
            state->observedGeneration = generation;
            state->fadeFrame = 0;
        }
        *silent = YES;
        for (uint32_t offset = 0; offset < frames; offset += framesPerSlice) {
            const uint32_t count = std::min(framesPerSlice, frames - offset);
            const uint32_t available = [receiver readInterleaved:state->interleaved.data() frames:count];
            const uint32_t received = enabled ? available : 0;
            for (uint32_t i = 0; i < received; ++i) {
                left[offset + i] = state->interleaved[2 * i];
                right[offset + i] = state->interleaved[2 * i + 1];
            }
            std::fill(left + offset + received, left + offset + count, 0);
            std::fill(right + offset + received, right + offset + count, 0);
            if (received) {
                *silent = NO;
                state->renderedFrames.fetch_add(received, std::memory_order_relaxed);
                state->processor.render(left + offset, right + offset, received, false, trackMetrics);
                // Five milliseconds at the fixed 48 kHz transport when entering a safe route.
                for (uint32_t i = 0; i < received && state->fadeFrame < 240; ++i) {
                    const float gain = static_cast<float>(++state->fadeFrame) / 240.0f;
                    left[offset + i] *= gain;
                    right[offset + i] *= gain;
                }
            }
        }
        return noErr;
    }];
    return self;
}

- (uint64_t)renderedFrames { return _state->renderedFrames.load(std::memory_order_relaxed); }
- (AVAudioSourceNode *)source { return _source; }
- (BOOL)permitsOutput { return _state->permitsOutput.load(std::memory_order_relaxed); }
- (void)setPermitsOutput:(BOOL)enabled {
    if (!enabled && _state->permitsOutput.exchange(false)) _state->gateGeneration.fetch_add(1);
    if (enabled) _state->permitsOutput.store(true);
}

- (void)configureEnabled:(BOOL)enabled headphones:(BOOL)headphones intensity:(float)intensity
                   sweep:(float)sweep width:(float)width balance:(float)balance volume:(float)volume {
    _state->processor.configure(enabled, headphones, intensity, sweep, width, balance, volume);
}

- (NSDictionary<NSString *, id> *)measurements {
    const auto m = _state->processor.snapshot();
    NSMutableArray *bands = [NSMutableArray array];
    for (const auto& band : m.bands)
        [bands addObject:@[@(band.lowHz), @(band.highHz), @(band.inputPower), @(band.outputPower)]];
    const double ceilingReduction = m.preLimitPeak > 1 ? 20 * std::log10(m.preLimitPeak) : 0;
    return @{
        @"buffers": @(m.buffers), @"frames": @(m.frames), @"processed": @(m.processed), @"processedFrames": @(m.processedFrames), @"active": @(m.effectActive),
        @"inputRMS": @(m.inputRMS), @"outputRMS": @(m.outputRMS), @"differenceRMS": @(m.differenceRMS),
        @"inputPeak": @(m.inputPeak), @"outputPeak": @(m.outputPeak), @"ceilingReduction": @(ceilingReduction),
        @"inputBass": @(m.inputBassPower), @"outputBass": @(m.outputBassPower), @"clipped": @(m.clippedSamples),
        @"lastUS": @(m.lastMicroseconds), @"peakUS": @(m.peakMicroseconds), @"meterDrops": @(m.droppedFrames),
        @"synth": @(m.synthEnvelope), @"gate": @(m.gateEnvelope), @"bands": bands,
        @"callbacks": @(_state->callbacks.load(std::memory_order_relaxed)),
        @"callbackMaxGapUS": @(_state->maxCallbackGapMicros.load(std::memory_order_relaxed)),
        @"lateCallbacks": @(_state->lateCallbacks.load(std::memory_order_relaxed))
    };
}
@end
