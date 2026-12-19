#include "goldilocks.hpp"
#include "glorp_shim.h"
#include "blake3.h"
#include <string.h>

namespace gl64 {

static void bit_reverse_permute(uint64_t *buf, size_t n) {
    size_t j = 0;
    for (size_t i = 1; i < n; i++) {
        size_t bit = n >> 1;
        while (j & bit) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            uint64_t tmp = buf[i];
            buf[i] = buf[j];
            buf[j] = tmp;
        }
    }
}

// Tail-called NTT stage driver: processes stages where half >= 4 in 4-way relaxed-simd batches,
// then transitions to final two stages (half == 2, half == 1) via tail recursion.
static void ntt_stage_tail(uint64_t *buf, size_t n, size_t half, const uint64_t *twiddles, size_t tw_stride) {
    if (half < 4) {
        if (half == 2) {
            // Process 2 butterfly pairs (4 elements) at a time using Vec4Split
            uint64_t w0 = 1ULL;
            uint64_t w1 = twiddles[tw_stride];
            uint64_t tw_arr[4] = {w0, w1, w0, w1};
            Vec4Split wv = load_split4(tw_arr);
            for (size_t i = 0; i < n; i += 4) {
                Vec4Split x = load_split4(buf + i);
                // x lanes: (u0, u1, v0, v1)
                Vec4Split u, v;
                u.lo = wasm_i32x4_shuffle(x.lo, x.lo, 0, 1, 0, 1);
                u.hi = wasm_i32x4_shuffle(x.hi, x.hi, 0, 1, 0, 1);
                v.lo = wasm_i32x4_shuffle(x.lo, x.lo, 2, 3, 2, 3);
                v.hi = wasm_i32x4_shuffle(x.hi, x.hi, 2, 3, 2, 3);

                Vec4Split t = mul_split4(v, wv);
                Vec4Split sum = add_split4(u, t);
                Vec4Split dif = sub_split4(u, t);

                // Select first 2 lanes from sum, last 2 lanes from dif using relaxed_laneselect
                const v128_t mask = wasm_i32x4_make(-1, -1, 0, 0);
                Vec4Split res;
                res.lo = wasm_i32x4_relaxed_laneselect(sum.lo, dif.lo, mask);
                res.hi = wasm_i32x4_relaxed_laneselect(sum.hi, dif.hi, mask);
                store_split4(buf + i, res);
            }
            [[clang::musttail]] return ntt_stage_tail(buf, n, 1, twiddles, tw_stride << 1);
        }
        if (half == 1) {
            // Final radix-2 stage: (a0, b0, a1, b1) -> (a0+b0, a0-b0, a1+b1, a1-b1)
            const v128_t mask_even = wasm_i32x4_make(-1, 0, -1, 0);
            for (size_t i = 0; i < n; i += 4) {
                Vec4Split x = load_split4(buf + i);
                Vec4Split u, v;
                u.lo = wasm_i32x4_shuffle(x.lo, x.lo, 0, 0, 2, 2);
                u.hi = wasm_i32x4_shuffle(x.hi, x.hi, 0, 0, 2, 2);
                v.lo = wasm_i32x4_shuffle(x.lo, x.lo, 1, 1, 3, 3);
                v.hi = wasm_i32x4_shuffle(x.hi, x.hi, 1, 1, 3, 3);

                Vec4Split sum = add_split4(u, v);
                Vec4Split dif = sub_split4(u, v);
                Vec4Split res;
                res.lo = wasm_i32x4_relaxed_laneselect(sum.lo, dif.lo, mask_even);
                res.hi = wasm_i32x4_relaxed_laneselect(sum.hi, dif.hi, mask_even);
                store_split4(buf + i, res);
            }
        }
        return;
    }

    size_t step = half << 1;
    for (size_t start = 0; start < n; start += step) {
        for (size_t j = 0; j < half; j += 4) {
            uint64_t w_arr[4] = {
                twiddles[(j + 0) * tw_stride],
                twiddles[(j + 1) * tw_stride],
                twiddles[(j + 2) * tw_stride],
                twiddles[(j + 3) * tw_stride],
            };
            Vec4Split u = load_split4(buf + start + j);
            Vec4Split v = load_split4(buf + start + j + half);
            Vec4Split w = load_split4(w_arr);

            Vec4Split t = mul_split4(v, w);
            store_split4(buf + start + j, add_split4(u, t));
            store_split4(buf + start + j + half, sub_split4(u, t));
        }
    }

    [[clang::musttail]] return ntt_stage_tail(buf, n, half >> 1, twiddles, tw_stride << 1);
}

