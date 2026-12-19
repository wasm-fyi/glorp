#include "socp_types.h"
#include <math.h>
#include <string.h>

void socp_kkt_factorize(const SocpProblem *prob, const NtScaling *nt, KktSolver *kkt, double delta) {
    int n = prob->n;
    int p = prob->p;
    int m = prob->m;
    int kn = n + p + m;
    kkt->kkt_n = kn;

    memset(kkt->K, 0, (size_t)(kn * kn) * sizeof(double));
    memset(kkt->L, 0, (size_t)(kn * kn) * sizeof(double));

    /* Top-left n x n: +delta * I */
    for (int i = 0; i < n; i++) {
        kkt->K[i * kn + i] = delta;
    }

    /* Middle p x p: -delta * I, plus A and A^T */
    for (int i = 0; i < p; i++) {
        int r = n + i;
        kkt->K[r * kn + r] = -delta;
        for (int j = 0; j < n; j++) {
            double aij = prob->A[i * n + j];
            kkt->K[r * kn + j] = aij;
            kkt->K[j * kn + r] = aij;
        }
    }

    /* Bottom m x m: -(W^2 + delta * I), plus G and G^T */
    int g_off = n + p;
    for (int i = 0; i < m; i++) {
        int r = g_off + i;
        for (int j = 0; j < n; j++) {
            double gij = prob->G[i * n + j];
            kkt->K[r * kn + j] = gij;
            kkt->K[j * kn + r] = gij;
        }
    }
    socp_fill_W2_block(prob, nt, kkt->K, kn, g_off, delta);

    /* Symmetric LDL^T factorization with SIMD dot products */
    for (int j = 0; j < kn; j++) {
        double sum_d = 0.0;
        for (int k = 0; k < j; k++) {
            double ljk = kkt->L[j * kn + k];
            sum_d += ljk * ljk * kkt->D[k];
        }
        double d_j = kkt->K[j * kn + j] - sum_d;
        if (fabs(d_j) < 1e-13) {
            d_j = (j < n) ? 1e-10 : -1e-10;
        }
        kkt->D[j] = d_j;
        kkt->D_inv[j] = 1.0 / d_j;
        kkt->L[j * kn + j] = 1.0;

        for (int i = j + 1; i < kn; i++) {
            /* Compute sum_{k < j} L[i, k] * D[k] * L[j, k] */
            double s = 0.0;
            double *li = &kkt->L[i * kn];
            double *lj = &kkt->L[j * kn];
            int k = 0;
            v128_t vacc = wasm_f64x2_splat(0.0);
            for (; k + 2 <= j; k += 2) {
                v128_t vli = wasm_v128_load(li + k);
                v128_t vlj = wasm_v128_load(lj + k);
                v128_t vd = wasm_v128_load(kkt->D + k);
                vacc = wasm_f64x2_add(vacc, wasm_f64x2_mul(wasm_f64x2_mul(vli, vlj), vd));
            }
            s = wasm_f64x2_extract_lane(vacc, 0) + wasm_f64x2_extract_lane(vacc, 1);
            if (k < j) s += li[k] * lj[k] * kkt->D[k];
            kkt->L[i * kn + j] = (kkt->K[i * kn + j] - s) * kkt->D_inv[j];
        }
    }
}

static void ldl_backsolve(const KktSolver *kkt, const double *rhs, double *sol) {
    int kn = kkt->kkt_n;

    /* Forward solve L y = rhs */
    for (int i = 0; i < kn; i++) {
        double s = simd_dot_f64(&kkt->L[i * kn], sol, i);
        sol[i] = rhs[i] - s;
    }

    /* Diagonal scale y <- D^{-1} y */
    for (int i = 0; i < kn; i++) {
        sol[i] *= kkt->D_inv[i];
    }

    /* Backward solve L^T x = y */
    for (int i = kn - 1; i >= 0; i--) {
        double xi = sol[i];
        for (int j = i + 1; j < kn; j++) {
            xi -= kkt->L[j * kn + i] * sol[j];
        }
        sol[i] = xi;
    }
}

void socp_kkt_solve(const KktSolver *kkt, const double *rhs, double *sol, double *work) {
    int kn = kkt->kkt_n;
    ldl_backsolve(kkt, rhs, sol);

    /* One step of iterative refinement: work = rhs - K * sol */
    for (int i = 0; i < kn; i++) {
        work[i] = rhs[i] - simd_dot_f64(&kkt->K[i * kn], sol, kn);
    }
    double corr[SOCP_MAX_KKT];
    ldl_backsolve(kkt, work, corr);
    simd_axpy_f64(sol, corr, 1.0, kn);
}
