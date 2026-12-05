#if DEBUG || EPICENTER_LAB
#import "../../Support/FusionPCMExperiment.h"
#import <MediaToolbox/MediaToolbox.h>
#include "../../../fusion/pcm/PCMExperiment.hpp"
#include <algorithm>
#include <memory>

namespace {
constexpr unsigned slice = fusion::PCMExperiment::blockSize;

struct Context {
    fusion::PCMExperiment probe;
    std::atomic<int> error{0};
    std::atomic<unsigned> channels{0};
    std::atomic<unsigned> callbacks{0};
    std::array<float, slice> left{}, right{};
    bool interleaved = false;
    bool supported = false;
};

BOOL fail(NSError **error, NSInteger code) {
    if (error) *error = [NSError errorWithDomain:@"FusionPCMExperiment" code:code userInfo:nil];
    return NO;
}

Context& storage(MTAudioProcessingTapRef tap) {
    return **static_cast<std::shared_ptr<Context> *>(MTAudioProcessingTapGetStorage(tap));
}

void tapInit(MTAudioProcessingTapRef, void *client, void **outStorage) { *outStorage = client; }
void tapFinalize(MTAudioProcessingTapRef tap) {
    delete static_cast<std::shared_ptr<Context> *>(MTAudioProcessingTapGetStorage(tap));
}

void tapPrepare(MTAudioProcessingTapRef tap, CMItemCount, const AudioStreamBasicDescription *format) {
    auto& state = storage(tap);
    state.interleaved = !(format->mFormatFlags & kAudioFormatFlagIsNonInterleaved);
    const auto count = format->mChannelsPerFrame;
    const auto stride = (state.interleaved ? count : 1) * sizeof(float);
    state.supported = format->mFormatID == kAudioFormatLinearPCM && (format->mFormatFlags & kAudioFormatFlagIsFloat)
        && !(format->mFormatFlags & kAudioFormatFlagIsBigEndian)
        && format->mBitsPerChannel == 32 && format->mBytesPerFrame == stride
        && count >= 1 && count <= 2 && format->mSampleRate > 0;
    state.channels.store(count, std::memory_order_relaxed);
    state.error.store(state.supported ? 0 : -2, std::memory_order_relaxed);
    if (state.supported) state.probe.prepare(format->mSampleRate, static_cast<int>(count));
}

void tapProcess(MTAudioProcessingTapRef tap, CMItemCount requested, MTAudioProcessingTapFlags,
                AudioBufferList *buffers, CMItemCount *received, MTAudioProcessingTapFlags *flags) {
    auto& state = storage(tap);
    state.callbacks.fetch_add(1, std::memory_order_relaxed);
    const auto status = MTAudioProcessingTapGetSourceAudio(tap, requested, buffers, flags, nullptr, received);
    if (status) {
        state.error.store(status, std::memory_order_relaxed);
        *received = 0;
        return;
    }
    if (!state.supported || *received <= 0) return;
    const auto count = state.channels.load(std::memory_order_relaxed);
    const bool packed = state.interleaved && count == 2;
    const unsigned planes = packed ? 1 : count;
    if (buffers->mNumberBuffers != planes) {
        state.error.store(-3, std::memory_order_relaxed);
        return;
    }
    for (unsigned i = 0; i < planes; ++i) {
        if (!buffers->mBuffers[i].mData ||
            buffers->mBuffers[i].mDataByteSize / ((packed ? 2 : 1) * sizeof(float)) < static_cast<size_t>(*received)) {
            state.error.store(-3, std::memory_order_relaxed);
            return;
        }
    }
    auto *left = static_cast<float *>(buffers->mBuffers[0].mData);
    if (!packed) {
        auto *right = count == 2 ? static_cast<float *>(buffers->mBuffers[1].mData) : nullptr;
        state.probe.render(left, right, static_cast<size_t>(*received));
        return;
    }
    for (size_t at = 0; at < static_cast<size_t>(*received); at += slice) {
        const auto frames = std::min<size_t>(slice, *received - at);
        for (size_t i = 0; i < frames; ++i) {
            state.left[i] = left[2 * (at + i)];
            state.right[i] = left[2 * (at + i) + 1];
        }
        state.probe.render(state.left.data(), state.right.data(), frames);
        for (size_t i = 0; i < frames; ++i) {
            left[2 * (at + i)] = state.left[i];
            left[2 * (at + i) + 1] = state.right[i];
        }
    }
}

struct EngineSource {
    std::shared_ptr<Context> context;
    std::vector<float> left, right;
    size_t offset = 0;
};
} // namespace

@implementation FusionPCMExperiment {
    std::shared_ptr<Context> _context;
    AVAudioEngine *_engine;
    AVAudioSourceNode *_source;
}

+ (BOOL)mixedTapAvailable {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) return YES;
#endif
    return NO;
}

