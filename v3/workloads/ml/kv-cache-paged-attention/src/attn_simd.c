#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "xxhash.h"

uint64_t pa_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

void pa_copy_block(float *dst, const float *src, int32_t num_floats) {
    memcpy(dst, src, (size_t)num_floats * sizeof(float));
}

static inline float hsum_f32x4(v128_t v) {
    float a0 = wasm_f32x4_extract_lane(v, 0);
    float a1 = wasm_f32x4_extract_lane(v, 1);
    float a2 = wasm_f32x4_extract_lane(v, 2);
    float a3 = wasm_f32x4_extract_lane(v, 3);
    return (a0 + a1) + (a2 + a3);
}

static void paged_attn_block_tail(
    const float *q_head,
    const float *k_pool,
    const float *v_pool,
    const int32_t *block_table,
    int32_t logical_blk,
    int32_t num_blocks,
    int32_t total_tokens,
    int32_t block_size,
    int32_t num_kv_heads,
    int32_t kv_head,
    int32_t head_dim,
    float inv_sqrt_d,
    float m_run,
    float l_run,
    float *acc_vec,
    float *out_vec
) {
    if (logical_blk >= num_blocks) {
        float inv_l = (l_run > 1e-12f) ? (1.0f / l_run) : 0.0f;
        v128_t v_inv_l = wasm_f32x4_splat(inv_l);
        for (int32_t d = 0; d + 4 <= head_dim; d += 4) {
            v128_t va = wasm_v128_load(&acc_vec[d]);
            wasm_v128_store(&out_vec[d], wasm_f32x4_mul(va, v_inv_l));
        }
        return;
    }

    int32_t phys_blk = block_table[logical_blk];
    int32_t remaining = total_tokens - logical_blk * block_size;
    int32_t valid_toks = (remaining < block_size) ? remaining : block_size;

    const size_t blk_stride = (size_t)num_kv_heads * (size_t)block_size * (size_t)head_dim;
    const size_t head_stride = (size_t)block_size * (size_t)head_dim;
    const float *k_blk = &k_pool[(size_t)phys_blk * blk_stride + (size_t)kv_head * head_stride];
    const float *v_blk = &v_pool[(size_t)phys_blk * blk_stride + (size_t)kv_head * head_stride];

    for (int32_t t = 0; t < valid_toks; t++) {
        const float *kt = &k_blk[(size_t)t * (size_t)head_dim];
        const float *vt = &v_blk[(size_t)t * (size_t)head_dim];

        v128_t dot_v = wasm_f32x4_splat(0.0f);
        for (int32_t d = 0; d + 4 <= head_dim; d += 4) {
            dot_v = wasm_f32x4_relaxed_madd(wasm_v128_load(&q_head[d]),
                                            wasm_v128_load(&kt[d]), dot_v);
        }
        float score = hsum_f32x4(dot_v) * inv_sqrt_d;

        // Online Flash/PagedAttention softmax state update
        float m_new = (score > m_run) ? score : m_run;
        float alpha = (l_run > 0.0f) ? expf(m_run - m_new) : 0.0f;
        float p = expf(score - m_new);
        float l_new = alpha * l_run + p;

        v128_t v_alpha = wasm_f32x4_splat(alpha);
        v128_t v_p = wasm_f32x4_splat(p);
        for (int32_t d = 0; d + 4 <= head_dim; d += 4) {
            v128_t scaled = wasm_f32x4_mul(wasm_v128_load(&acc_vec[d]), v_alpha);
            v128_t updated = wasm_f32x4_relaxed_madd(v_p, wasm_v128_load(&vt[d]), scaled);
            wasm_v128_store(&acc_vec[d], updated);
        }
        m_run = m_new;
        l_run = l_new;
    }

    __attribute__((musttail))
    return paged_attn_block_tail(
        q_head, k_pool, v_pool, block_table,
        logical_blk + 1, num_blocks, total_tokens,
        block_size, num_kv_heads, kv_head, head_dim,
        inv_sqrt_d, m_run, l_run, acc_vec, out_vec
    );
}

void pa_paged_attention_head(
    const float *q_head,
    const float *k_pool,
    const float *v_pool,
    const int32_t *block_table,
    int32_t num_blocks,
    int32_t total_tokens,
    int32_t block_size,
    int32_t num_kv_heads,
    int32_t kv_head,
    int32_t head_dim,
    float *acc_scratch,
    float *out_vec
) {
    memset(acc_scratch, 0, (size_t)head_dim * sizeof(float));
    float inv_sqrt_d = 1.0f / sqrtf((float)head_dim);
    paged_attn_block_tail(
        q_head, k_pool, v_pool, block_table,
        0, num_blocks, total_tokens,
        block_size, num_kv_heads, kv_head, head_dim,
        inv_sqrt_d, -1e30f, 0.0f, acc_scratch, out_vec
    );
}
