#include "woodbury.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static inline uint64_t quant_u64(double v) {
    return static_cast<uint64_t>(static_cast<int64_t>(v >= 0.0 ? v + 0.5 : v - 0.5));
}

static inline double next_f64(uint64_t *rng) {
    uint64_t bits = glorp_splitmix64(rng) >> 11;
    return static_cast<double>(bits) * (1.0 / 9007199254740992.0) - 0.5;
}

static void fill_well_conditioned_base(double *a, size_t n, uint64_t *rng) {
    for (size_t i = 0; i < n; i++) {
        double row_sum = 0.0;
        for (size_t j = 0; j < n; j++) {
            double v = next_f64(rng) * 0.4;
            a[i * n + j] = v;
            if (i != j) row_sum += (v < 0.0 ? -v : v);
        }
        a[i * n + i] = row_sum + 2.5 + 0.1 * static_cast<double>(i % 7);
    }
}

static uint64_t verify_golden() {
    uint64_t rng = 0x123456789abcdef0ULL;
    const size_t n = 12;
    const size_t k = 3;

    double *a = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
    double *lu_buf = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
    int32_t *piv = static_cast<int32_t *>(glorp_malloc(n * sizeof(int32_t)));
    double *u = static_cast<double *>(glorp_malloc(n * k * sizeof(double)));
    double *c = static_cast<double *>(glorp_malloc(k * k * sizeof(double)));
    double *v = static_cast<double *>(glorp_malloc(k * n * sizeof(double)));
    double *b = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *x = static_cast<double *>(glorp_malloc(n * sizeof(double)));

    fill_well_conditioned_base(a, n, &rng);
    for (size_t i = 0; i < n * k; i++) u[i] = next_f64(&rng) * 2.0;
    for (size_t i = 0; i < k * n; i++) v[i] = next_f64(&rng) * 2.0;
    for (size_t i = 0; i < k; i++) {
        for (size_t j = 0; j < k; j++) {
            c[i * k + j] = (i == j) ? (3.0 + static_cast<double>(i)) : next_f64(&rng) * 0.5;
        }
    }
    for (size_t i = 0; i < n; i++) b[i] = next_f64(&rng) * 5.0;

    smw::DenseLU lu{0, lu_buf, piv};
    if (!lu.factor(a, n)) __builtin_trap();
    if (!smw::woodbury_solve(lu, u, c, v, k, b, x)) __builtin_trap();

    double rel = smw::perturbed_residual(a, u, c, v, n, k, x, b);
    if (rel > 1e-11) __builtin_trap();

    // Test rank-1 Sherman-Morrison inverse updates
    double *a_inv = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
    double *a_cur = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
    double *u1 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *v1 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *work_au = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *work_va = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    lu.invert(a_inv);
    for (size_t i = 0; i < n * n; i++) a_cur[i] = a[i];

    for (size_t step = 0; step < 4; step++) {
        for (size_t i = 0; i < n; i++) {
            u1[i] = next_f64(&rng) * 1.5;
            v1[i] = next_f64(&rng) * 1.5;
        }
        for (size_t i = 0; i < n; i++) {
            for (size_t j = 0; j < n; j++) a_cur[i * n + j] += u1[i] * v1[j];
        }
        if (!smw::sherman_morrison_update(a_inv, n, u1, v1, work_au, work_va)) __builtin_trap();
    }

    // Check ||A_cur * A_inv - I||_F
    double frob2 = 0.0;
    for (size_t i = 0; i < n; i++) {
        for (size_t j = 0; j < n; j++) {
            double dot = 0.0;
            for (size_t m = 0; m < n; m++) dot += a_cur[i * n + m] * a_inv[m * n + j];
            double diff = dot - (i == j ? 1.0 : 0.0);
            frob2 += diff * diff;
        }
    }
    if (sqrt(frob2) > 1e-10) __builtin_trap();

    uint64_t h = glorp_fnv1a64_init();
    for (size_t i = 0; i < n; i++) {
        h = glorp_fnv1a64_u64(h, quant_u64(x[i] * 65536.0));
    }
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = verify_golden();
    uint64_t rng = 0xfeedfacecafebeefULL;

    struct Case { size_t n; size_t k; size_t updates; };
    const Case cases[] = {
        {24, 4, 8},
        {32, 6, 8},
        {48, 8, 6},
    };

    for (const Case &cs : cases) {
        const size_t n = cs.n;
        const size_t k = cs.k;
        double *a = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
        double *lu_buf = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
        int32_t *piv = static_cast<int32_t *>(glorp_malloc(n * sizeof(int32_t)));
        double *u = static_cast<double *>(glorp_malloc(n * k * sizeof(double)));
        double *c = static_cast<double *>(glorp_malloc(k * k * sizeof(double)));
        double *v = static_cast<double *>(glorp_malloc(k * n * sizeof(double)));
        double *b = static_cast<double *>(glorp_malloc(n * sizeof(double)));
        double *x = static_cast<double *>(glorp_malloc(n * sizeof(double)));

        fill_well_conditioned_base(a, n, &rng);
        smw::DenseLU lu{0, lu_buf, piv};
        if (!lu.factor(a, n)) __builtin_trap();

        for (size_t upd = 0; upd < cs.updates; upd++) {
            for (size_t i = 0; i < n * k; i++) u[i] = next_f64(&rng) * 2.5;
            for (size_t i = 0; i < k * n; i++) v[i] = next_f64(&rng) * 2.5;
            for (size_t i = 0; i < k; i++) {
                for (size_t j = 0; j < k; j++) {
                    c[i * k + j] = (i == j) ? (2.0 + static_cast<double>(upd % 3) + 0.25 * static_cast<double>(i)) : next_f64(&rng) * 0.4;
                }
            }
            for (size_t i = 0; i < n; i++) b[i] = next_f64(&rng) * 10.0;

            if (!smw::woodbury_solve(lu, u, c, v, k, b, x)) __builtin_trap();
            double rel = smw::perturbed_residual(a, u, c, v, n, k, x, b);
            if (rel > 1e-9) __builtin_trap();

            for (size_t i = 0; i < n; i++) {
                h = glorp_fnv1a64_u64(h, quant_u64(x[i] * 4096.0));
            }
        }

        // Also perform incremental rank-1 Sherman-Morrison chain
        double *a_inv = static_cast<double *>(glorp_malloc(n * n * sizeof(double)));
        double *u1 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
        double *v1 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
        double *w1 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
        double *w2 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
        lu.invert(a_inv);
        for (size_t step = 0; step < 6; step++) {
            for (size_t i = 0; i < n; i++) {
                u1[i] = next_f64(&rng);
                v1[i] = next_f64(&rng);
            }
            if (!smw::sherman_morrison_update(a_inv, n, u1, v1, w1, w2)) __builtin_trap();
            double trace = 0.0;
            for (size_t i = 0; i < n; i++) trace += a_inv[i * n + i];
            h = glorp_fnv1a64_u64(h, quant_u64(trace * 8192.0));
        }
    }

    return h;
}
