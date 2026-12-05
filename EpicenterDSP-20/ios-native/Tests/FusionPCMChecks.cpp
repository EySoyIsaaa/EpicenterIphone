#include "PCMExperiment.hpp"
#include "../Global/Shared/GlobalLinkFormat.h"
#include <array>
#include <cassert>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <memory>

int main() {
    constexpr size_t block = fusion::PCMExperiment::blockSize;
    constexpr double pi = 3.14159265358979323846;
    std::cout << std::setprecision(9) << "[\n";
    for (int rate : {44100, 48000, 96000, 192000}) {
        auto probe = std::make_unique<fusion::PCMExperiment>();
        auto direct = std::make_unique<epicenter::EpicenterDSPCore>();
        probe->prepare(rate, 2);
        direct->prepare(rate, 2, block);
        probe->configure(true, 80);
        direct->setEnabled(true);
        direct->setParameters(80, 45, 50, 100, 100);
        std::array<float, block> l{}, r{};
        unsigned position = 0;
        fusion::PCMMeasurement wet;
        for (int batch = 0; batch < 48; ++batch) {
            for (size_t i = 0; i < block; ++i, ++position) {
                const auto phase = 2 * pi * position / rate;
                l[i] = static_cast<float>(0.15 * std::sin(84 * phase) + 0.035 * std::sin(168 * phase) + 0.025 * std::sin(660 * phase));
                r[i] = l[i] - static_cast<float>(0.05 * std::sin(660 * phase));
            }
            auto expectedL = l, expectedR = r;
            float* planes[] = {expectedL.data(), expectedR.data()};
            direct->process(planes, 2, block);
            probe->render(l.data(), r.data(), block);
            assert(l == expectedL && r == expectedR);
            if ((batch + 1) % 8 == 0) wet = probe->snapshot();
        }
        assert(wet.spectrumReady && wet.processed == 48 && wet.processedFrames == 48 * block && wet.buffers == 48);
        assert(wet.inputRMS > 0.1 && wet.differenceRMS > 0.001);
        assert(wet.effectActive && wet.synthEnvelope > 0 && wet.gateEnvelope > 0);
        assert(wet.inputBassPower > 0 && wet.outputBassPower > 0);
        assert(wet.clippedSamples == 0 && wet.droppedFrames == 0);
        assert(wet.bands[0].outputPower + wet.bands[1].outputPower >
               1.5 * (wet.bands[0].inputPower + wet.bands[1].inputPower));

        probe->configure(false, 80);
        // Bypass crossfade length (build 26: 20 ms) expressed in whole render blocks.
        const unsigned rampBlocks = static_cast<unsigned>(std::ceil(rate * epicenter::RealtimeEpicenter::kTransitionSeconds / block));
        // The 8-block analysis window must contain only post-ramp dry blocks.
        for (unsigned b = 0; b < 8u + rampBlocks; ++b) {
            l.fill(0.1f);
            r.fill(-0.1f);
            probe->render(l.data(), r.data(), block);
            if (b >= rampBlocks) assert(l[0] == 0.1f && r[0] == -0.1f);
        }
        const auto dry = probe->snapshot();
        assert(!dry.effectActive && dry.processed == 48u + rampBlocks && dry.buffers == 56u + rampBlocks);
        assert(dry.spectrumReady && dry.differenceRMS == 0 && dry.inputRMS == dry.outputRMS);
        assert(dry.gateEnvelope == 0 && dry.synthEnvelope == 0);
        for (int b = 0; b < 40; ++b) probe->render(l.data(), r.data(), block);
        assert(probe->snapshot().droppedFrames == 8 * block);
        std::cout << "  {\"rate\":" << rate << ",\"frames\":" << wet.frames
                  << ",\"inputRMS\":" << wet.inputRMS << ",\"outputRMS\":" << wet.outputRMS
                  << ",\"differenceRMS\":" << wet.differenceRMS << ",\"inputBassPower\":" << wet.inputBassPower
                  << ",\"outputBassPower\":" << wet.outputBassPower << ",\"input20to60Power\":"
                  << wet.bands[0].inputPower + wet.bands[1].inputPower << ",\"output20to60Power\":"
                  << wet.bands[0].outputPower + wet.bands[1].outputPower << ",\"gate\":" << wet.gateEnvelope
                  << ",\"synthEnvelope\":" << wet.synthEnvelope << ",\"peakCoreMicroseconds\":"
                  << wet.peakMicroseconds << ",\"bypassDifferenceRMS\":" << dry.differenceRMS
                  << ",\"exactComparedToDirectCore\":true}" << (rate == 192000 ? "\n" : ",\n");
    }
    auto mono = std::make_unique<fusion::PCMExperiment>();
    mono->prepare(48000, 1);
    float clip = 1.5f;
    mono->render(&clip, nullptr, 1);
    assert(clip == 1 && mono->snapshot().clippedSamples == 1);
    auto headphones = std::make_unique<fusion::PCMExperiment>();
    epicenter::HeadphonesBassCore reference;
    headphones->prepare(48000, 2);
    headphones->configure(true, true, 65, 31, 20, 60, 100);
    reference.prepare(48000, 2);
    reference.reset();
    reference.setIntensity(65);
    std::array<float, block> left{}, right{};
    for (int batch = 0; batch < 12; ++batch) {
        for (size_t i = 0; i < block; ++i) {
            const auto phase = 2 * pi * (batch * block + i) / 48000;
            left[i] = static_cast<float>(0.10 * std::sin(84 * phase));
            right[i] = static_cast<float>(0.08 * std::sin(84 * phase));
        }
        auto wantLeft = left, wantRight = right;
        float* planes[] = {wantLeft.data(), wantRight.data()};
        reference.process(planes, 2, block);
        headphones->render(left.data(), right.data(), block);
        assert(left == wantLeft && right == wantRight);
    }
    auto head = headphones->snapshot();
    assert(head.processed == 12 && head.processedFrames == 12 * block && head.effectActive && head.differenceRMS > 0);
    assert(head.inputPeak > 0 && head.outputPeak > 0 && head.outputPeak <= 1);
    headphones->configure(false, true, 65, 31, 20, 60, 0);
    left.fill(.25f);
    right.fill(-.25f);
    headphones->render(left.data(), right.data(), block);
    assert(left.back() == .25f && right.back() == -.25f);
    headphones->render(left.data(), right.data(), block);
    assert(!headphones->snapshot().effectActive);
    std::cerr << "Global Headphones matches direct core, peak meters and A/B passed." << std::endl;
    std::array<uint8_t, GLOBAL_LINK_HEADER_BYTES + 4 * sizeof(float)> packet{};
    globalLinkWriteHeader(packet.data(), 4);
    uint32_t sampleCount = 0;
    for (size_t n = 0; n < packet.size(); ++n)
        assert(globalLinkReadHeader(packet.data(), n, &sampleCount) == GlobalLinkIncomplete);
    assert(globalLinkReadHeader(packet.data(), packet.size(), &sampleCount) == GlobalLinkReady && sampleCount == 4);
    globalLinkWriteHeader(packet.data(), 3);
    assert(globalLinkReadHeader(packet.data(), packet.size(), &sampleCount) == GlobalLinkInvalid);
    globalLinkWriteHeader(packet.data(), 4098);
    assert(globalLinkReadHeader(packet.data(), packet.size(), &sampleCount) == GlobalLinkInvalid);
    assert(globalLinkFreeSamples(9000, 1000, 8192) == 192);
    assert(globalLinkFreeSamples(9192, 1000, 8192) == 0);
    std::cerr << "Global IPC: incomplete records, invalid lengths and ring boundaries passed." << std::endl;
    for (const bool headMode : {false, true}) {
        auto processor = std::make_unique<epicenter::RealtimeEpicenter>();
        processor->prepare(48000, 2, block);
        processor->configure({true, headMode, 0, 45, 50, 100, 62});
        uint32_t noise = 0x41;
        for (const size_t len : {1u, 17u, 64u, 255u, 512u, 1024u}) {
            for (const float gain : {.00001f, .15f, .78f}) {
                for (int pattern = 0; pattern < 4; ++pattern) {
                    for (size_t sample = 0; sample < len; ++sample) {
                        const auto phase = 2 * pi * sample / 48000;
                        noise = noise * 1664525u + 1013904223u;
                        const double random = double(noise) / 2147483648.0 - 1;
                        const double signals[] = {std::sin(84 * phase), sample == 0 ? 1.0 : 0.0, random,
                            .6 * std::sin(72 * phase) + .2 * std::sin(144 * phase) + .1 * std::sin(837 * phase)};
                        left[sample] = gain * static_cast<float>(signals[pattern]);
                        right[sample] = -left[sample];
                    }
                    const auto dryLeft = left, dryRight = right;
                    assert(!processor->render(left.data(), right.data(), len));
                    assert(left == dryLeft && right == dryRight);
                }
            }
        }
    }
    std::cerr << "20.0: both engines at zero preserved sine, impulse, noise and composite material." << std::endl;
    std::cout << "]\n";
}
