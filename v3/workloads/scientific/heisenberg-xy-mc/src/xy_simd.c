#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"
#include "xxhash.h"

/* Accumulate magnetization components and cosine/sine bond sums using
 * Wasm 3.0 relaxed-SIMD (f64x2 relaxed_madd + i64x2 relaxed_laneselect). */
void xy_simd_reduce_obs(
    const double *cos_x,
    const double *sin_x,
    const double *ex_cos,
    const double *ex_sin,
    int n,
    double *out_mx,
    double *out_my,
    double *out_sum_cos,
    double *out_sum_sin
) {
    v128_t acc_mx = wasm_f64x2_splat(0.0);
    v128_t acc_my = wasm_f64x2_splat(0.0);
    v128_t acc_ec = wasm_f64x2_splat(0.0);
    v128_t acc_es = wasm_f64x2_splat(0.0);
    v128_t ones = wasm_f64x2_splat(1.0);
    v128_t mask = wasm_i64x2_splat(-1LL);

    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t cx = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&cos_x[i]), wasm_f64x2_splat(0.0), mask);
        v128_t sx = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&sin_x[i]), wasm_f64x2_splat(0.0), mask);
        v128_t ec = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&ex_cos[i]), wasm_f64x2_splat(0.0), mask);
        v128_t es = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&ex_sin[i]), wasm_f64x2_splat(0.0), mask);
        acc_mx = wasm_f64x2_relaxed_madd(cx, ones, acc_mx);
        acc_my = wasm_f64x2_relaxed_madd(sx, ones, acc_my);
        acc_ec = wasm_f64x2_relaxed_madd(ec, ones, acc_ec);
        acc_es = wasm_f64x2_relaxed_madd(es, ones, acc_es);
    }

    double mx = wasm_f64x2_extract_lane(acc_mx, 0) + wasm_f64x2_extract_lane(acc_mx, 1);
    double my = wasm_f64x2_extract_lane(acc_my, 0) + wasm_f64x2_extract_lane(acc_my, 1);
    double sc = wasm_f64x2_extract_lane(acc_ec, 0) + wasm_f64x2_extract_lane(acc_ec, 1);
    double ss = wasm_f64x2_extract_lane(acc_es, 0) + wasm_f64x2_extract_lane(acc_es, 1);

    if (i < n) {
        mx += cos_x[i];
        my += sin_x[i];
        sc += ex_cos[i];
        ss += ex_sin[i];
    }

    *out_mx = mx;
    *out_my = my;
    *out_sum_cos = sc;
    *out_sum_sin = ss;
}

static inline double wrap_pi(double d) {
    const double pi = 3.14159265358979323846;
    const double twopi = 6.28318530717958647692;
    while (d > pi) d -= twopi;
    while (d <= -pi) d += twopi;
    return d;
}

/* Tail-recursive plaquette vorticity winding accumulator using Wasm 3.0 musttail.
 * Counts positive vortices (+1 winding) and negative antivortices (-1 winding). */
static uint64_t count_plaquettes_tail(
    const double *theta,
    int L,
    int idx,
    int total,
    uint32_t pos_count,
    uint32_t neg_count
) {
    if (idx >= total) {
        return ((uint64_t)pos_count << 32) | (uint64_t)neg_count;
    }
    int y = idx / L;
    int x = idx - y * L;
    int xp = (x + 1 == L) ? 0 : (x + 1);
    int yp = (y + 1 == L) ? 0 : (y + 1);

    double t00 = theta[y * L + x];
    double t10 = theta[y * L + xp];
    double t11 = theta[yp * L + xp];
    double t01 = theta[yp * L + x];

    double w = wrap_pi(t10 - t00) + wrap_pi(t11 - t10) + wrap_pi(t01 - t11) + wrap_pi(t00 - t01);
    uint32_t np = pos_count + (w > 3.14159 ? 1u : 0u);
    uint32_t nn = neg_count + (w < -3.14159 ? 1u : 0u);

    __attribute__((musttail)) return count_plaquettes_tail(theta, L, idx + 1, total, np, nn);
}

uint64_t xy_count_vortices_tail(const double *theta, int L) {
    return count_plaquettes_tail(theta, L, 0, L * L, 0u, 0u);
}

uint64_t xy_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

_Noreturn void xy_trap(void) {
    __builtin_trap();
}
