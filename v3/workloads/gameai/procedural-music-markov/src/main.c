#include "music.h"
#include "glorp_shim.h"
#include "math.h"
#include "xxhash.h"
#include <wasm_simd128.h>

static inline float midi_to_hz(int32_t note) {
    return 440.0f * (float)pow(2.0, ((double)note - 69.0) / 12.0);
}

uint64_t synthesize_and_hash_phrase(const Voicing4 *chords, const int32_t *lead_notes,
                                    const uint32_t *perc_masks, int32_t num_bars) {
    /* Render 16 sub-steps per bar across 4 voices + lead + Euclidean percussion */
    const int32_t steps_per_bar = 16;
    const int32_t total_steps = num_bars * steps_per_bar;
    float *mix_buf = (float *)glorp_malloc((size_t)total_steps * sizeof(float));
    int32_t *q_buf = (int32_t *)glorp_malloc((size_t)total_steps * sizeof(int32_t));

    float phases[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float lead_phase = 0.0f;
    const float sr = 400.0f; /* control/envelope synthesis rate */
    const v128_t voice_gains = wasm_f32x4_make(0.32f, 0.22f, 0.20f, 0.26f);

    for (int32_t bar = 0; bar < num_bars; bar++) {
        float freqs[4];
        for (int v = 0; v < 4; v++) {
            freqs[v] = midi_to_hz(chords[bar].voices[v]);
        }
        uint32_t kick_m = perc_masks[bar * 4 + 0];
        uint32_t snare_m = perc_masks[bar * 4 + 1];
        uint32_t hat_m = perc_masks[bar * 4 + 2];
        uint32_t rim_m = perc_masks[bar * 4 + 3];

        for (int32_t s = 0; s < steps_per_bar; s++) {
            int32_t gidx = bar * steps_per_bar + s;
            int32_t beat = s >> 2;
            float lfreq = midi_to_hz(lead_notes[bar * 4 + beat]);

            float osc[4];
            for (int v = 0; v < 4; v++) {
                phases[v] += freqs[v] / sr;
                if (phases[v] >= 1.0f) phases[v] -= (float)(int32_t)phases[v];
                /* Triangle-like warm harmonic oscillator */
                float p = phases[v];
                osc[v] = (p < 0.5f) ? (4.0f * p - 1.0f) : (3.0f - 4.0f * p);
            }
            v128_t v_osc = wasm_v128_load((const void *)osc);
            v128_t v_weighted = wasm_f32x4_relaxed_madd(v_osc, voice_gains, wasm_f32x4_splat(0.0f));
            float chord_sum = wasm_f32x4_extract_lane(v_weighted, 0)
                            + wasm_f32x4_extract_lane(v_weighted, 1)
                            + wasm_f32x4_extract_lane(v_weighted, 2)
                            + wasm_f32x4_extract_lane(v_weighted, 3);

            lead_phase += lfreq / sr;
            if (lead_phase >= 1.0f) lead_phase -= (float)(int32_t)lead_phase;
            float lead_val = (lead_phase < 0.35f ? 0.55f : -0.45f) * (1.0f - 0.15f * (float)(s & 3));

            float perc = 0.0f;
            if ((kick_m >> s) & 1u) perc += 0.45f;
            if ((snare_m >> s) & 1u) perc -= 0.30f;
            if ((hat_m >> s) & 1u) perc += 0.18f;
            if ((rim_m >> s) & 1u) perc -= 0.12f;

            float sample = chord_sum + lead_val * 0.4f + perc;
            mix_buf[gidx] = sample;
            q_buf[gidx] = (int32_t)(sample * 16384.0f);
        }
    }

    uint64_t h = XXH64(q_buf, (size_t)total_steps * sizeof(int32_t), 0x4D5553494333ULL);
    h = XXH64(chords, (size_t)num_bars * sizeof(Voicing4), h);
    h = XXH64(perc_masks, (size_t)num_bars * 4 * sizeof(uint32_t), h);

    glorp_free(q_buf);
    glorp_free(mix_buf);
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x424A4F524B4C554EULL;
    const int32_t num_bars = 16;

    Voicing4 *chords = (Voicing4 *)glorp_malloc((size_t)num_bars * sizeof(Voicing4));
    int32_t *lead_notes = (int32_t *)glorp_malloc((size_t)num_bars * 4 * sizeof(int32_t));
    uint32_t *perc_masks = (uint32_t *)glorp_malloc((size_t)num_bars * 4 * sizeof(uint32_t));

    uint64_t acc = 0x9E3779B97F4A7C15ULL;
    for (int m = 0; m < 4; m++) {
        GameMood mood = (GameMood)m;
        for (int32_t b = 0; b < num_bars; b++) {
            generate_percussion_bar(mood, b, &perc_masks[b * 4]);
        }
        generate_harmonic_phrase(mood, num_bars, &rng, chords, lead_notes);
        uint64_t ph = synthesize_and_hash_phrase(chords, lead_notes, perc_masks, num_bars);
        acc = XXH64(&ph, sizeof(ph), acc);
    }

    glorp_free(perc_masks);
    glorp_free(lead_notes);
    glorp_free(chords);
    return acc;
}
