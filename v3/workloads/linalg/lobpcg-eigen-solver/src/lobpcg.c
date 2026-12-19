#include "lobpcg.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

/* Two-pass Classical Gram-Schmidt orthogonalizing candidate vector v against m columns of S,
 * updating Av alongside v if coeffs are kept, returning post-orthogonalization norm.
 */
static double ortho_append_col(
    double *S,
    double *AS,
    int n,
    int m,
    const double *cand,
    const double *Acand
) {
    double *dst = S + (size_t)m * (size_t)n;
    double *Adst = AS + (size_t)m * (size_t)n;
    memcpy(dst, cand, (size_t)n * sizeof(double));
    memcpy(Adst, Acand, (size_t)n * sizeof(double));

    double coeffs[24];
    for (int pass = 0; pass < 2; pass++) {
        for (int j = 0; j < m; j++) {
            const double *sj = S + (size_t)j * (size_t)n;
            double dot = 0.0;
            for (int r = 0; r < n; r++) dot += sj[r] * dst[r];
            coeffs[j] = dot;
        }
        for (int j = 0; j < m; j++) {
            double c = coeffs[j];
            if (c == 0.0) continue;
            const double *sj = S + (size_t)j * (size_t)n;
            const double *Asj = AS + (size_t)j * (size_t)n;
            for (int r = 0; r < n; r++) {
                dst[r] -= c * sj[r];
                Adst[r] -= c * Asj[r];
            }
        }
    }

    double nrm2 = 0.0;
    for (int r = 0; r < n; r++) nrm2 += dst[r] * dst[r];
    double nrm = sqrt(nrm2);
    if (nrm > 1e-11) {
        double inv = 1.0 / nrm;
        for (int r = 0; r < n; r++) {
            dst[r] *= inv;
            Adst[r] *= inv;
        }
    }
    return nrm;
}

