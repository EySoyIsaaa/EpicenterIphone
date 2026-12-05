// Build 26: portable checks of the localhost PCM link reader (GlobalLinkRecovery.h).
//
// The same delivery schedule (packet sizes, stalls) is played through the reader twice:
// soft = 0 (build 25: hard cut, hard re-entry) and soft = 1 (build 26). It verifies that:
//  - a continuous stream is bit-identical in both modes (no effect on normal audio);
//  - timing is identical (same underruns, re-primes and delivered frames): the soft
//    edges only shape samples, never buffering or latency;
//  - the largest sample-to-sample step around an underrun is smaller with soft edges;
//  - the fade-in after a re-prime ramps from near zero.
// Prints a JSON report; exits non-zero on failure.
#include "../Global/Shared/GlobalLinkRecovery.h"
#include <cmath>
#include <cstdio>
#include <algorithm>
#include <cstdlib>
#include <vector>

namespace {
constexpr uint32_t kRing = 8192;
constexpr double kRate = 48000;
constexpr double kPi = 3.14159265358979323846;
int failures = 0;

void check(bool ok, const char *what) {
    if (!ok) { ++failures; std::fprintf(stderr, "FAIL: %s\n", what); }
}

struct Stall { double atMs, durationMs; };

struct Run {
    std::vector<float> left;
    uint64_t underruns = 0, partial = 0, reprimes = 0, delivered = 0;
    float maxStep = 0;
    float firstAfterReprime = -1;  // |sample| of the first frame after the 2nd prime
};

// Producer: packets of `packetFrames` every packetFrames/rate seconds, except during
// stalls (the packets are lost, as when the extension misses its deadline).
// Consumer: `callbackFrames` per render callback at the hardware rate.
Run simulate(int soft, uint32_t packetFrames, uint32_t callbackFrames, const std::vector<Stall> &stalls,
             double seconds, double hz = 1000) {
    std::vector<float> ring(kRing, 0.f);
    uint64_t written = 0, read = 0, produced = 0;
    GlobalLinkReader reader{};
    Run run;
    const double packetPeriod = packetFrames / kRate, callbackPeriod = callbackFrames / kRate;
    double nextPacket = 0, nextCallback = 0;
    std::vector<float> out(callbackFrames * 2);
    float previous = 0;
    bool havePrevious = false;
    while (nextCallback < seconds) {
        if (nextPacket <= nextCallback) {
            const double ms = nextPacket * 1000;
            bool stalled = false;
            for (const auto &stall : stalls) stalled |= ms >= stall.atMs && ms < stall.atMs + stall.durationMs;
            if (!stalled) {
                const uint64_t free = kRing - (written - read);
                const uint32_t samples = packetFrames * 2;
                const uint32_t accepted = static_cast<uint32_t>(std::min<uint64_t>(free, samples));
                for (uint32_t i = 0; i < accepted / 2; ++i) {
                    const float v = 0.5f * static_cast<float>(std::sin(2 * kPi * hz * double(produced + i) / kRate));
                    ring[(written + 2 * i) % kRing] = v;
                    ring[(written + 2 * i + 1) % kRing] = v;
                }
                written += accepted;
            }
            produced += packetFrames;  // the source keeps advancing even if packets are lost
            nextPacket += packetPeriod;
            continue;
        }
        const auto result = globalLinkRead(&reader, ring.data(), kRing, written, &read, 0, 1, out.data(),
                                           callbackFrames, soft);
        run.underruns += result.underrun;
        run.partial += result.partial;
        if (result.reprimed) {
            ++run.reprimes;
            if (run.reprimes == 2) run.firstAfterReprime = std::fabs(out[0]);
        }
        run.delivered += result.frames;
        for (uint32_t i = 0; i < callbackFrames; ++i) {
            const float v = out[2 * i];
            run.left.push_back(v);
            if (havePrevious) run.maxStep = std::max(run.maxStep, std::fabs(v - previous));
            previous = v;
            havePrevious = true;
        }
        nextCallback += callbackPeriod;
    }
    return run;
}

void report(const char *name, const Run &hard, const Run &soft, bool last) {
    std::printf("    \"%s\": {\"underruns\": %llu, \"partialUnderruns\": %llu, \"reprimes\": %llu, "
                "\"deliveredFrames\": %llu, \"maxStepHard\": %.4f, \"maxStepSoft\": %.4f, "
                "\"firstSampleAfterReprimeHard\": %.4f, \"firstSampleAfterReprimeSoft\": %.4f}%s\n",
                name, (unsigned long long)soft.underruns, (unsigned long long)soft.partial,
                (unsigned long long)soft.reprimes, (unsigned long long)soft.delivered, hard.maxStep, soft.maxStep,
                hard.firstAfterReprime, soft.firstAfterReprime, last ? "" : ",");
}

void sameTiming(const Run &a, const Run &b, const char *what) {
    check(a.underruns == b.underruns && a.partial == b.partial && a.reprimes == b.reprimes &&
          a.delivered == b.delivered && a.left.size() == b.left.size(), what);
}
}  // namespace

