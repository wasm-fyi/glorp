#include "scanner.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <wasm_simd128.h>

namespace simd_scan {

void populate_chunk(ColumnChunk& chunk, uint64_t seed) {
    uint64_t rng = seed ^ 0x9e3779b97f4a7c15ULL;
    for (uint32_t w = 0; w < VALIDITY_WORDS; ++w) {
        // ~93.75% non-null density via deterministic mask
        uint64_t r = glorp_splitmix64(&rng);
        chunk.valid_bits[w] = static_cast<uint32_t>(r | (r >> 32) | 0x0F0F0F0Fu);
    }
    for (uint32_t i = 0; i < CHUNK_ROWS; ++i) {
        uint64_t r0 = glorp_splitmix64(&rng);
        uint64_t r1 = glorp_splitmix64(&rng);
        chunk.key[i] = static_cast<int32_t>(r0 & 0x0FFF) - 500;
        chunk.val[i] = static_cast<int32_t>((r0 >> 16) & 0x1FFF) - 1000;
        chunk.tag[i] = static_cast<int32_t>((r1 & 0x1F));
        uint32_t m_raw = static_cast<uint32_t>((r1 >> 12) & 0xFFFF);
        chunk.metric[i] = static_cast<float>(m_raw) * 0.01f - 50.0f;
    }
}

void filter_chunk_simd(const ColumnChunk& chunk, const RangePredicate& pred, SelectionVector& out_sel) {
    const v128_t v_key_lo = wasm_i32x4_splat(pred.key_lo);
    const v128_t v_key_hi = wasm_i32x4_splat(pred.key_hi);
    const v128_t v_val_lo = wasm_i32x4_splat(pred.val_lo);
    const v128_t v_val_hi = wasm_i32x4_splat(pred.val_hi);
    const v128_t v_tag_a  = wasm_i32x4_splat(pred.tag_target_a);
    const v128_t v_tag_b  = wasm_i32x4_splat(pred.tag_target_b);

    uint16_t count = 0;
    uint16_t* dst = out_sel.indices;

    for (uint32_t w = 0; w < VALIDITY_WORDS; ++w) {
        uint32_t valid_word = chunk.valid_bits[w];
        const uint32_t base_row = w * 32u;

        // 8 groups of 4 rows per 32-bit validity word
        for (uint32_t g = 0; g < 8; ++g) {
            const uint32_t row = base_row + g * 4u;
            const v128_t vk = wasm_v128_load(&chunk.key[row]);
            const v128_t vv = wasm_v128_load(&chunk.val[row]);
            const v128_t vt = wasm_v128_load(&chunk.tag[row]);

            const v128_t m_key = wasm_v128_and(wasm_i32x4_ge(vk, v_key_lo), wasm_i32x4_le(vk, v_key_hi));
            const v128_t m_val = wasm_v128_and(wasm_i32x4_ge(vv, v_val_lo), wasm_i32x4_le(vv, v_val_hi));
            const v128_t m_tag = wasm_v128_or(wasm_i32x4_eq(vt, v_tag_a), wasm_i32x4_eq(vt, v_tag_b));

            const v128_t combined = wasm_v128_and(wasm_v128_and(m_key, m_val), m_tag);
            uint32_t bitmask = static_cast<uint32_t>(wasm_i32x4_bitmask(combined));
            uint32_t vbits = (valid_word >> (g * 4u)) & 0xFu;
            bitmask &= vbits;

            while (bitmask != 0) {
                uint32_t lane = static_cast<uint32_t>(__builtin_ctz(bitmask));
                dst[count++] = static_cast<uint16_t>(row + lane);
                bitmask &= (bitmask - 1u);
            }
        }
    }

    out_sel.count = count;
}

void refine_and_project(
    const ColumnChunk& chunk,
    const RangePredicate& pred,
    SelectionVector& sel,
    ScanSummary& summary
) {
    const uint16_t n = sel.count;
    uint16_t out_n = 0;
    int64_t s_val = 0;
    int64_t s_key = 0;

    // Process 4 selected rows at a time via SIMD gather + float compare
    const v128_t v_min_metric = wasm_f32x4_splat(pred.metric_min);
    uint16_t i = 0;
    for (; i + 4 <= n; i += 4) {
        const uint16_t i0 = sel.indices[i];
        const uint16_t i1 = sel.indices[i + 1];
        const uint16_t i2 = sel.indices[i + 2];
        const uint16_t i3 = sel.indices[i + 3];

        const v128_t vm = wasm_f32x4_make(
            chunk.metric[i0], chunk.metric[i1], chunk.metric[i2], chunk.metric[i3]
        );
        uint32_t mask = static_cast<uint32_t>(wasm_i32x4_bitmask(wasm_f32x4_ge(vm, v_min_metric)));
        const uint16_t idx_arr[4] = { i0, i1, i2, i3 };
        while (mask != 0) {
            uint32_t lane = static_cast<uint32_t>(__builtin_ctz(mask));
            uint16_t r = idx_arr[lane];
            sel.indices[out_n++] = r;
            s_val += chunk.val[r];
            s_key += chunk.key[r];
            mask &= (mask - 1u);
        }
    }
    for (; i < n; ++i) {
        const uint16_t r = sel.indices[i];
        if (chunk.metric[r] >= pred.metric_min) {
            sel.indices[out_n++] = r;
            s_val += chunk.val[r];
            s_key += chunk.key[r];
        }
    }
    sel.count = out_n;
    summary.matched_rows += out_n;
    summary.sum_val += s_val;
    summary.sum_key += s_key;
    if (out_n > 0) {
        summary.digest = XXH64(sel.indices, static_cast<size_t>(out_n) * sizeof(uint16_t), summary.digest);
    }
}

void filter_chunk_scalar(const ColumnChunk& chunk, const RangePredicate& pred, SelectionVector& out_sel) {
    uint16_t count = 0;
    for (uint32_t i = 0; i < CHUNK_ROWS; ++i) {
        const uint32_t w = i >> 5;
        const uint32_t b = i & 31u;
        if (((chunk.valid_bits[w] >> b) & 1u) == 0) continue;
        const int32_t k = chunk.key[i];
        const int32_t v = chunk.val[i];
        const int32_t t = chunk.tag[i];
        if (k >= pred.key_lo && k <= pred.key_hi &&
            v >= pred.val_lo && v <= pred.val_hi &&
            (t == pred.tag_target_a || t == pred.tag_target_b)) {
            out_sel.indices[count++] = static_cast<uint16_t>(i);
        }
    }
    out_sel.count = count;
}

} // namespace simd_scan
