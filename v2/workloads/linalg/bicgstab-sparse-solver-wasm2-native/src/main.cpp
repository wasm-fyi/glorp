#include <stdint.h>
#include <math.h>
#include "glorp_shim.h"
#include "csr_matrix.hpp"
#include "bicgstab.hpp"

void* operator new(size_t size) {
    return glorp_malloc(size);
}

void operator delete(void* ptr) noexcept {
    glorp_free(ptr);
}

void operator delete(void* ptr, size_t) noexcept {
    glorp_free(ptr);
}

static uint64_t mix_f64(uint64_t h, double x) {
    const double scaled = x * 1e7;
    const int64_t q = static_cast<int64_t>(scaled + (scaled >= 0.0 ? 0.5 : -0.5));
    return glorp_fnv1a64_u64(h, static_cast<uint64_t>(q));
}

static uint64_t run_case(
    const bicg::CsrMatrix& a,
    const bicg::Ilu0Precond* precond,
    uint64_t seed,
    uint64_t digest,
    bool& ok_out
) {
    const uint32_t n = a.n;
    double* x_true = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* b = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* x = static_cast<double*>(glorp_malloc(sizeof(double) * n));

    uint64_t rng = seed;
    for (uint32_t i = 0; i < n; ++i) {
        const double r = static_cast<double>(glorp_splitmix64(&rng) & 0xffffu) / 65535.0;
        x_true[i] = 0.5 + 1.5 * r - 0.3 * static_cast<double>(i % 7);
        x[i] = 0.0;
    }
    a.matvec(x_true, b);

    const bicg::SolveReport rep = bicg::solve_bicgstab(a, precond, b, x, 1200, 1e-11);
    if (!rep.converged || rep.rel_residual > 1e-9) {
        ok_out = false;
        return digest;
    }

    double err2 = 0.0;
    for (uint32_t i = 0; i < n; ++i) {
        const double d = x[i] - x_true[i];
        err2 += d * d;
    }
    if (sqrt(err2) > 1e-6) {
        ok_out = false;
        return digest;
    }

    digest = glorp_fnv1a64_u64(digest, rep.iters);
    for (uint32_t i = 0; i < n; i += 5) {
        digest = mix_f64(digest, x[i]);
    }
    ok_out = true;
    return digest;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    uint64_t digest = glorp_fnv1a64_init();
    bool ok = false;

    // System 1: 24x24 (576 unknowns) 2D advection-diffusion solved both unpreconditioned and ILU(0)
    bicg::CsrMatrix a1;
    bicg::build_advection_diffusion_2d(a1, 24, 24, 22.0, -14.0, 4.0);
    digest = run_case(a1, nullptr, 0x1122334455667788ULL, digest, ok);
    if (!ok) return 0xDEAD0001ULL;

    bicg::Ilu0Precond ilu1;
    ilu1.factorize(a1);
    digest = run_case(a1, &ilu1, 0x1122334455667788ULL, digest, ok);
    if (!ok) return 0xDEAD0002ULL;

    // System 2: 32x32 (1024 unknowns) cross-wind advection-diffusion with ILU(0)-BiCGSTAB
    bicg::CsrMatrix a2;
    bicg::build_advection_diffusion_2d(a2, 32, 32, 35.0, 28.0, 2.5);
    bicg::Ilu0Precond ilu2;
    ilu2.factorize(a2);
    digest = run_case(a2, &ilu2, 0x99aabbccddeeff01ULL, digest, ok);
    if (!ok) return 0xDEAD0003ULL;

    // System 3: 8x8x8 (512 unknowns) 3D advection-diffusion with ILU(0)-BiCGSTAB
    bicg::CsrMatrix a3;
    bicg::build_advection_diffusion_3d(a3, 8, 8, 8, 18.0);
    bicg::Ilu0Precond ilu3;
    ilu3.factorize(a3);
    digest = run_case(a3, &ilu3, 0xfeedfacecafebeefULL, digest, ok);
    if (!ok) return 0xDEAD0004ULL;

    return digest;
}
