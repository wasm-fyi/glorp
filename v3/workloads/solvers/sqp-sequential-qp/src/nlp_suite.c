#include "sqp.h"
#include <math.h>
#include <string.h>

/* 1. Hock-Schittkowski #71 (HS71) */
static void eval_hs71(int32_t n, int32_t m, const double *x,
                      double *f_out, double *gf, double *c, double *J, void *ctx) {
    (void)n; (void)m; (void)ctx;
    double x0 = x[0], x1 = x[1], x2 = x[2], x3 = x[3];
    *f_out = x0 * x3 * (x0 + x1 + x2) + x2;
    if (gf) {
        gf[0] = x3 * (2.0 * x0 + x1 + x2);
        gf[1] = x0 * x3;
        gf[2] = x0 * x3 + 1.0;
        gf[3] = x0 * (x0 + x1 + x2);
    }
    c[0] = x0 * x0 + x1 * x1 + x2 * x2 + x3 * x3 - 40.0;
    c[1] = x0 * x1 * x2 * x3 - 25.0;
    if (J) {
        J[0 * 4 + 0] = 2.0 * x0;
        J[0 * 4 + 1] = 2.0 * x1;
        J[0 * 4 + 2] = 2.0 * x2;
        J[0 * 4 + 3] = 2.0 * x3;
        J[1 * 4 + 0] = x1 * x2 * x3;
        J[1 * 4 + 1] = x0 * x2 * x3;
        J[1 * 4 + 2] = x0 * x1 * x3;
        J[1 * 4 + 3] = x0 * x1 * x2;
    }
}

/* 2. Coupled 6D Rosenbrock with hyperplane equality + ball & quadratic inequalities */
static void eval_rosenbrock_con(int32_t n, int32_t m, const double *x,
                                double *f_out, double *gf, double *c, double *J, void *ctx) {
    (void)m; (void)ctx;
    double f = 0.0;
    if (gf) memset(gf, 0, (size_t)n * sizeof(double));
    for (int32_t i = 0; i < n - 1; i++) {
        double d1 = x[i + 1] - x[i] * x[i];
        double d2 = 1.0 - x[i];
        f += 10.0 * d1 * d1 + d2 * d2;
        if (gf) {
            gf[i] += -40.0 * x[i] * d1 - 2.0 * d2;
            gf[i + 1] += 20.0 * d1;
        }
    }
    *f_out = f;

    double sum_x = 0.0, sum_x2 = 0.0;
    for (int32_t i = 0; i < n; i++) {
        sum_x += x[i];
        sum_x2 += x[i] * x[i];
    }
    c[0] = sum_x - 3.6;
    c[1] = 4.2 - sum_x2;
    c[2] = x[0] * x[1] + x[2] * x[2] - 0.45;
    if (J) {
        memset(J, 0, (size_t)(3 * n) * sizeof(double));
        for (int32_t i = 0; i < n; i++) {
            J[0 * n + i] = 1.0;
            J[1 * n + i] = -2.0 * x[i];
        }
        J[2 * n + 0] = x[1];
        J[2 * n + 1] = x[0];
        J[2 * n + 2] = 2.0 * x[2];
    }
}

