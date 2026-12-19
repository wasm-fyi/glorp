#ifndef XOODOO_SIMD_H
#define XOODOO_SIMD_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

static inline v128_t xoodoo_rotl32(v128_t v, int n) {
    return wasm_v128_or(wasm_i32x4_shl(v, n), wasm_u32x4_shr(v, 32 - n));
}

// 12-round 384-bit Xoodoo permutation across 3 x i32x4 SIMD planes
static inline void xoodoo_permute_simd(uint8_t *state_bytes) {
    static const uint32_t RC[12] = {
        0x00000058u, 0x00000038u, 0x000003C0u, 0x000000D0u,
        0x00000120u, 0x00000014u, 0x00000060u, 0x0000002Cu,
        0x00000380u, 0x000000F0u, 0x000001A0u, 0x00000012u
    };

    v128_t a0 = wasm_v128_load(state_bytes);
    v128_t a1 = wasm_v128_load(state_bytes + 16);
    v128_t a2 = wasm_v128_load(state_bytes + 32);

    for (int r = 0; r < 12; r++) {
        // Theta: parity across planes, cyclic x-shift by +1, z-rotations 5 and 14
        v128_t p = wasm_v128_xor(wasm_v128_xor(a0, a1), a2);
        v128_t p_rot = wasm_i32x4_shuffle(p, p, 3, 0, 1, 2);
        v128_t e = wasm_v128_xor(xoodoo_rotl32(p_rot, 5), xoodoo_rotl32(p_rot, 14));
        a0 = wasm_v128_xor(a0, e);
        a1 = wasm_v128_xor(a1, e);
        a2 = wasm_v128_xor(a2, e);

        // Rho_west: a1 shifted in x by +1, a2 rotated in z by 11
        a1 = wasm_i32x4_shuffle(a1, a1, 3, 0, 1, 2);
        a2 = xoodoo_rotl32(a2, 11);

        // Iota: XOR round constant into lane 0 of plane 0
        a0 = wasm_v128_xor(a0, wasm_i32x4_make((int32_t)RC[r], 0, 0, 0));

        // Chi: non-linear 3-bit S-box across vertical columns
        v128_t b0 = wasm_v128_andnot(a2, a1);
        v128_t b1 = wasm_v128_andnot(a0, a2);
        v128_t b2 = wasm_v128_andnot(a1, a0);
        a0 = wasm_v128_xor(a0, b0);
        a1 = wasm_v128_xor(a1, b1);
        a2 = wasm_v128_xor(a2, b2);

        // Rho_east: a1 rotated in z by 1, a2 shifted in x by +2 and rotated in z by 8
        a1 = xoodoo_rotl32(a1, 1);
        a2 = wasm_i32x4_shuffle(xoodoo_rotl32(a2, 8), a2, 2, 3, 0, 1);
    }

    wasm_v128_store(state_bytes, a0);
    wasm_v128_store(state_bytes + 16, a1);
    wasm_v128_store(state_bytes + 32, a2);
}

static inline void xoodoo_bulk_copy(void *dst, const void *src, size_t n) {
    __builtin_memcpy(dst, src, n);
}

static inline void xoodoo_bulk_zero(void *dst, size_t n) {
    __builtin_memset(dst, 0, n);
}

#endif
