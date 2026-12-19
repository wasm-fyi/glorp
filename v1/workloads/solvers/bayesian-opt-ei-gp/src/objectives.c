#include "gp.h"

static double halton(int index, int base) {
    double f = 1.0;
    double r = 0.0;
    int i = index;
    while (i > 0) {
        f /= (double)base;
        r += f * (double)(i % base);
        i /= base;
    }
    return r;
}

// 2D Branin-Hoo on [0, 1]^2 -> [-5, 10] x [0, 15], global min ~0.397887
static double obj_branin(const double *u) {
    double x1 = -5.0 + 15.0 * u[0];
    double x2 = 15.0 * u[1];
    double a = 1.0;
    double b = 5.1 / (4.0 * M_PI * M_PI);
    double c = 5.0 / M_PI;
    double r = 6.0;
    double s = 10.0;
    double t = 1.0 / (8.0 * M_PI);
    double term = x2 - b * x1 * x1 + c * x1 - r;
    return a * term * term + s * (1.0 - t) * cos(x1) + s;
}

// 2D Six-Hump Camel on [0, 1]^2 -> [-2, 2] x [-1, 1], global min ~-1.031628
static double obj_six_hump_camel(const double *u) {
    double x1 = -2.0 + 4.0 * u[0];
    double x2 = -1.0 + 2.0 * u[1];
    double x1_2 = x1 * x1;
    double x2_2 = x2 * x2;
    return (4.0 - 2.1 * x1_2 + (x1_2 * x1_2) / 3.0) * x1_2 + x1 * x2 + (-4.0 + 4.0 * x2_2) * x2_2;
}

// 3D Hartmann-3 on [0, 1]^3, global min ~-3.86278
static double obj_hartmann3(const double *u) {
    static const double alpha[4] = { 1.0, 1.2, 3.0, 3.2 };
    static const double A[4][3] = {
        { 3.0, 10.0, 30.0 },
        { 0.1, 10.0, 35.0 },
        { 3.0, 10.0, 30.0 },
        { 0.1, 10.0, 35.0 }
    };
    static const double P[4][3] = {
        { 0.3689, 0.1170, 0.2673 },
        { 0.4699, 0.4387, 0.7470 },
        { 0.1091, 0.8732, 0.5547 },
        { 0.03815, 0.5743, 0.8828 }
    };
    double sum = 0.0;
    for (int i = 0; i < 4; ++i) {
        double inner = 0.0;
        for (int j = 0; j < 3; ++j) {
            double d = u[j] - P[i][j];
            inner += A[i][j] * d * d;
        }
        sum += alpha[i] * exp(-inner);
    }
    return -sum;
}

// 4D Rosenbrock on [0, 1]^4 -> [-1.5, 2.0]^4, global min 0.0 at x_i = 1.0
static double obj_rosenbrock4(const double *u) {
    double x[4];
    for (int i = 0; i < 4; ++i) x[i] = -1.5 + 3.5 * u[i];
    double s = 0.0;
    for (int i = 0; i < 3; ++i) {
        double t1 = x[i + 1] - x[i] * x[i];
        double t2 = 1.0 - x[i];
        s += 100.0 * t1 * t1 + t2 * t2;
    }
    return s;
}

void get_bo_problems(BoProblem *out_probs, int *out_count) {
    out_probs[0] = (BoProblem){ "branin-2d", 2, 6, 22, obj_branin };
    out_probs[1] = (BoProblem){ "six-hump-camel-2d", 2, 6, 16, obj_six_hump_camel };
    out_probs[2] = (BoProblem){ "hartmann-3d", 3, 8, 18, obj_hartmann3 };
    out_probs[3] = (BoProblem){ "rosenbrock-4d", 4, 10, 20, obj_rosenbrock4 };
    *out_count = 4;
}

BoSummary run_bo_problem(const BoProblem *prob) {
    static const int primes[BO_MAX_DIM] = { 2, 3, 5, 7, 11, 13 };
    GpModel *gp = (GpModel *)glorp_malloc(sizeof(GpModel));
    gp->dim = prob->dim;
    gp->n_obs = 0;
    gp->lengthscale = 0.35;
    gp->signal_var = 1.0;
    gp->noise_var = 1e-6;

    BoSummary sum;
    sum.best_y = 1e30;
    sum.last_lml = 0.0;
    sum.last_ei = 0.0;
    sum.total_evals = 0;

    // Initial space-filling Halton design
    for (int i = 0; i < prob->init_points; ++i) {
        double x[BO_MAX_DIM];
        for (int d = 0; d < prob->dim; ++d) {
            x[d] = halton(i + 1, primes[d]);
            gp->x_obs[gp->n_obs * prob->dim + d] = x[d];
        }
        double y = prob->fn(x);
        gp->y_obs[gp->n_obs] = y;
        gp->n_obs++;
        sum.total_evals++;
        if (y < sum.best_y) {
            sum.best_y = y;
            for (int d = 0; d < prob->dim; ++d) sum.best_x[d] = x[d];
        }
    }

    // Sequential Bayesian Optimization loop
    for (int iter = 0; iter < prob->bo_iters && gp->n_obs < BO_MAX_OBS; ++iter) {
        if ((iter % 4) == 0) {
            gp_tune_hyperparams(gp);
        } else {
            gp_fit(gp);
        }
        double next_x[BO_MAX_DIM];
        double ei = maximize_ei_direct(gp, sum.best_y, 0.01, 14, next_x);
        double y = prob->fn(next_x);

        for (int d = 0; d < prob->dim; ++d) {
            gp->x_obs[gp->n_obs * prob->dim + d] = next_x[d];
        }
        gp->y_obs[gp->n_obs] = y;
        gp->n_obs++;
        sum.total_evals++;
        sum.last_lml = gp->lml;
        sum.last_ei = ei;

        if (y < sum.best_y) {
            sum.best_y = y;
            for (int d = 0; d < prob->dim; ++d) sum.best_x[d] = next_x[d];
        }
    }

    return sum;
}
