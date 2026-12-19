#include "cbf.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace cbf {

float eval_batch_min_margin_simd(
    const HalfSpaceBatch4 *batches,
    int num_batches,
    float ux,
    float uy,
    float uz
) {
    v128_t vx = wasm_f32x4_splat(ux);
    v128_t vy = wasm_f32x4_splat(uy);
    v128_t vz = wasm_f32x4_splat(uz);
    v128_t vmin = wasm_f32x4_splat(1e30f);

    for (int i = 0; i < num_batches; i++) {
        v128_t ax = wasm_v128_load(batches[i].ax);
        v128_t ay = wasm_v128_load(batches[i].ay);
        v128_t az = wasm_v128_load(batches[i].az);
        v128_t b = wasm_v128_load(batches[i].b);

        v128_t dot = wasm_f32x4_mul(ax, vx);
        dot = wasm_f32x4_relaxed_madd(ay, vy, dot);
        dot = wasm_f32x4_relaxed_madd(az, vz, dot);
        v128_t margin = wasm_f32x4_sub(dot, b);
        vmin = wasm_f32x4_relaxed_min(vmin, margin);
    }

    float lanes[4];
    wasm_v128_store(lanes, vmin);
    float m01 = lanes[0] < lanes[1] ? lanes[0] : lanes[1];
    float m23 = lanes[2] < lanes[3] ? lanes[2] : lanes[3];
    return m01 < m23 ? m01 : m23;
}

static inline double dot_dim(const double *a, const double *b, int dim) {
    double s = a[0] * b[0] + a[1] * b[1];
    if (dim == 3) s += a[2] * b[2];
    return s;
}

// Solve k x k symmetric positive-definite system G * lambda = rhs (k <= 3).
// Returns false if singular / rank-deficient.
static bool solve_spd_small(int k, const double G[3][3], const double rhs[3], double lambda[3]) {
    if (k == 1) {
        if (G[0][0] <= 1e-14) return false;
        lambda[0] = rhs[0] / G[0][0];
        return true;
    }
    if (k == 2) {
        double det = G[0][0] * G[1][1] - G[0][1] * G[1][0];
        if (det <= 1e-14 * (G[0][0] * G[1][1] + 1.0)) return false;
        double inv = 1.0 / det;
        lambda[0] = (G[1][1] * rhs[0] - G[0][1] * rhs[1]) * inv;
        lambda[1] = (-G[1][0] * rhs[0] + G[0][0] * rhs[1]) * inv;
        return true;
    }
    // k == 3: Cholesky decomposition L * L^T = G
    double L[3][3] = {};
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = G[i][j];
            for (int m = 0; m < j; m++) sum -= L[i][m] * L[j][m];
            if (i == j) {
                if (sum <= 1e-14) return false;
                L[i][j] = sqrt(sum);
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }
    double y[3];
    for (int i = 0; i < 3; i++) {
        double sum = rhs[i];
        for (int m = 0; m < i; m++) sum -= L[i][m] * y[m];
        y[i] = sum / L[i][i];
    }
    for (int i = 2; i >= 0; i--) {
        double sum = y[i];
        for (int m = i + 1; m < 3; m++) sum -= L[m][i] * lambda[m];
        lambda[i] = sum / L[i][i];
    }
    return true;
}

