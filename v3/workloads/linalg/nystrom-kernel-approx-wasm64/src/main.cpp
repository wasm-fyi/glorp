#include "glorp_shim.h"
#include "eig_pinv.hpp"
#include "kernel.hpp"
#include "matrix.hpp"
#include "nystrom.hpp"
#include <stdint.h>

void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

using namespace nystrom;

static uint64_t quantize_hash(uint64_t h, double v, double scale) {
    double clean = (v == 0.0) ? 0.0 : v;
    double scaled = clean * scale;
    if (scaled > 9.0e15) scaled = 9.0e15;
    if (scaled < -9.0e15) scaled = -9.0e15;
    int64_t q = static_cast<int64_t>(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
    return glorp_fnv1a64_u64(h, static_cast<uint64_t>(q));
}

static uint64_t fold_metrics(uint64_t h, const NystromMetrics& m, const DoubleVec& alpha) {
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(m.kept_rank));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(m.eig_sweeps));
    h = quantize_hash(h, m.rel_frob_err, 1.0e8);
    h = quantize_hash(h, m.rel_trace_err, 1.0e8);
    h = quantize_hash(h, m.woodbury_res, 1.0e13);
    h = quantize_hash(h, m.krr_fit_mse, 1.0e8);
    for (size_t i = 0; i < alpha.len; i += 4) {
        h = quantize_hash(h, alpha[i], 1.0e6);
    }
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x4E595354524F4D31ULL;
    uint64_t acc = glorp_fnv1a64_init();

    // Dataset 1: 96 points in R^6, Gaussian RBF kernel, 20 landmarks
    {
        const size_t n = 96, d = 6, m = 20;
        DenseMatrix X = generate_point_cloud(n, d, 5, &rng);
        DenseMatrix K = build_kernel_matrix(X, KernelKind::RbfGaussian, 1.45);
        DoubleVec y = build_target_signal(X, &rng);
        DoubleVec alpha(n);

        IndexVec unif = select_uniform_landmarks(n, m);
        NystromMetrics mu = run_nystrom_eval(K, unif, y, 0.05, alpha);
        if (mu.woodbury_res > 1.0e-11) return 0xDEAD400000000001ULL;
        acc = fold_metrics(acc, mu, alpha);

        IndexVec lev = select_leverage_landmarks(K, m, 0.05);
        NystromMetrics ml = run_nystrom_eval(K, lev, y, 0.05, alpha);
        if (ml.woodbury_res > 1.0e-11 || ml.rel_frob_err > 0.25) return 0xDEAD400000000002ULL;
        acc = fold_metrics(acc, ml, alpha);
    }

    // Dataset 2: 80 points in R^4, Matern-3/2 kernel, 18 landmarks
    {
        const size_t n = 80, d = 4, m = 18;
        DenseMatrix X = generate_point_cloud(n, d, 4, &rng);
        DenseMatrix K = build_kernel_matrix(X, KernelKind::Matern32, 1.2);
        DoubleVec y = build_target_signal(X, &rng);
        DoubleVec alpha(n);

        IndexVec unif = select_uniform_landmarks(n, m);
        NystromMetrics mu = run_nystrom_eval(K, unif, y, 0.08, alpha);
        if (mu.woodbury_res > 1.0e-11) return 0xDEAD400000000003ULL;
        acc = fold_metrics(acc, mu, alpha);

        IndexVec lev = select_leverage_landmarks(K, m, 0.08);
        NystromMetrics ml = run_nystrom_eval(K, lev, y, 0.08, alpha);
        if (ml.woodbury_res > 1.0e-11 || ml.rel_frob_err > 0.35) return 0xDEAD400000000004ULL;
        acc = fold_metrics(acc, ml, alpha);
    }

    return acc;
}
