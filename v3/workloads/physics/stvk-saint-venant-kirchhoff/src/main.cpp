#include "stvk.hpp"
#include "meshoptimizer.h"
#include "xxhash.h"

extern "C" unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t al = static_cast<uint64_t>(a);
    uint64_t ah = static_cast<uint64_t>(a >> 64);
    uint64_t bl = static_cast<uint64_t>(b);
    uint64_t bh = static_cast<uint64_t>(b >> 64);
    uint64_t a0 = al & 0xFFFFFFFFULL, a1 = al >> 32;
    uint64_t b0 = bl & 0xFFFFFFFFULL, b1 = bl >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + al * bh + ah * bl;
    return (static_cast<unsigned __int128>(hi) << 64) | lo;
}

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void* p) noexcept { glorp_free(p); }

static uint64_t quantize_f64(double x, double scale) {
    double s = x * scale;
    if (s > 1e15) s = 1e15;
    if (s < -1e15) s = -1e15;
    int64_t v = (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return (uint64_t)v;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    stvk_mm_reset();
    meshopt_setAllocator(glorp_malloc, glorp_free);

    ShellMesh* arch = build_cylindrical_shell(10, 6);
    StvkMaterial arch_mat = {260.0, 140.0, 45.0};
    StvkMetrics m1 = solve_stvk_nonlinear(arch, arch_mat, 4);

    ShellMesh* hypar = build_hypar_membrane(9, 7);
    StvkMaterial hypar_mat = {190.0, 110.0, 65.0};
    StvkMetrics m2 = solve_stvk_nonlinear(hypar, hypar_mat, 4);

    if (m1.strain_energy <= 0.0 || m2.strain_energy <= 0.0 ||
        m1.avg_disp <= 1e-6 || m2.avg_disp <= 1e-6 ||
        isnan(m1.strain_energy) || isnan(m2.strain_energy)) {
        __builtin_trap();
    }

    uint64_t digest[13] = {
        m1.state_hash,
        quantize_f64(m1.strain_energy, 10000.0),
        quantize_f64(m1.max_green_strain, 100000.0),
        quantize_f64(m1.avg_disp, 100000.0),
        (uint64_t)m1.newton_iters,
        (uint64_t)m1.cg_iters,
        m2.state_hash,
        quantize_f64(m2.strain_energy, 10000.0),
        quantize_f64(m2.max_green_strain, 100000.0),
        quantize_f64(m2.avg_disp, 100000.0),
        (uint64_t)m2.newton_iters,
        (uint64_t)m2.cg_iters,
        stvk_mm_spmv_calls()
    };
    return XXH64(digest, sizeof(digest), 0x576b576bULL);
}
