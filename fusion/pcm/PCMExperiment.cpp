#include "PCMExperiment.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <complex>

namespace fusion {
namespace {
constexpr double pi = 3.14159265358979323846;
constexpr std::array<double, 11> edges{20, 40, 60, 80, 120, 180, 320, 640, 1280, 5120, 20000};

void fft(std::vector<std::complex<double>>& values) {
    const auto n = values.size();
    for (size_t index = 1, reversed = 0; index < n; ++index) {
        size_t bit = n >> 1;
        for (; reversed & bit; bit >>= 1) reversed ^= bit;
        reversed ^= bit;
        if (index < reversed) std::swap(values[index], values[reversed]);
    }
    for (size_t length = 2; length <= n; length *= 2) {
        const auto step = std::polar(1.0, -2 * pi / length);
        for (size_t start = 0; start < n; start += length) {
            std::complex<double> phase(1.0);
            for (size_t j = 0; j < length / 2; ++j, phase *= step) {
                const auto even = values[start + j];
                const auto odd = values[start + j + length / 2] * phase;
                values[start + j] = even + odd;
                values[start + j + length / 2] = even - odd;
            }
        }
    }
}
} // namespace

void PCMExperiment::prepare(double sampleRate, int channels) {
    channels_ = channels;
    core_.prepare(sampleRate, channels, blockSize);
    headphones_.prepare(sampleRate, channels);
    lastHeadphones_ = false;
    lastHeadphonesIntensity_ = -1;
    rate_.store(static_cast<unsigned>(sampleRate), std::memory_order_relaxed);
}

void PCMExperiment::configure(bool enabled, float intensity) {
    configure(enabled, false, intensity, 45, 50, 100, 100);
}

void PCMExperiment::configure(bool enabled, bool headphones, float intensity,
                              float sweep, float width, float balance, float volume) {
    const auto encode = [](float value) -> uint64_t {
        return std::isfinite(value) ? std::lround(std::clamp(value, 0.0f, 100.0f) * 10) : 0;
    };
    configuration_.store(encode(intensity) | (encode(sweep) << 10) | (encode(width) << 20)
        | (encode(balance) << 30) | (encode(volume) << 40)
        | (uint64_t(enabled) << 50) | (uint64_t(headphones) << 51), std::memory_order_relaxed);
}

void PCMExperiment::render(float* left, float* right, size_t frames) {
    if (!left || !frames || !channels_) return;
    const auto setting = configuration_.load(std::memory_order_relaxed);
    const auto value = [setting](unsigned shift) { return static_cast<float>((setting >> shift) & 1023) / 10; };
    const bool enabled = (setting >> 50) & 1;
    const bool headphones = (setting >> 51) & 1;
    const float intensity = value(0);
    const bool active = enabled && intensity > 0.01f;
    const float volume = value(40);
    if (headphones != lastHeadphones_) {
        core_.reset();
        headphones_.reset();
        lastHeadphones_ = headphones;
    }
    const auto next = written_.load(std::memory_order_relaxed);
    const auto free = queueSize - (next - read_.load(std::memory_order_acquire));
    const auto retained = std::min(free, frames);
    for (size_t i = 0; i < retained; ++i) {
        queue_[(next + i) % queueSize] = {left[i], right ? right[i] : left[i], 0, 0};
    }

    unsigned micros = 0;
    if (active) {
        core_.setParameters(intensity, value(10), value(20), value(30), volume);
        if (headphones && intensity != lastHeadphonesIntensity_) {
            headphones_.setIntensity(intensity);
            lastHeadphonesIntensity_ = intensity;
        }
        core_.setEnabled(true);
        float* planes[] = {left, right};
        const auto started = std::chrono::steady_clock::now();
        if (headphones) headphones_.process(planes, channels_, frames);
        else core_.process(planes, channels_, frames);
        micros = static_cast<unsigned>(std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - started).count());
        gate_.store(headphones ? 0 : core_.experimentGateEnvelope(), std::memory_order_relaxed);
        synth_.store(headphones ? 0 : core_.experimentSynthEnvelope(), std::memory_order_relaxed);
        processed_.fetch_add(1, std::memory_order_relaxed);
    }
    unsigned clipped = 0;
    float peakSample = 0;
    const float outputGain = enabled && (headphones || !active) ? volume / 100 : 1;
    for (size_t i = 0; i < frames; ++i) {
        // Final safety ceiling. A/B is identical below the ceiling when bypassed.
        auto limit = [&clipped, &peakSample, outputGain](float value) {
            value *= outputGain;
            if (std::isfinite(value)) peakSample = std::max(peakSample, std::abs(value));
            if (std::isfinite(value) && std::abs(value) <= 1) return value;
            ++clipped;
            return std::isfinite(value) ? std::clamp(value, -1.0f, 1.0f) : 0;
        };
        left[i] = limit(left[i]);
        if (right) right[i] = limit(right[i]);
        if (i < retained) {
            auto& frame = queue_[(next + i) % queueSize];
            frame.outL = left[i];
            frame.outR = right ? right[i] : left[i];
        }
    }
    preLimitPeak_.store(peakSample, std::memory_order_relaxed);
    frames_.fetch_add(static_cast<unsigned>(frames), std::memory_order_relaxed);
    clipped_.fetch_add(clipped, std::memory_order_relaxed);
    dropped_.fetch_add(static_cast<unsigned>(frames - retained), std::memory_order_relaxed);
    lastFrames_.store(static_cast<unsigned>(frames), std::memory_order_relaxed);
    elapsed_.store(micros, std::memory_order_relaxed);
    peak_.store(std::max(micros, peak_.load(std::memory_order_relaxed)), std::memory_order_relaxed);
    active_.store(active, std::memory_order_relaxed);
    written_.store(next + static_cast<unsigned>(retained), std::memory_order_release);
    buffers_.fetch_add(1, std::memory_order_relaxed);
}

