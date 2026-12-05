#pragma once

#include "EpicenterDSPCore.hpp"
#include "EpicenterHeadphonesCore.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>

namespace epicenter {

struct PlaybackDSPParameters {
    bool enabled = false;
    bool headphones = false;
    float intensity = 100;
    float sweep = 45;
    float width = 50;
    float balance = 100;
    float volume = 100;

    bool active() const { return enabled && intensity > 0.01f; }
};

/// One control writer, one render consumer. A concurrent write leaves the last
/// complete configuration in force until the next block.
class RealtimeEpicenter {
public:
    /// Dry/wet crossfade used only when the algorithm enters or leaves bypass
    /// (switch, 0 % intensity, mode change). Steady-state output is untouched.
    /// Build 25 used 5 ms; 20 ms spans at least one half-cycle of 25 Hz bass.
    static constexpr double kTransitionSeconds = 0.020;

    void prepare(double rate, int channels, size_t maximumFrames) {
        channels_ = channels > 1 ? 2 : 1;
        classic_.prepare(rate, channels_, maximumFrames);
        headphones_.prepare(rate, channels_);
        step_ = 1.0f / std::max(1.0f, static_cast<float>(rate * kTransitionSeconds));
        initialized_ = false;
        live_ = {};
        appliedIntensity_ = -1;
        resetPending_.store(false, std::memory_order_relaxed);
    }

    void configure(const PlaybackDSPParameters& parameters) {
        generation_.fetch_add(1, std::memory_order_seq_cst);
        enabled_.store(parameters.enabled, std::memory_order_seq_cst);
        mode_.store(parameters.headphones, std::memory_order_seq_cst);
        intensity_.store(parameters.intensity, std::memory_order_seq_cst);
        sweep_.store(parameters.sweep, std::memory_order_seq_cst);
        width_.store(parameters.width, std::memory_order_seq_cst);
        balance_.store(parameters.balance, std::memory_order_seq_cst);
        volume_.store(parameters.volume, std::memory_order_seq_cst);
        generation_.fetch_add(1, std::memory_order_seq_cst);
    }

    void requestReset() { resetPending_.store(true, std::memory_order_release); }
    bool processing() const { return wet_ > 0; }
    float gateEnvelope() const { return wet_ > 0 && !live_.headphones ? classic_.experimentGateEnvelope() : 0; }
    float synthEnvelope() const { return wet_ > 0 && !live_.headphones ? classic_.experimentSynthEnvelope() : 0; }

    bool render(float* left, float* right, size_t frames) {
        if (!left || !frames) return false;
        const auto requested = readParameters();
        if (resetPending_.exchange(false, std::memory_order_acquire)) {
            classic_.reset();
            headphones_.reset();
            initialized_ = false;
        }
        if (!initialized_) {
            live_ = requested;
            wet_ = live_.active() ? 1 : 0;
            initialized_ = true;
        }

        if (wet_ == 0 && !requested.active()) { live_ = requested; return false; }
        if (wet_ == 1 && requested.active() && live_.headphones == requested.headphones) {
            live_ = requested;
            process(left, right, frames);
            return true;
        }

        if (wet_ == 0 && requested.active()) {
            classic_.reset();
            headphones_.reset();
            live_ = requested;
        }
        const float target = requested.active() && requested.headphones == live_.headphones ? 1 : 0;
        if (target == 1) live_ = requested;
        for (size_t offset = 0; offset < frames;) {
            const auto count = std::min(dryLeft_.size(), frames - offset);
            if (wet_ == 0 && target == 0) break;
            std::copy_n(left + offset, count, dryLeft_.data());
            if (right) std::copy_n(right + offset, count, dryRight_.data());
            process(left + offset, right ? right + offset : nullptr, count);
            for (size_t i = 0; i < count; ++i) {
                if (wet_ < target) wet_ = std::min(target, wet_ + step_);
                else if (wet_ > target) wet_ = std::max(target, wet_ - step_);
                auto blend = [this](float dry, float wet) { return wet_ == 0 ? dry : wet_ == 1 ? wet : dry + wet_ * (wet - dry); };
                left[offset + i] = blend(dryLeft_[i], left[offset + i]);
                if (right) right[offset + i] = blend(dryRight_[i], right[offset + i]);
            }
            offset += count;
        }
        return true;
    }

private:
    PlaybackDSPParameters readParameters() {
        const auto before = generation_.load(std::memory_order_seq_cst);
        if (before & 1) return previous_;
        const PlaybackDSPParameters value{enabled_.load(), mode_.load(), intensity_.load(),
            sweep_.load(), width_.load(), balance_.load(), volume_.load()};
        if (generation_.load(std::memory_order_seq_cst) == before) previous_ = value;
        return previous_;
    }

    void process(float* left, float* right, size_t frames) {
        float* planes[] = {left, right ? right : left};
        const int channels = right ? channels_ : 1;
        if (live_.headphones) {
            if (live_.intensity != appliedIntensity_) {
                headphones_.setIntensity(live_.intensity);
                appliedIntensity_ = live_.intensity;
            }
            // Commercial 12.0 semantics: the Headphones engine is driven by Intensity
            // only. Volume belongs to the Classic engine; build 25 added an unrequested
            // whole-signal attenuation here, removed in build 26.
            headphones_.process(planes, channels, frames);
        } else {
            classic_.setParameters(live_.intensity, live_.sweep, live_.width, live_.balance, live_.volume);
            classic_.setEnabled(true);
            classic_.process(planes, channels, frames);
        }
    }

    EpicenterDSPCore classic_;
    HeadphonesBassCore headphones_;
    std::atomic<uint32_t> generation_{0};
    std::atomic<bool> enabled_{false}, mode_{false}, resetPending_{false};
    std::atomic<float> intensity_{100}, sweep_{45}, width_{50}, balance_{100}, volume_{100};
    PlaybackDSPParameters previous_, live_;
    bool initialized_ = false;
    int channels_ = 2;
    float appliedIntensity_ = -1, wet_ = 0, step_ = 1;
    std::array<float, 512> dryLeft_{}, dryRight_{};
};

} // namespace epicenter
