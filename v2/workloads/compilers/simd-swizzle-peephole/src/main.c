#include "swizzle_opt.h"
#include "glorp_shim.h"
#include "xxhash.h"

static bool vec_eq(v128_t a, v128_t b) {
    v128_t eq = wasm_i8x16_eq(a, b);
    return wasm_i8x16_bitmask(eq) == 0xFFFF;
}

static uint64_t hash_v128(v128_t v, uint64_t seed) {
    uint8_t buf[16];
    wasm_v128_store(buf, v);
    return XXH64(buf, 16, seed);
}

static VInstr make_swizzle(uint8_t dst, uint8_t src, const uint8_t m[16]) {
    VInstr v = {0};
    v.kind = VOP_SWIZZLE;
    v.dst = dst;
    v.src0 = src;
    for (int i = 0; i < 16; ++i) v.mask[i] = m[i];
    return v;
}

static VInstr make_shuffle(uint8_t dst, uint8_t a, uint8_t b, const uint8_t m[16]) {
    VInstr v = {0};
    v.kind = VOP_SHUFFLE;
    v.dst = dst;
    v.src0 = a;
    v.src1 = b;
    for (int i = 0; i < 16; ++i) v.mask[i] = m[i];
    return v;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t raw0[16] = {0x80, 0x7F, 0xFE, 0x03, 0x91, 0x22, 0xC4, 0x55,
                        0xA0, 0x11, 0xF0, 0x44, 0x88, 0x66, 0xD3, 0x19};
    uint8_t raw1[16] = {0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80,
                        0x90, 0xA0, 0xB0, 0xC0, 0xD0, 0xE0, 0xF0, 0x01};
    v128_t inputs[2] = {wasm_v128_load(raw0), wasm_v128_load(raw1)};

    uint64_t digest = 0xCBF29CE484222325ULL;
    CanonResult cr = {0};

    // Case 1: Self-inverse 4-step byte reversal -> collapses to PAT_IDENTITY (0 ops!)
    {
        uint8_t rev[16] = {15,14,13,12,11,10,9,8,7,6,5,4,3,2,1,0};
        uint8_t rot4[16] = {4,5,6,7,8,9,10,11,12,13,14,15,0,1,2,3};
        uint8_t rot12[16] = {12,13,14,15,0,1,2,3,4,5,6,7,8,9,10,11};
        VInstr prog[5] = {
            {VOP_INPUT, 0, 0, 0, {0}},
            make_swizzle(1, 0, rev),
            make_swizzle(2, 1, rot4),
            make_swizzle(3, 2, rot12),
            make_swizzle(4, 3, rev),
        };
        canonicalize_swizzle_chain(prog, 5, 4, &cr);
        if (cr.pattern != PAT_IDENTITY || cr.canonical_ops != 0) return 0xDEAD0001ULL;
        v128_t v_orig = exec_vprog_simd(prog, 5, inputs, 4);
        v128_t v_opt = exec_canon_simd(&cr, inputs);
        if (!vec_eq(v_orig, v_opt)) return 0xDEAD0002ULL;
        digest = hash_v128(v_opt, digest ^ cr.original_ops);
    }

    // Case 2: Chained swizzles converging to splat of lane 6 -> PAT_SPLAT!
    {
        uint8_t m1[16] = {6,6,6,6,6,6,6,6, 6,6,6,6,6,6,6,6};
        uint8_t m2[16] = {3,1,7,2,9,4,11,0, 15,8,6,5,10,12,14,13};
        uint8_t m3[16] = {15,14,13,12,11,10,9,8, 7,6,5,4,3,2,1,0};
        VInstr prog[4] = {
            {VOP_INPUT, 0, 0, 0, {0}},
            make_swizzle(1, 0, m1),
            make_swizzle(2, 1, m2),
            make_swizzle(3, 2, m3),
        };
        canonicalize_swizzle_chain(prog, 4, 3, &cr);
        if (cr.pattern != PAT_SPLAT || cr.splat_lane != 6) return 0xDEAD0003ULL;
        v128_t v_orig = exec_vprog_simd(prog, 4, inputs, 3);
        v128_t v_opt = exec_canon_simd(&cr, inputs);
        if (!vec_eq(v_orig, v_opt)) return 0xDEAD0004ULL;
        digest = hash_v128(v_opt, digest ^ cr.splat_lane);
    }

    // Case 3: Out-of-range lane zeroing across 3 chained swizzles -> PAT_SINGLE_SWIZZLE
    {
        uint8_t m1[16] = {0,2,4,6,8,10,12,14, 20,20,20,20,20,20,20,20};
        uint8_t m2[16] = {1,3,5,7,8,9,10,11, 0,1,2,3,16,17,18,19};
        uint8_t m3[16] = {7,6,5,4,3,2,1,0, 15,14,13,12,11,10,9,8};
        VInstr prog[4] = {
            {VOP_INPUT, 0, 0, 0, {0}},
            make_swizzle(1, 0, m1),
            make_swizzle(2, 1, m2),
            make_swizzle(3, 2, m3),
        };
        canonicalize_swizzle_chain(prog, 4, 3, &cr);
        if (cr.pattern != PAT_SINGLE_SWIZZLE || cr.canonical_ops != 1) return 0xDEAD0005ULL;
        v128_t v_orig = exec_vprog_simd(prog, 4, inputs, 3);
        v128_t v_opt = exec_canon_simd(&cr, inputs);
        if (!vec_eq(v_orig, v_opt)) return 0xDEAD0006ULL;
        digest = hash_v128(v_opt, digest);
    }

    // Case 4: Identity swizzle chain feeding i16x8.extend_low_i8x16_s -> PAT_SIGNEXT_LOW
    {
        uint8_t swap_halves[16] = {8,9,10,11,12,13,14,15, 0,1,2,3,4,5,6,7};
        VInstr prog[4] = {
            {VOP_INPUT, 0, 0, 0, {0}},
            make_swizzle(1, 0, swap_halves),
            make_swizzle(2, 1, swap_halves),
            {VOP_SIGNEXT_LOW, 3, 2, 0, {0}},
        };
        canonicalize_swizzle_chain(prog, 4, 3, &cr);
        if (cr.pattern != PAT_SIGNEXT_LOW || cr.canonical_ops != 1) return 0xDEAD0007ULL;
        v128_t v_orig = exec_vprog_simd(prog, 4, inputs, 3);
        v128_t v_opt = exec_canon_simd(&cr, inputs);
        if (!vec_eq(v_orig, v_opt)) return 0xDEAD0008ULL;
        digest = hash_v128(v_opt, digest);
    }

    // Case 5: Two-vector shuffle + swizzle chain -> single PAT_GENERAL_SHUFFLE
    {
        uint8_t sh[16] = {0,16,1,17,2,18,3,19, 4,20,5,21,6,22,7,23};
        uint8_t sw1[16] = {15,14,13,12,11,10,9,8, 7,6,5,4,3,2,1,0};
        uint8_t sw2[16] = {0,2,4,6,8,10,12,14, 1,3,5,7,9,11,13,15};
        VInstr prog[5] = {
            {VOP_INPUT, 0, 0, 0, {0}},
            {VOP_INPUT, 1, 1, 0, {0}},
            make_shuffle(2, 0, 1, sh),
            make_swizzle(3, 2, sw1),
            make_swizzle(4, 3, sw2),
        };
        canonicalize_swizzle_chain(prog, 5, 4, &cr);
        if (cr.pattern != PAT_GENERAL_SHUFFLE || cr.canonical_ops != 1) return 0xDEAD0009ULL;
        v128_t v_orig = exec_vprog_simd(prog, 5, inputs, 4);
        v128_t v_opt = exec_canon_simd(&cr, inputs);
        if (!vec_eq(v_orig, v_opt)) return 0xDEAD000AULL;
        digest = hash_v128(v_opt, digest);
    }

    // Case 6: Procedural 16-trial chained swizzle stress tests
    uint64_t rng = 0x123456789ABCDEF0ULL;
    for (int t = 0; t < 16; ++t) {
        VInstr prog[6];
        prog[0] = (VInstr){VOP_INPUT, 0, 0, 0, {0}};
        for (int step = 1; step <= 5; ++step) {
            uint8_t m[16];
            for (int l = 0; l < 16; ++l) {
                rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
                m[l] = (uint8_t)((rng % 19)); // occasionally >= 16 to exercise zeroing!
            }
            prog[step] = make_swizzle((uint8_t)step, (uint8_t)(step - 1), m);
        }
        canonicalize_swizzle_chain(prog, 6, 5, &cr);
        v128_t v_orig = exec_vprog_simd(prog, 6, inputs, 5);
        v128_t v_opt = exec_canon_simd(&cr, inputs);
        if (!vec_eq(v_orig, v_opt)) return 0xDEAD1000ULL | (uint64_t)t;
        digest = hash_v128(v_opt, digest ^ ((uint64_t)cr.pattern << 32) ^ cr.canonical_ops);
    }

    return digest;
}
