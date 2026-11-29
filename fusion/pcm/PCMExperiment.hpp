#pragma once

#include "EpicenterDSPCore.hpp"
#include "EpicenterHeadphonesCore.hpp"
#include <array>
#include <atomic>
#include <cstdint>
#include <vector>

namespace fusion {

struct SpectrumBand {
    double lowHz;
    double highHz;
    double inputPower;
    double outputPower;
};

struct PCMMeasurement {
    unsigned buffers = 0, processed = 0, frames = 0, droppedFrames = 0;
    unsigned lastFrames = 0, clippedSamples = 0;
    double inputPeak = 0, outputPeak = 0, preLimitPeak = 0;
    double sampleRate = 0, inputRMS = 0, outputRMS = 0, differenceRMS = 0;
    double inputBassPower = 0, outputBassPower = 0;
    double lastMicroseconds = 0, peakMicroseconds = 0;
    float gateEnvelope = 0, synthEnvelope = 0;
    bool spectrumReady = false, effectActive = false;
    std::vector<SpectrumBand> bands;
};

/// One audio producer and one report consumer per playback. prepare() is on the producer
/// side, before render. Only configure() and snapshot() are called by the control thread.
class PCMExperiment {
public:
    static constexpr size_t blockSize = 1024;
    void prepare(double sampleRate, int channels);
    void configure(bool enabled, float intensity);
    void configure(bool enabled, bool headphones, float intensity, float sweep, float width, float balance, float volume);
    void render(float* left, float* right, size_t frames);
    PCMMeasurement snapshot();

private:
    struct Frame { float inL, inR, outL, outR; };
    static constexpr size_t windowSize = 8192, queueSize = 32768;
    epicenter::EpicenterDSPCore core_;
    epicenter::HeadphonesBassCore headphones_;
    bool lastHeadphones_ = false;
    float lastHeadphonesIntensity_ = -1;
    std::atomic<float> preLimitPeak_{0};
    int channels_ = 0;
    std::atomic<uint64_t> configuration_{0};
    std::atomic<unsigned> rate_{0}, buffers_{0}, processed_{0};
    std::atomic<unsigned> frames_{0}, dropped_{0}, lastFrames_{0}, clipped_{0};
    std::atomic<unsigned> elapsed_{0}, peak_{0};
    std::atomic<float> gate_{0}, synth_{0};
    std::atomic<bool> active_{false};
    std::array<Frame, queueSize> queue_{};
    std::atomic<unsigned> read_{0}, written_{0};
    std::array<Frame, windowSize> window_{};
    unsigned filled_ = 0, cursor_ = 0;
};

} // namespace fusion
