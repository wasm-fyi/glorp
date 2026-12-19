#include "bitvec64.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static inline uint32_t popcnt64(uint64_t x) {
    return (uint32_t)__builtin_popcountll(x);
}

// Relaxed-SIMD 128-bit popcount across two 64-bit words using nibble LUT swizzle
static inline uint32_t popcnt128_relaxed(const uint64_t *pair) {
    const v128_t lut = wasm_i8x16_make(0, 1, 1, 2, 1, 2, 2, 3,
                                       1, 2, 2, 3, 2, 3, 3, 4);
    const v128_t low_mask = wasm_i8x16_splat(0x0F);
    v128_t v = wasm_v128_load(pair);
    v128_t lo = wasm_v128_and(v, low_mask);
    v128_t hi = wasm_v128_and(wasm_u16x8_shr(v, 4), low_mask);
    v128_t c_lo = wasm_i8x16_relaxed_swizzle(lut, lo);
    v128_t c_hi = wasm_i8x16_relaxed_swizzle(lut, hi);
    v128_t sum_bytes = wasm_i8x16_add(c_lo, c_hi);

    // Horizontal sum of 16 bytes via pairwise widening
    v128_t s16 = wasm_i16x8_add(wasm_u16x8_extend_low_u8x16(sum_bytes),
                                wasm_u16x8_extend_high_u8x16(sum_bytes));
    v128_t s32 = wasm_i32x4_add(wasm_u32x4_extend_low_u16x8(s16),
                                wasm_u32x4_extend_high_u16x8(s16));
    uint32_t total = (uint32_t)wasm_i32x4_extract_lane(s32, 0) +
                     (uint32_t)wasm_i32x4_extract_lane(s32, 1) +
                     (uint32_t)wasm_i32x4_extract_lane(s32, 2) +
                     (uint32_t)wasm_i32x4_extract_lane(s32, 3);
    return total;
}

void BitVector64::init(size_t n) {
    n_bits = n;
    n_words = (n + 63u) >> 6;
    if (n_words == 0) n_words = 1;
    // Pad words to multiple of 8 for clean 512-bit superblock & SIMD128 access
    size_t padded_words = ((n_words + 7u) >> 3) << 3;
    n_super = (padded_words >> 3) + 1u;
    words = (uint64_t *)glorp_calloc(padded_words, sizeof(uint64_t));
    superblocks = (uint32_t *)glorp_calloc(n_super, sizeof(uint32_t));
    blocks = (uint16_t *)glorp_calloc(padded_words, sizeof(uint16_t));
    total_ones = 0;
}

void BitVector64::set_bit(size_t idx) {
    words[idx >> 6] |= (1ULL << (idx & 63u));
}

void BitVector64::build_rank() {
    uint32_t cum = 0;
    size_t num_sb = n_super - 1u;
    for (size_t sb = 0; sb < num_sb; sb++) {
        superblocks[sb] = cum;
        size_t base_w = sb << 3;
        uint16_t local = 0;
        for (size_t k = 0; k < 8u; k += 2u) {
            blocks[base_w + k] = local;
            local += (uint16_t)popcnt64(words[base_w + k]);
            blocks[base_w + k + 1u] = local;
            local += (uint16_t)popcnt64(words[base_w + k + 1u]);
        }
        // Cross-check / accelerate superblock popcount using relaxed-SIMD nibble swizzle
        uint32_t sb_pop = popcnt128_relaxed(&words[base_w]) +
                          popcnt128_relaxed(&words[base_w + 2u]) +
                          popcnt128_relaxed(&words[base_w + 4u]) +
                          popcnt128_relaxed(&words[base_w + 6u]);
        cum += sb_pop;
    }
    superblocks[num_sb] = cum;
    total_ones = cum;
}

bool BitVector64::access(size_t idx) const {
    return ((words[idx >> 6] >> (idx & 63u)) & 1ULL) != 0;
}

size_t BitVector64::rank1(size_t pos) const {
    if (pos >= n_bits) return total_ones;
    size_t w = pos >> 6;
    size_t sb = w >> 3;
    uint32_t base = superblocks[sb] + (uint32_t)blocks[w];
    uint64_t mask = (1ULL << (pos & 63u)) - 1ULL;
    return (size_t)(base + popcnt64(words[w] & mask));
}

static size_t select_in_word(uint64_t x, uint32_t k) {
    while (k > 0) {
        x &= (x - 1ULL);
        k--;
    }
    return (size_t)__builtin_ctzll(x);
}

size_t BitVector64::select1(size_t k) const {
    if (k >= total_ones) return n_bits;
    size_t lo = 0, hi = n_super - 1u;
    while (lo + 1u < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        if (superblocks[mid] <= k) lo = mid;
        else hi = mid;
    }
    uint32_t rem = (uint32_t)k - superblocks[lo];
    size_t base_w = lo << 3;
    size_t w = base_w;
    for (size_t j = 1; j < 8u; j++) {
        if ((uint32_t)blocks[base_w + j] <= rem) {
            w = base_w + j;
        } else {
            break;
        }
    }
    rem -= (uint32_t)blocks[w];
    return (w << 6) + select_in_word(words[w], rem);
}

size_t BitVector64::select0(size_t k) const {
    size_t total_zeros = n_bits - (size_t)total_ones;
    if (k >= total_zeros) return n_bits;
    size_t lo = 0, hi = n_super - 1u;
    while (lo + 1u < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        size_t zeros_before = (mid << 9) - (size_t)superblocks[mid];
        if (zeros_before <= k) lo = mid;
        else hi = mid;
    }
    size_t rem = k - ((lo << 9) - (size_t)superblocks[lo]);
    size_t base_w = lo << 3;
    size_t w = base_w;
    for (size_t j = 1; j < 8u; j++) {
        size_t zeros_in_w = (j << 6) - (size_t)blocks[base_w + j];
        if (zeros_in_w <= rem) {
            w = base_w + j;
        } else {
            break;
        }
    }
    size_t w_offset = w - base_w;
    rem -= ((w_offset << 6) - (size_t)blocks[w]);
    return (w << 6) + select_in_word(~words[w], (uint32_t)rem);
}
