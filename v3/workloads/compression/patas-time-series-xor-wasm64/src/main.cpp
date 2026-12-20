#include "patas.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <stddef.h>
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

static inline uint32_t fnv1a_u32(uint32_t h, uint32_t v) {
    uint32_t x = h;
    x = (x ^ (v & 0xFFu)) * 16777619u;
    x = (x ^ ((v >> 8) & 0xFFu)) * 16777619u;
    x = (x ^ ((v >> 16) & 0xFFu)) * 16777619u;
    x = (x ^ ((v >> 24) & 0xFFu)) * 16777619u;
    return x;
}

static void generate_time_series(double* cols, uint32_t n, uint32_t mode) {
    double base = mode == 0 ? 1024.25 : 4096.0;
    uint32_t rng = mode == 0 ? 0x243F6A88u : 0x85A308D3u;

    for (uint32_t i = 0; i < n; ++i) {
        rng = rng * 1664525u + 1013904223u;
        if (mode == 0) {
            // Power-of-two quantized sensor readings (high trailing zeros, frequent repeats)
            if ((i & 7u) == 0u) {
                int32_t step = static_cast<int32_t>((rng >> 24) & 15u) - 7;
                base += static_cast<double>(step) * 0.125;
            }
            cols[i] = ((i & 3u) == 2u) ? cols[i - 2] : base;
        } else {
            // Financial tick stream with alternating bid/ask (lookback=2) & quantized fractional cents
            double delta = static_cast<double>(static_cast<int32_t>((rng >> 22) & 31u) - 15) * 0.0625;
            double v = (i >= 2 && (i & 1u) == 0u) ? (cols[i - 2] + delta * 0.5) : (base + delta);
            base = v;
            cols[i] = v;
        }
    }
}

// Quantizes reconstructed double columns into scaled integers via SIMD128
// saturating float-to-int (i32x4.trunc_sat_f32x4_s) for column summary hashing.
static uint32_t simd_saturating_digest(const double* vals, uint32_t n) {
    v128_t acc = wasm_i32x4_const_splat(0);
    v128_t scale = wasm_f32x4_const_splat(16.0f);

    for (uint32_t i = 0; i + 4u <= n; i += 4u) {
        v128_t vf = wasm_f32x4_make(
            static_cast<float>(vals[i + 0]),
            static_cast<float>(vals[i + 1]),
            static_cast<float>(vals[i + 2]),
            static_cast<float>(vals[i + 3])
        );
        v128_t q = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vf, scale));
        acc = wasm_i32x4_add(acc, q);
    }

    uint32_t h = 2166136261u;
    h = fnv1a_u32(h, static_cast<uint32_t>(wasm_i32x4_extract_lane(acc, 0)));
    h = fnv1a_u32(h, static_cast<uint32_t>(wasm_i32x4_extract_lane(acc, 1)));
    h = fnv1a_u32(h, static_cast<uint32_t>(wasm_i32x4_extract_lane(acc, 2)));
    h = fnv1a_u32(h, static_cast<uint32_t>(wasm_i32x4_extract_lane(acc, 3)));
    return h;
}

extern "C" uint32_t benchmark() {
    glorp_heap_reset();

    constexpr uint32_t kCount = 8192u;
    double* src = static_cast<double*>(glorp_malloc(kCount * sizeof(double)));
    double* dec_simd = static_cast<double*>(glorp_malloc(kCount * sizeof(double)));
    double* dec_scalar = static_cast<double*>(glorp_malloc(kCount * sizeof(double)));

    glorp::patas::PatasBlock blk{};
    blk.meta = static_cast<uint16_t*>(glorp_malloc(kCount * sizeof(uint16_t)));
    blk.payload = static_cast<uint8_t*>(glorp_malloc(kCount * 8u + 32u));

    uint32_t hash = 2166136261u;

    for (uint32_t mode = 0; mode < 2u; ++mode) {
        generate_time_series(src, kCount, mode);
        glorp::patas::encode_patas_column(src, kCount, blk);
        glorp::patas::decode_patas_column_simd(blk, dec_simd);
        glorp::patas::decode_patas_column_scalar(blk, dec_scalar);

        const uint64_t* src_u64 = reinterpret_cast<const uint64_t*>(src);
        const uint64_t* simd_u64 = reinterpret_cast<const uint64_t*>(dec_simd);
        const uint64_t* scal_u64 = reinterpret_cast<const uint64_t*>(dec_scalar);

        for (uint32_t i = 0; i < kCount; ++i) {
            if (src_u64[i] != simd_u64[i] || src_u64[i] != scal_u64[i]) {
                __builtin_trap();
            }
        }

        hash = fnv1a_u32(hash, blk.payload_bytes);
        hash = fnv1a_u32(hash, simd_saturating_digest(dec_simd, kCount));
        for (uint32_t i = 0; i + 1 < kCount; ++i) {
            hash = fnv1a_u32(hash, blk.meta[i]);
        }
        for (uint32_t p = 0; p < blk.payload_bytes; ++p) {
            hash = (hash ^ blk.payload[p]) * 16777619u;
        }
    }

    return hash;
}
