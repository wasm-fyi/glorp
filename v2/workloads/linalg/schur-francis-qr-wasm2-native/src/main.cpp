#include "matrix.hpp"
#include "balance.hpp"
#include "hessenberg.hpp"
#include "francis_qr.hpp"
#include "schur_reorder.hpp"

void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

using namespace schur;

static double rng_unit(uint64_t* state) {
    uint64_t u = glorp_splitmix64(state) >> 11; /* 53-bit exact mantissa */
    return static_cast<double>(u) * (1.0 / 9007199254740992.0) * 2.0 - 1.0;
}

/* Case 1: Non-normal convection-diffusion operator with cross-couplings */
static DenseMatrix make_convection_diffusion(int n, uint64_t seed) {
    DenseMatrix A(n);
    uint64_t rng = seed;
    for (int i = 0; i < n; ++i) {
        A(i, i) = -2.2 + 0.14 * static_cast<double>(i - n / 2);
        if (i + 1 < n) A(i, i + 1) = 1.65;
        if (i > 0)     A(i, i - 1) = -0.55;
        if (i + 2 < n) A(i, i + 2) = 0.25;
        if (i > 1)     A(i, i - 2) = -0.15;
    }
    /* Non-symmetric low-rank feedback perturbation */
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < n; ++j) {
            A(i, j) += 0.06 * rng_unit(&rng);
        }
    }
    return A;
}

/* Case 2: Companion + rank-2 perturbed matrix (stresses exceptional shifts & bulge chasing) */
static DenseMatrix make_companion_perturbed(int n, uint64_t seed) {
    DenseMatrix A(n);
    uint64_t rng = seed;
    for (int i = 1; i < n; ++i) {
        A(i, i - 1) = 1.0;
    }
    for (int i = 0; i < n; ++i) {
        A(i, n - 1) = -0.35 * rng_unit(&rng) - (i == 0 ? 0.65 : 0.0);
    }
    /* Add mild dense coupling so Hessenberg reduction is also nontrivial */
    for (int i = 0; i < n; ++i) {
        int j = (i * 7 + 3) % n;
        A(i, j) += 0.18 * rng_unit(&rng);
    }
    return A;
}

/* Case 3: Damped gyroscopic coupled oscillator (rich 2x2 complex blocks & stable/unstable split) */
static DenseMatrix make_gyroscopic_system(int n, uint64_t seed) {
    DenseMatrix A(n);
    uint64_t rng = seed;
    for (int i = 0; i < n; ++i) {
        double damp = (i % 3 == 0) ? 0.45 : -0.65;
        A(i, i) = damp + 0.03 * static_cast<double>(i % 7 - 3);
        for (int j = i + 1; j < n; ++j) {
            double skew = (0.4 + 0.35 * rng_unit(&rng)) / (1.0 + 0.35 * static_cast<double>(j - i));
            double sym  = 0.08 * rng_unit(&rng) / (1.0 + 0.25 * static_cast<double>(j - i));
            A(i, j) = sym + skew;
            A(j, i) = sym - skew;
        }
    }
    return A;
}

/* Case 4: Unbalanced multi-scale system with isolated eigenvalues (tests DGEBAL + DGEBAK) */
static DenseMatrix make_unbalanced_multiscale(int n, uint64_t seed) {
    DenseMatrix A(n);
    uint64_t rng = seed;
    /* Create 2 isolated top-left rows/cols and 2 isolated bottom-right rows/cols after shuffling */
    for (int i = 2; i < n - 2; ++i) {
        for (int j = 2; j < n - 2; ++j) {
            A(i, j) = 0.5 * rng_unit(&rng);
        }
        A(i, i) += ((i & 1) ? -1.4 : 0.9);
    }
    A(0, 0) = -3.25;
    A(1, 1) = 2.75;
    A(n - 2, n - 2) = -1.5;
    A(n - 1, n - 1) = 4.125;
    for (int j = 2; j < n; ++j) {
        A(0, j) = 0.25 * rng_unit(&rng);
        A(1, j) = -0.25 * rng_unit(&rng);
    }
    for (int i = 0; i < n - 2; ++i) {
        A(i, n - 2) = 0.25 * rng_unit(&rng);
        A(i, n - 1) = 0.25 * rng_unit(&rng);
    }
    /* Apply severe diagonal similarity scaling (powers of 2 from 2^-8 to 2^+8) */
    for (int i = 2; i < n - 2; ++i) {
        int exp = (i % 9) - 4; /* -4..+4 -> scale 2^(2*exp) = 2^-8 .. 2^+8 */
        double s = 1.0;
        if (exp > 0) {
            for (int k = 0; k < 2 * exp; ++k) s *= 2.0;
        } else {
            for (int k = 0; k < -2 * exp; ++k) s *= 0.5;
        }
        double inv_s = 1.0 / s;
        for (int j = 0; j < n; ++j) A(i, j) *= s;
        for (int r = 0; r < n; ++r) A(r, i) *= inv_s;
    }
    /* Permute row/col 0 <-> 10 and n-1 <-> 17 so DGEBAL must discover isolated rows/cols */
    auto perm_swap = [&](int p, int q) {
        for (int k = 0; k < n; ++k) {
            double t = A(p, k); A(p, k) = A(q, k); A(q, k) = t;
        }
        for (int k = 0; k < n; ++k) {
            double t = A(k, p); A(k, p) = A(k, q); A(k, q) = t;
        }
    };
    perm_swap(0, 10);
    perm_swap(n - 1, 17);
    return A;
}

