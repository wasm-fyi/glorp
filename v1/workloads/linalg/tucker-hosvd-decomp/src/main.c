#include "tensor.h"
#include "svd.h"
#include "hosvd.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

static inline double abs_d(double v) { return v < 0.0 ? -v : v; }

static inline uint64_t quant_u64(double v) {
    return (uint64_t)(int64_t)(v >= 0.0 ? v + 0.5 : v - 0.5);
}

static inline double next_f64(uint64_t *rng) {
    uint64_t bits = glorp_splitmix64(rng) >> 11;
    return (double)bits * (1.0 / 9007199254740992.0) - 0.5;
}

/// Builds a synthetic low-multilinear-rank 3D or 4D tensor with optional smooth/noisy perturbation.
static Tensor build_tucker_tensor(
    size_t ndim,
    const size_t *dims,
    const size_t *core_ranks,
    double noise_amp,
    uint64_t *rng)
{
    Tensor t = tensor_alloc(ndim, core_ranks);
    for (size_t i = 0; i < t.numel; i++) {
        t.data[i] = next_f64(rng) * 4.0;
    }

    for (size_t mode = 0; mode < ndim; mode++) {
        size_t m = dims[mode];
        size_t r = core_ranks[mode];
        double *fac = (double *)glorp_malloc(m * r * sizeof(double));
        for (size_t i = 0; i < m * r; i++) {
            fac[i] = next_f64(rng) * 2.0;
        }
        Tensor next = tensor_ttm(&t, mode, fac, m);
        glorp_free(fac);
        glorp_free(t.data);
        t = next;
    }

    if (noise_amp > 0.0) {
        for (size_t i = 0; i < t.numel; i++) {
            t.data[i] += noise_amp * next_f64(rng);
        }
    }
    return t;
}

static uint64_t verify_golden(void) {
    uint64_t rng = 0xabcdef0123456789ULL;
    const size_t dims[3] = {8, 7, 6};
    const size_t ranks[3] = {2, 2, 2};
    Tensor x = build_tucker_tensor(3, dims, ranks, 0.0, &rng);

    TuckerDecomp td = st_hosvd_fixed_rank(&x, ranks);
    if (td.max_ortho_err > 1e-11) __builtin_trap();

    Tensor x_hat = tucker_reconstruct(&td);
    double err_sq = tensor_diff_sq(&x, &x_hat);
    double x_norm = tensor_frob_norm(&x);
    double rel = sqrt(err_sq) / (x_norm > 0.0 ? x_norm : 1.0);
    if (rel > 1e-11) __builtin_trap();

    // Verify Pythagorean identity: ||X - X_hat||_F^2 == discarded_sq
    if (abs_d(err_sq - td.discarded_sq) > 1e-10 * (x_norm * x_norm + 1.0)) __builtin_trap();

    uint64_t h = glorp_fnv1a64_init();
    for (size_t i = 0; i < td.core.numel; i++) {
        h = glorp_fnv1a64_u64(h, quant_u64(abs_d(td.core.data[i]) * 4096.0));
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = verify_golden();
    uint64_t rng = 0x0f1e2d3c4b5a6978ULL;

    struct Case {
        size_t ndim;
        size_t dims[4];
        size_t true_ranks[4];
        size_t trunc_ranks[4];
        double noise;
    };

    const struct Case cases[] = {
        {3, {16, 14, 12, 1}, {4, 3, 3, 1}, {4, 3, 3, 1}, 0.05},
        {3, {20, 18, 16, 1}, {5, 4, 4, 1}, {4, 3, 3, 1}, 0.08},
        {4, {10, 9, 8, 7},   {3, 3, 2, 2}, {3, 3, 2, 2}, 0.04},
    };

    for (size_t c = 0; c < sizeof(cases) / sizeof(cases[0]); c++) {
        const struct Case *cs = &cases[c];
        Tensor x = build_tucker_tensor(cs->ndim, cs->dims, cs->true_ranks, cs->noise, &rng);
        TuckerDecomp td = st_hosvd_fixed_rank(&x, cs->trunc_ranks);
        if (td.max_ortho_err > 1e-10) __builtin_trap();

        Tensor x_hat = tucker_reconstruct(&td);
        double err_sq = tensor_diff_sq(&x, &x_hat);
        double x_norm = tensor_frob_norm(&x);

        // Exact ST-HOSVD orthogonal projection error identity check
        if (abs_d(err_sq - td.discarded_sq) > 1e-9 * (x_norm * x_norm + 1.0)) __builtin_trap();

        h = glorp_fnv1a64_u64(h, td.core.numel);
        h = glorp_fnv1a64_u64(h, quant_u64(sqrt(err_sq) * 8192.0));
        h = glorp_fnv1a64_u64(h, quant_u64(tensor_frob_norm(&td.core) * 8192.0));

        for (size_t i = 0; i < td.core.numel; i += 3) {
            h = glorp_fnv1a64_u64(h, quant_u64(abs_d(td.core.data[i]) * 2048.0));
        }
    }

    return h;
}
