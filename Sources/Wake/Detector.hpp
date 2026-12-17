// Adapted from Skywake (MIT). Only the full phrase can trigger ClapSky.
#pragma once
#include "c-api.h"
#include <string>
#include <stdexcept>

#include <cstring>

// Competing paths let the decoder reject common near matches.
inline constexpr char phrases[] =
    "▁HE Y ▁S K Y D IVE @skydive\n▁HE Y ▁S K Y ▁DI VE @skydive\n"
    "▁HE Y ▁S CO T T @ignore\n▁HE Y ▁S K Y PE @ignore\n▁HE Y ▁GU Y S @ignore\n"
    "▁HI ▁S K Y @ignore\n▁HE Y ▁S K Y P @ignore\n";

// One detector per audio callback queue.
class Detector {
    const SherpaOnnxKeywordSpotter *model = nullptr;
    const SherpaOnnxOnlineStream *stream = nullptr;
public:
    static constexpr bool filterRoom = false;
    explicit Detector(const std::string &dir, float score = 1.45f, float threshold = .07f) {
        auto enc = dir + "/encoder.onnx", dec = dir + "/decoder.onnx";
        auto join = dir + "/joiner.onnx", tokens = dir + "/tokens.txt";
        SherpaOnnxKeywordSpotterConfig c{};
        c.feat_config.sample_rate = 16000;
        c.feat_config.feature_dim = 80;
        c.model_config.transducer.encoder = enc.c_str();
        c.model_config.transducer.decoder = dec.c_str();
        c.model_config.transducer.joiner = join.c_str();
        c.model_config.tokens = tokens.c_str();
        c.model_config.num_threads = 1;
        c.model_config.provider = "cpu";
        c.keywords_buf = phrases;
        c.keywords_buf_size = sizeof(phrases)-1;
        c.max_active_paths = 4;
        c.num_trailing_blanks = 2;
        c.keywords_score = score;
        c.keywords_threshold = threshold;
        model = SherpaOnnxCreateKeywordSpotter(&c);
        if (!model) throw std::runtime_error("Could not load the wake word model");
        stream = SherpaOnnxCreateKeywordStream(model);
        if (!stream) {
            SherpaOnnxDestroyKeywordSpotter(model);
            throw std::runtime_error("Could not initialize the audio stream");
        }
    }
    Detector(const Detector &) = delete;
    Detector &operator=(const Detector &) = delete;
    ~Detector() {
        if (stream) SherpaOnnxDestroyOnlineStream(stream);
        SherpaOnnxDestroyKeywordSpotter(model);
    }
    void clear() {
        if (stream) SherpaOnnxDestroyOnlineStream(stream);
        stream = nullptr;
    }
    void reset() {
        auto fresh = SherpaOnnxCreateKeywordStream(model);
        if (!fresh) throw std::runtime_error("Could not create fresh stream");
        if (stream) SherpaOnnxDestroyOnlineStream(stream);
        stream = fresh;
    }
    bool feed(const float *samples, int count, int rate = 16000) {
        SherpaOnnxOnlineStreamAcceptWaveform(stream, rate, samples, count);
        bool hit = false;
        while (SherpaOnnxIsKeywordStreamReady(model, stream)) {
            SherpaOnnxDecodeKeywordStream(model, stream);
            auto result = SherpaOnnxGetKeywordResult(model, stream);
            if (!result) continue;
            if (result->keyword && *result->keyword) {
                if (std::strcmp(result->keyword, "skydive") == 0) hit = true;
                SherpaOnnxResetKeywordStream(model, stream);
            }
            SherpaOnnxDestroyKeywordResult(result);
        }
        return hit;
    }
};