// Minimum-norm point in polyhedron { z in R^dim : A_norm[i] . z >= b_norm[i] }
// using primal-dual active-set projection (up to dim active constraints).
static bool solve_min_norm_hard(
    int dim,
    int m,
    const double A_norm[][3],
    const double b_norm[],
    double z_out[3],
    int *active_out,
    int *iters_out
) {
    // Check unconstrained z = 0 first (common fast path when nominal control is safe)
    bool all_ok = true;
    for (int i = 0; i < m; i++) {
        if (b_norm[i] > 1e-11) {
            all_ok = false;
            break;
        }
    }
    if (all_ok) {
        z_out[0] = z_out[1] = z_out[2] = 0.0;
        *active_out = 0;
        *iters_out = 1;
        return true;
    }

    // Active-set Goldfarb-Idnani style dual ascent: start from empty active set z = 0,
    // iteratively add most-violated constraint and drop negative duals.
    int active[3] = {-1, -1, -1};
    int k = 0;
    double z[3] = {0.0, 0.0, 0.0};
    double lam[3] = {0.0, 0.0, 0.0};
    int iters = 0;

    for (int iter = 0; iter < 64; iter++) {
        iters = iter + 1;

        // Find most violated inactive constraint
        int best_i = -1;
        double worst_viol = 1e-9;
        for (int i = 0; i < m; i++) {
            bool in_set = false;
            for (int j = 0; j < k; j++) {
                if (active[j] == i) {
                    in_set = true;
                    break;
                }
            }
            if (in_set) continue;
            double viol = b_norm[i] - dot_dim(A_norm[i], z, dim);
            if (viol > worst_viol) {
                worst_viol = viol;
                best_i = i;
            }
        }

        if (best_i < 0) {
            // Optimal KKT point found!
            z_out[0] = z[0];
            z_out[1] = z[1];
            z_out[2] = (dim == 3) ? z[2] : 0.0;
            *active_out = k;
            *iters_out = iters;
            return true;
        }

        // Try adding best_i directly if k < dim
        bool added = false;
        if (k < dim) {
            active[k] = best_i;
            int cand_k = k + 1;
            double G[3][3] = {};
            double rhs[3] = {};
            for (int r = 0; r < cand_k; r++) {
                rhs[r] = b_norm[active[r]];
                for (int c = 0; c < cand_k; c++) {
                    G[r][c] = dot_dim(A_norm[active[r]], A_norm[active[c]], dim);
                }
            }
            double cand_lam[3] = {};
            if (solve_spd_small(cand_k, G, rhs, cand_lam)) {
                bool dual_nonneg = true;
                for (int r = 0; r < cand_k; r++) {
                    if (cand_lam[r] < -1e-10) {
                        dual_nonneg = false;
                        break;
                    }
                }
                if (dual_nonneg) {
                    k = cand_k;
                    for (int r = 0; r < k; r++) lam[r] = cand_lam[r] < 0.0 ? 0.0 : cand_lam[r];
                    z[0] = z[1] = z[2] = 0.0;
                    for (int r = 0; r < k; r++) {
                        for (int d = 0; d < dim; d++) z[d] += lam[r] * A_norm[active[r]][d];
                    }
                    added = true;
                }
            }
        }

        if (!added) {
            // Primal-dual step along direction p toward best_i while droppingblocking duals
            // Project A_norm[best_i] onto nullspace of active set or perform cyclic replacement
            bool replaced = false;
            double best_obj = 1e30;
            int drop_slot = -1;
            double best_z[3] = {0.0, 0.0, 0.0};
            double best_lam[3] = {0.0, 0.0, 0.0};
            int best_k = k;

            // Search subsets replacing one active constraint (or two when k == dim)
            for (int drop = 0; drop < k; drop++) {
                int cand[3];
                int ck = 0;
                for (int j = 0; j < k; j++) {
                    if (j != drop) cand[ck++] = active[j];
                }
                cand[ck++] = best_i;

                double G[3][3] = {};
                double rhs[3] = {};
                for (int r = 0; r < ck; r++) {
                    rhs[r] = b_norm[cand[r]];
                    for (int c = 0; c < ck; c++) {
                        G[r][c] = dot_dim(A_norm[cand[r]], A_norm[cand[c]], dim);
                    }
                }
                double clam[3] = {};
                if (!solve_spd_small(ck, G, rhs, clam)) continue;
                bool ok_dual = true;
                for (int r = 0; r < ck; r++) {
                    if (clam[r] < -1e-9) ok_dual = false;
                }
                if (!ok_dual) continue;

                double cz[3] = {0.0, 0.0, 0.0};
                for (int r = 0; r < ck; r++) {
                    for (int d = 0; d < dim; d++) cz[d] += clam[r] * A_norm[cand[r]][d];
                }
                // Check if this satisfies the dropped constraint too or strictly increases dual objective
                double obj = dot_dim(cz, cz, dim);
                double dropped_viol = b_norm[active[drop]] - dot_dim(A_norm[active[drop]], cz, dim);
                if (dropped_viol <= 1e-8 && obj < best_obj) {
                    best_obj = obj;
                    drop_slot = drop;
                    best_k = ck;
                    for (int d = 0; d < 3; d++) {
                        best_z[d] = cz[d];
                        best_lam[d] = clam[d];
                    }
                    replaced = true;
                }
            }

            // Also check single constraint {best_i}
            {
                double g0 = dot_dim(A_norm[best_i], A_norm[best_i], dim);
                if (g0 > 1e-14 && b_norm[best_i] >= 0.0) {
                    double l0 = b_norm[best_i] / g0;
                    double cz[3] = {l0 * A_norm[best_i][0], l0 * A_norm[best_i][1], l0 * A_norm[best_i][2]};
                    bool ok_all_active = true;
                    for (int j = 0; j < k; j++) {
                        if (dot_dim(A_norm[active[j]], cz, dim) < b_norm[active[j]] - 1e-8) {
                            ok_all_active = false;
                            break;
                        }
                    }
                    double obj = dot_dim(cz, cz, dim);
                    if (ok_all_active && obj < best_obj) {
                        best_obj = obj;
                        drop_slot = -2;
                        best_k = 1;
                        best_z[0] = cz[0];
                        best_z[1] = cz[1];
                        best_z[2] = cz[2];
                        best_lam[0] = l0;
                        best_lam[1] = 0.0;
                        best_lam[2] = 0.0;
                        replaced = true;
                    }
                }
            }

            if (replaced) {
                if (drop_slot == -2) {
                    active[0] = best_i;
                    active[1] = active[2] = -1;
                    k = 1;
                } else {
                    int cand[3];
                    int ck = 0;
                    for (int j = 0; j < k; j++) {
                        if (j != drop_slot) cand[ck++] = active[j];
                    }
                    cand[ck++] = best_i;
                    for (int j = 0; j < ck; j++) active[j] = cand[j];
                    k = best_k;
                }
                for (int d = 0; d < 3; d++) {
                    z[d] = best_z[d];
                    lam[d] = best_lam[d];
                }
            } else {
                // Fall back to Dykstra / Hildreth dual coordinate ascent to find feasibility or detect infeasibility
                break;
            }
        }
    }

    // Fallback: Hildreth's dual QP algorithm (guaranteed to converge if feasible, detects infeasibility cleanly)
    double alpha[MAX_CONSTRAINTS] = {};
    double norm_sq[MAX_CONSTRAINTS] = {};
    for (int i = 0; i < m; i++) {
        norm_sq[i] = dot_dim(A_norm[i], A_norm[i], dim);
    }
    z[0] = z[1] = z[2] = 0.0;
    for (int sweep = 0; sweep < 96; sweep++) {
        iters++;
        double max_delta = 0.0;
        for (int i = 0; i < m; i++) {
            if (norm_sq[i] <= 1e-14) {
                if (b_norm[i] > 1e-9) {
                    *iters_out = iters;
                    return false;
                }
                continue;
            }
            double res = b_norm[i] - dot_dim(A_norm[i], z, dim);
            double da = res / norm_sq[i];
            double old_a = alpha[i];
            double new_a = old_a + da;
            if (new_a < 0.0) new_a = 0.0;
            double actual_da = new_a - old_a;
            if (fabs(actual_da) > 1e-12) {
                alpha[i] = new_a;
                for (int d = 0; d < dim; d++) z[d] += actual_da * A_norm[i][d];
                if (fabs(actual_da) > max_delta) max_delta = fabs(actual_da);
            }
        }
        // Divergence check indicates primal infeasibility
        if (dot_dim(z, z, dim) > 1e12) {
            *iters_out = iters;
            return false;
        }
        if (max_delta < 1e-10) break;
    }

    double worst = 0.0;
    int act = 0;
    for (int i = 0; i < m; i++) {
        double v = b_norm[i] - dot_dim(A_norm[i], z, dim);
        if (v > worst) worst = v;
        if (alpha[i] > 1e-9) act++;
    }
    if (worst > 1e-5) {
        *iters_out = iters;
        return false;
    }

    z_out[0] = z[0];
    z_out[1] = z[1];
    z_out[2] = (dim == 3) ? z[2] : 0.0;
    *active_out = act > dim ? dim : act;
    *iters_out = iters;
    return true;
}

