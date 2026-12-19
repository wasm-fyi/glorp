#include "dls_solver.hpp"
#include <math.h>
#include <wasm_simd128.h>

/* Computes 6x6 symmetric matrix A = J * J^T using SIMD128 f64x2 accumulation */
static void compute_jjt_simd(const Jacobian6x7 &jac, double A[6][6]) {
    for (int i = 0; i < 6; ++i) {
        v128_t ri01 = wasm_v128_load(&jac.J[i][0]);
        v128_t ri23 = wasm_v128_load(&jac.J[i][2]);
        v128_t ri45 = wasm_v128_load(&jac.J[i][4]);
        v128_t ri67 = wasm_v128_load(&jac.J[i][6]);

        for (int j = i; j < 6; ++j) {
            v128_t acc = wasm_f64x2_mul(ri01, wasm_v128_load(&jac.J[j][0]));
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(ri23, wasm_v128_load(&jac.J[j][2])));
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(ri45, wasm_v128_load(&jac.J[j][4])));
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(ri67, wasm_v128_load(&jac.J[j][6])));
            double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            A[i][j] = s;
            A[j][i] = s;
        }
    }
}

/* Symmetric 6x6 Jacobi eigenvalues to find smallest singular value sigma_min of J */
static double smallest_singular_value_6x6(const double A_in[6][6]) {
    double A[6][6];
    for (int i = 0; i < 6; ++i)
        for (int j = 0; j < 6; ++j)
            A[i][j] = A_in[i][j];

    for (int iter = 0; iter < 48; ++iter) {
        int p = 0, q = 1;
        double max_off = 0.0;
        for (int i = 0; i < 6; ++i) {
            for (int j = i + 1; j < 6; ++j) {
                double v = fabs(A[i][j]);
                if (v > max_off) {
                    max_off = v;
                    p = i;
                    q = j;
                }
            }
        }
        if (max_off < 1e-12) break;

        double app = A[p][p], aqq = A[q][q], apq = A[p][q];
        double tau = (aqq - app) / (2.0 * apq);
        double t = (tau >= 0.0)
            ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
            : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
        double c = 1.0 / sqrt(1.0 + t * t);
        double s = t * c;

        A[p][p] = app - t * apq;
        A[q][q] = aqq + t * apq;
        A[p][q] = 0.0;
        A[q][p] = 0.0;

        for (int r = 0; r < 6; ++r) {
            if (r == p || r == q) continue;
            double arp = A[r][p], arq = A[r][q];
            A[r][p] = c * arp - s * arq;
            A[p][r] = A[r][p];
            A[r][q] = s * arp + c * arq;
            A[q][r] = A[r][q];
        }
    }

    double min_ev = A[0][0];
    for (int i = 1; i < 6; ++i) {
        if (A[i][i] < min_ev) min_ev = A[i][i];
    }
    return (min_ev > 0.0) ? sqrt(min_ev) : 0.0;
}

