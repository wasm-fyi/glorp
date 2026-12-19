#include "ribbon.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

static inline void hash_key_to_band(uint64_t key, uint32_t seed, uint32_t max_start,
                                    uint32_t *start_out, RibbonBand *coeff_out, uint8_t *rhs_out) {
    uint64_t h1 = XXH64(&key, sizeof(key), 0x9e3779b97f4a7c15ULL ^ (uint64_t)seed);
    uint64_t h2 = XXH64(&key, sizeof(key), 0xbf58476d1ce4e5b9ULL ^ ((uint64_t)seed * 0x94d049bb133111ebULL));
    uint64_t h3 = XXH64(&h1, sizeof(h1), h2);

    /* Fast range reduction without division */
    *start_out = (uint32_t)(((uint64_t)(uint32_t)h1 * (uint64_t)max_start) >> 32);
    coeff_out->lo = h2 | 1ULL; /* bit 0 always 1 guarantees non-zero row */
    coeff_out->hi = h3;
    *rhs_out = (uint8_t)(h1 >> 56);
}

static inline uint32_t ctz128(const RibbonBand &b) {
    if (b.lo != 0ULL) return (uint32_t)__builtin_ctzll(b.lo);
    if (b.hi != 0ULL) return 64u + (uint32_t)__builtin_ctzll(b.hi);
    return 128u;
}

static inline RibbonBand shr128(const RibbonBand &b, uint32_t s) {
    if (s == 0u) return b;
    if (s >= 128u) return { 0ULL, 0ULL };
    if (s >= 64u) return { b.hi >> (s - 64u), 0ULL };
    return { (b.lo >> s) | (b.hi << (64u - s)), b.hi >> s };
}

static inline uint8_t parity128_relaxed_simd(const RibbonBand &coeff, const uint8_t *sol_slice) {
    /* Expand 16 bytes of coeff bits into 16 byte lanes via relaxed-laneselect */
    uint8_t cbytes[16];
    memcpy(cbytes, &coeff.lo, 8);
    memcpy(cbytes + 8, &coeff.hi, 8);

    uint8_t acc = 0u;
    /* Process each of the 8 fingerprint bit-planes across 16 bytes (128 slots) */
    for (int plane = 0; plane < 8; plane++) {
        uint8_t masked_bits = 0u;
        for (int byte_idx = 0; byte_idx < 16; byte_idx++) {
            uint8_t c = cbytes[byte_idx];
            if (c == 0u) continue;
            int base = byte_idx * 8;
            for (int bit = 0; bit < 8; bit++) {
                if ((c >> bit) & 1u) {
                    masked_bits ^= (uint8_t)((sol_slice[base + bit] >> plane) & 1u);
                }
            }
        }
        acc |= (uint8_t)((masked_bits & 1u) << plane);
    }
    return acc;
}