int main() {
    // Steady-state sine step at 1 kHz, 0.5 amplitude: 0.5 * 2π * 1000 / 48000 ≈ 0.065.
    const float steadyStep = 0.5f * 2 * static_cast<float>(kPi) * 1000 / 48000;

    // 1. Continuous stream (480-frame packets, 240-frame callbacks): no underrun, identical.
    const auto hardSteady = simulate(0, 480, 240, {}, 2.0);
    const auto softSteady = simulate(1, 480, 240, {}, 2.0);
    check(hardSteady.underruns == 0 && softSteady.underruns == 0, "continuous stream has no underrun");
    check(hardSteady.left == softSteady.left, "continuous stream is bit-identical with soft edges");

    // 2. Stall with packets that do not align with the callbacks (441 vs 256 frames), so the
    //    block before the gap is partial: the soft tail fade applies.
    const std::vector<Stall> stalls{{500, 40}, {1200, 60}};
    const auto hardPartial = simulate(0, 441, 256, stalls, 2.0);
    const auto softPartial = simulate(1, 441, 256, stalls, 2.0);
    sameTiming(hardPartial, softPartial, "soft edges keep the same buffering and timing (partial)");
    check(softPartial.underruns >= 2 && softPartial.partial >= 1, "the schedule produces partial underruns");
    check(softPartial.maxStep < hardPartial.maxStep, "soft edges reduce the largest step around a partial underrun");
    check(softPartial.maxStep <= steadyStep * 1.6f, "soft partial-underrun steps stay close to the signal's own steps");
    check(softPartial.firstAfterReprime >= 0 && softPartial.firstAfterReprime <= 0.5f / 240 + 1e-6f,
          "re-entry after an underrun starts from the first step of the fade-in");

    // 3. Aligned stall (480/240, 1234 Hz so packet edges are not zero crossings): the block before the gap is complete, so only the
    //    re-entry can be softened; the cut itself needs look-ahead (documented limitation).
    const auto hardAligned = simulate(0, 480, 240, stalls, 2.0, 1234);
    const auto softAligned = simulate(1, 480, 240, stalls, 2.0, 1234);
    sameTiming(hardAligned, softAligned, "soft edges keep the same buffering and timing (aligned)");
    check(softAligned.underruns >= 2, "aligned schedule produces underruns");
    check(softAligned.firstAfterReprime <= 0.5f / 240 + 1e-6f, "aligned re-entry fades in");

    std::printf("{\n  \"steadyStep\": %.4f,\n  \"continuousBitIdentical\": %s,\n  \"cases\": {\n", steadyStep,
                hardSteady.left == softSteady.left ? "true" : "false");
    report("partial441x256", hardPartial, softPartial, false);
    report("aligned480x240", hardAligned, softAligned, true);
    std::printf("  },\n  \"failures\": %d\n}\n", failures);
    return failures ? EXIT_FAILURE : EXIT_SUCCESS;
}
