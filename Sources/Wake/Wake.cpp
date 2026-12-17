#include "Wake.h"
#include "WakeStream.hpp"
#include <filesystem>

struct CSWake {
    Detector engine;
    WakeStream audio;
    explicit CSWake(const char *dir) : engine(dir), audio(engine) {}
};

CSWake *cs_wake_create(const char *modelFolder) {
    if (!modelFolder) return nullptr;
    try {
        for (auto file : {"encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt"}) {
            if (!std::filesystem::is_regular_file(std::filesystem::path(modelFolder) / file))
                return nullptr;
        }
        return new CSWake(modelFolder);
    } catch (...) { return nullptr; }
}

void cs_wake_destroy(CSWake *model) { delete model; }

int cs_wake_accept(CSWake *model, const float *samples, int count) {
    if (!model || !samples || count < 0) return -1;
    try { return model->audio.feed(samples, count) ? 1 : 0; }
    catch (...) { return -1; }
}