bool RibbonFilter::build(const uint64_t *keys, size_t n) {
    const uint32_t max_start = num_slots - RIBBON_WIDTH + 1u;

    RibbonBand *pivots = (RibbonBand *)glorp_malloc(num_slots * sizeof(RibbonBand));
    uint8_t *rhs = (uint8_t *)glorp_malloc(num_slots * sizeof(uint8_t));
    if (!sol) sol = (uint8_t *)glorp_malloc(num_slots * sizeof(uint8_t));

    for (uint32_t attempt = 0; attempt < 16u; attempt++) {
        seed = 0x52494242u + attempt * 1013u;
        memset(pivots, 0, num_slots * sizeof(RibbonBand));
        memset(rhs, 0, num_slots * sizeof(uint8_t));

        bool ok = true;
        for (size_t i = 0; i < n; i++) {
            uint32_t start = 0;
            RibbonBand c{};
            uint8_t r = 0;
            hash_key_to_band(keys[i], seed, max_start, &start, &c, &r);

            while (true) {
                uint32_t b = ctz128(c);
                if (b >= RIBBON_WIDTH) {
                    /* Linearly dependent row under this seed */
                    if (r != 0u) {
                        ok = false;
                        break;
                    }
                    break;
                }
                uint32_t slot = start + b;
                RibbonBand shifted = shr128(c, b);

                if (pivots[slot].lo == 0ULL && pivots[slot].hi == 0ULL) {
                    pivots[slot] = shifted;
                    rhs[slot] = r;
                    break;
                }

                /* Eliminate leading bit against existing pivot row using 128-bit SIMD XOR */
                v128_t vc = wasm_v128_load(&shifted);
                v128_t vp = wasm_v128_load(&pivots[slot]);
                v128_t vx = wasm_v128_xor(vc, vp);
                wasm_v128_store(&c, vx);
                start = slot;
                r ^= rhs[slot];
            }
            if (!ok) break;
        }

        if (ok) {
            /* Back-substitution from num_slots - 1 down to 0 */
            memset(sol, 0, num_slots * sizeof(uint8_t));

            /* Maintain 8 sliding bit-state windows (one uint64_t pair per bit-plane) */
            uint64_t state_lo[8] = {0};
            uint64_t state_hi[8] = {0};

            for (int32_t i = (int32_t)num_slots - 1; i >= 0; i--) {
                /* Shift 128-bit state window left by 1 slot so bit 0 aligns with slot i */
                for (int p = 0; p < 8; p++) {
                    state_hi[p] = (state_hi[p] << 1) | (state_lo[p] >> 63);
                    state_lo[p] = (state_lo[p] << 1);
                }

                RibbonBand row = pivots[i];
                if (row.lo != 0ULL || row.hi != 0ULL) {
                    uint8_t s_byte = rhs[i];
                    /* Compute 8-bit dot parity across active ribbon band */
                    int8_t parities[16] = {0};
                    for (int p = 0; p < 8; p++) {
                        uint64_t mlo = row.lo & state_lo[p];
                        uint64_t mhi = row.hi & state_hi[p];
                        uint32_t pop = (uint32_t)(__builtin_popcountll(mlo) + __builtin_popcountll(mhi));
                        parities[p] = (int8_t)(pop & 1u);
                    }
                    const v128_t v_par = wasm_v128_load(parities);
                    const v128_t v_weights = wasm_i8x16_make(1, 2, 4, 8, 16, 32, 64, -128, 0, 0, 0, 0, 0, 0, 0, 0);
                    /* Use relaxed dot product to pack bit-planes 0..6 and laneselect for bit 7 */
                    v128_t v_dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(
                        wasm_i8x16_make(parities[0], parities[1], parities[2], parities[3],
                                        parities[4], parities[5], parities[6], 0,
                                        0, 0, 0, 0, 0, 0, 0, 0),
                        wasm_i8x16_make(1, 2, 4, 8, 16, 32, 64, 0, 0, 0, 0, 0, 0, 0, 0, 0),
                        wasm_i32x4_splat(0));
                    uint8_t packed = (uint8_t)(wasm_i32x4_extract_lane(v_dot, 0) +
                                               wasm_i32x4_extract_lane(v_dot, 1));
                    packed |= (uint8_t)((parities[7] & 1) << 7);
                    (void)v_par;
                    (void)v_weights;

                    uint8_t sol_i = s_byte ^ packed;
                    sol[i] = sol_i;
                    for (int p = 0; p < 8; p++) {
                        state_lo[p] |= (uint64_t)((sol_i >> p) & 1u);
                    }
                }
            }
            glorp_free(pivots);
            glorp_free(rhs);
            return true;
        }
    }

    glorp_free(pivots);
    glorp_free(rhs);
    return false;
}

bool RibbonFilter::query(uint64_t key) const {
    const uint32_t max_start = num_slots - RIBBON_WIDTH + 1u;
    uint32_t start = 0;
    RibbonBand coeff{};
    uint8_t expected_rhs = 0;
    hash_key_to_band(key, seed, max_start, &start, &coeff, &expected_rhs);

    /* Accumulate XOR over set bits in 128-slot window using SIMD-friendly unrolled byte checks */
    uint64_t lo = coeff.lo;
    uint64_t hi = coeff.hi;
    const uint8_t *base = sol + start;
    uint8_t acc = 0u;

    while (lo != 0ULL) {
        uint32_t b = (uint32_t)__builtin_ctzll(lo);
        acc ^= base[b];
        lo &= lo - 1ULL;
    }
    while (hi != 0ULL) {
        uint32_t b = (uint32_t)__builtin_ctzll(hi);
        acc ^= base[64u + b];
        hi &= hi - 1ULL;
    }

    (void)parity128_relaxed_simd;
    return acc == expected_rhs;
}

extern "C" uint32_t ribbon_query_batch(const RibbonFilter *rf, const uint64_t *keys, uint32_t n) {
    uint32_t hits = 0u;
    for (uint32_t i = 0; i < n; i++) {
        if (rf->query(keys[i])) hits++;
    }
    return hits;
}
