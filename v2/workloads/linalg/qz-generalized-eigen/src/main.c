#include "qz_types.h"

/*
 * Moler-Stewart QZ Generalized Schur & Eigenvector Benchmark Suite (Wasm 2.0)
 *
 * Solves 3 distinct generalized eigenvalue problems A*x = lambda*B*x:
 *   1. N = 22 Structural Dynamics stiffness-mass pencil (K, M) (real spectrum)
 *   2. N = 26 Non-symmetric gyroscopic/aeroelastic flutter pencil (real + complex conjugate pairs)
 *   3. N = 18 Rank-deficient B pencil (explicit infinite eigenvalue deflation test)
 */

static double rand_uniform(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 11;
    return (double)u * (2.0 / 9007199254740992.0) - 1.0;
}

static uint64_t hash_double_quantized(uint64_t h, double v) {
    if (isnan(v) || isinf(v)) return glorp_fnv1a64_u64(h, 0x7ff8000000000000ULL);
    if (v > 1e9) v = 1e9;
    if (v < -1e9) v = -1e9;
    int64_t q = (int64_t)(v * 1e6);
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

static QzPencil alloc_pencil(int n) {
    QzPencil p;
    size_t nn = (size_t)n * (size_t)n;
    p.n = n;
    p.A = (double *)glorp_malloc(nn * sizeof(double));
    p.B = (double *)glorp_malloc(nn * sizeof(double));
    p.Q = (double *)glorp_malloc(nn * sizeof(double));
    p.Z = (double *)glorp_malloc(nn * sizeof(double));
    p.alpha_r = (double *)glorp_malloc((size_t)n * sizeof(double));
    p.alpha_i = (double *)glorp_malloc((size_t)n * sizeof(double));
    p.beta = (double *)glorp_malloc((size_t)n * sizeof(double));
    p.block_tag = (int8_t *)glorp_calloc((size_t)n, sizeof(int8_t));
    p.VR_re = (double *)glorp_calloc(nn, sizeof(double));
    p.VR_im = (double *)glorp_calloc(nn, sizeof(double));
    p.total_iters = 0;
    p.deflations_inf = 0;
    p.complex_pairs = 0;
    return p;
}

static uint64_t solve_and_verify_pencil(QzPencil *p, uint64_t h) {
    int n = p->n;
    size_t bytes = (size_t)n * (size_t)n * sizeof(double);
    double *A_orig = (double *)glorp_malloc(bytes);
    double *B_orig = (double *)glorp_malloc(bytes);
    memcpy(A_orig, p->A, bytes);
    memcpy(B_orig, p->B, bytes);

    /* Stage 1: Hessenberg-Triangular Reduction */
    qz_hessenberg_triangular(p);

    /* Stage 2: Moler-Stewart Implicit Double-Shift QZ Bulge Chasing */
    qz_schur_iterate(p);

    /* Stage 3: Deflated Generalized Eigenvector Back-Substitution & Verification */
    double max_eig_res = qz_compute_eigenvectors(p, A_orig, B_orig);

    /* Verify orthogonal equivalences and Q/Z orthogonality */
    double eq_a = qz_schur_equiv_error(A_orig, p->Q, p->Z, p->A, n);
    double eq_b = qz_schur_equiv_error(B_orig, p->Q, p->Z, p->B, n);
    double ortho_q = qz_ortho_error(p->Q, n);
    double ortho_z = qz_ortho_error(p->Z, n);

    /* Order-invariant spectral checksums: sum of finite Re(lambda), sum of |lambda|^2, count of inf */
    double sum_re = 0.0;
    double sum_abs2 = 0.0;
    double sum_im_abs = 0.0;
    int inf_count = 0;
    for (int i = 0; i < n; i++) {
        if (fabs(p->beta[i]) < 1e-10) {
            inf_count++;
        } else {
            double lr = p->alpha_r[i] / p->beta[i];
            double li = p->alpha_i[i] / p->beta[i];
            sum_re += lr;
            sum_abs2 += lr * lr + li * li;
            sum_im_abs += fabs(li);
        }
    }

    /* Enforce mathematical convergence & accuracy of QZ Schur decomposition and eigenvectors */
    int residuals_ok = (eq_a < 1e-8 && eq_b < 1e-8 && ortho_q < 1e-9 && ortho_z < 1e-9 && max_eig_res < 1e-7) ? 1 : 0;
    if (!residuals_ok) __builtin_trap();
    h = glorp_fnv1a64_u64(h, (uint64_t)residuals_ok);
    h = glorp_fnv1a64_u64(h, (uint64_t)p->total_iters);
    h = glorp_fnv1a64_u64(h, (uint64_t)p->complex_pairs);
    h = glorp_fnv1a64_u64(h, (uint64_t)inf_count);
    h = hash_double_quantized(h, sum_re);
    h = hash_double_quantized(h, sum_abs2);
    h = hash_double_quantized(h, sum_im_abs);
    /* Quantize residuals at coarse log-bucket or capped micro-scale so tiny noise stays bit-exact */
    h = hash_double_quantized(h, eq_a * 1e6);
    h = hash_double_quantized(h, eq_b * 1e6);
    h = hash_double_quantized(h, max_eig_res * 1e6);
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x515a5f656967656eULL; /* "QZ_eigen" */
    uint64_t h = glorp_fnv1a64_init();

    /* -----------------------------------------------------------------------
     * Case 1: N = 22 Structural Dynamics Stiffness-Mass Pencil (K, M)
     * ----------------------------------------------------------------------- */
    {
        int n = 22;
        QzPencil p = alloc_pencil(n);
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                double dist = (double)((i > j) ? (i - j) : (j - i));
                double k_val = 0.0;
                double m_val = 0.0;
                if (i == j) {
                    k_val = 4.0 + 0.15 * (double)i;
                    m_val = 1.6 + 0.05 * (double)(i % 5);
                } else if (dist == 1.0) {
                    k_val = -1.45;
                    m_val = 0.25;
                } else if (dist == 2.0) {
                    k_val = 0.22;
                    m_val = 0.04;
                } else {
                    k_val = 0.03 / (1.0 + dist);
                    m_val = 0.01 / (1.0 + dist * dist);
                }
                QZ_AT(p.A, n, i, j) = k_val;
                QZ_AT(p.B, n, i, j) = m_val;
            }
        }
        h = solve_and_verify_pencil(&p, h);
    }

    /* -----------------------------------------------------------------------
     * Case 2: N = 26 Non-symmetric Gyroscopic / Aeroelastic Flutter Pencil
     * ----------------------------------------------------------------------- */
    {
        int n = 26;
        QzPencil p = alloc_pencil(n);
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                double a_val = 0.35 * rand_uniform(&rng);
                double b_val = 0.12 * rand_uniform(&rng);
                if (i == j) {
                    a_val += 2.2 + 0.1 * (double)i;
                    b_val += 2.5;
                } else if (j == i + 1) {
                    a_val += 1.35; /* Skew-symmetric gyroscopic coupling -> complex conjugate pairs */
                    b_val += 0.2;
                } else if (i == j + 1) {
                    a_val -= 1.35;
                    b_val -= 0.1;
                }
                QZ_AT(p.A, n, i, j) = a_val;
                QZ_AT(p.B, n, i, j) = b_val;
            }
        }
        h = solve_and_verify_pencil(&p, h);
    }

    /* -----------------------------------------------------------------------
     * Case 3: N = 18 Singular / Rank-Deficient B Pencil (Infinite Eigenvalues)
     * ----------------------------------------------------------------------- */
    {
        int n = 18;
        QzPencil p = alloc_pencil(n);
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                double a_val = 0.3 * rand_uniform(&rng);
                if (i == j) a_val += 3.0 + 0.2 * (double)i;
                else if (j == i + 1) a_val += 0.7;
                else if (i == j + 1) a_val -= 0.5;
                QZ_AT(p.A, n, i, j) = a_val;

                /* Make last 2 rows of B linear combinations of earlier rows (rank n-2 => 2 inf eigenvalues) */
                double b_val = 0.08 * rand_uniform(&rng);
                if (i == j) b_val += 2.0;
                QZ_AT(p.B, n, i, j) = b_val;
            }
        }
        /* Impose exact rank-2 deficiency on B via rows n-2 and n-1 */
        for (int j = 0; j < n; j++) {
            QZ_AT(p.B, n, n - 2, j) = 0.6 * QZ_AT(p.B, n, 0, j) - 0.4 * QZ_AT(p.B, n, 3, j);
            QZ_AT(p.B, n, n - 1, j) = 0.5 * QZ_AT(p.B, n, 1, j) + 0.3 * QZ_AT(p.B, n, 4, j);
        }
        h = solve_and_verify_pencil(&p, h);
    }

    return h;
}
