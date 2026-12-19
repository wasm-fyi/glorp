#include <math.h>
#include <stddef.h>
#include <stdint.h>

#include "cauchy_gko.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

using namespace glorp_cauchy;

static uint64_t hash_solution(uint64_t h, const CauchyLU &lu, const double *z, int32_t n) {
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(n));
    for (int32_t i = 0; i < n; ++i) {
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(lu.perm[i]));
        double qv = z[i] * 1e6;
        if (qv > 1e12) qv = 1e12;
        if (qv < -1e12) qv = -1e12;
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(qv)));
    }
    return h;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    // Case 1: 160x160 rank-1 interleaved Cauchy matrix
    {
        const int32_t n = 160;
        CauchySystem sys;
        build_interleaved_cauchy(sys, n);

        CauchyLU lu;
        gko_factor_lu(sys, lu);
        if (!lu.ok) return 0xDEAD0001ULL;

        for (int rhs_id = 0; rhs_id < 3; ++rhs_id) {
            Array<double> b(static_cast<size_t>(n));
            Array<double> z(static_cast<size_t>(n));
            for (int32_t i = 0; i < n; ++i) {
                b[i] = sin(0.13 * (rhs_id + 1) * i) + 0.5 * cos(0.07 * (i + rhs_id));
            }
            gko_solve(lu, b.data(), z.data());
            double rel_err = verify_cauchy_residual(sys, z.data(), b.data());
            if (!(rel_err < 1e-8)) return 0xDEAD0002ULL;
            h = hash_solution(h, lu, z.data(), n);
        }
    }

    // Case 2: 192x192 displacement-rank alpha=4 Cauchy-like matrix
    {
        const int32_t n = 192;
        CauchySystem sys;
        build_displacement_cauchy_like(sys, n, 4);

        CauchyLU lu;
        gko_factor_lu(sys, lu);
        if (!lu.ok) return 0xDEAD0003ULL;

        for (int rhs_id = 0; rhs_id < 3; ++rhs_id) {
            Array<double> b(static_cast<size_t>(n));
            Array<double> z(static_cast<size_t>(n));
            for (int32_t i = 0; i < n; ++i) {
                b[i] = cos(0.19 * (rhs_id + 1) * i) - 0.35 * sin(0.11 * i + rhs_id);
            }
            gko_solve(lu, b.data(), z.data());
            double rel_err = verify_cauchy_residual(sys, z.data(), b.data());
            if (!(rel_err < 1e-7)) return 0xDEAD0004ULL;
            h = hash_solution(h, lu, z.data(), n);
        }
    }

    return h;
}
