#pragma once
#include "Detector.hpp"
#include <algorithm>
#include <array>
#include <cmath>

// Capture callbacks can split a 20 ms frame anywhere. Keep a bounded history
// and resume at a 320 ms model boundary so skipping silence preserves timing.
class WakeStream {
    static constexpr int width = 320, history = 32, tail = 48;
    using Frame = std::array<float, width>;
    std::array<Frame, history> ring{};
    Detector &detector;
    int used = 0, remaining = 0;
    uint64_t index = 0, onset = 0;
    float gain = 1, floorEnergy = 0;
    // Single-pole high pass at roughly 200 Hz for desk rumble. Keep the
    // filter across callbacks but never carry it into a new mic session.
    float lastInput = 0, highPass = 0;
    float condition(float sample) {
        highPass = .925f * (highPass + sample - lastInput);
        lastInput = sample;
        return highPass;
    }
    bool decode(const Frame &frame) {
        // Measure the gate before boosting speech so quiet rooms stay idle.
        float scale = detector.filterRoom ? 3.f : gain;
        if (scale == 1) return detector.feed(frame.data(), width);
        Frame scaled;
        for (int i=0; i<width; ++i) scaled[i] = std::clamp(frame[i]*scale, -1.f, 1.f);
        return detector.feed(scaled.data(), width);
    }
    bool process(const Frame &frame) {
        float energy = 0;
        for (float x : frame) energy += x*x;
        constexpr float threshold = width * .0012f * .0012f;
        if (!remaining && energy <= threshold) {
            floorEnergy += .2f * (energy/width - floorEnergy);
            return false;
        }
        if (!remaining) {
            onset = index;
            // Amplify soft speech only when the background is quiet.
            gain = floorEnergy > 1e-7f ? 1 : 18;
        }
        if (energy > threshold) remaining = tail;
        --remaining;
        if (energy > width * .012f * .012f) gain = 1;

        // Use the first 100 ms to distinguish normal onsets from soft speech.
        // Catch up before the decoder has enough speech to emit a wake.
        if (index-onset < 4) return false;
        if (index-onset == 4) {
            detector.reset();
            auto first = onset < 12 ? 0 : ((onset-12)/16)*16;
            for (auto i=first; i<index; ++i) decode(ring[i%history]);
        }
        return decode(frame);
    }
public:
    explicit WakeStream(Detector &d) : detector(d) {}
    ~WakeStream() { detector.clear(); }
    WakeStream(const WakeStream &) = delete;
    bool feed(const float *samples, int count) {
        bool hit = false;
        while (count > 0) {
            auto &frame = ring[index%history];
            int n = std::min(width-used, count);
            if (detector.filterRoom) {
                for (int j = 0; j < n; ++j) frame[used+j] = condition(samples[j]);
            } else {
                std::copy_n(samples,n,frame.begin()+used);
            }
            used += n;
            samples += n;
            count -= n;
            if (used == width) {
                hit |= process(frame);
                ++index;
                used = 0;
            }
        }
        return hit;
    }
};
