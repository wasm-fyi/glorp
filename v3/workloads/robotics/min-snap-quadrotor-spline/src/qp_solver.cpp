#include "min_snap.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static double dot_relaxed(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) s += a[i] * b[i];
    return s;
}

static bool solve_linear_pivoted(double *A, double *b, int32_t n, double *x) {
    for (int32_t col = 0; col < n; col++) {
        int32_t piv_r = col;
        double max_v = fabs(A[col * n + col]);
        for (int32_t r = col + 1; r < n; r++) {
            double av = fabs(A[r * n + col]);
            if (av > max_v) {
                max_v = av;
                piv_r = r;
            }
        }
        if (max_v < 1e-13) return false;
        if (piv_r != col) {
            for (int32_t c = col; c < n; c++) {
                double tmp = A[col * n + c];
                A[col * n + c] = A[piv_r * n + c];
                A[piv_r * n + c] = tmp;
            }
            double tb = b[col];
            b[col] = b[piv_r];
            b[piv_r] = tb;
        }
        double inv_p = 1.0 / A[col * n + col];
        for (int32_t r = col + 1; r < n; r++) {
            double factor = A[r * n + col] * inv_p;
            if (factor == 0.0) continue;
            A[r * n + col] = 0.0;
            for (int32_t c = col + 1; c < n; c++) {
                A[r * n + c] -= factor * A[col * n + c];
            }
            b[r] -= factor * b[col];
        }
    }
    for (int32_t r = n - 1; r >= 0; r--) {
        double s = b[r];
        for (int32_t c = r + 1; c < n; c++) {
            s -= A[r * n + c] * x[c];
        }
        x[r] = s / A[r * n + r];
    }
    return true;
}

static void build_snap_hessian_block(double T, double Q[ORDER7][ORDER7]) {
    memset(Q, 0, sizeof(double) * ORDER7 * ORDER7);
    for (int r = 4; r < ORDER7; r++) {
        for (int c = 4; c < ORDER7; c++) {
            double cr = static_cast<double>(r * (r - 1) * (r - 2) * (r - 3));
            double cc = static_cast<double>(c * (c - 1) * (c - 2) * (c - 3));
            int p = r + c - 7;
            Q[r][c] = cr * cc * pow(T, static_cast<double>(p)) / static_cast<double>(p);
        }
    }
}

static void poly_deriv_row(double t, int32_t deriv, double row[ORDER7]) {
    memset(row, 0, sizeof(double) * ORDER7);
    for (int k = deriv; k < ORDER7; k++) {
        double coeff = 1.0;
        for (int d = 0; d < deriv; d++) coeff *= static_cast<double>(k - d);
        row[k] = coeff * pow(t, static_cast<double>(k - deriv));
    }
}

