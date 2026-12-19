#include "bitstar.h"
#include "glorp_shim.h"

static double rng_u01(uint64_t *state) {
    uint64_t r = glorp_splitmix64(state);
    return (double)(r >> 11) * (1.0 / 9007199254740992.0);
}

static double rng_normal(uint64_t *state) {
    double u1 = rng_u01(state);
    double u2 = rng_u01(state);
    if (u1 < 1e-12) u1 = 1e-12;
    return sqrt(-2.0 * log(u1)) * cos(6.28318530717958647692 * u2);
}

void phs_init(PHSSampler *s, const Config6 *start, const Config6 *goal, uint64_t seed) {
    s->start = *start;
    s->goal = *goal;
    s->rng = seed;
    s->c_min = cfg_dist(start, goal);
    for (int i = 0; i < BIT_DOF; i++) {
        s->center.q[i] = 0.5 * (start->q[i] + goal->q[i]);
    }

    /* Build exact orthogonal Householder reflection C in O(6) mapping e0 -> a1 = (goal - start)/c_min */
    double a1[BIT_DOF];
    double inv_c = s->c_min > 1e-9 ? (1.0 / s->c_min) : 0.0;
    for (int i = 0; i < BIT_DOF; i++) {
        a1[i] = (goal->q[i] - start->q[i]) * inv_c;
    }

    double u[BIT_DOF];
    u[0] = a1[0] - 1.0;
    for (int i = 1; i < BIT_DOF; i++) u[i] = a1[i];

    double norm2 = 0.0;
    for (int i = 0; i < BIT_DOF; i++) norm2 += u[i] * u[i];

    if (norm2 < 1e-12) {
        for (int i = 0; i < BIT_DOF; i++) {
            for (int j = 0; j < BIT_DOF; j++) {
                s->rot[i][j] = (i == j) ? 1.0 : 0.0;
            }
        }
    } else {
        double beta = 2.0 / norm2;
        for (int i = 0; i < BIT_DOF; i++) {
            for (int j = 0; j < BIT_DOF; j++) {
                s->rot[i][j] = ((i == j) ? 1.0 : 0.0) - beta * u[i] * u[j];
            }
        }
    }
}

/* Measure of 6D prolate hyperspheroid:
 * lambda(X_fhat) = zeta_6 * (c_best / 2) * (sqrt(c_best^2 - c_min^2) / 2)^5, zeta_6 = pi^3 / 6 */
double phs_measure(double c_best, double c_min) {
    if (c_best >= BIT_INF * 0.5 || c_best <= c_min + 1e-9) {
        return 1e12;
    }
    const double zeta6 = 5.167712780049970; /* pi^3 / 6 */
    double r1 = 0.5 * c_best;
    double rk = 0.5 * sqrt(c_best * c_best - c_min * c_min);
    double rk5 = rk * rk * rk * rk * rk;
    return zeta6 * r1 * rk5;
}

/* Sample uniformly inside the 6D Prolate Hyperspheroid (if c_best < inf) or full C-space */
bool phs_sample(PHSSampler *s, const RobotEnv *env, double c_best, Config6 *out_cfg) {
    const bool informed = (c_best < BIT_INF * 0.5) && (c_best > s->c_min + 1e-6);

    for (int attempt = 0; attempt < 48; attempt++) {
        Config6 cand;
        if (informed) {
            /* Uniform sample inside unit 6-ball: normal direction * U^(1/6) */
            double x_ball[BIT_DOF];
            double n2 = 0.0;
            for (int i = 0; i < BIT_DOF; i++) {
                double g = rng_normal(&s->rng);
                x_ball[i] = g;
                n2 += g * g;
            }
            if (n2 < 1e-12) continue;
            double u = rng_u01(&s->rng);
            if (u < 1e-12) u = 1e-12;
            double rad = pow(u, 1.0 / (double)BIT_DOF) / sqrt(n2);

            double r1 = 0.5 * c_best;
            double rk = 0.5 * sqrt(c_best * c_best - s->c_min * s->c_min);
            double scaled[BIT_DOF];
            scaled[0] = x_ball[0] * rad * r1;
            for (int i = 1; i < BIT_DOF; i++) {
                scaled[i] = x_ball[i] * rad * rk;
            }

            bool in_bounds = true;
            for (int i = 0; i < BIT_DOF; i++) {
                double val = s->center.q[i];
                for (int j = 0; j < BIT_DOF; j++) {
                    val += s->rot[i][j] * scaled[j];
                }
                cand.q[i] = val;
                if (val < env->q_min[i] || val > env->q_max[i]) {
                    in_bounds = false;
                }
            }
            if (!in_bounds) continue;
        } else {
            /* Uniform C-space sample with slight corridor bias on early uninformed phase */
            for (int i = 0; i < BIT_DOF; i++) {
                double u = rng_u01(&s->rng);
                cand.q[i] = env->q_min[i] + u * (env->q_max[i] - env->q_min[i]);
            }
        }

        if (robot_state_valid(env, &cand)) {
            *out_cfg = cand;
            return true;
        }
    }
    return false;
}
