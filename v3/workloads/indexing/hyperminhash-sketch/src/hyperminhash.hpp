#ifndef HYPERMINHASH_HPP
#define HYPERMINHASH_HPP

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "include/math.h"
#include "include/string.h"
#include "xxhash.h"

extern "C" uint64_t hmh_count_collisions_hint(const uint16_t *a, const uint16_t *b, uint32_t num_regs);

class HyperMinHash {
public:
    static constexpr uint32_t P = 10u;
    static constexpr uint32_t M = 1u << P;     /* 1024 registers */
    static constexpr uint32_t B = 10u;         /* 10-bit b-bit MinHash signature */
    static constexpr uint32_t R_BITS = 6u;     /* 6-bit HLL register */
    static constexpr uint16_t SIG_MASK = (1u << B) - 1u;

    alignas(16) uint16_t regs[M];

    void reset() {
        memset(regs, 0, sizeof(regs));
    }

    void add_u64(uint64_t item) {
        uint64_t h1 = XXH64(&item, sizeof(item), 0x9E3779B97F4A7C15ULL);
        uint64_t h2 = XXH64(&item, sizeof(item), 0xBF58476D1CE4E5B9ULL);

        uint32_t idx = (uint32_t)(h1 >> (64u - P));
        uint64_t w = (h1 << P) | (1ULL << (P - 1u));
        uint32_t rho = (uint32_t)__builtin_clzll(w) + 1u;
        if (rho > 63u) rho = 63u;

        uint16_t sig = (uint16_t)(h2 & SIG_MASK);
        uint16_t packed = (uint16_t)((rho << B) | sig);
        if (packed > regs[idx]) {
            regs[idx] = packed;
        }
    }

    /* Relaxed-SIMD vectorized merge: element-wise max of packed (6-bit rho | 10-bit b-hash) */
    void merge(const HyperMinHash &other) {
        for (uint32_t i = 0; i < M; i += 8) {
            v128_t va = wasm_v128_load(regs + i);
            v128_t vb = wasm_v128_load(other.regs + i);
            v128_t gt = wasm_u16x8_gt(vb, va);
            v128_t merged = wasm_i16x8_relaxed_laneselect(vb, va, gt);
            wasm_v128_store(regs + i, merged);
        }
    }

    /* LogLog-Beta cardinality estimate */
    double cardinality() const {
        double z_inv = 0.0;
        uint32_t zeros = 0;
        for (uint32_t i = 0; i < M; i++) {
            uint32_t rho = (uint32_t)(regs[i] >> B);
            if (rho == 0u) {
                zeros++;
            } else {
                z_inv += ldexp(1.0, -(int)rho);
            }
        }
        double zl = log((double)zeros + 1.0);
        double beta = -0.370393911 * (double)zeros
                    + 0.070471823 * (double)zeros * zl
                    + 0.17393686 * (double)zeros * zl * zl
                    + 0.16339839 * (double)zeros * zl * zl * zl
                    - 0.09237745 * (double)zeros * zl * zl * zl * zl
                    + 0.03738027 * (double)zeros * zl * zl * zl * zl * zl
                    - 0.005384159 * (double)zeros * zl * zl * zl * zl * zl * zl
                    + 0.00042419 * (double)zeros * zl * zl * zl * zl * zl * zl * zl;
        double alpha_m = 0.7213 / (1.0 + 1.079 / (double)M);
        return (alpha_m * (double)M * (double)(M - zeros)) / (beta + z_inv);
    }

    /* Expected collision count Ec for HyperMinHash (Yu & Weber 2017) */
    static double expected_collisions(double card_a, double card_b) {
        if (card_a <= 0.0 || card_b <= 0.0) return 0.0;
        double n = card_a < card_b ? card_a : card_b;
        double m = card_a > card_b ? card_a : card_b;
        double x = 0.0;
        double b2 = (double)(1u << B); /* 2^b */
        double cp = 0.0;

        /* Sum over non-zero HLL register states k = 1..20 */
        for (int i = 1; i <= 20; i++) {
            double denom = pow(2.0, (double)i) * (double)M;
            double p1 = pow((b2 - 1.0) / b2, n / denom);
            double p2 = pow((b2 - 1.0) / b2, m / denom);
            cp += (1.0 - p1) * (1.0 - p2);
            (void)x;
        }
        /* Bounded approximation of false b-bit collisions across M buckets */
        double ec = cp * ((double)M / 4.0) * (1.0 / b2);
        return ec;
    }

    double jaccard(const HyperMinHash &other) const {
        uint64_t packed = hmh_count_collisions_hint(regs, other.regs, M);
        uint32_t union_nz = (uint32_t)(packed >> 32);
        uint32_t matches  = (uint32_t)(packed & 0xFFFFFFFFu);
        if (union_nz == 0u) return 0.0;

        double ca = cardinality();
        double cb = other.cardinality();
        double ec = expected_collisions(ca, cb);
        double adj = (double)matches - ec;
        if (adj < 0.0) adj = 0.0;
        double j = adj / (double)union_nz;
        return j > 1.0 ? 1.0 : j;
    }

    uint64_t simd_register_digest() const {
        v128_t acc = wasm_i32x4_splat(0x517CC1B7);
        v128_t ones = wasm_i16x8_splat(1);
        v128_t zeros = wasm_i16x8_splat(0);
        for (uint32_t i = 0; i < M; i += 8) {
            v128_t v = wasm_v128_load(regs + i);
            v128_t nz = wasm_i16x8_gt(v, zeros);
            v128_t sel = wasm_i16x8_relaxed_laneselect(v, ones, nz);
            acc = wasm_v128_xor(wasm_i32x4_add(acc, sel), wasm_i32x4_shl(acc, 5));
        }
        uint64_t lo = (uint64_t)wasm_i64x2_extract_lane(acc, 0);
        uint64_t hi = (uint64_t)wasm_i64x2_extract_lane(acc, 1);
        return lo ^ (hi * 0x9E3779B97F4A7C15ULL);
    }
};

#endif /* HYPERMINHASH_HPP */