static void run_ntt_core(uint64_t *buf, size_t n, bool inverse) {
    uint64_t *tw = static_cast<uint64_t *>(glorp_malloc((n / 2) * sizeof(uint64_t)));
    uint64_t omega = pow_mod(ROOT_2_32, 1ULL << (32 - __builtin_ctz((unsigned)n)));
    if (inverse) omega = inv_mod(omega);

    uint64_t cur = 1ULL;
    for (size_t i = 0; i < n / 2; i++) {
        tw[i] = cur;
        cur = mul_mod(cur, omega);
    }

    // Gentleman-Sande DIF: stages from half = n/2 down to 1, then bit-reverse
    ntt_stage_tail(buf, n, n >> 1, tw, 1);
    bit_reverse_permute(buf, n);

    if (inverse) {
        uint64_t inv_n = inv_mod(static_cast<uint64_t>(n));
        uint64_t inv_arr[4] = {inv_n, inv_n, inv_n, inv_n};
        Vec4Split vinv = load_split4(inv_arr);
        for (size_t i = 0; i < n; i += 4) {
            store_split4(buf + i, mul_split4(load_split4(buf + i), vinv));
        }
    }
}

void ntt_forward(uint64_t *buf, size_t n) {
    run_ntt_core(buf, n, false);
}

void ntt_inverse(uint64_t *buf, size_t n) {
    run_ntt_core(buf, n, true);
}

// Poseidon2-style width-8 sponge over Goldilocks using x^7 S-box in 4-way relaxed-simd
static void poseidon_perm8(uint64_t state[8], uint64_t round_seed) {
    Vec4Split s0 = load_split4(state);
    Vec4Split s1 = load_split4(state + 4);

    for (int r = 0; r < 12; r++) {
        uint64_t rc[8];
        for (int k = 0; k < 8; k++) {
            round_seed = glorp_splitmix64(&round_seed);
            rc[k] = round_seed % MOD;
        }
        s0 = add_split4(s0, load_split4(rc));
        s1 = add_split4(s1, load_split4(rc + 4));

        // x^7 S-box: x^2 * x^4 * x
        Vec4Split x2_0 = mul_split4(s0, s0);
        Vec4Split x4_0 = mul_split4(x2_0, x2_0);
        s0 = mul_split4(mul_split4(x4_0, x2_0), s0);

        if (r < 4 || r >= 8) {
            Vec4Split x2_1 = mul_split4(s1, s1);
            Vec4Split x4_1 = mul_split4(x2_1, x2_1);
            s1 = mul_split4(mul_split4(x4_1, x2_1), s1);
        } else {
            // Partial round: S-box on lane 0 only via relaxed_laneselect
            Vec4Split x2_1 = mul_split4(s1, s1);
            Vec4Split x4_1 = mul_split4(x2_1, x2_1);
            Vec4Split s1_pow = mul_split4(mul_split4(x4_1, x2_1), s1);
            const v128_t lane0 = wasm_i32x4_make(-1, 0, 0, 0);
            s1.lo = wasm_i32x4_relaxed_laneselect(s1_pow.lo, s1.lo, lane0);
            s1.hi = wasm_i32x4_relaxed_laneselect(s1_pow.hi, s1.hi, lane0);
        }

        // Circulant MDS mix across the 2 x 4-lane vectors
        uint64_t tmp[8];
        store_split4(tmp, s0);
        store_split4(tmp + 4, s1);
        uint64_t sum = 0;
        for (int k = 0; k < 8; k++) sum = add_mod(sum, tmp[k]);
        for (int k = 0; k < 8; k++) {
            uint64_t diag = mul_mod(tmp[k], static_cast<uint64_t>((k + 2)));
            tmp[k] = add_mod(sum, diag);
        }
        s0 = load_split4(tmp);
        s1 = load_split4(tmp + 4);
    }

    store_split4(state, s0);
    store_split4(state + 4, s1);
}

// Tail-recursive BLAKE3 Merkle fold over 32-byte digests
static void merkle_fold_tail(uint8_t *nodes, size_t count, uint8_t root_out[32]) {
    if (count == 1) {
        memcpy(root_out, nodes, 32);
        return;
    }
    size_t next_count = count >> 1;
    for (size_t i = 0; i < next_count; i++) {
        blake3_hasher hasher;
        blake3_hasher_init(&hasher);
        blake3_hasher_update(&hasher, nodes + (2 * i) * 32, 64);
        blake3_hasher_finalize(&hasher, nodes + i * 32, 32);
    }
    [[clang::musttail]] return merkle_fold_tail(nodes, next_count, root_out);
}

uint64_t run_poseidon_and_merkle_suite(uint64_t seed) {
    constexpr size_t LEAVES = 64;
    uint8_t *tree = static_cast<uint8_t *>(glorp_malloc(LEAVES * 32));
    uint64_t state[8] = {0};

    for (size_t i = 0; i < LEAVES; i++) {
        for (int k = 0; k < 4; k++) {
            seed = glorp_splitmix64(&seed);
            state[k] = add_mod(state[k], seed % MOD);
        }
        poseidon_perm8(state, seed ^ (static_cast<uint64_t>(i) << 16));

        blake3_hasher hasher;
        blake3_hasher_init(&hasher);
        blake3_hasher_update(&hasher, state, sizeof(state));
        blake3_hasher_finalize(&hasher, tree + i * 32, 32);
    }

    uint8_t root[32];
    merkle_fold_tail(tree, LEAVES, root);

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_bytes(acc, root, 32);
    acc = glorp_fnv1a64_bytes(acc, state, sizeof(state));
    return acc;
}

} // namespace gl64
