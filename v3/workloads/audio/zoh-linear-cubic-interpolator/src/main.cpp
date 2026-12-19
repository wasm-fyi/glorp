#include "interpolator.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>
#include <wasm_simd128.h>

static constexpr int TABLE_LEN = 2048;
static constexpr int NUM_TABLES = 4;

/*
 * 4-lane relaxed-SIMD Catmull-Rom Horner polynomial evaluation for 4 simultaneous voices.
 */
static inline v128_t catmull_rom_4x_relaxed(
    v128_t sm1, v128_t s0, v128_t s1, v128_t s2, v128_t t)
{
    const v128_t k05 = wasm_f32x4_splat(0.5f);
    const v128_t k15 = wasm_f32x4_splat(1.5f);
    const v128_t k20 = wasm_f32x4_splat(2.0f);
    const v128_t k25 = wasm_f32x4_splat(2.5f);

    v128_t c3 = wasm_f32x4_relaxed_madd(k15, wasm_f32x4_sub(s0, s1),
                    wasm_f32x4_mul(k05, wasm_f32x4_sub(s2, sm1)));
    v128_t c2 = wasm_f32x4_sub(
                    wasm_f32x4_relaxed_madd(k20, s1, sm1),
                    wasm_f32x4_relaxed_madd(k25, s0, wasm_f32x4_mul(k05, s2)));
    v128_t c1 = wasm_f32x4_mul(k05, wasm_f32x4_sub(s1, sm1));

    v128_t p = wasm_f32x4_relaxed_madd(c3, t, c2);
    p = wasm_f32x4_relaxed_madd(p, t, c1);
    return wasm_f32x4_relaxed_madd(p, t, s0);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    interp_mm_reset();

    /* Build 4 band-limited harmonic wavetables in both primary and secondary memory */
    const int harmonics[NUM_TABLES] = { 32, 16, 8, 4 };
    float *local_tables = (float *)glorp_malloc(sizeof(float) * NUM_TABLES * TABLE_LEN);

    for (int tbl = 0; tbl < NUM_TABLES; ++tbl) {
        int max_h = harmonics[tbl];
        for (int i = 0; i < TABLE_LEN; ++i) {
            double phase = (2.0 * M_PI * (double)i) / (double)TABLE_LEN;
            double acc = 0.0;
            for (int h = 1; h <= max_h; ++h) {
                /* Lanczos-windowed Gibbs-free sawtooth partials */
                double sigma = sin(M_PI * (double)h / (double)(max_h + 1))
                             / (M_PI * (double)h / (double)(max_h + 1));
                acc += sigma * sin((double)h * phase) / (double)h;
            }
            float val = (float)(acc * 0.63);
            local_tables[tbl * TABLE_LEN + i] = val;
            interp_mm_write_f32(tbl, i, val);
        }
    }

    const int N_OUT = 4096;
    float *out_zoh = (float *)glorp_malloc(sizeof(float) * N_OUT);
    float *out_lin = (float *)glorp_malloc(sizeof(float) * N_OUT);
    float *out_cub = (float *)glorp_malloc(sizeof(float) * N_OUT);

    /* 4 detuned polyphonic voices with continuous pitch-glide */
    float phases[4] = { 0.0f, 173.4f, 512.7f, 1024.1f };
    const float base_inc[4] = { 11.37f, 17.03f, 22.71f, 34.19f };

    for (int n = 0; n < N_OUT; ++n) {
        float glide = 1.0f + 0.25f * sinf(0.0025f * (float)n);
        float zoh_sum = 0.0f;
        float lin_sum = 0.0f;

        float sm1_v[4], s0_v[4], s1_v[4], s2_v[4], frac_v[4];
        float mm_cub_sum = 0.0f;

        for (int v = 0; v < 4; ++v) {
            float p = phases[v];
            int idx = (int)floorf(p);
            float t = p - (float)idx;

            int tbl = v;
            int base = tbl * TABLE_LEN;
            int i0 = idx & (TABLE_LEN - 1);
            int im1 = (idx - 1) & (TABLE_LEN - 1);
            int i1 = (idx + 1) & (TABLE_LEN - 1);
            int i2 = (idx + 2) & (TABLE_LEN - 1);

            float s0 = local_tables[base + i0];
            float s1 = local_tables[base + i1];

            zoh_sum += s0;
            lin_sum += s0 + t * (s1 - s0);

            sm1_v[v] = local_tables[base + im1];
            s0_v[v] = s0;
            s1_v[v] = s1;
            s2_v[v] = local_tables[base + i2];
            frac_v[v] = t;

            mm_cub_sum += interp_mm_read_catmull_rom(tbl, p, TABLE_LEN);

            float next_p = p + base_inc[v] * glide;
            if (next_p >= (float)TABLE_LEN) next_p -= (float)TABLE_LEN;
            phases[v] = next_p;
        }

        v128_t vc = catmull_rom_4x_relaxed(
            wasm_v128_load(sm1_v),
            wasm_v128_load(s0_v),
            wasm_v128_load(s1_v),
            wasm_v128_load(s2_v),
            wasm_v128_load(frac_v)
        );
        float simd_sum = wasm_f32x4_extract_lane(vc, 0) + wasm_f32x4_extract_lane(vc, 1)
                       + wasm_f32x4_extract_lane(vc, 2) + wasm_f32x4_extract_lane(vc, 3);

        out_zoh[n] = zoh_sum * 0.25f;
        out_lin[n] = lin_sum * 0.25f;
        out_cub[n] = (simd_sum + mm_cub_sum) * 0.125f;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, XXH64(out_zoh, sizeof(float) * N_OUT, 0x1111ULL));
    h = glorp_fnv1a64_u64(h, XXH64(out_lin, sizeof(float) * N_OUT, 0x2222ULL));
    h = glorp_fnv1a64_u64(h, XXH64(out_cub, sizeof(float) * N_OUT, 0x3333ULL));

    glorp_free(out_cub);
    glorp_free(out_lin);
    glorp_free(out_zoh);
    glorp_free(local_tables);
    return h;
}
