#include "glorp_shim.h"
#include "wavenet.hpp"
#include <math.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static inline void synth_audio_frame(uint32_t t, float out_x[wavenet::IN_CH]) {
    float tf = static_cast<float>(t);
    out_x[0] = sinf(0.11f * tf) * 0.75f + 0.25f * cosf(0.37f * tf);
    out_x[1] = cosf(0.07f * tf + 0.4f) * 0.65f + 0.30f * sinf(0.53f * tf);
}

static bool verify_causality(wavenet::WaveNetModel &model) {
    constexpr uint32_t T_TEST = 40;
    constexpr uint32_t T_CUT = 24;
    float seq_a_out[T_TEST][wavenet::OUT_CH];

    model.reset_state();
    for (uint32_t t = 0; t < T_TEST; t++) {
        float x[wavenet::IN_CH];
        synth_audio_frame(t, x);
        model.forward_step(x, seq_a_out[t], nullptr);
    }

    model.reset_state();
    for (uint32_t t = 0; t < T_TEST; t++) {
        float x[wavenet::IN_CH];
        synth_audio_frame(t, x);
        if (t > T_CUT) {
            x[0] += 9.5f;
            x[1] -= 7.25f;
        }
        float out_b[wavenet::OUT_CH];
        model.forward_step(x, out_b, nullptr);
        if (t <= T_CUT) {
            for (uint32_t c = 0; c < wavenet::OUT_CH; c++) {
                if (out_b[c] != seq_a_out[t][c]) {
                    return false;
                }
            }
        }
    }
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    wavenet::WaveNetModel model;
    model.init(0x574156454E455431ULL);

    if (!verify_causality(model)) {
        return 0xDEAD0001ULL;
    }

    model.reset_state();
    constexpr uint32_t SEQ_LEN = 256;
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t t = 0; t < SEQ_LEN; t++) {
        float x[wavenet::IN_CH];
        float logits[wavenet::OUT_CH];
        float skip_l1 = 0.0f;
        synth_audio_frame(t, x);
        model.forward_step(x, logits, &skip_l1);

        uint32_t skip_bits = 0;
        memcpy(&skip_bits, &skip_l1, sizeof(skip_bits));
        h = glorp_fnv1a64_u64(h, skip_bits);
        for (uint32_t c = 0; c < wavenet::OUT_CH; c++) {
            uint32_t bits = 0;
            memcpy(&bits, &logits[c], sizeof(bits));
            h = glorp_fnv1a64_u64(h, bits);
        }
    }

    return h;
}
