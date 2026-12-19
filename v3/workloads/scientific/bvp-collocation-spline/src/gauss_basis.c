#include "bvp.h"

/* 4-point Gauss-Legendre rule on [0, 1] and 8th-order implicit Runge-Kutta-Gauss tableau */
void gauss_init_rule(GaussCollocRule *rule) {
    /* Exact 53-bit IEEE-754 Gauss-Legendre nodes shifted to [0, 1]: 0.5 * (1 + xi) */
    const double s1 = sqrt(525.0 - 70.0 * sqrt(30.0)) / 35.0;
    const double s2 = sqrt(525.0 + 70.0 * sqrt(30.0)) / 35.0;
    const double w1 = (18.0 + sqrt(30.0)) / 72.0;
    const double w2 = (18.0 - sqrt(30.0)) / 72.0;

    rule->c[0] = 0.5 * (1.0 - s2);
    rule->c[1] = 0.5 * (1.0 - s1);
    rule->c[2] = 0.5 * (1.0 + s1);
    rule->c[3] = 0.5 * (1.0 + s2);

    rule->b[0] = w2;
    rule->b[1] = w1;
    rule->b[2] = w1;
    rule->b[3] = w2;

    /* Compute Runge-Kutta collocation matrix A_{ij} = \int_0^{c_i} L_j(t) dt
     * using shifted 4-point Gauss quadrature on [0, c_i] (exact up to degree 7!).
     */
    for (int i = 0; i < K_COLLOC; i++) {
        double ci = rule->c[i];
        for (int j = 0; j < K_COLLOC; j++) {
            double integral = 0.0;
            for (int q = 0; q < K_COLLOC; q++) {
                double t = ci * rule->c[q];
                double lag = 1.0;
                for (int m = 0; m < K_COLLOC; m++) {
                    if (m != j) {
                        lag *= (t - rule->c[m]) / (rule->c[j] - rule->c[m]);
                    }
                }
                integral += rule->b[q] * lag;
            }
            rule->A[i][j] = ci * integral;
        }
    }
}

void bvp_eval_rhs(const BvpProblem *prob, double x, const double y[BVP_DIM],
                  double f[BVP_DIM], double J[BVP_DIM][BVP_DIM]) {
    (void)x;
    f[0] = y[1];
    J[0][0] = 0.0;
    J[0][1] = 1.0;

    if (prob->kind == BVP_BRATU) {
        double lam = prob->param;
        double u = y[0];
        if (u > 25.0) u = 25.0;
        if (u < -25.0) u = -25.0;
        double eu = exp(u);
        f[1] = -lam * eu;
        J[1][0] = -lam * eu;
        J[1][1] = 0.0;
    } else {
        double mu = prob->param;
        double z = mu * y[0];
        if (z > 20.0) z = 20.0;
        if (z < -20.0) z = -20.0;
        double ez = exp(z);
        double emz = exp(-z);
        double sh = 0.5 * (ez - emz);
        double ch = 0.5 * (ez + emz);
        f[1] = mu * sh;
        J[1][0] = mu * mu * ch;
        J[1][1] = 0.0;
    }
}

void bvp_init_uniform_mesh(BvpSolution *sol, int32_t N, const BvpProblem *prob) {
    memset(sol, 0, sizeof(*sol));
    sol->N = N;
    for (int i = 0; i <= N; i++) {
        double xi = (double)i / (double)N;
        sol->x[i] = xi;
        sol->y[i][0] = prob->ua + (prob->ub - prob->ua) * xi + 0.1 * sin(M_PI * xi);
        sol->y[i][1] = (prob->ub - prob->ua) + 0.1 * M_PI * cos(M_PI * xi);
    }
}

