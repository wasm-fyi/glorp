#include "ks_dft.hpp"
#include "xxhash.h"

static inline int64_t qround(double v) {
    return (int64_t)(v >= 0.0 ? (v + 0.5) : (v - 0.5));
}

// Relaxed-SIMD digest over orbital densities and potential curves
static uint32_t simd_potential_fp(const double *v_arr, int32_t n) {
    v128_t perm = wasm_i8x16_make(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
    v128_t wts = wasm_i8x16_make(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
    v128_t acc = wasm_i32x4_make(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t neg1 = wasm_i32x4_splat(-1);

    for (int32_t i = 0; i < n; i += 2) {
        v128_t v = wasm_v128_load(&v_arr[i]);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wts, acc);
    }
    v128_t mask = wasm_i32x4_ne(acc, zero);
    v128_t sel = wasm_i32x4_relaxed_laneselect(acc, neg1, mask);
    return (uint32_t)wasm_i32x4_extract_lane(sel, 0) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 1) * 0x9E3779B1u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 2) * 0x85EBCA77u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 3) * 0xC2B2AE3Du);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    RadialGrid *grid = (RadialGrid *)glorp_malloc(sizeof(RadialGrid));
    AtomDftState *st = (AtomDftState *)glorp_malloc(sizeof(AtomDftState));

    static constexpr double ATOMS[3] = { 10.0, 18.0, 20.0 }; // Ne, Ar, Ca
    uint64_t acc_hash = glorp_fnv1a64_init();

    for (int32_t a = 0; a < 3; a++) {
        double Z = ATOMS[a];
        ks_init_grid(grid, Z);
        ks_init_atom(st, grid, Z);
        ks_run_scf(grid, st, 32);

        int64_t vals[24];
        int n = 0;
        vals[n++] = qround(st->E_tot * 1e6);
        vals[n++] = qround(st->E_kin * 1e6);
        vals[n++] = qround(st->E_ext * 1e6);
        vals[n++] = qround(st->E_hartree * 1e6);
        vals[n++] = qround(st->E_xc * 1e6);
        for (int32_t s = 0; s < st->num_shells; s++) {
            vals[n++] = qround(st->shells[s].eps * 1e6);
        }
        vals[n++] = (int64_t)st->scf_iters;
        vals[n++] = (int64_t)simd_potential_fp(st->v_xc, KS_NGRID);

        uint64_t h = XXH64(vals, (size_t)n * sizeof(int64_t), (uint64_t)(a + 1));
        acc_hash = glorp_fnv1a64_u64(acc_hash, h);
    }

    return acc_hash;
}