/* 3. 6-bar structural truss weight minimization with compliance & buckling limits */
static void eval_truss(int32_t n, int32_t m, const double *x,
                       double *f_out, double *gf, double *c, double *J, void *ctx) {
    (void)m; (void)ctx;
    static const double L[6] = { 1.0, 1.414, 1.0, 1.2, 1.414, 1.1 };
    static const double F[6] = { 2.2, 3.0, 1.8, 2.5, 2.8, 1.6 };
    double f = 0.0;
    for (int32_t i = 0; i < n; i++) {
        f += L[i] * x[i];
        if (gf) gf[i] = L[i];
    }
    *f_out = f;

    /* c0: weighted stiffness sum equality */
    double stiff = 0.0;
    for (int32_t i = 0; i < n; i++) stiff += x[i] / L[i];
    c[0] = stiff - 10.5;

    /* c1, c2: compliance upper bounds sum(F_i^2 * L_i / x_i) <= C_max */
    double comp1 = 0.0, comp2 = 0.0;
    for (int32_t i = 0; i < 3; i++) comp1 += (F[i] * F[i] * L[i]) / x[i];
    for (int32_t i = 3; i < 6; i++) comp2 += (F[i] * F[i] * L[i]) / x[i];
    c[1] = 12.0 - comp1;
    c[2] = 11.0 - comp2;

    /* c3: coupled nonlinear stress-area coupling */
    c[3] = x[0] * x[1] + x[2] * x[3] + x[4] * x[5] - 7.5;

    if (J) {
        memset(J, 0, (size_t)(4 * n) * sizeof(double));
        for (int32_t i = 0; i < n; i++) {
            J[0 * n + i] = 1.0 / L[i];
        }
        for (int32_t i = 0; i < 3; i++) {
            J[1 * n + i] = (F[i] * F[i] * L[i]) / (x[i] * x[i]);
        }
        for (int32_t i = 3; i < 6; i++) {
            J[2 * n + i] = (F[i] * F[i] * L[i]) / (x[i] * x[i]);
        }
        J[3 * n + 0] = x[1]; J[3 * n + 1] = x[0];
        J[3 * n + 2] = x[3]; J[3 * n + 3] = x[2];
        J[3 * n + 4] = x[5]; J[3 * n + 5] = x[4];
    }
}

/* 4. Chemical equilibrium Gibbs free energy minimization */
static void eval_gibbs(int32_t n, int32_t m, const double *x,
                       double *f_out, double *gf, double *c, double *J, void *ctx) {
    (void)m; (void)ctx;
    static const double g0[6] = { -6.089, -17.164, -34.054, -5.914, -24.721, -14.986 };
    double S = 0.0;
    for (int32_t i = 0; i < n; i++) S += x[i];
    double f = 0.0;
    for (int32_t i = 0; i < n; i++) {
        double ratio = x[i] / S;
        double lnr = log(ratio);
        f += x[i] * (g0[i] + lnr);
        if (gf) gf[i] = g0[i] + lnr;
    }
    *f_out = f;

    /* Atom balance equalities: A * x = b */
    c[0] = x[0] + 2.0 * x[1] + x[2] + 2.0 * x[4] - 2.2;
    c[1] = x[2] + x[3] + x[4] + 2.0 * x[5] - 1.8;
    /* Nonlinear activity constraint: x0*x3 <= 0.45 => 0.45 - x0*x3 >= 0 */
    c[2] = 0.45 - x[0] * x[3];

    if (J) {
        static const double row0[6] = { 1.0, 2.0, 1.0, 0.0, 2.0, 0.0 };
        static const double row1[6] = { 0.0, 0.0, 1.0, 1.0, 1.0, 2.0 };
        memset(J, 0, (size_t)(3 * n) * sizeof(double));
        for (int32_t i = 0; i < n; i++) {
            J[0 * n + i] = row0[i];
            J[1 * n + i] = row1[i];
        }
        J[2 * n + 0] = -x[3];
        J[2 * n + 3] = -x[0];
    }
}

