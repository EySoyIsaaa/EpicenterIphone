#pragma once

// Build 26: soft edges for transport underruns of the localhost PCM link.
//
// Without it an underrun is a hard cut (the partial block ends at full level and the gap is
// zeros) and the re-prime is a hard re-entry (full level on the first sample). With it the
// samples that did arrive before the gap fade out, and the first samples after the re-prime
// fade in. Nothing changes while the stream is continuous, so the steady-state path is
// bit-identical with or without it. Realtime-safe: no allocation, no locks, no syscalls.
// Plain C so the Objective-C receiver and the portable C++ checks share one definition.

#include <stdint.h>

#define GLOBAL_LINK_FADE_OUT_FRAMES 48u   /* 1 ms at 48 kHz: limited to what arrived */
#define GLOBAL_LINK_FADE_IN_FRAMES 240u   /* 5 ms at 48 kHz, same as the route gate fade */

/// Fades the last `length` frames (or all of them, if fewer arrived) of an interleaved
/// block down towards zero, ending one step above zero so the next zero is the final step.
static inline void globalLinkFadeOutTail(float *interleaved, uint32_t frames, uint32_t channels, uint32_t length) {
    const uint32_t span = frames < length ? frames : length;
    if (!span) return;
    const uint32_t start = frames - span;
    for (uint32_t i = 0; i < span; ++i) {
        const float gain = (float)(span - i) / (float)(span + 1);
        for (uint32_t c = 0; c < channels; ++c) interleaved[(start + i) * channels + c] *= gain;
    }
}

/// Continues a fade-in that started at frame `position` of a `length`-frame ramp.
/// Returns the new position; once it reaches `length` the call is a no-op.
static inline uint32_t globalLinkFadeIn(float *interleaved, uint32_t frames, uint32_t channels,
                                        uint32_t position, uint32_t length) {
    uint32_t i = 0;
    for (; i < frames && position < length; ++i) {
        const float gain = (float)(++position) / (float)length;
        for (uint32_t c = 0; c < channels; ++c) interleaved[i * channels + c] *= gain;
    }
    return position;
}

/// Render-thread state of the receiver's ring reader. Only the render thread touches it.
typedef struct {
    uint64_t renderEpoch;
    int primed;
    int recovering;           /* the last un-prime was an underrun, not a new peer/route */
    uint32_t fadeInPosition;  /* GLOBAL_LINK_FADE_IN_FRAMES = no fade pending */
} GlobalLinkReader;

typedef struct {
    uint32_t frames;           /* frames delivered (the rest of the block is zeros) */
    uint32_t discardedFrames;  /* frames skipped because the route gate discarded them */
    uint32_t levelFrames;      /* frames still buffered after this read */
    uint8_t underrun;          /* the stream ran dry while primed */
    uint8_t partial;           /* ...and part of this block did arrive */
    uint8_t reprimed;          /* buffering threshold reached again in this call */
} GlobalLinkReadResult;

#define GLOBAL_LINK_PRIME_SAMPLES 2048u   /* ~21.3 ms of stereo at 48 kHz */

/// The receiver's read algorithm (build 25 semantics plus the optional soft edges).
/// `soft` = 0 reproduces build 25 exactly: hard cut on underrun, hard re-entry.
static inline GlobalLinkReadResult globalLinkRead(GlobalLinkReader *reader, const float *ring, uint32_t ringSamples,
                                                  uint64_t written, uint64_t *readIndex, uint64_t discardBefore,
                                                  uint64_t peerEpoch, float *out, uint32_t frames, int soft) {
    GlobalLinkReadResult result = {0, 0, 0, 0, 0, 0};
    uint64_t r = *readIndex;
    const uint32_t want = frames * 2;
    const uint64_t floor = written < discardBefore ? written : discardBefore;
    if (r < floor || peerEpoch != reader->renderEpoch) {
        reader->renderEpoch = peerEpoch;
        reader->primed = 0;
        reader->recovering = 0;  /* a new peer or route is covered by the gate fade */
        if (floor > r) { result.discardedFrames = (uint32_t)((floor - r) / 2); r = floor; }
    }
    if (!reader->primed) {
        const uint32_t threshold = want > GLOBAL_LINK_PRIME_SAMPLES ? want : GLOBAL_LINK_PRIME_SAMPLES;
        reader->primed = written - r >= threshold;
        if (reader->primed) {
            result.reprimed = 1;
            reader->fadeInPosition = (soft && reader->recovering) ? 0 : GLOBAL_LINK_FADE_IN_FRAMES;
            reader->recovering = 0;
        }
    }
    const uint64_t available = written - r;
    const uint32_t got = reader->primed ? (uint32_t)(available < want ? available : want) : 0;
    for (uint32_t i = 0; i < got; i++) out[i] = ring[(r + i) % ringSamples];
    for (uint32_t i = got; i < want; i++) out[i] = 0;
    if (got < want && reader->primed) {
        result.underrun = 1;
        result.partial = got > 0;
        reader->primed = 0;
        reader->recovering = 1;
        if (soft) globalLinkFadeOutTail(out, got / 2, 2, GLOBAL_LINK_FADE_OUT_FRAMES);
    }
    if (got && reader->fadeInPosition < GLOBAL_LINK_FADE_IN_FRAMES)
        reader->fadeInPosition = globalLinkFadeIn(out, got / 2, 2, reader->fadeInPosition, GLOBAL_LINK_FADE_IN_FRAMES);
    *readIndex = r + got;
    result.frames = got / 2;
    result.levelFrames = (uint32_t)((written - *readIndex) / 2);
    return result;
}
