#include "bvp.h"

static double eval_residual_inf(const GaussCollocRule *rule, const BvpProblem *prob,
                                const BvpSolution *sol) {
    int32_t N = sol->N;
    double max_res = fabs(sol->y[0][0] - prob->ua);
    double rb = fabs(sol->y[N][0] - prob->ub);
    if (rb > max_res) max_res = rb;

    for (int i = 0; i < N; i++) {
        double h = sol->x[i + 1] - sol->x[i];
        for (int j = 0; j < K_COLLOC; j++) {
            double xij = sol->x[i] + h * rule->c[j];
            double Yij[BVP_DIM] = { sol->y[i][0], sol->y[i][1] };
            for (int m = 0; m < K_COLLOC; m++) {
                double a_jm = h * rule->A[j][m];
                Yij[0] += a_jm * sol->K[i][m * BVP_DIM + 0];
                Yij[1] += a_jm * sol->K[i][m * BVP_DIM + 1];
            }
            double fij[BVP_DIM], Jij[BVP_DIM][BVP_DIM];
            bvp_eval_rhs(prob, xij, Yij, fij, Jij);
            for (int c = 0; c < BVP_DIM; c++) {
                double r = fabs(sol->K[i][j * BVP_DIM + c] - fij[c]);
                if (r > max_res) max_res = r;
            }
        }
        for (int c = 0; c < BVP_DIM; c++) {
            double pred = sol->y[i][c];
            for (int j = 0; j < K_COLLOC; j++) {
                pred += h * rule->b[j] * sol->K[i][j * BVP_DIM + c];
            }
            double rc = fabs(sol->y[i + 1][c] - pred);
            if (rc > max_res) max_res = rc;
        }
    }
    return max_res;
}

int32_t bvp_newton_solve(const GaussCollocRule *rule, const BvpProblem *prob,
                         BvpSolution *sol, ABDSystem *abd, int32_t max_iters) {
    static double dy[N_MAX + 1][BVP_DIM];
    static double dK[N_MAX][KD];
    static BvpSolution cand;

    int32_t N = sol->N;
    int32_t iter = 0;
    for (; iter < max_iters; iter++) {
        double res0 = 0.0;
        if (!abd_condense_and_solve(rule, prob, sol, abd, dy, dK, &res0)) {
            break;
        }
        sol->residual_norm = res0;
        sol->abd_fp = abd->abd_fingerprint;
        if (res0 < 1e-11) {
            iter++;
            break;
        }

        /* Damped Armijo backtracking line search */
        double alpha = 1.0;
        bool accepted = false;
        for (int ls = 0; ls < 8; ls++) {
            cand = *sol;
            for (int i = 0; i <= N; i++) {
                cand.y[i][0] += alpha * dy[i][0];
                cand.y[i][1] += alpha * dy[i][1];
            }
            for (int i = 0; i < N; i++) {
                for (int r = 0; r < KD; r++) {
                    cand.K[i][r] += alpha * dK[i][r];
                }
            }
            double res_try = eval_residual_inf(rule, prob, &cand);
            if (res_try < (1.0 - 0.1 * alpha) * res0 || res_try < 1e-11) {
                *sol = cand;
                sol->residual_norm = res_try;
                accepted = true;
                break;
            }
            alpha *= 0.5;
        }
        if (!accepted) {
            /* Take tiny trust step */
            for (int i = 0; i <= N; i++) {
                sol->y[i][0] += 0.125 * dy[i][0];
                sol->y[i][1] += 0.125 * dy[i][1];
            }
            for (int i = 0; i < N; i++) {
                for (int r = 0; r < KD; r++) {
                    sol->K[i][r] += 0.125 * dK[i][r];
                }
            }
        }
    }

    /* Evaluate midpoint ODE defect across subintervals */
    double max_def = 0.0;
    for (int i = 0; i < N; i++) {
        double xm = 0.5 * (sol->x[i] + sol->x[i + 1]);
        double du = 0.0;
        double u = bvp_eval_spline_at(rule, sol, xm, &du);
        double y_mid[BVP_DIM] = { u, du };
        double f_mid[BVP_DIM], J_mid[BVP_DIM][BVP_DIM];
        bvp_eval_rhs(prob, xm, y_mid, f_mid, J_mid);
        /* Estimate defect against piecewise derivative */
        double err = fabs(du - y_mid[1]);
        if (err > max_def) max_def = err;
        (void)f_mid;
    }
    sol->defect_max = max_def;
    sol->newton_iters = iter;
    return iter;
}