QpSolution solve_cbf_qp(
    const ConstraintSet &cs,
    const double u_nom[3],
    const double weights[3],
    double slack_penalty
) {
    int dim = cs.dim == 2 ? 2 : 3;
    int m = cs.count;
    if (m > MAX_CONSTRAINTS) m = MAX_CONSTRAINTS;

    double inv_sqrt_w[3] = {
        1.0 / sqrt(weights[0] > 1e-9 ? weights[0] : 1.0),
        1.0 / sqrt(weights[1] > 1e-9 ? weights[1] : 1.0),
        1.0 / sqrt(weights[2] > 1e-9 ? weights[2] : 1.0)
    };

    double A_norm[MAX_CONSTRAINTS][3];
    double b_norm[MAX_CONSTRAINTS];
    for (int i = 0; i < m; i++) {
        for (int d = 0; d < 3; d++) {
            A_norm[i][d] = (d < dim) ? (cs.a[i][d] * inv_sqrt_w[d]) : 0.0;
        }
        double nom_dot = dot_dim(cs.a[i], u_nom, dim);
        b_norm[i] = cs.b[i] - nom_dot;
    }

    double z[3] = {0.0, 0.0, 0.0};
    int active_cnt = 0;
    int iters = 0;
    bool feasible = solve_min_norm_hard(dim, m, A_norm, b_norm, z, &active_cnt, &iters);

    QpSolution sol{};
    if (feasible) {
        for (int d = 0; d < dim; d++) sol.u[d] = u_nom[d] + z[d] * inv_sqrt_w[d];
        sol.slack = 0.0;
        sol.active_count = active_cnt;
        sol.iterations = iters;
        sol.used_slack = 0;
    } else {
        // Soft-CBF slack formulation: augment z with z_s = sqrt(slack_penalty) * delta, delta >= 0
        // Constraint: A_norm[i] . z + (1 / sqrt(slack_penalty)) * z_s >= b_norm[i]
        // Solve via 4D Hildreth dual ascent (always feasible!)
        double inv_sqrt_p = 1.0 / sqrt(slack_penalty > 1.0 ? slack_penalty : 100.0);
        double A4[MAX_CONSTRAINTS][4];
        double nsq[MAX_CONSTRAINTS];
        double alpha[MAX_CONSTRAINTS] = {};
        for (int i = 0; i < m; i++) {
            A4[i][0] = A_norm[i][0];
            A4[i][1] = A_norm[i][1];
            A4[i][2] = (dim == 3) ? A_norm[i][2] : 0.0;
            A4[i][3] = inv_sqrt_p;
            nsq[i] = A4[i][0] * A4[i][0] + A4[i][1] * A4[i][1] + A4[i][2] * A4[i][2] + A4[i][3] * A4[i][3];
        }
        double z4[4] = {0.0, 0.0, 0.0, 0.0};
        for (int sweep = 0; sweep < 160; sweep++) {
            iters++;
            double max_d = 0.0;
            for (int i = 0; i < m; i++) {
                double res = b_norm[i] - (A4[i][0] * z4[0] + A4[i][1] * z4[1] + A4[i][2] * z4[2] + A4[i][3] * z4[3]);
                double da = res / (nsq[i] + 1e-12);
                double na = alpha[i] + da;
                if (na < 0.0) na = 0.0;
                double diff = na - alpha[i];
                if (fabs(diff) > 1e-12) {
                    alpha[i] = na;
                    z4[0] += diff * A4[i][0];
                    z4[1] += diff * A4[i][1];
                    z4[2] += diff * A4[i][2];
                    z4[3] += diff * A4[i][3];
                    if (fabs(diff) > max_d) max_d = fabs(diff);
                }
            }
            if (max_d < 1e-9) break;
        }
        for (int d = 0; d < dim; d++) sol.u[d] = u_nom[d] + z4[d] * inv_sqrt_w[d];
        sol.slack = z4[3] * inv_sqrt_p;
        if (sol.slack < 0.0) sol.slack = 0.0;
        sol.active_count = dim + 1;
        sol.iterations = iters;
        sol.used_slack = 1;
    }

    double max_v = 0.0;
    for (int i = 0; i < m; i++) {
        double v = cs.b[i] - dot_dim(cs.a[i], sol.u, dim) - sol.slack;
        if (v > max_v) max_v = v;
    }
    sol.max_violation = max_v;
    return sol;
}

} // namespace cbf
