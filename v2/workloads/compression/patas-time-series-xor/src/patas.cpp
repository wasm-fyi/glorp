#include "patas.hpp"
#include <wasm_simd128.h>

namespace glorp::patas {

static inline uint64_t load_u64_unaligned(const uint8_t* p) {
    uint64_t v = 0;
    __builtin_memcpy(&v, p, sizeof(v));
    return v;
}

static inline void store_u64_unaligned(uint8_t* p, uint64_t v) {
    __builtin_memcpy(p, &v, sizeof(v));
}

void encode_patas_column(const double* values, uint32_t count, PatasBlock& out) {
    out.count = count;
    if (count == 0) {
        out.first_value = 0;
        out.payload_bytes = 0;
        return;
    }

    uint64_t first_bits = 0;
    __builtin_memcpy(&first_bits, &values[0], sizeof(uint64_t));
    out.first_value = first_bits;

    uint32_t payload_pos = 0;
    const uint32_t lookback_offsets[4] = {1u, 2u, 4u, 8u};

    for (uint32_t i = 1; i < count; ++i) {
        uint64_t cur_bits = 0;
        __builtin_memcpy(&cur_bits, &values[i], sizeof(uint64_t));

        // Search small lookback set for minimal significant XOR byte width
        uint32_t best_diff = 1u;
        uint64_t best_xor = 0;
        uint32_t best_bytes = 9u;
        uint32_t best_tz = 0u;

        for (uint32_t c = 0; c < 4u; ++c) {
            uint32_t d = lookback_offsets[c];
            if (d > i) break;
            uint64_t ref_bits = 0;
            __builtin_memcpy(&ref_bits, &values[i - d], sizeof(uint64_t));
            uint64_t x = cur_bits ^ ref_bits;
            if (x == 0) {
                best_diff = d;
                best_xor = 0;
                best_bytes = 0;
                best_tz = 0;
                break;
            }
            uint32_t tz = static_cast<uint32_t>(__builtin_ctzll(x));
            uint32_t lz = static_cast<uint32_t>(__builtin_clzll(x));
            uint32_t sig_bits = 64u - lz - tz;
            uint32_t nbytes = (sig_bits + 7u) >> 3;
            if (nbytes < best_bytes) {
                best_diff = d;
                best_xor = x;
                best_bytes = nbytes;
                best_tz = tz;
            }
        }

        if (best_bytes == 0) {
            if (best_diff == 1u) {
                // Fast zero-byte duplicate descriptor
                out.meta[i - 1] = 0u;
            } else {
                // Duplicate of earlier lookback slot: store 1 zero byte at tz=0
                out.meta[i - 1] = PackedMeta::pack(best_diff, 1u, 0u);
                out.payload[payload_pos++] = 0u;
            }
        } else {
            out.meta[i - 1] = PackedMeta::pack(best_diff, best_bytes, best_tz);
            uint64_t aligned = best_xor >> best_tz;
            store_u64_unaligned(&out.payload[payload_pos], aligned);
            payload_pos += best_bytes;
        }
    }

    // Pad 8 zero bytes at end so branchless 64-bit loads never read past allocation
    for (uint32_t k = 0; k < 8u; ++k) {
        out.payload[payload_pos + k] = 0u;
    }
    out.payload_bytes = payload_pos;
}

void decode_patas_column_simd(const PatasBlock& blk, double* out_values) {
    if (blk.count == 0) return;

    uint64_t* out_u64 = reinterpret_cast<uint64_t*>(out_values);
    out_u64[0] = blk.first_value;

    // Precomputed bit masks for byte counts 1..8
    static constexpr uint64_t kByteMasks[9] = {
        0x0000000000000000ULL,
        0x00000000000000FFULL,
        0x000000000000FFFFULL,
        0x0000000000FFFFFFULL,
        0x00000000FFFFFFFFULL,
        0x000000FFFFFFFFFFULL,
        0x0000FFFFFFFFFFFFULL,
        0x00FFFFFFFFFFFFFFULL,
        0xFFFFFFFFFFFFFFFFULL
    };

    uint32_t ppos = 0;
    uint32_t i = 1;

    // Dual-element SIMD128 reconstruction loop when consecutive elements do not depend on each other
    while (i + 1 < blk.count) {
        uint16_t raw0 = blk.meta[i - 1];
        uint16_t raw1 = blk.meta[i];

        uint32_t diff0 = (raw0 >> 9) & 0x7Fu;
        uint32_t diff1 = (raw1 >> 9) & 0x7Fu;

        uint32_t len0 = diff0 == 0 ? 0u : (((raw0 >> 6) & 0x7u) + 1u);
        uint32_t tz0 = diff0 == 0 ? 0u : (raw0 & 0x3Fu);

        uint32_t len1 = diff1 == 0 ? 0u : (((raw1 >> 6) & 0x7u) + 1u);
        uint32_t tz1 = diff1 == 0 ? 0u : (raw1 & 0x3Fu);

        uint64_t pay0 = (load_u64_unaligned(&blk.payload[ppos]) & kByteMasks[len0]) << tz0;
        uint64_t pay1 = (load_u64_unaligned(&blk.payload[ppos + len0]) & kByteMasks[len1]) << tz1;
        ppos += len0 + len1;

        uint32_t ref_idx0 = diff0 == 0 ? (i - 1u) : (i - diff0);
        uint64_t ref0 = out_u64[ref_idx0];
        uint64_t val0 = ref0 ^ pay0;
        out_u64[i] = val0;

        // If second element references >= 2 back (or 0 -> copies i), resolve via SIMD 128-bit XOR
        uint32_t ref_idx1 = diff1 == 0 ? i : (i + 1u - diff1);
        uint64_t ref1 = out_u64[ref_idx1];

        v128_t v_ref = wasm_i64x2_make(static_cast<int64_t>(ref0), static_cast<int64_t>(ref1));
        v128_t v_pay = wasm_i64x2_make(static_cast<int64_t>(pay0), static_cast<int64_t>(pay1));
        v128_t v_rec = wasm_v128_xor(v_ref, v_pay);
        out_u64[i] = static_cast<uint64_t>(wasm_i64x2_extract_lane(v_rec, 0));
        out_u64[i + 1] = static_cast<uint64_t>(wasm_i64x2_extract_lane(v_rec, 1));
        i += 2;
    }

    while (i < blk.count) {
        uint16_t raw = blk.meta[i - 1];
        uint32_t diff = (raw >> 9) & 0x7Fu;
        uint32_t len = diff == 0 ? 0u : (((raw >> 6) & 0x7u) + 1u);
        uint32_t tz = diff == 0 ? 0u : (raw & 0x3Fu);
        uint64_t pay = (load_u64_unaligned(&blk.payload[ppos]) & kByteMasks[len]) << tz;
        ppos += len;
        uint32_t ref_idx = diff == 0 ? (i - 1u) : (i - diff);
        out_u64[i] = out_u64[ref_idx] ^ pay;
        ++i;
    }
}

void decode_patas_column_scalar(const PatasBlock& blk, double* out_values) {
    if (blk.count == 0) return;
    uint64_t* out_u64 = reinterpret_cast<uint64_t*>(out_values);
    out_u64[0] = blk.first_value;
    uint32_t ppos = 0;

    for (uint32_t i = 1; i < blk.count; ++i) {
        uint16_t raw = blk.meta[i - 1];
        uint32_t diff = (raw >> 9) & 0x7Fu;
        if (diff == 0) {
            out_u64[i] = out_u64[i - 1];
        } else {
            uint32_t len = ((raw >> 6) & 0x7u) + 1u;
            uint32_t tz = raw & 0x3Fu;
            uint64_t pay = 0;
            for (uint32_t b = 0; b < len; ++b) {
                pay |= static_cast<uint64_t>(blk.payload[ppos++]) << (b * 8u);
            }
            out_u64[i] = out_u64[i - diff] ^ (pay << tz);
        }
    }
}

} // namespace glorp::patas
