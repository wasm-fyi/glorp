#include <math.h>
#include <stddef.h>
#include <stdint.h>

#include "amg_types.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

using namespace glorp_amg;

static uint64_t hash_amg_run(uint64_t h, const AmgHierarchy &H, const SolveReport &rep,
                             const double *x, int32_t n) {
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(H.num_levels));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(H.coarse_n));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(rep.iterations));
    h = glorp_fnv1a64_u64(h, rep.total_nnz);

    for (int32_t lv = 0; lv < H.num_levels; ++lv) {
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(H.levels[lv].A.n_rows));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(H.levels[lv].A.nnz));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(H.levels[lv].P.nnz));
        int64_t q_omega = static_cast<int64_t>(H.levels[lv].smoother_omega * 1e6);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(q_omega));
    }

    int64_t q_energy = static_cast<int64_t>(rep.energy_norm * 1e7);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(q_energy));

    // Hash quantized solution entries (saturated int64 -> triggers Wasm2 saturating-float-to-int too)
    for (int32_t i = 0; i < n; ++i) {
        double v = x[i] * 1e6;
        if (v > 1e12) v = 1e12;
        if (v < -1e12) v = -1e12;
        int64_t q = static_cast<int64_t>(v);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(q));
    }
    return h;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    // Case 1: 44x44 Q1 FEM variable-coefficient mildly anisotropic diffusion
    {
        CsrMatrix A;
        Buf<double> rhs;
        assemble_anisotropic_q1_fem(A, rhs, 44, 44, 0.25, 0.45, 0.20);
        int32_t n = A.n_rows;

        AmgHierarchy H;
        build_amg_hierarchy(H, static_cast<CsrMatrix &&>(A), 0.08, 64);

        Buf<double> x(static_cast<size_t>(n));
        SolveReport rep = solve_amg_pcg(H, rhs.data(), x.data(), 60, 1e-9);
        if (H.num_levels < 3 || !(rep.rel_res < 1e-8)) {
            return 0xDEAD0001ULL;
        }
        h = hash_amg_run(h, H, rep, x.data(), n);
    }

    // Case 2: 44x44 Q1 FEM strongly anisotropic rotated diffusion (theta = pi/4, eps = 0.02)
    {
        CsrMatrix A;
        Buf<double> rhs;
        assemble_anisotropic_q1_fem(A, rhs, 44, 44, 0.02, 0.7853981633974483, 0.10);
        int32_t n = A.n_rows;

        AmgHierarchy H;
        build_amg_hierarchy(H, static_cast<CsrMatrix &&>(A), 0.06, 64);

        Buf<double> x(static_cast<size_t>(n));
        SolveReport rep = solve_amg_pcg(H, rhs.data(), x.data(), 80, 1e-9);
        if (H.num_levels < 3 || !(rep.rel_res < 1e-8)) {
            return 0xDEAD0002ULL;
        }
        h = hash_amg_run(h, H, rep, x.data(), n);
    }

    return h;
}