- (instancetype)init {
    self = [super init];
    if (self) _context = std::make_shared<Context>();
    return self;
}

- (void)configureEnabled:(BOOL)enabled intensity:(float)intensity {
    _context->probe.configure(enabled, intensity);
}

- (BOOL)startEngineWithBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error {
    const auto count = buffer.format.channelCount;
    if (count < 1 || count > 2 || [buffer.format isInterleaved] || !buffer.floatChannelData || !buffer.frameLength)
        return fail(error, -2);
    auto source = std::make_shared<EngineSource>();
    source->context = _context;
    source->left.assign(buffer.floatChannelData[0], buffer.floatChannelData[0] + buffer.frameLength);
    if (count == 2)
        source->right.assign(buffer.floatChannelData[1], buffer.floatChannelData[1] + buffer.frameLength);

    _context->channels.store(count);
    _context->probe.prepare(buffer.format.sampleRate, count);
    _engine = [[AVAudioEngine alloc] init];
    _source = [[AVAudioSourceNode alloc] initWithFormat:buffer.format
        renderBlock:^OSStatus(BOOL *silence, const AudioTimeStamp *, AVAudioFrameCount frames, AudioBufferList *output) {
            if (output->mNumberBuffers != count) return kAudio_ParamError;
            *silence = NO;
            auto *left = static_cast<float *>(output->mBuffers[0].mData);
            auto *right = count == 2 ? static_cast<float *>(output->mBuffers[1].mData) : nullptr;
            if (!left || (count == 2 && !right)) {
                source->context->error.store(kAudio_ParamError, std::memory_order_relaxed);
                return kAudio_ParamError;
            }
            for (size_t i = 0; i < frames; ++i) {
                left[i] = source->left[source->offset];
                if (right) right[i] = source->right[source->offset];
                if (++source->offset == source->left.size()) source->offset = 0;
            }
            source->context->callbacks.fetch_add(1, std::memory_order_relaxed);
            source->context->probe.render(left, right, frames);
            return noErr;
        }];
    [_engine attachNode:_source];
    [_engine connect:_source to:_engine.mainMixerNode format:buffer.format];
    [_engine prepare];
    return [_engine startAndReturnError:error];
}

- (BOOL)attachToItem:(AVPlayerItem *)item track:(AVAssetTrack *)track error:(NSError **)error {
    if (!track && !FusionPCMExperiment.mixedTapAvailable) return fail(error, -4);
    auto *client = new std::shared_ptr<Context>(_context);
    MTAudioProcessingTapCallbacks callbacks = {
        kMTAudioProcessingTapCallbacksVersion_0, client, tapInit, tapFinalize,
        tapPrepare, nullptr, tapProcess
    };
    MTAudioProcessingTapRef tap = nullptr;
    OSStatus result = noErr;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        if (!track) {
            AVAudioFormat *preferred = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
            result = MTAudioProcessingTapCreateWithPreferredFormat(kCFAllocatorDefault, &callbacks,
                kMTAudioProcessingTapCreationFlag_PostEffects, preferred.formatDescription, &tap);
        }
    }
#endif
    if (track) {
        result = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects, &tap);
    }
    if (result || !tap) {
        delete client;
        return fail(error, result ? result : -5);
    }
    AVMutableAudioMixInputParameters *input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        if (!track) input.trackID = AVAudioMixInputParametersTrackMixID;
    }
#endif
    input.audioTapProcessor = tap;
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[input];
    item.audioMix = mix;
    CFRelease(tap);
    return YES;
}

- (NSDictionary<NSString *, id> *)measurements {
    const auto r = _context->probe.snapshot();
    NSMutableArray *bands = [NSMutableArray array];
    for (const auto& band : r.bands)
        [bands addObject:@[@(band.lowHz), @(band.highHz), @(band.inputPower), @(band.outputPower)]];
    return @{
        @"callbacks": @(_context->callbacks.load()), @"buffers": @(r.buffers),
        @"processed": @(r.processed), @"frames": @(r.frames), @"droppedFrames": @(r.droppedFrames),
        @"lastFrames": @(r.lastFrames), @"clippedSamples": @(r.clippedSamples), @"rate": @(r.sampleRate),
        @"channels": @(_context->channels.load()), @"error": @(_context->error.load()),
        @"inputRMS": @(r.inputRMS), @"outputRMS": @(r.outputRMS), @"differenceRMS": @(r.differenceRMS),
        @"inputBassPower": @(r.inputBassPower), @"outputBassPower": @(r.outputBassPower),
        @"peakMicroseconds": @(r.peakMicroseconds), @"lastMicroseconds": @(r.lastMicroseconds),
        @"effectActive": @(r.effectActive), @"gate": @(r.gateEnvelope), @"synth": @(r.synthEnvelope),
        @"bands": bands
    };
}

- (void)stop {
    [_engine stop];
    _source = nil;
    _engine = nil;
}
@end
#endif