/* 5. Planar optimal trajectory shooting (4 headings + 4 step lengths) */
static void eval_traj(int32_t n, int32_t m, const double *x,
                      double *f_out, double *gf, double *c, double *J, void *ctx) {
    (void)m; (void)ctx;
    /* x[0..3] = angles theta_k, x[4..7] = step speeds v_k */
    double f = 0.0;
    if (gf) memset(gf, 0, (size_t)n * sizeof(double));
    for (int32_t k = 0; k < 4; k++) {
        double v = x[4 + k];
        f += 0.5 * v * v;
        if (gf) gf[4 + k] += v;
        if (k > 0) {
            double dth = x[k] - x[k - 1];
            f += 1.5 * dth * dth;
            if (gf) {
                gf[k] += 3.0 * dth;
                gf[k - 1] -= 3.0 * dth;
            }
        }
    }
    *f_out = f;

    double px = 0.0, py = 0.0;
    double px2 = 0.0, py2 = 0.0;
    for (int32_t k = 0; k < 4; k++) {
        double cs = cos(x[k]), sn = sin(x[k]);
        px += x[4 + k] * cs;
        py += x[4 + k] * sn;
        if (k < 2) {
            px2 = px;
            py2 = py;
        }
    }
    /* Terminal position equality (px, py) = (3.2, 2.1) */
    c[0] = px - 3.2;
    c[1] = py - 2.1;
    /* Mid-course obstacle avoidance outside disk centered at (1.3, 0.8) radius 0.65 */
    double dx = px2 - 1.3, dy = py2 - 0.8;
    c[2] = dx * dx + dy * dy - 0.65 * 0.65;
    /* Total thrust budget */
    c[3] = 5.2 - (x[4] + x[5] + x[6] + x[7]);

    if (J) {
        memset(J, 0, (size_t)(4 * n) * sizeof(double));
        for (int32_t k = 0; k < 4; k++) {
            double cs = cos(x[k]), sn = sin(x[k]);
            J[0 * n + k] = -x[4 + k] * sn;
            J[0 * n + 4 + k] = cs;
            J[1 * n + k] = x[4 + k] * cs;
            J[1 * n + 4 + k] = sn;
            if (k < 2) {
                J[2 * n + k] = 2.0 * dx * (-x[4 + k] * sn) + 2.0 * dy * (x[4 + k] * cs);
                J[2 * n + 4 + k] = 2.0 * dx * cs + 2.0 * dy * sn;
            }
            J[3 * n + 4 + k] = -1.0;
        }
    }
}

int32_t nlp_suite_count(void) { return 5; }

void nlp_suite_get(int32_t idx, sqp_problem_t *p) {
    memset(p, 0, sizeof(*p));
    switch (idx) {
    case 0: /* HS71 */
        p->n = 4; p->m_eq = 1; p->m_total = 2;
        p->x0[0] = 1.0; p->x0[1] = 5.0; p->x0[2] = 5.0; p->x0[3] = 1.0;
        for (int32_t j = 0; j < 4; j++) { p->lb[j] = 1.0; p->ub[j] = 5.0; }
        p->eval = eval_hs71;
        break;
    case 1: /* Coupled Rosenbrock */
        p->n = 6; p->m_eq = 1; p->m_total = 3;
        for (int32_t j = 0; j < 6; j++) { p->x0[j] = 0.55; p->lb[j] = -2.5; p->ub[j] = 2.5; }
        p->eval = eval_rosenbrock_con;
        break;
    case 2: /* 6-bar truss */
        p->n = 6; p->m_eq = 1; p->m_total = 4;
        for (int32_t j = 0; j < 6; j++) { p->x0[j] = 2.0; p->lb[j] = 0.35; p->ub[j] = 6.0; }
        p->eval = eval_truss;
        break;
    case 3: /* Gibbs equilibrium */
        p->n = 6; p->m_eq = 2; p->m_total = 3;
        p->x0[0] = 0.4; p->x0[1] = 0.5; p->x0[2] = 0.4;
        p->x0[3] = 0.4; p->x0[4] = 0.3; p->x0[5] = 0.3;
        for (int32_t j = 0; j < 6; j++) { p->lb[j] = 0.03; p->ub[j] = 4.0; }
        p->eval = eval_gibbs;
        break;
    default: /* Trajectory shooting */
        p->n = 8; p->m_eq = 2; p->m_total = 4;
        for (int32_t k = 0; k < 4; k++) {
            p->x0[k] = 0.35 + 0.12 * (double)k;
            p->lb[k] = -1.2; p->ub[k] = 1.6;
            p->x0[4 + k] = 1.05;
            p->lb[4 + k] = 0.2; p->ub[4 + k] = 2.5;
        }
        p->eval = eval_traj;
        break;
    }
}
