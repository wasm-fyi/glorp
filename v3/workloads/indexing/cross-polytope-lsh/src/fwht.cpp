#include "lsh.hpp"

#include <math.h>
#include <wasm_simd128.h>

namespace glorp_lsh {

static inline void fwht_in_place(float *buf, int dim) {
    // Stride 1 butterfly
    for (int i = 0; i < dim; i += 2) {
        float a = buf[i];
        float b = buf[i + 1];
        buf[i] = a + b;
        buf[i + 1] = a - b;
    }
    // Stride 2 butterfly
    for (int i = 0; i < dim; i += 4) {
        float a0 = buf[i], a1 = buf[i + 1];
        float b0 = buf[i + 2], b1 = buf[i + 3];
        buf[i] = a0 + b0;
        buf[i + 1] = a1 + b1;
        buf[i + 2] = a0 - b0;
        buf[i + 3] = a1 - b1;
    }
    // Strides >= 4 via SIMD128 vector add/sub
    for (int len = 4; len < dim; len <<= 1) {
        int step = len << 1;
        for (int i = 0; i < dim; i += step) {
            for (int j = 0; j < len; j += 4) {
                v128_t va = wasm_v128_load(buf + i + j);
                v128_t vb = wasm_v128_load(buf + i + len + j);
                wasm_v128_store(buf + i + j, wasm_f32x4_add(va, vb));
                wasm_v128_store(buf + i + len + j, wasm_f32x4_sub(va, vb));
            }
        }
    }
}

void fwht_3round_rotate(const float *in_vec,
                        float *out_vec,
                        const uint32_t *sign_masks,
                        int dim) {
    const float norm_scale = 1.0f / sqrtf((float)dim);
    const v128_t v_scale = wasm_f32x4_splat(norm_scale);

    for (int i = 0; i < dim; i += 4) {
        wasm_v128_store(out_vec + i, wasm_v128_load(in_vec + i));
    }

    for (int r = 0; r < FWHT_ROUNDS; r++) {
        const uint32_t *rmasks = sign_masks + r * dim;
        for (int i = 0; i < dim; i += 4) {
            v128_t vx = wasm_v128_load(out_vec + i);
            v128_t vm = wasm_v128_load(rmasks + i);
            wasm_v128_store(out_vec + i, wasm_v128_xor(vx, vm));
        }
        fwht_in_place(out_vec, dim);
        for (int i = 0; i < dim; i += 4) {
            v128_t vx = wasm_v128_load(out_vec + i);
            wasm_v128_store(out_vec + i, wasm_f32x4_mul(vx, v_scale));
        }
    }
}

void extract_cp_probes(const float *rotated,
                       int dim,
                       AxisCandidate *out_cands,
                       int num_cands) {
    float max_abs = -1.0f;
    for (int i = 0; i < dim; i++) {
        float v = rotated[i];
        float av = v < 0.0f ? -v : v;
        if (av > max_abs) max_abs = av;
    }

    // Track top num_cands axes with largest |rotated[i]| (i.e. smallest max_abs - |rotated[i]|)
    for (int k = 0; k < num_cands; k++) {
        out_cands[k].code = 0;
        out_cands[k].score = 1e30f;
    }

    for (int i = 0; i < dim; i++) {
        float v = rotated[i];
        float av = v < 0.0f ? -v : v;
        float gap = max_abs - av;
        uint16_t code = (uint16_t)(2 * i + (v < 0.0f ? 1 : 0));

        if (gap < out_cands[num_cands - 1].score) {
            int pos = num_cands - 1;
            while (pos > 0 && out_cands[pos - 1].score > gap) {
                out_cands[pos] = out_cands[pos - 1];
                pos--;
            }
            out_cands[pos].code = code;
            out_cands[pos].score = gap;
        }
    }
}

float dot_product_relaxed_simd(const float *a, const float *b, int dim) {
    v128_t acc0 = wasm_f32x4_splat(0.0f);
    v128_t acc1 = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < dim; i += 8) {
        v128_t va0 = wasm_v128_load(a + i);
        v128_t vb0 = wasm_v128_load(b + i);
        v128_t va1 = wasm_v128_load(a + i + 4);
        v128_t vb1 = wasm_v128_load(b + i + 4);
        acc0 = wasm_f32x4_relaxed_madd(va0, vb0, acc0);
        acc1 = wasm_f32x4_relaxed_madd(va1, vb1, acc1);
    }
    v128_t sum = wasm_f32x4_add(acc0, acc1);
    v128_t sh1 = wasm_i32x4_shuffle(sum, sum, 1, 0, 3, 2);
    v128_t s1 = wasm_f32x4_add(sum, sh1);
    v128_t sh2 = wasm_i32x4_shuffle(s1, s1, 2, 3, 0, 1);
    v128_t s2 = wasm_f32x4_add(s1, sh2);
    return wasm_f32x4_extract_lane(s2, 0);
}

} // namespace glorp_lsh