double bvp_eval_spline_at(const GaussCollocRule *rule, const BvpSolution *sol,
                          double xq, double *out_du) {
    int32_t N = sol->N;
    int32_t idx = N - 1;
    for (int i = 0; i < N; i++) {
        if (xq <= sol->x[i + 1] || i == N - 1) {
            idx = i;
            break;
        }
    }
    double h = sol->x[idx + 1] - sol->x[idx];
    double s = (xq - sol->x[idx]) / h;
    if (s < 0.0) s = 0.0;
    if (s > 1.0) s = 1.0;

    /* Evaluate continuous collocation polynomial y(x_i + s*h) = y_i + h * sum_{j} beta_j(s) K_{i,j} */
    double u = sol->y[idx][0];
    double du = sol->y[idx][1];
    for (int j = 0; j < K_COLLOC; j++) {
        /* Integrate Lagrange basis L_j(t) from 0 to s via 4-pt Gauss quadrature */
        double integral = 0.0;
        for (int q = 0; q < K_COLLOC; q++) {
            double t = s * rule->c[q];
            double lag = 1.0;
            for (int m = 0; m < K_COLLOC; m++) {
                if (m != j) lag *= (t - rule->c[m]) / (rule->c[j] - rule->c[m]);
            }
            integral += rule->b[q] * lag;
        }
        double wj = h * s * integral;
        u += wj * sol->K[idx][j * BVP_DIM + 0];
        du += wj * sol->K[idx][j * BVP_DIM + 1];
    }
    if (out_du) *out_du = du;
    return u;
}

void bvp_refine_mesh(BvpSolution *sol, int32_t new_N, const GaussCollocRule *rule) {
    /* Equidistribute curvature/slope monitor |y''|^(1/4) to place finer nodes in boundary layers */
    double old_x[N_MAX + 1];
    double old_y[N_MAX + 1][BVP_DIM];
    double old_K[N_MAX][KD];
    int32_t old_N = sol->N;
    memcpy(old_x, sol->x, sizeof(double) * (size_t)(old_N + 1));
    memcpy(old_y, sol->y, sizeof(double) * (size_t)(old_N + 1) * BVP_DIM);
    memcpy(old_K, sol->K, sizeof(double) * (size_t)old_N * KD);

    double cum_mon[N_MAX + 1];
    cum_mon[0] = 0.0;
    for (int i = 0; i < old_N; i++) {
        double h = old_x[i + 1] - old_x[i];
        double max_jump = 1e-4;
        for (int j = 0; j < K_COLLOC; j++) {
            double k1 = fabs(old_K[i][j * BVP_DIM + 1]);
            if (k1 > max_jump) max_jump = k1;
        }
        double mon = pow(max_jump, 0.25) + 0.25;
        cum_mon[i + 1] = cum_mon[i] + h * mon;
    }
    double total_mon = cum_mon[old_N];

    double new_x[N_MAX + 1];
    double new_y[N_MAX + 1][BVP_DIM];
    new_x[0] = 0.0;
    new_x[new_N] = 1.0;

    int cur = 0;
    for (int i = 1; i < new_N; i++) {
        double target = total_mon * ((double)i / (double)new_N);
        while (cur + 1 < old_N && cum_mon[cur + 1] < target) cur++;
        double denom = cum_mon[cur + 1] - cum_mon[cur];
        double frac = denom > 1e-15 ? (target - cum_mon[cur]) / denom : 0.0;
        new_x[i] = old_x[cur] + frac * (old_x[cur + 1] - old_x[cur]);
    }

    for (int i = 0; i <= new_N; i++) {
        double du = 0.0;
        new_y[i][0] = bvp_eval_spline_at(rule, sol, new_x[i], &du);
        new_y[i][1] = du;
    }

    sol->N = new_N;
    memcpy(sol->x, new_x, sizeof(double) * (size_t)(new_N + 1));
    memcpy(sol->y, new_y, sizeof(double) * (size_t)(new_N + 1) * BVP_DIM);
    /* Initialize stage slopes on refined mesh */
    for (int i = 0; i < new_N; i++) {
        for (int j = 0; j < K_COLLOC; j++) {
            double t = rule->c[j];
            sol->K[i][j * BVP_DIM + 0] = (1.0 - t) * new_y[i][1] + t * new_y[i + 1][1];
            sol->K[i][j * BVP_DIM + 1] = (new_y[i + 1][1] - new_y[i][1]) / (new_x[i + 1] - new_x[i]);
        }
    }
}