bool solve_min_snap_axis(const double *waypoints, const double *seg_times, int32_t num_segs,
                         const double *corr_lo, const double *corr_hi,
                         double *out_coeffs, double *out_cost,
                         int32_t *out_breaches, int32_t *out_iters) {
    const int32_t nv = num_segs * ORDER7;
    /* Equality constraints:
       - Start (pos, vel, acc, jerk) = 4
       - End   (pos, vel, acc, jerk) = 4
       - Interior waypoints (pos_left, pos_right) = 2 * (num_segs - 1)
       - Interior C1..C4 continuity = 4 * (num_segs - 1)
       Total = 8 + 6 * (num_segs - 1) */
    const int32_t neq = 8 + 6 * (num_segs - 1);
    const int32_t kkt_n = nv + neq;

    double *Q_base = static_cast<double *>(glorp_calloc(static_cast<size_t>(nv * nv), sizeof(double)));
    double *Aeq = static_cast<double *>(glorp_calloc(static_cast<size_t>(neq * nv), sizeof(double)));
    double *beq = static_cast<double *>(glorp_calloc(static_cast<size_t>(neq), sizeof(double)));

    for (int32_t s = 0; s < num_segs; s++) {
        double Qb[ORDER7][ORDER7];
        build_snap_hessian_block(seg_times[s], Qb);
        for (int r = 0; r < ORDER7; r++) {
            for (int c = 0; c < ORDER7; c++) {
                Q_base[(s * ORDER7 + r) * nv + (s * ORDER7 + c)] = Qb[r][c];
            }
            /* Tiny ridge for lower-order smoothness / numerical stability */
            Q_base[(s * ORDER7 + r) * nv + (s * ORDER7 + r)] += (r < 4) ? 1e-7 : 1e-9;
        }
    }

    int32_t eq_row = 0;
    double drow[ORDER7];

    /* Start boundary conditions at t = 0 of segment 0 */
    for (int d = 0; d < 4; d++) {
        poly_deriv_row(0.0, d, drow);
        for (int c = 0; c < ORDER7; c++) Aeq[eq_row * nv + c] = drow[c];
        beq[eq_row] = (d == 0) ? waypoints[0] : 0.0;
        eq_row++;
    }

    /* End boundary conditions at t = T_{M-1} of last segment */
    for (int d = 0; d < 4; d++) {
        poly_deriv_row(seg_times[num_segs - 1], d, drow);
        int32_t base = (num_segs - 1) * ORDER7;
        for (int c = 0; c < ORDER7; c++) Aeq[eq_row * nv + base + c] = drow[c];
        beq[eq_row] = (d == 0) ? waypoints[num_segs] : 0.0;
        eq_row++;
    }

    /* Interior waypoints & C1..C4 continuity */
    for (int32_t s = 0; s < num_segs - 1; s++) {
        int32_t bL = s * ORDER7;
        int32_t bR = (s + 1) * ORDER7;
        double TL = seg_times[s];

        /* p_L(T_L) = w_{s+1} */
        poly_deriv_row(TL, 0, drow);
        for (int c = 0; c < ORDER7; c++) Aeq[eq_row * nv + bL + c] = drow[c];
        beq[eq_row] = waypoints[s + 1];
        eq_row++;

        /* p_R(0) = w_{s+1} */
        poly_deriv_row(0.0, 0, drow);
        for (int c = 0; c < ORDER7; c++) Aeq[eq_row * nv + bR + c] = drow[c];
        beq[eq_row] = waypoints[s + 1];
        eq_row++;

        /* p_L^(d)(T_L) - p_R^(d)(0) = 0 for d = 1..4 */
        for (int d = 1; d <= 4; d++) {
            double rL[ORDER7], rR[ORDER7];
            poly_deriv_row(TL, d, rL);
            poly_deriv_row(0.0, d, rR);
            for (int c = 0; c < ORDER7; c++) {
                Aeq[eq_row * nv + bL + c] = rL[c];
                Aeq[eq_row * nv + bR + c] = -rR[c];
            }
            beq[eq_row] = 0.0;
            eq_row++;
        }
    }

    /* Active-set penalty augmentation for corridor box constraints */
    double *Q_aug = static_cast<double *>(glorp_malloc(static_cast<size_t>(nv * nv) * sizeof(double)));
    double *g_aug = static_cast<double *>(glorp_calloc(static_cast<size_t>(nv), sizeof(double)));
    double *K = static_cast<double *>(glorp_malloc(static_cast<size_t>(kkt_n * kkt_n) * sizeof(double)));
    double *rhs = static_cast<double *>(glorp_malloc(static_cast<size_t>(kkt_n) * sizeof(double)));
    double *sol = static_cast<double *>(glorp_calloc(static_cast<size_t>(kkt_n), sizeof(double)));

    memcpy(Q_aug, Q_base, static_cast<size_t>(nv * nv) * sizeof(double));
    int32_t total_breaches = 0;
    int32_t iters = 0;
    const double penalty_w = 250.0;

    for (int32_t iter = 0; iter < 6; iter++) {
        iters = iter + 1;
        memset(K, 0, static_cast<size_t>(kkt_n * kkt_n) * sizeof(double));
        memset(rhs, 0, static_cast<size_t>(kkt_n) * sizeof(double));

        for (int32_t r = 0; r < nv; r++) {
            for (int32_t c = 0; c < nv; c++) {
                K[r * kkt_n + c] = Q_aug[r * nv + c];
            }
            rhs[r] = g_aug[r];
        }
        for (int32_t r = 0; r < neq; r++) {
            for (int32_t c = 0; c < nv; c++) {
                double a = Aeq[r * nv + c];
                K[r * kkt_n + nv + c] = 0.0; /* fixed below */
                K[(nv + r) * kkt_n + c] = a;
                K[c * kkt_n + (nv + r)] = a;
            }
            rhs[nv + r] = beq[r];
        }

        if (!solve_linear_pivoted(K, rhs, kkt_n, sol)) {
            break;
        }

        /* Check interior corridor samples using Wasm 3.0 exception guard */
        int32_t breaches_this_iter = 0;
        for (int32_t s = 0; s < num_segs; s++) {
            const double *c_seg = &sol[s * ORDER7];
            double Ts = seg_times[s];
            for (int32_t k = 1; k <= 3; k++) {
                double tk = Ts * (static_cast<double>(k) / 4.0);
                double clamped_target = 0.0;
                if (minsnap_check_corridor_exn(c_seg, tk, corr_lo[s], corr_hi[s], &clamped_target)) {
                    breaches_this_iter++;
                    total_breaches++;
                    /* Add active-set quadratic penalty: w * (a^T c - target)^2 */
                    double row[ORDER7];
                    poly_deriv_row(tk, 0, row);
                    int32_t b = s * ORDER7;
                    for (int i = 0; i < ORDER7; i++) {
                        g_aug[b + i] += penalty_w * clamped_target * row[i];
                        for (int j = 0; j < ORDER7; j++) {
                            Q_aug[(b + i) * nv + (b + j)] += penalty_w * row[i] * row[j];
                        }
                    }
                }
            }
        }
        if (breaches_this_iter == 0) break;
    }

    memcpy(out_coeffs, sol, static_cast<size_t>(nv) * sizeof(double));

    /* Compute exact minimum-snap objective 0.5 * c^T Q_base c via relaxed-SIMD */
    double cost = 0.0;
    for (int32_t r = 0; r < nv; r++) {
        cost += sol[r] * dot_relaxed(&Q_base[r * nv], sol, nv);
    }
    *out_cost = 0.5 * cost;
    *out_breaches = total_breaches;
    *out_iters = iters;

    glorp_free(sol);
    glorp_free(rhs);
    glorp_free(K);
    glorp_free(g_aug);
    glorp_free(Q_aug);
    glorp_free(beq);
    glorp_free(Aeq);
    glorp_free(Q_base);
    return true;
}