static void sort_eigenvalues(int n, double* wr, double* wi) {
    for (int i = 1; i < n; ++i) {
        double kr = wr[i], ki = wi[i];
        int j = i - 1;
        while (j >= 0 && (wr[j] > kr || (wr[j] == kr && wi[j] > ki))) {
            wr[j + 1] = wr[j];
            wi[j + 1] = wi[j];
            j--;
        }
        wr[j + 1] = kr;
        wi[j + 1] = ki;
    }
}

static uint64_t run_schur_pipeline(
    const DenseMatrix& A_orig,
    bool do_permute,
    bool do_scale,
    bool do_reorder,
    uint64_t hash
) {
    int n = A_orig.n;
    DenseMatrix A_work = A_orig;
    BalanceResult bal = balance_matrix(A_work, do_permute, do_scale);
    DenseMatrix A_bal = A_work; /* save balanced matrix for exact residual check */

    DenseMatrix Q;
    reduce_to_hessenberg(A_work, Q, bal.ilo, bal.ihi);

    SchurStats qstats;
    francis_double_shift_qr(A_work, Q, bal.ilo, bal.ihi, qstats);

    ReorderStats rstats;
    if (do_reorder) {
        rstats = reorder_stable_subspace(A_work, Q);
    }

    /* Verification residuals */
    double res_schur = schur_residual(A_bal, Q, A_work);
    double res_orth  = orthogonality_residual(Q);
    double res_sub   = do_reorder ? invariant_subspace_residual(A_bal, Q, A_work, rstats.stable_dim) : 0.0;

    int pass_flags = 0;
    if (qstats.converged) pass_flags |= 1;
    if (res_schur < 1e-10) pass_flags |= 2;
    if (res_orth < 1e-10) pass_flags |= 4;
    if (!do_reorder || (rstats.quasi_tri_ok && res_sub < 1e-10)) pass_flags |= 8;

    /* Verify backtransform_vectors when balancing was active */
    if (do_permute || do_scale) {
        DenseMatrix V = Q;
        backtransform_vectors(bal, do_scale, V);
        /* Verify A_orig * V == V * T */
        DenseMatrix AV = matmul(A_orig, V);
        DenseMatrix VT = matmul(V, A_work);
        double err2 = 0.0;
        double av2 = 0.0;
        for (int i = 0; i < n * n; ++i) {
            double d = AV.data[i] - VT.data[i];
            err2 += d * d;
            av2 += AV.data[i] * AV.data[i];
        }
        double rel = sqrt(err2) / dmax(sqrt(av2), kEps);
        if (rel < 1e-9) pass_flags |= 16;
    } else {
        pass_flags |= 16;
    }

    double* wr = static_cast<double*>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double* wi = static_cast<double*>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    extract_eigenvalues(A_work, wr, wi);
    sort_eigenvalues(n, wr, wi);

    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(n));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(pass_flags));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(bal.ilo));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(bal.ihi));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(bal.n_perms));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(bal.n_scales));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(qstats.total_iters));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(qstats.deflations_1x1));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(qstats.deflations_2x2));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(rstats.stable_dim));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(rstats.n_swaps));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(rstats.blocks_1x1));
    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(rstats.blocks_2x2));

    /* Hash exact IEEE-754 sorted eigenvalues and canonical Schur diagonal/superdiagonal */
    for (int i = 0; i < n; ++i) {
        hash = hash_f64_canonical(hash, wr[i]);
        hash = hash_f64_canonical(hash, wi[i]);
    }
    hash = hash_f64_canonical(hash, A_work.trace());
    hash = hash_f64_canonical(hash, A_work.frob_norm());
    /* Hash leading invariant subspace projector P_s = Z_s * Z_s^T (sign-invariant) */
    if (do_reorder && rstats.stable_dim > 0) {
        double psum = 0.0;
        for (int i = 0; i < n; ++i) {
            double diag_p = 0.0;
            for (int k = 0; k < rstats.stable_dim; ++k) {
                diag_p += Q(i, k) * Q(i, k);
            }
            psum += diag_p * static_cast<double>(i + 1);
            hash = hash_f64_canonical(hash, diag_p);
        }
        hash = hash_f64_canonical(hash, psum);
    }

    glorp_free(wi);
    glorp_free(wr);
    return hash;
}

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t hash = glorp_fnv1a64_init();

    /* 1. 40x40 non-normal convection-diffusion operator */
    {
        DenseMatrix A = make_convection_diffusion(40, 0x5C400001ULL);
        hash = run_schur_pipeline(A, true, false, true, hash);
    }

    /* 2. 36x36 companion + perturbed matrix */
    {
        DenseMatrix A = make_companion_perturbed(36, 0x5C400002ULL);
        hash = run_schur_pipeline(A, false, false, true, hash);
    }

    /* 3. 44x44 damped gyroscopic coupled oscillator */
    {
        DenseMatrix A = make_gyroscopic_system(44, 0x5C400003ULL);
        hash = run_schur_pipeline(A, true, false, true, hash);
    }

    /* 4. 32x32 unbalanced multi-scale matrix with isolated rows/cols */
    {
        DenseMatrix A = make_unbalanced_multiscale(32, 0x5C400004ULL);
        hash = run_schur_pipeline(A, true, true, true, hash);
    }

    return hash;
}
