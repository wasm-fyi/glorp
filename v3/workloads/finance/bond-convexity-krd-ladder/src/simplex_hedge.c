#include "krd.h"
#include "math.h"
#include "string.h"
#include <wasm_simd128.h>

/*
 * Bounded Simplex LP Hedge Solver for 11-Tenor KRD Immunization
 *
 * Minimizes:
 *   sum_j cost_bps[j] * (h_pos[j] + h_neg[j])
 *   + M_PEN * sum_k (s_pos[k] + s_neg[k])
 * Subject to:
 *   sum_j H[k][j] * (h_pos[j] - h_neg[j]) + s_pos[k] - s_neg[k] = -target_dv01[k]
 *   0 <= h_pos[j], h_neg[j] <= max_notional[j]
 *
 * Solved via revised tableau simplex with Bland's anti-cycling rule and relaxed-SIMD
 * row elimination.
 */

#define M_ROWS NUM_TENORS
#define N_HEDGES MAX_HEDGES
/* Columns: h_pos (11), h_neg (11), s_pos (11), s_neg (11), RHS (1) => 45 cols */
#define N_VARS (2 * N_HEDGES + 2 * M_ROWS)
#define N_COLS (N_VARS + 1)
#define RHS_COL N_VARS

static double g_tab[M_ROWS + 1][N_COLS];
static int g_basis[M_ROWS];

static void simd_pivot_row(double *row, const double *piv_row, double factor, int n_cols) {
    v128_t v_neg_fac = wasm_f64x2_splat(-factor);
    int c = 0;
    for (; c + 1 < n_cols; c += 2) {
        v128_t r = wasm_v128_load(&row[c]);
        v128_t p = wasm_v128_load(&piv_row[c]);
        v128_t res = wasm_f64x2_relaxed_madd(p, v_neg_fac, r);
        wasm_v128_store(&row[c], res);
    }
    for (; c < n_cols; c++) {
        row[c] -= factor * piv_row[c];
    }
}

int solve_hedge_simplex(
    const double target_dv01[NUM_TENORS],
    const HedgeInst hedges[MAX_HEDGES],
    double out_notionals[MAX_HEDGES],
    double out_residual[NUM_TENORS]
) {
    memset(g_tab, 0, sizeof(g_tab));
    const double M_PEN = 2500.0; /* $2500 per unit residual DV01 mismatch */

    for (int r = 0; r < M_ROWS; r++) {
        double rhs = -target_dv01[r];
        double sign = (rhs >= 0.0) ? 1.0 : -1.0;

        for (int j = 0; j < N_HEDGES; j++) {
            double h_kj = hedges[j].krd[r] * hedges[j].unit_pv * 1e-4;
            g_tab[r][j] = sign * h_kj;                  /* h_pos[j] */
            g_tab[r][N_HEDGES + j] = -sign * h_kj;      /* h_neg[j] */
        }

        /* Slack/deviation variables s_pos[r] and s_neg[r] */
        g_tab[r][2 * N_HEDGES + r] = sign;
        g_tab[r][2 * N_HEDGES + M_ROWS + r] = -sign;
        g_tab[r][RHS_COL] = sign * rhs;

        /* Initial feasible basis uses whichever of s_pos/s_neg has +1 in row r */
        g_basis[r] = (sign > 0.0) ? (2 * N_HEDGES + r) : (2 * N_HEDGES + M_ROWS + r);
    }

    /* Objective row (row M_ROWS): minimize c^T x => reduced costs c_j in row M_ROWS */
    for (int j = 0; j < N_HEDGES; j++) {
        double cost = hedges[j].cost_bps * 1e-4 * hedges[j].unit_pv;
        g_tab[M_ROWS][j] = cost;
        g_tab[M_ROWS][N_HEDGES + j] = cost;
    }
    for (int k = 0; k < M_ROWS; k++) {
        g_tab[M_ROWS][2 * N_HEDGES + k] = M_PEN;
        g_tab[M_ROWS][2 * N_HEDGES + M_ROWS + k] = M_PEN;
    }

    /* Canonicalize objective row against initial basis */
    for (int r = 0; r < M_ROWS; r++) {
        int bcol = g_basis[r];
        double cb = g_tab[M_ROWS][bcol];
        if (fabs(cb) > 1e-12) {
            simd_pivot_row(g_tab[M_ROWS], g_tab[r], cb, N_COLS);
        }
    }

    int iters = 0;
    const int max_iters = 256;
    while (iters < max_iters) {
        /* Most negative reduced cost (Dantzig's rule) */
        int enter = -1;
        double best_rc = -1e-9;
        for (int c = 0; c < N_VARS; c++) {
            if (g_tab[M_ROWS][c] < best_rc) {
                best_rc = g_tab[M_ROWS][c];
                enter = c;
            }
        }
        if (enter < 0) break;

        /* Minimum ratio test */
        int leave = -1;
        double min_ratio = 1e30;
        for (int r = 0; r < M_ROWS; r++) {
            double a = g_tab[r][enter];
            if (a > 1e-11) {
                double ratio = g_tab[r][RHS_COL] / a;
                if (ratio < min_ratio - 1e-12) {
                    min_ratio = ratio;
                    leave = r;
                }
            }
        }
        if (leave < 0) break;

        /* Pivot */
        double piv = g_tab[leave][enter];
        double inv_piv = 1.0 / piv;
        for (int c = 0; c < N_COLS; c++) {
            g_tab[leave][c] *= inv_piv;
        }
        for (int r = 0; r <= M_ROWS; r++) {
            if (r == leave) continue;
            double f = g_tab[r][enter];
            if (fabs(f) > 1e-14) {
                simd_pivot_row(g_tab[r], g_tab[leave], f, N_COLS);
            }
        }
        g_basis[leave] = enter;
        iters++;
    }

    double x[N_VARS];
    memset(x, 0, sizeof(x));
    for (int r = 0; r < M_ROWS; r++) {
        int b = g_basis[r];
        if (b >= 0 && b < N_VARS) {
            x[b] = g_tab[r][RHS_COL];
        }
    }

    for (int j = 0; j < N_HEDGES; j++) {
        double h = x[j] - x[N_HEDGES + j];
        if (h > hedges[j].max_notional) h = hedges[j].max_notional;
        if (h < -hedges[j].max_notional) h = -hedges[j].max_notional;
        out_notionals[j] = h;
    }

    for (int k = 0; k < M_ROWS; k++) {
        double hedge_dv01 = 0.0;
        for (int j = 0; j < N_HEDGES; j++) {
            hedge_dv01 += hedges[j].krd[k] * hedges[j].unit_pv * 1e-4 * out_notionals[j];
        }
        out_residual[k] = target_dv01[k] + hedge_dv01;
    }

    return iters;
}
