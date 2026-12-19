#include "lobpcg.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static uint64_t quantize_f64(double v, double scale) {
    double scaled = v * scale;
    int64_t q = (scaled >= 0.0) ? (int64_t)(scaled + 0.5) : (int64_t)(scaled - 0.5);
    return (uint64_t)q;
}

static uint64_t hash_result(uint64_t h, const LobpcgResult *res, uint64_t xxh_seed) {
    h = glorp_fnv1a64_u64(h, (uint64_t)res->iters);
    h = glorp_fnv1a64_u64(h, (uint64_t)res->active_p);
    h = glorp_fnv1a64_u64(h, (uint64_t)res->ortho_recoveries);

    for (int c = 0; c < res->k; c++) {
        /* Verify monotone sorted eigenvalues and tight residual convergence */
        if (c > 0 && res->eigvals[c] + 1e-10 < res->eigvals[c - 1]) {
            __builtin_trap();
        }
        if (!(res->residuals[c] < 1e-5)) {
            __builtin_trap();
        }
        h = glorp_fnv1a64_u64(h, quantize_f64(res->eigvals[c], 1e8));
    }

    /* Verify orthonormality ||X^T X - I||_F < 1e-10 */
    double G[64];
    block_gram(res->eigvecs, res->eigvecs, G, res->n, res->k, res->k);
    double err2 = 0.0;
    for (int i = 0; i < res->k; i++) {
        for (int j = 0; j < res->k; j++) {
            double d = G[i * res->k + j] - (i == j ? 1.0 : 0.0);
            err2 += d * d;
        }
    }
    if (!(sqrt(err2) < 1e-9)) {
        __builtin_trap();
    }

    /* Canonicalize eigenvector sign (largest-magnitude component positive) before hashing */
    int n = res->n;
    int k = res->k;
    int64_t *qvec = (int64_t *)glorp_malloc((size_t)n * (size_t)k * sizeof(int64_t));
    for (int c = 0; c < k; c++) {
        const double *col = res->eigvecs + (size_t)c * (size_t)n;
        int max_i = 0;
        double max_a = 0.0;
        for (int i = 0; i < n; i++) {
            double a = fabs(col[i]);
            if (a > max_a) { max_a = a; max_i = i; }
        }
        double sgn = (col[max_i] < 0.0) ? -1.0 : 1.0;
        for (int i = 0; i < n; i++) {
            double v = sgn * col[i] * 1e6;
            qvec[(size_t)c * (size_t)n + (size_t)i] =
                (v >= 0.0) ? (int64_t)(v + 0.5) : (int64_t)(v - 0.5);
        }
    }
    uint64_t xh = (uint64_t)XXH64(qvec, (size_t)n * (size_t)k * sizeof(int64_t), (XXH64_hash_t)xxh_seed);
    return glorp_fnv1a64_u64(h, xh);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    exn_chol_reset();

    uint64_t h = glorp_fnv1a64_init();

    /* Case 1: 2D variable-stiffness 9-point FEM Laplacian (16x16 = 256 unknowns, k=4 eigenpairs) */
    CsrMatrix *A1 = build_fem_2d_csr(16, 16);
    LobpcgResult r1 = run_lobpcg(A1, 4, 96, 1e-7, 0x123456789ABCDEF0ULL);
    h = hash_result(h, &r1, 0x101ULL);

    /* Case 2: 3D anisotropic 7-point SPD stiffness matrix (8x8x8 = 512 unknowns, k=4 eigenpairs) */
    CsrMatrix *A2 = build_aniso_3d_csr(8, 8, 8);
    LobpcgResult r2 = run_lobpcg(A2, 4, 96, 1e-7, 0x0FEDCBA987654321ULL);
    h = hash_result(h, &r2, 0x202ULL);

    /* Exercise Wasm 3.0 exception recovery on an intentionally rank-deficient Gram diagonal */
    double bad_diag[4] = { 1.0, 0.85, 1e-16, 0.4 };
    if (exn_chol_verify(bad_diag, 4) != -1) {
        __builtin_trap();
    }
    h = glorp_fnv1a64_u64(h, (uint64_t)exn_chol_recovery_count());

    return h;
}