PCMMeasurement PCMExperiment::snapshot() {
    PCMMeasurement result;
    result.sampleRate = rate_.load();
    result.buffers = buffers_.load();
    result.processed = processed_.load();
    result.frames = frames_.load();
    result.droppedFrames = dropped_.load();
    result.lastFrames = lastFrames_.load();
    result.clippedSamples = clipped_.load();
    result.preLimitPeak = preLimitPeak_.load();
    result.lastMicroseconds = elapsed_.load();
    result.peakMicroseconds = peak_.load();
    result.effectActive = active_.load();
    if (result.effectActive) {
        result.gateEnvelope = gate_.load();
        result.synthEnvelope = synth_.load();
    }
    const auto next = written_.load(std::memory_order_acquire);
    auto read = read_.load(std::memory_order_relaxed);
    while (read != next) {
        window_[cursor_++ % windowSize] = queue_[read++ % queueSize];
        filled_ = std::min(filled_ + 1, static_cast<unsigned>(windowSize));
    }
    read_.store(read, std::memory_order_release);
    if (!filled_) return result;

    double input = 0, output = 0, difference = 0;
    const auto first = cursor_ - filled_;
    for (unsigned i = 0; i < filled_; ++i) {
        const auto f = window_[(first + i) % windowSize];
        result.inputPeak = std::max(result.inputPeak, static_cast<double>(std::max(std::abs(f.inL), std::abs(f.inR))));
        result.outputPeak = std::max(result.outputPeak, static_cast<double>(std::max(std::abs(f.outL), std::abs(f.outR))));
        input += f.inL * f.inL + f.inR * f.inR;
        output += f.outL * f.outL + f.outR * f.outR;
        difference += std::pow(f.inL - f.outL, 2) + std::pow(f.inR - f.outR, 2);
    }
    result.inputRMS = std::sqrt(input / (2 * filled_));
    result.outputRMS = std::sqrt(output / (2 * filled_));
    result.differenceRMS = std::sqrt(difference / (2 * filled_));
    if (filled_ < windowSize || !result.sampleRate) return result;

    result.spectrumReady = true;
    for (size_t band = 1; band < edges.size(); ++band)
        result.bands.push_back({edges[band - 1], edges[band], 0, 0});
    std::vector<std::complex<double>> values(windowSize);
    for (auto member : {&Frame::inL, &Frame::inR, &Frame::outL, &Frame::outR}) {
        const bool isInput = member == &Frame::inL || member == &Frame::inR;
        for (size_t i = 0; i < windowSize; ++i) {
            const auto& frame = window_[(first + i) % windowSize];
            values[i] = frame.*member * (0.5 - 0.5 * std::cos(2 * pi * i / windowSize));
        }
        fft(values);
        size_t band = 0;
        for (size_t bin = 1; bin < windowSize / 2; ++bin) {
            const double hz = bin * result.sampleRate / windowSize;
            if (hz < edges.front()) continue;
            if (hz >= edges.back()) break;
            while (hz >= edges[band + 1]) ++band;
            // One-sided FFT, Hann mean square 3/8, average of the two channels.
            const double power = std::norm(values[bin]) / (windowSize * windowSize * 0.375);
            auto& entry = result.bands[band];
            if (isInput) entry.inputPower += power;
            else entry.outputPower += power;
        }
    }
    for (const auto& band : result.bands) {
        if (band.highHz > 120) break;
        result.inputBassPower += band.inputPower;
        result.outputBassPower += band.outputPower;
    }
    return result;
}

} // namespace fusion
