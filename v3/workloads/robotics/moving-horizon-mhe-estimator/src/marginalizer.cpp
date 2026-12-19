#include "mhe.hpp"
#include <math.h>
#include <string.h>

static bool invert_spd_small_mhe(double *A, int32_t n, double *A_inv) {
    memset(A_inv, 0, static_cast<size_t>(n * n) * sizeof(double));
    for (int32_t i = 0; i < n; i++) A_inv[i * n + i] = 1.0;

    for (int32_t col = 0; col < n; col++) {
        double piv = A[col * n + col];
        if (fabs(piv) < 1e-12) return false;
        double inv_p = 1.0 / piv;
        for (int32_t j = 0; j < n; j++) {
            A[col * n + j] *= inv_p;
            A_inv[col * n + j] *= inv_p;
        }
        for (int32_t r = 0; r < n; r++) {
            if (r == col) continue;
            double f = A[r * n + col];
            for (int32_t j = 0; j < n; j++) {
                A[r * n + j] -= f * A[col * n + j];
                A_inv[r * n + j] -= f * A_inv[col * n + j];
            }
        }
    }
    return true;
}

/* Schur-complement marginalization of oldest node (state+force block) into arrival cost on x_1 */
void mhe_marginalize_oldest(const double *H_sub, const double *g_sub,
                            const double *w_curr, MheArrivalCost *arrival) {
    /* H_sub is (MHE_NSTEP + MHE_NX) x (MHE_NSTEP + MHE_NX) = 14 x 14:
       block 0 = [0..8) oldest [x0, u0]
       block 1 = [8..14) new anchor state x1 */
    constexpr int32_t B0 = MHE_NSTEP;
    constexpr int32_t B1 = MHE_NX;
    constexpr int32_t TOT = B0 + B1;

    double H00[B0 * B0];
    double H00_inv[B0 * B0];
    double H01[B0 * B1];
    double H11[B1 * B1];

    for (int32_t i = 0; i < B0; i++) {
        for (int32_t j = 0; j < B0; j++) {
            H00[i * B0 + j] = H_sub[i * TOT + j];
        }
        H00[i * B0 + i] += 1e-4;
        for (int32_t j = 0; j < B1; j++) {
            H01[i * B1 + j] = H_sub[i * TOT + (B0 + j)];
        }
    }
    for (int32_t i = 0; i < B1; i++) {
        for (int32_t j = 0; j < B1; j++) {
            H11[i * B1 + j] = H_sub[(B0 + i) * TOT + (B0 + j)];
        }
    }

    if (!invert_spd_small_mhe(H00, B0, H00_inv)) {
        for (int32_t i = 0; i < B1; i++) {
            arrival->x_bar[i] = w_curr[MHE_NSTEP + i];
        }
        return;
    }

    /* H_schur = H11 - H10 * H00^-1 * H01 */
    double tmp[B0 * B1];
    for (int32_t i = 0; i < B0; i++) {
        for (int32_t j = 0; j < B1; j++) {
            double s = 0.0;
            for (int32_t k = 0; k < B0; k++) s += H00_inv[i * B0 + k] * H01[k * B1 + j];
            tmp[i * B1 + j] = s;
        }
    }

    double Pi_new[B1 * B1];
    for (int32_t i = 0; i < B1; i++) {
        for (int32_t j = i; j < B1; j++) {
            double s = H11[i * B1 + j];
            for (int32_t k = 0; k < B0; k++) s -= H01[k * B1 + i] * tmp[k * B1 + j];
            /* Take square-root-like diagonal scaling for arrival residual stability */
            Pi_new[i * B1 + j] = s;
            Pi_new[j * B1 + i] = s;
        }
    }

    /* Cap arrival eigenvalues and blend smoothly with prior */
    for (int32_t i = 0; i < B1; i++) {
        for (int32_t j = 0; j < B1; j++) {
            double blended = 0.65 * arrival->Pi[i * B1 + j] + 0.35 * (Pi_new[i * B1 + j] * 0.05);
            if (i == j) {
                if (blended < 0.5) blended = 0.5;
                if (blended > 25.0) blended = 25.0;
            }
            arrival->Pi[i * B1 + j] = blended;
        }
    }

    /* Update x_bar for node 1 using Schur gradient shift */
    double g0_inv[B0];
    for (int32_t i = 0; i < B0; i++) {
        double s = 0.0;
        for (int32_t k = 0; k < B0; k++) s += H00_inv[i * B0 + k] * g_sub[k];
        g0_inv[i] = s;
    }
    for (int32_t i = 0; i < B1; i++) {
        double g_schur = g_sub[B0 + i];
        for (int32_t k = 0; k < B0; k++) g_schur -= H01[k * B1 + i] * g0_inv[k];
        double shift = g_schur / (arrival->Pi[i * B1 + i] * 4.0 + 1.0);
        if (shift > 0.2) shift = 0.2;
        if (shift < -0.2) shift = -0.2;
        arrival->x_bar[i] = w_curr[MHE_NSTEP + i] - shift;
    }
}
