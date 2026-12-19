#include "glorp_shim.h"
#include "mgs.h"
#include <math.h>
#include <stdint.h>

static uint64_t quantize_hash(uint64_t h, double v, double scale) {
    double clean = (v == 0.0) ? 0.0 : v;
    double scaled = clean * scale;
    if (scaled > 9.0e15) scaled = 9.0e15;
    if (scaled < -9.0e15) scaled = -9.0e15;
    int64_t q = (int64_t)(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

static double rand_signed(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 11;
    return 2.0 * ((double)u * (1.0 / 9007199254740992.0)) - 1.0;
}

/* Builds an ill-conditioned Krylov basis [v, Mv, M^2 v, ...] in column-major order. */
static void build_krylov_basis(double *A, size_t m, size_t n, uint64_t *rng) {
    double *diag = (double *)glorp_malloc(m * sizeof(double));
    double *off = (double *)glorp_malloc(m * sizeof(double));
    for (size_t i = 0; i < m; i++) {
        diag[i] = 0.35 + 1.15 * ((double)i / (double)(m - 1));
        off[i] = 0.04 * rand_signed(rng);
        A[i] = rand_signed(rng);
    }
    /* Normalize column 0 */
    double n0 = 0.0;
    for (size_t i = 0; i < m; i++) n0 += A[i] * A[i];
    n0 = sqrt(n0);
    for (size_t i = 0; i < m; i++) A[i] /= n0;

    for (size_t k = 1; k < n; k++) {
        const double *prev = A + (k - 1) * m;
        double *cur = A + k * m;
        double nrm2 = 0.0;
        for (size_t i = 0; i < m; i++) {
            double left = (i > 0) ? off[i - 1] * prev[i - 1] : 0.0;
            double right = (i + 1 < m) ? off[i] * prev[i + 1] : 0.0;
            double val = diag[i] * prev[i] + left + right;
            cur[i] = val;
            nrm2 += val * val;
        }
        double inv = 1.0 / sqrt(nrm2);
        for (size_t i = 0; i < m; i++) cur[i] *= inv;
    }
}

/* Builds a Lauchli-style near-collinear matrix with epsilon ~ 1e-6. */
static void build_lauchli_basis(double *A, size_t m, size_t n, uint64_t *rng) {
    for (size_t j = 0; j < n; j++) {
        double *col = A + j * m;
        for (size_t i = 0; i < m; i++) {
            col[i] = (i == 0) ? 1.0 : ((i == j + 1) ? 1.0e-5 : 1.0e-6 * rand_signed(rng));
        }
    }
}

static uint64_t run_qr_case(const double *A, size_t m, size_t n, const double *b, uint64_t acc) {
    double *Q1 = (double *)glorp_malloc(m * n * sizeof(double));
    double *R1 = (double *)glorp_malloc(n * n * sizeof(double));
    double *Q2 = (double *)glorp_malloc(m * n * sizeof(double));
    double *R2 = (double *)glorp_malloc(n * n * sizeof(double));
    double *x = (double *)glorp_malloc(n * sizeof(double));
    double *work = (double *)glorp_malloc(n * sizeof(double));
    if (!Q1 || !R1 || !Q2 || !R2 || !x || !work) return 0xDEAD700000000001ULL;

    QrMetrics m1, m2;
    mgs_factor(A, m, n, 1, Q1, R1);
    mgs_solve_lstsq(Q1, R1, m, n, b, x, work);
    mgs_verify(A, Q1, R1, m, n, b, x, &m1);

    mgs_factor(A, m, n, 2, Q2, R2);
    mgs_solve_lstsq(Q2, R2, m, n, b, x, work);
    mgs_verify(A, Q2, R2, m, n, b, x, &m2);

    /* Two-pass MGS must restore full orthogonality and factorization accuracy */
    if (m2.ortho_loss > 1.0e-13 || m2.fact_residual > 1.0e-13) {
        return 0xDEAD700000000002ULL;
    }

    uint64_t h = acc;
    h = quantize_hash(h, m1.ortho_loss, 1.0e14);
    h = quantize_hash(h, m2.ortho_loss, 1.0e15);
    h = quantize_hash(h, m2.fact_residual, 1.0e15);
    h = quantize_hash(h, m2.normal_residual, 1.0e10);

    for (size_t j = 0; j < n; j++) {
        h = quantize_hash(h, R2[j * n + j], 1.0e6);
        h = quantize_hash(h, x[j], 1.0e6);
    }
    for (size_t i = 0; i < m * n; i += 17) {
        h = quantize_hash(h, Q2[i], 1.0e6);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x4D47533251525445ULL;
    uint64_t acc = glorp_fnv1a64_init();

    {
        const size_t m = 64, n = 24;
        double *A = (double *)glorp_malloc(m * n * sizeof(double));
        double *b = (double *)glorp_malloc(m * sizeof(double));
        build_krylov_basis(A, m, n, &rng);
        for (size_t i = 0; i < m; i++) b[i] = rand_signed(&rng);
        acc = run_qr_case(A, m, n, b, acc);
        if ((acc >> 32) == 0xDEAD7000ULL) return acc;
    }

    {
        const size_t m = 48, n = 20;
        double *A = (double *)glorp_malloc(m * n * sizeof(double));
        double *b = (double *)glorp_malloc(m * sizeof(double));
        build_lauchli_basis(A, m, n, &rng);
        for (size_t i = 0; i < m; i++) b[i] = rand_signed(&rng);
        acc = run_qr_case(A, m, n, b, acc);
        if ((acc >> 32) == 0xDEAD7000ULL) return acc;
    }

    return acc;
}
