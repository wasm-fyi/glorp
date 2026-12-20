#pragma once

#include <stdint.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

struct AliasTablePool {
    float *prob = nullptr;
    uint32_t *alias = nullptr;
    uint32_t capacity = 0;
    uint32_t used = 0;

    void init(uint32_t total_entries) {
        capacity = total_entries;
        used = 0;
        prob = static_cast<float *>(glorp_malloc(total_entries * sizeof(float)));
        alias = static_cast<uint32_t *>(glorp_malloc(total_entries * sizeof(uint32_t)));
    }
};

struct AliasSlice {
    uint32_t offset = 0;
    uint32_t len = 0;
};

inline AliasSlice build_vose_alias(
    AliasTablePool &pool,
    const float *weights,
    uint32_t n,
    float *norm_buf,
    uint32_t *small_stk,
    uint32_t *large_stk
) {
    if (n == 0) return {0, 0};
    uint32_t off = pool.used;
    pool.used += n;

    float sum = 0.0f;
    uint32_t i = 0;
    v128_t v_sum = wasm_f32x4_splat(0.0f);
    for (; i + 4 <= n; i += 4) {
        v128_t vw = wasm_v128_load(&weights[i]);
        v_sum = wasm_f32x4_add(v_sum, vw);
    }
    float tmp4[4];
    wasm_v128_store(tmp4, v_sum);
    sum = tmp4[0] + tmp4[1] + tmp4[2] + tmp4[3];
    for (; i < n; i++) sum += weights[i];

    float scale = (sum > 0.0f) ? (float(n) / sum) : 0.0f;
    v128_t v_scale = wasm_f32x4_splat(scale);
    i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vw = wasm_v128_load(&weights[i]);
        wasm_v128_store(&norm_buf[i], wasm_f32x4_mul(vw, v_scale));
    }
    for (; i < n; i++) {
        norm_buf[i] = weights[i] * scale;
    }

    uint32_t s_top = 0, l_top = 0;
    for (uint32_t k = 0; k < n; k++) {
        if (norm_buf[k] < 1.0f) small_stk[s_top++] = k;
        else large_stk[l_top++] = k;
    }

    float *p_out = pool.prob + off;
    uint32_t *a_out = pool.alias + off;

    while (s_top > 0 && l_top > 0) {
        uint32_t s = small_stk[--s_top];
        uint32_t l = large_stk[--l_top];
        p_out[s] = norm_buf[s];
        a_out[s] = l;
        norm_buf[l] = (norm_buf[l] + norm_buf[s]) - 1.0f;
        if (norm_buf[l] < 1.0f) small_stk[s_top++] = l;
        else large_stk[l_top++] = l;
    }
    while (l_top > 0) {
        uint32_t l = large_stk[--l_top];
        p_out[l] = 1.0f;
        a_out[l] = l;
    }
    while (s_top > 0) {
        uint32_t s = small_stk[--s_top];
        p_out[s] = 1.0f;
        a_out[s] = s;
    }

    return {off, n};
}

inline uint32_t sample_alias(const AliasTablePool &pool, const AliasSlice &sl, uint64_t &rng) {
    if (sl.len == 0) return 0;
    uint64_t r1 = glorp_splitmix64(&rng);
    uint64_t r2 = glorp_splitmix64(&rng);
    uint32_t col = uint32_t(r1 % sl.len);
    float u = float(r2 >> 40) * (1.0f / 16777216.0f);
    uint32_t idx = sl.offset + col;
    return (u < pool.prob[idx]) ? col : pool.alias[idx];
}