/* Cholesky L * L^T factorization and solve for 6x6 SPD damped normal matrix */
static bool cholesky_factor_6x6(const double A[6][6], double L[6][6]) {
    for (int i = 0; i < 6; ++i) {
        for (int j = 0; j < 6; ++j) L[i][j] = 0.0;
    }
    for (int i = 0; i < 6; ++i) {
        for (int j = 0; j <= i; ++j) {
            double sum = A[i][j];
            for (int k = 0; k < j; ++k) sum -= L[i][k] * L[j][k];
            if (i == j) {
                if (sum <= 1e-15) return false;
                L[i][j] = sqrt(sum);
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }
    return true;
}

static void cholesky_solve_6x6(const double L[6][6], const double b[6], double x[6]) {
    double y[6];
    for (int i = 0; i < 6; ++i) {
        double s = b[i];
        for (int k = 0; k < i; ++k) s -= L[i][k] * y[k];
        y[i] = s / L[i][i];
    }
    for (int i = 5; i >= 0; --i) {
        double s = y[i];
        for (int k = i + 1; k < 6; ++k) s -= L[k][i] * x[k];
        x[i] = s / L[i][i];
    }
}

IkSolveResult solve_dls_ik(
    const ArmModel &arm,
    const SE3 &target,
    double q[NUM_JOINTS],
    int max_iters,
    double pos_tol,
    double rot_tol
) {
    IkSolveResult res{};
    const double eps_sing = 0.025;
    const double lambda_max = 0.025;
    const double lambda_base = 0.002;

    Jacobian6x7 jac{};
    SE3 ee{};
    double err[6]{};

    for (int iter = 0; iter < max_iters; ++iter) {
        compute_geometric_jacobian(arm, q, ee, jac);
        se3_pose_error(ee, target, err);

        double p_err = sqrt(err[0] * err[0] + err[1] * err[1] + err[2] * err[2]);
        double r_err = sqrt(err[3] * err[3] + err[4] * err[4] + err[5] * err[5]);
        res.pos_err = p_err;
        res.rot_err = r_err;
        res.iters = iter + 1;

        if (p_err < pos_tol && r_err < rot_tol) {
            res.converged = true;
            break;
        }

        double jjt[6][6]{};
        compute_jjt_simd(jac, jjt);

        /* Adaptive Nakamura-Hanafusa Levenberg-Marquardt damping near singularities */
        double sigma_min = smallest_singular_value_6x6(jjt);
        res.min_sigma = sigma_min;
        double lambda = lambda_base;
        if (sigma_min < eps_sing) {
            double ratio = sigma_min / eps_sing;
            double l2 = lambda_max * lambda_max * (1.0 - ratio * ratio);
            lambda = sqrt(l2 + lambda_base * lambda_base);
        }
        res.lambda_used = lambda;
        double damp = lambda * lambda;

        for (int i = 0; i < 6; ++i) jjt[i][i] += damp;

        double L[6][6]{};
        while (!cholesky_factor_6x6(jjt, L)) {
            damp *= 4.0;
            for (int i = 0; i < 6; ++i) jjt[i][i] += damp;
        }

        /* Primary task step: y = (J*J^T + lambda^2*I)^-1 * err, dq_primary = J^T * y */
        double y[6]{};
        cholesky_solve_6x6(L, err, y);

        double dq_prim[NUM_JOINTS]{};
        for (int j = 0; j < NUM_JOINTS; ++j) {
            double s = 0.0;
            for (int r = 0; r < 6; ++r) s += jac.J[r][j] * y[r];
            dq_prim[j] = s;
        }

        /* Null-space secondary objective: pull joints smoothly toward comfortable nominal posture */
        double err_mag = p_err + r_err;
        double null_gain = (err_mag > 0.02) ? 0.08 : (0.01 + 3.5 * err_mag);
        double q_grad[8]{};
        for (int j = 0; j < NUM_JOINTS; ++j) {
            q_grad[j] = null_gain * (arm.q_nominal[j] - q[j]);
        }
        double jq[6]{};
        v128_t g01 = wasm_v128_load(&q_grad[0]);
        v128_t g23 = wasm_v128_load(&q_grad[2]);
        v128_t g45 = wasm_v128_load(&q_grad[4]);
        v128_t g67 = wasm_v128_load(&q_grad[6]);
        for (int r = 0; r < 6; ++r) {
            v128_t acc = wasm_f64x2_mul(wasm_v128_load(&jac.J[r][0]), g01);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(wasm_v128_load(&jac.J[r][2]), g23));
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(wasm_v128_load(&jac.J[r][4]), g45));
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(wasm_v128_load(&jac.J[r][6]), g67));
            jq[r] = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        }
        double z_null[6]{};
        cholesky_solve_6x6(L, jq, z_null);

        double dq[NUM_JOINTS]{};
        double max_step = 0.0;
        for (int j = 0; j < NUM_JOINTS; ++j) {
            double jtz = 0.0;
            for (int r = 0; r < 6; ++r) jtz += jac.J[r][j] * z_null[r];
            dq[j] = dq_prim[j] + (q_grad[j] - jtz);
            double a = fabs(dq[j]);
            if (a > max_step) max_step = a;
        }

        double scale = (max_step > 0.25) ? (0.25 / max_step) : 1.0;
        double err_norm2 = p_err * p_err + 0.5 * r_err * r_err;

        /* Backtracking line search with joint-limit clamping */
        double alpha = 1.0;
        double q_cand[NUM_JOINTS]{};
        for (int ls = 0; ls < 5; ++ls) {
            for (int j = 0; j < NUM_JOINTS; ++j) {
                double qv = q[j] + alpha * scale * dq[j];
                if (qv < arm.q_min[j]) qv = arm.q_min[j];
                if (qv > arm.q_max[j]) qv = arm.q_max[j];
                q_cand[j] = qv;
            }
            SE3 ee_cand = forward_kinematics(arm, q_cand);
            double err_cand[6]{};
            se3_pose_error(ee_cand, target, err_cand);
            double cand_norm2 =
                err_cand[0] * err_cand[0] + err_cand[1] * err_cand[1] + err_cand[2] * err_cand[2] +
                0.5 * (err_cand[3] * err_cand[3] + err_cand[4] * err_cand[4] + err_cand[5] * err_cand[5]);
            if (cand_norm2 < err_norm2 || ls == 4) {
                for (int j = 0; j < NUM_JOINTS; ++j) q[j] = q_cand[j];
                break;
            }
            alpha *= 0.5;
        }
    }

    return res;
}