LobpcgResult run_lobpcg(const CsrMatrix *A, int k, int max_iters, double tol, uint64_t seed) {
    int n = A->n;
    size_t nk = (size_t)n * (size_t)k;
    size_t n3k = (size_t)n * (size_t)(3 * k);

    /* 3-block Rayleigh-Ritz workspace S = [X | W | P] and AS = [AX | AW | AP] */
    double *S = (double *)glorp_malloc(n3k * sizeof(double));
    double *AS = (double *)glorp_malloc(n3k * sizeof(double));
    double *R = (double *)glorp_malloc(nk * sizeof(double));
    double *W = (double *)glorp_malloc(nk * sizeof(double));
    double *AW = (double *)glorp_malloc(nk * sizeof(double));
    double *P = (double *)glorp_malloc(nk * sizeof(double));
    double *AP = (double *)glorp_malloc(nk * sizeof(double));
    double *X_next = (double *)glorp_malloc(nk * sizeof(double));
    double *AX_next = (double *)glorp_malloc(nk * sizeof(double));
    double *P_next = (double *)glorp_malloc(nk * sizeof(double));
    double *AP_next = (double *)glorp_malloc(nk * sizeof(double));

    double *X = S;
    double *AX = AS;

    double *eigvals = (double *)glorp_malloc((size_t)k * sizeof(double));
    double *residuals = (double *)glorp_malloc((size_t)k * sizeof(double));

    /* Deterministic orthonormal initial subspace X */
    uint64_t rng = seed;
    for (int c = 0; c < k; c++) {
        for (int i = 0; i < n; i++) {
            double r = (double)(glorp_splitmix64(&rng) & 0xFFFFULL) / 65535.0 - 0.5;
            double low = sin((double)(c + 1) * 3.14159265 * (double)(i + 1) / (double)(n + 1));
            X[(size_t)c * (size_t)n + (size_t)i] = 0.65 * low + 0.35 * r;
        }
    }
    ortho_block_cholesky(X, n, k);
    csr_spmm(A, X, AX, k);

    /* Initial Rayleigh-Ritz on X */
    {
        double H0[64], V0[64], eig0[8];
        block_gram(X, AX, H0, n, k, k);
        jacobi_sym_eig(H0, V0, eig0, k);
        block_lincomb(X, V0, X_next, n, k, k);
        block_lincomb(AX, V0, AX_next, n, k, k);
        memcpy(X, X_next, nk * sizeof(double));
        memcpy(AX, AX_next, nk * sizeof(double));
        for (int c = 0; c < k; c++) eigvals[c] = eig0[c];
    }

    int has_p = 0;
    int iters_done = 0;
    int active_p_steps = 0;

    for (int iter = 0; iter < max_iters; iter++) {
        iters_done = iter + 1;

        /* 1. Compute residuals R = AX - X * diag(eigvals) */
        double max_rel_res = 0.0;
        for (int c = 0; c < k; c++) {
            const double *xc = X + (size_t)c * (size_t)n;
            const double *axc = AX + (size_t)c * (size_t)n;
            double *rc = R + (size_t)c * (size_t)n;
            double lam = eigvals[c];
            double rn2 = 0.0;
            for (int i = 0; i < n; i++) {
                double diff = axc[i] - lam * xc[i];
                rc[i] = diff;
                rn2 += diff * diff;
            }
            double rel = sqrt(rn2) / (fabs(lam) > 1.0 ? fabs(lam) : 1.0);
            residuals[c] = rel;
            if (rel > max_rel_res) max_rel_res = rel;
        }
        if (max_rel_res < tol) break;

        /* 2. Apply SSOR preconditioner W = M^{-1} R and compute AW = A * W */
        csr_ssor_precond(A, R, W, k, 1.35, 2);
        csr_spmm(A, W, AW, k);

        /* 3. Assemble orthonormal trial basis S = [X | active W | active P] */
        int m = k;
        for (int c = 0; c < k; c++) {
            if (residuals[c] < tol * 0.1) continue;
            double nrm = ortho_append_col(
                S, AS, n, m,
                W + (size_t)c * (size_t)n,
                AW + (size_t)c * (size_t)n
            );
            if (nrm > 1e-11) m++;
        }
        if (has_p) {
            for (int c = 0; c < k; c++) {
                if (residuals[c] < tol * 0.1) continue;
                double nrm = ortho_append_col(
                    S, AS, n, m,
                    P + (size_t)c * (size_t)n,
                    AP + (size_t)c * (size_t)n
                );
                if (nrm > 1e-11) m++;
            }
        }
        if (m == k) break;

        double G[576], H[576], L[576], V[576], rr_eigs[24], Y[576];
        block_gram(S, S, G, n, m, m);
        int chol_ok = cholesky_factor(G, L, m);
        if (chol_ok < 0) {
            m = k;
            break;
        }

        block_gram(S, AS, H, n, m, m);
        tri_solve_lower_left(L, H, m);
        jacobi_sym_eig(H, V, rr_eigs, m);

        /* Recover Y = L^{-T} * V[:, 0..k-1] */
        for (int r = 0; r < m; r++) {
            for (int c = 0; c < k; c++) {
                Y[r * k + c] = V[r * m + c];
            }
        }
        tri_solve_lower_T(L, Y, m, k);

        /* 4. Update X_next = S * Y and AX_next = AS * Y */
        block_lincomb(S, Y, X_next, n, m, k);
        block_lincomb(AS, Y, AX_next, n, m, k);

        /* 5. Update conjugate search block P_next = S[k..] * Y[k..] */
        int sub_m = m - k;
        block_lincomb(S + nk, Y + k * k, P_next, n, sub_m, k);
        block_lincomb(AS + nk, Y + k * k, AP_next, n, sub_m, k);

        memcpy(X, X_next, nk * sizeof(double));
        memcpy(AX, AX_next, nk * sizeof(double));
        memcpy(P, P_next, nk * sizeof(double));
        memcpy(AP, AP_next, nk * sizeof(double));
        ortho_block_cholesky(X, n, k);
        csr_spmm(A, X, AX, k);

        for (int c = 0; c < k; c++) eigvals[c] = rr_eigs[c];
        has_p = 1;
        active_p_steps++;
    }

    /* Final residual measurement */
    for (int c = 0; c < k; c++) {
        const double *xc = X + (size_t)c * (size_t)n;
        const double *axc = AX + (size_t)c * (size_t)n;
        double lam = eigvals[c];
        double rn2 = 0.0;
        for (int i = 0; i < n; i++) {
            double diff = axc[i] - lam * xc[i];
            rn2 += diff * diff;
        }
        residuals[c] = sqrt(rn2) / (fabs(lam) > 1.0 ? fabs(lam) : 1.0);
    }

    double *eigvecs = (double *)glorp_malloc(nk * sizeof(double));
    memcpy(eigvecs, X, nk * sizeof(double));

    LobpcgResult res;
    res.n = n;
    res.k = k;
    res.iters = iters_done;
    res.active_p = active_p_steps;
    res.ortho_recoveries = exn_chol_recovery_count();
    res.eigvals = eigvals;
    res.eigvecs = eigvecs;
    res.residuals = residuals;
    return res;
}
