// Build 26 · full Epicenter bridge equivalence (portable C++17).
//
// The core comparison (FusionDSPComparison.cpp) proves the Classic and Headphones
// engines are byte-identical. This check covers the layer that actually renders:
// the commercial 12.0 bridge (EpicenterDSPBridge.mm in feat/native-ui, reproduced
// line by line in CommercialBridge below) against the 20.0 wrapper
// (RealtimeEpicenter.hpp, configured exactly like the 20.0 EpicenterDSPBridge.mm).
//
// Steady-state cases must be bit-exact. Intentional differences are measured and
// reported, never silently accepted:
//   * Headphones at 0 % (and Classic at 0 %) render the untouched dry signal.
//   * Entering/leaving bypass crossfades for RealtimeEpicenter::kTransitionSeconds.
// Exit status is non-zero if any steady-state case differs.
#include "EpicenterDSPCore.hpp"
#include "EpicenterHeadphonesCore.hpp"
#include "RealtimeEpicenter.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <type_traits>
#include <vector>

namespace {
constexpr double pi = 3.14159265358979323846;
constexpr int maxFrames = 8192;  // NativeAudioEngine prepares the bridge with 8192.

// Build 25's wrapper predates the constant (it used a fixed 5 ms ramp).
template <class T, class = void> struct TransitionOf { static constexpr double value = 0.005; };
template <class T> struct TransitionOf<T, std::void_t<decltype(T::kTransitionSeconds)>> {
    static constexpr double value = T::kTransitionSeconds;
};
constexpr double transitionSeconds = TransitionOf<epicenter::RealtimeEpicenter>::value;

// Verbatim behaviour of feat/native-ui plugins/epicenter-native-ios/ios/DSP/EpicenterDSPBridge.mm.
class CommercialBridge {
public:
    void prepare(double rate, int channels) {
        core_.prepare(rate, channels, (size_t)std::max(128, maxFrames));
        headphones_.prepare(rate, channels);
    }
    void reset() { core_.reset(); headphones_.reset(); }
    void setEnabled(bool on) { enabled_ = on; core_.setEnabled(on); }
    void setHeadphonesMode(bool on) {
        if (headphonesMode_ == on) return;
        headphonesMode_ = on;
        core_.reset();
        headphones_.reset();
    }
    void setParams(float intensity, float sweep, float width, float balance, float volume) {
        core_.setParameters(intensity, sweep, width, balance, volume);
        headphones_.setIntensity(intensity);
    }
    void process(float* left, float* right, size_t frames) {
        if (!left || frames == 0) return;
        float* channels[2] = {left, right ? right : left};
        const int count = right ? 2 : 1;
        if (headphonesMode_) {
            if (enabled_) headphones_.process(channels, count, frames);
            return;
        }
        core_.process(channels, count, frames);
    }
private:
    epicenter::EpicenterDSPCore core_;
    epicenter::HeadphonesBassCore headphones_;
    bool headphonesMode_ = false, enabled_ = false;
};

// Same calls and clamps as the 20.0 EpicenterDSPBridge.mm.
class Build26Bridge {
public:
    void prepare(double rate, int channels) { processor_.prepare(rate, channels, (size_t)std::max(128, maxFrames)); processor_.configure(p_); }
    void setEnabled(bool on) { p_.enabled = on; processor_.configure(p_); }
    void setHeadphonesMode(bool on) { p_.headphones = on; processor_.configure(p_); }
    void setParams(float intensity, float sweep, float width, float balance, float volume) {
        p_.intensity = std::clamp(intensity, 0.0f, 100.0f);
        p_.sweep = std::clamp(sweep, 27.0f, 63.0f);
        p_.width = std::clamp(width, 0.0f, 100.0f);
        p_.balance = std::clamp(balance, 0.0f, 100.0f);
        p_.volume = std::clamp(volume, 0.0f, 100.0f);
        processor_.configure(p_);
    }
    void process(float* left, float* right, size_t frames) { if (frames) processor_.render(left, right, frames); }
private:
    epicenter::RealtimeEpicenter processor_;
    epicenter::PlaybackDSPParameters p_;
};

struct Signal {
    double rate; float level; unsigned noise = 0x1234567u;
    void fill(float* l, float* r, size_t start, size_t n) {
        for (size_t i = 0; i < n; ++i) {
            const double t = double(start + i) / rate;
            noise = noise * 1664525u + 1013904223u;
            const double random = (double(noise) / 4294967296.0 - 0.5) * 0.04;
            const double bass = std::sin(2 * pi * (38 + 25 * std::sin(0.7 * t)) * t);
            const double kick = std::exp(-std::fmod(t, 0.5) * 18) * std::sin(2 * pi * 55 * t);
            const double mid = 0.3 * std::sin(2 * pi * 660 * t);
            const double v = level * (0.45 * bass + 0.35 * kick + 0.15 * mid + random);
            l[i] = float(v);
            if (r) r[i] = float(v * 0.8 - level * 0.1 * std::sin(2 * pi * 1200 * t));
        }
    }
};

struct Config { bool enabled; bool headphones; float intensity, sweep, width, balance, volume; };

std::string describe(const Config& c) {
    char text[160];
    std::snprintf(text, sizeof text, "%s %s int=%g sweep=%g width=%g bal=%g vol=%g",
                  c.enabled ? "on" : "off", c.headphones ? "headphones" : "classic",
                  c.intensity, c.sweep, c.width, c.balance, c.volume);
    return text;
}

struct Result { double maxAbsDiff = 0, rmsDiff = 0, rmsDryDiff = 0, peak = 0; bool finite = true; size_t frames = 0; };

// Renders the same material through both bridges with the same chunking.
Result compare(const Config& c, double rate, bool stereo, float level, size_t chunk, size_t total) {
    auto commercial = std::make_unique<CommercialBridge>();
    auto build26 = std::make_unique<Build26Bridge>();
    commercial->prepare(rate, stereo ? 2 : 1);
    build26->prepare(rate, stereo ? 2 : 1);
    // NativeAudioEngine/AudioService order: mode, params, enabled.
    commercial->setHeadphonesMode(c.headphones); build26->setHeadphonesMode(c.headphones);
    commercial->setParams(c.intensity, c.sweep, c.width, c.balance, c.volume);
    build26->setParams(c.intensity, c.sweep, c.width, c.balance, c.volume);
    commercial->setEnabled(c.enabled); build26->setEnabled(c.enabled);
    commercial->reset();
    Signal signal{rate, level};
    std::vector<float> l(chunk), r(chunk), al(chunk), ar(chunk), bl(chunk), br(chunk);
    Result result;
    double sum = 0, sumDry = 0;
    for (size_t start = 0; start < total; start += chunk) {
        const size_t n = std::min(chunk, total - start);
        signal.fill(l.data(), stereo ? r.data() : nullptr, start, n);
        std::copy_n(l.data(), n, al.data()); std::copy_n(l.data(), n, bl.data());
        if (stereo) { std::copy_n(r.data(), n, ar.data()); std::copy_n(r.data(), n, br.data()); }
        commercial->process(al.data(), stereo ? ar.data() : nullptr, n);
        build26->process(bl.data(), stereo ? br.data() : nullptr, n);
        for (int ch = 0; ch < (stereo ? 2 : 1); ++ch) {
            const float* a = ch ? ar.data() : al.data();
            const float* b = ch ? br.data() : bl.data();
            const float* dry = ch ? r.data() : l.data();
            for (size_t i = 0; i < n; ++i) {
                if (!std::isfinite(a[i]) || !std::isfinite(b[i])) result.finite = false;
                const double d = double(a[i]) - double(b[i]);
                result.maxAbsDiff = std::max(result.maxAbsDiff, std::fabs(d));
                sum += d * d;
                sumDry += (double(b[i]) - double(dry[i])) * (double(b[i]) - double(dry[i]));
                result.peak = std::max(result.peak, double(std::fabs(b[i])));
            }
        }
        result.frames += n;
    }
    const double count = double(result.frames) * (stereo ? 2 : 1);
    result.rmsDiff = std::sqrt(sum / count);
    result.rmsDryDiff = std::sqrt(sumDry / count);
    return result;
}

struct Transition { double maxStepAtSwitch = 0, maxStepSteady = 0; size_t framesToDry = 0; bool dryAfterRamp = false; };

// Switches intensity active->0 % in the middle of the stream and measures the largest
// sample-to-sample step around the switch against the steady-state maximum.
Transition transition(bool headphones, double rate, float from, float to) {
    auto bridge = std::make_unique<Build26Bridge>();
    bridge->prepare(rate, 2);
    bridge->setHeadphonesMode(headphones);
    bridge->setParams(from, 45, 50, 100, 100);
    bridge->setEnabled(true);
    Signal signal{rate, 0.3f};
    const size_t chunk = 512, before = size_t(rate * 0.5), after = size_t(rate * 0.2);
    std::vector<float> l(chunk), r(chunk), dl(chunk), dr(chunk);
    Transition t;
    float last = 0;
    bool switched = false;
    size_t switchFrame = 0, firstDry = 0;
    for (size_t start = 0; start < before + after; start += chunk) {
        if (!switched && start >= before) { bridge->setParams(to, 45, 50, 100, 100); switched = true; switchFrame = start; }
        signal.fill(l.data(), r.data(), start, chunk);
        dl = l; dr = r;
        bridge->process(l.data(), r.data(), chunk);
        for (size_t i = 0; i < chunk; ++i) {
            const double step = std::fabs(double(l[i]) - last);
            last = l[i];
            const size_t frame = start + i;
            if (frame > size_t(rate * 0.1) && frame < before) t.maxStepSteady = std::max(t.maxStepSteady, step);
            if (switched && frame < switchFrame + size_t(rate * 0.05)) t.maxStepAtSwitch = std::max(t.maxStepAtSwitch, step);
            const bool dry = l[i] == dl[i] && r[i] == dr[i];
            if (switched && to <= 0.01f) {
                if (!dry) firstDry = 0;
                else if (!firstDry) firstDry = frame;
            }
        }
    }
    if (to <= 0.01f && firstDry) { t.framesToDry = firstDry - switchFrame; t.dryAfterRamp = true; }
    return t;
}
} // namespace

