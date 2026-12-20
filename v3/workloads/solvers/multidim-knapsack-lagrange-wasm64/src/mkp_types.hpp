#ifndef MKP_TYPES_HPP
#define MKP_TYPES_HPP

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

namespace mkp {

inline constexpr int kMaxVars = 128;
inline constexpr int kMaxCons = 24;

// Column-major weights (padded to multiple of 4 constraints for SIMD):
// w_col[j * m_pad + i] is the weight of item j in constraint i.
struct MkpInstance {
    int n_vars = 0;
    int m_cons = 0;
    int m_pad = 0; // multiple of 4 >= m_cons
    double profits[kMaxVars]{};
    double caps[kMaxCons]{};
    double w_col[kMaxVars * kMaxCons]{};
};

struct MkpResult {
    double best_primal = 0.0;
    double best_dual = 0.0;
    double surrogate_dual = 0.0;
    int subgrad_iters = 0;
    int repairs_done = 0;
    int swaps_accepted = 0;
    uint8_t best_x[kMaxVars]{};
    double best_lambda[kMaxCons]{};
};

// SIMD dot product of two aligned/unaligned f64 arrays of length m_pad (multiple of 2 or 4).
inline double simd_dot_f64(const double *a, const double *b, int m_pad) {
    v128_t acc = wasm_f64x2_splat(0.0);
    for (int i = 0; i < m_pad; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    return wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
}

// SIMD vector accumulate: dst[0..m_pad) += scale * src[0..m_pad)
inline void simd_axpy_f64(double *dst, const double *src, double scale, int m_pad) {
    v128_t vs = wasm_f64x2_splat(scale);
    for (int i = 0; i < m_pad; i += 2) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vx = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_f64x2_add(vd, wasm_f64x2_mul(vs, vx)));
    }
}

// Check feasibility of usage vs caps using SIMD lane comparisons.
inline bool simd_check_feasible(const double *usage, const double *caps, int m_pad) {
    for (int i = 0; i < m_pad; i += 2) {
        v128_t vu = wasm_v128_load(usage + i);
        v128_t vc = wasm_v128_load(caps + i);
        v128_t gt = wasm_f64x2_gt(vu, wasm_f64x2_add(vc, wasm_f64x2_splat(1e-9)));
        if (wasm_v128_any_true(gt)) return false;
    }
    return true;
}

// Lagrangian dual + surrogate dual solver
void solve_lagrange_and_repair(const MkpInstance &inst, MkpResult &out, int max_iters);

// Feasibility repair and 1-opt / 2-opt local improvement
double repair_and_improve(
    const MkpInstance &inst,
    const double *lambda,
    const uint8_t *initial_x,
    uint8_t *out_x,
    int &repairs_done,
    int &swaps_accepted);

// Surrogate relaxation dual bound using normalized multipliers
double compute_surrogate_bound(const MkpInstance &inst, const double *mu);

// Benchmark suite entry
uint64_t run_mkp_suite();

} // namespace mkp

#endif // MKP_TYPES_HPP