int main() {
    int failures = 0;
    std::printf("{\"transitionSeconds\":%g,\"steadyState\":[\n", transitionSeconds);
    bool first = true;
    const Config base[] = {
        {true, false, 100, 45, 50, 100, 100}, {true, false, 50, 45, 50, 100, 100}, {true, false, 1, 45, 50, 100, 100},
        {true, false, 85, 42, 49, 89, 95}, {true, false, 100, 27, 0, 0, 0}, {true, false, 100, 63, 100, 100, 50},
        {true, false, 70, 45, 50, 100, 150},  // legacy 12.0 knob value above 100
        {false, false, 100, 45, 50, 100, 100}, {false, true, 100, 45, 50, 100, 100},
        {true, true, 100, 45, 50, 100, 100}, {true, true, 50, 45, 50, 100, 100}, {true, true, 1, 45, 50, 100, 100},
        {true, true, 100, 45, 50, 100, 50}, {true, true, 100, 45, 50, 100, 0}, {true, true, 65, 31, 20, 60, 150},
        {true, true, 50, 45, 50, 100, 50},
    };
    for (const auto& c : base) {
        for (double rate : {44100.0, 48000.0, 96000.0, 192000.0}) {
            for (bool stereo : {true, false}) {
                for (float level : {0.05f, 0.3f, 0.95f}) {
                    for (size_t chunk : {size_t(64), size_t(333), size_t(1024), size_t(4096)}) {
                        // Keep runtime bounded: full chunk matrix at 48 kHz, 1024 elsewhere.
                        if (rate != 48000.0 && chunk != 1024) continue;
                        if (level != 0.3f && (chunk != 1024 || !stereo)) continue;
                        const auto r = compare(c, rate, stereo, level, chunk, size_t(rate * 1.5));
                        const bool pass = r.finite && r.maxAbsDiff == 0;
                        if (!pass) ++failures;
                        std::printf("%s{\"case\":\"%s\",\"rate\":%g,\"stereo\":%s,\"level\":%g,\"chunk\":%zu,\"maxAbsDiff\":%.9g,\"rmsDiff\":%.9g,\"rmsVsDry\":%.9g,\"peak\":%.6f,\"pass\":%s}",
                                    first ? "" : ",\n", describe(c).c_str(), rate, stereo ? "true" : "false", level, chunk,
                                    r.maxAbsDiff, r.rmsDiff, r.rmsDryDiff, r.peak, pass ? "true" : "false");
                        first = false;
                    }
                }
            }
        }
    }
    std::printf("\n],\"intentional\":[\n");
    first = true;
    const Config zero[] = {{true, false, 0, 45, 50, 100, 100}, {true, true, 0, 45, 50, 100, 100}, {true, true, 0, 45, 50, 100, 50}};
    for (const auto& c : zero) {
        for (double rate : {44100.0, 48000.0}) {
            const auto r = compare(c, rate, true, 0.3f, 1024, size_t(rate));
            // Build 26 must be exactly dry at 0 %; the commercial difference is reported.
            const bool pass = r.finite && r.rmsDryDiff == 0;
            if (!pass) ++failures;
            std::printf("%s{\"case\":\"%s\",\"rate\":%g,\"build26RmsVsDry\":%.9g,\"commercialVsBuild26Rms\":%.9g,\"note\":\"%s\",\"pass\":%s}",
                        first ? "" : ",\n", describe(c).c_str(), rate, r.rmsDryDiff, r.rmsDiff,
                        c.headphones ? "intentional: commercial kept +6 dB sub at 0 %, build 26 is dry" : "commercial classic is already dry at 0 %",
                        pass ? "true" : "false");
            first = false;
        }
    }
    std::printf("\n],\"transitions\":[\n");
    first = true;
    for (bool headphones : {false, true}) {
        for (auto pair : {std::pair<float, float>{1, 0}, {100, 0}, {0, 1}, {0, 100}}) {
            const auto t = transition(headphones, 48000, pair.first, pair.second);
            const double ramp = transitionSeconds * 48000;
            const bool rampOk = pair.second > 0.01f || (t.dryAfterRamp && double(t.framesToDry) <= ramp + 512);
            if (!rampOk) ++failures;
            std::printf("%s{\"mode\":\"%s\",\"from\":%g,\"to\":%g,\"maxStepAtSwitch\":%.6f,\"maxStepSteady\":%.6f,\"framesToExactDry\":%zu,\"pass\":%s}",
                        first ? "" : ",\n", headphones ? "headphones" : "classic", pair.first, pair.second,
                        t.maxStepAtSwitch, t.maxStepSteady, t.framesToDry, rampOk ? "true" : "false");
            first = false;
        }
    }
    std::printf("\n],\"failures\":%d}\n", failures);
    return failures ? 1 : 0;
}
