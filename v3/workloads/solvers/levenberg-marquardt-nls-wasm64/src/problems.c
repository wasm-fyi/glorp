#include "lm.h"
#include "glorp_shim.h"
#include <math.h>

static double rand_u(uint64_t *rng) {
    return (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

static void rodrigues_rotate(const double w[3], const double p[3], double out[3]) {
    double theta2 = w[0] * w[0] + w[1] * w[1] + w[2] * w[2];
    if (theta2 < 1e-16) {
        out[0] = p[0] + (w[1] * p[2] - w[2] * p[1]);
        out[1] = p[1] + (w[2] * p[0] - w[0] * p[2]);
        out[2] = p[2] + (w[0] * p[1] - w[1] * p[0]);
        return;
    }
    double theta = sqrt(theta2);
    double inv_t = 1.0 / theta;
    double k[3] = {w[0] * inv_t, w[1] * inv_t, w[2] * inv_t};
    double c = cos(theta);
    double s = sin(theta);
    double kdotp = k[0] * p[0] + k[1] * p[1] + k[2] * p[2];
    double kxp[3] = {
        k[1] * p[2] - k[2] * p[1],
        k[2] * p[0] - k[0] * p[2],
        k[0] * p[1] - k[1] * p[0]
    };
    double factor = (1.0 - c) * kdotp;
    out[0] = p[0] * c + kxp[0] * s + k[0] * factor;
    out[1] = p[1] * c + kxp[1] * s + k[1] * factor;
    out[2] = p[2] * c + kxp[2] * s + k[2] * factor;
}

/* =========================================================================
 * Problem 1: Multi-View Bundle Adjustment
 * 4 cameras (camera 0 fixed at identity; cameras 1..3 have 6 DOF = 18 params)
 * + 10 3D landmarks (30 params) = 48 parameters, 4*10*2 = 80 residuals.
 * ========================================================================= */
#define BA_CAMS 4
#define BA_PTS 10
#define BA_PARAMS 48
#define BA_RES (BA_CAMS * BA_PTS * 2)

typedef struct {
    double obs_u[BA_CAMS * BA_PTS];
    double obs_v[BA_CAMS * BA_PTS];
    double fx, fy;
} ba_ctx_t;

static void ba_project(const ba_ctx_t *ctx, const double *x, double *r_out) {
    for (int c = 0; c < BA_CAMS; c++) {
        double w[3] = {0.0, 0.0, 0.0};
        double t[3] = {0.0, 0.0, 0.0};
        if (c > 0) {
            int base = (c - 1) * 6;
            w[0] = x[base + 0]; w[1] = x[base + 1]; w[2] = x[base + 2];
            t[0] = x[base + 3]; t[1] = x[base + 4]; t[2] = x[base + 5];
        }
        for (int j = 0; j < BA_PTS; j++) {
            const double *pt = x + 18 + j * 3;
            double rp[3];
            rodrigues_rotate(w, pt, rp);
            double xc = rp[0] + t[0];
            double yc = rp[1] + t[1];
            double zc = rp[2] + t[2];
            if (zc < 0.2) zc = 0.2;
            double u = ctx->fx * (xc / zc);
            double v = ctx->fy * (yc / zc);
            int idx = c * BA_PTS + j;
            r_out[2 * idx + 0] = u - ctx->obs_u[idx];
            r_out[2 * idx + 1] = v - ctx->obs_v[idx];
        }
    }
}

static void ba_eval(const void *vctx, const double *x, double *r_out, double *jac) {
    const ba_ctx_t *ctx = (const ba_ctx_t *)vctx;
    ba_project(ctx, x, r_out);
    if (!jac) return;

    double xp[BA_PARAMS];
    double rp[BA_RES];
    for (int k = 0; k < BA_PARAMS; k++) xp[k] = x[k];
    const double eps = 1e-6;
    for (int k = 0; k < BA_PARAMS; k++) {
        double orig = xp[k];
        xp[k] = orig + eps;
        ba_project(ctx, xp, rp);
        xp[k] = orig;
        double *col = jac + (size_t)k * (size_t)BA_RES;
        for (int i = 0; i < BA_RES; i++) {
            col[i] = (rp[i] - r_out[i]) / eps;
        }
    }
}

int run_bundle_adjustment(uint64_t *hash_acc) {
    uint64_t rng = 0x123456789ABCDEF1ULL;
    ba_ctx_t ctx;
    ctx.fx = 500.0;
    ctx.fy = 500.0;

    double truth[BA_PARAMS];
    // Cameras 1..3 true poses
    truth[0] = 0.04; truth[1] = -0.18; truth[2] = 0.03; truth[3] = -0.9; truth[4] = 0.1; truth[5] = 0.05;
    truth[6] = -0.05; truth[7] = 0.21; truth[8] = -0.04; truth[9] = 1.05; truth[10] = -0.12; truth[11] = 0.08;
    truth[12] = 0.14; truth[13] = 0.06; truth[14] = 0.07; truth[15] = 0.15; truth[16] = -0.85; truth[17] = 0.12;

    for (int j = 0; j < BA_PTS; j++) {
        truth[18 + j * 3 + 0] = (rand_u(&rng) - 0.5) * 3.0;
        truth[18 + j * 3 + 1] = (rand_u(&rng) - 0.5) * 2.4;
        truth[18 + j * 3 + 2] = 4.5 + rand_u(&rng) * 3.0;
    }

    // Generate clean observations + tiny pixel noise
    double zero_obs[BA_RES];
    for (int i = 0; i < BA_CAMS * BA_PTS; i++) {
        ctx.obs_u[i] = 0.0;
        ctx.obs_v[i] = 0.0;
    }
    ba_project(&ctx, truth, zero_obs);
    for (int i = 0; i < BA_CAMS * BA_PTS; i++) {
        ctx.obs_u[i] = zero_obs[2 * i + 0] + (rand_u(&rng) - 0.5) * 0.4;
        ctx.obs_v[i] = zero_obs[2 * i + 1] + (rand_u(&rng) - 0.5) * 0.4;
    }

    // Perturbed initialization
    double x[BA_PARAMS];
    for (int i = 0; i < 18; i++) {
        x[i] = truth[i] + (rand_u(&rng) - 0.5) * 0.14;
    }
    for (int i = 18; i < BA_PARAMS; i++) {
        x[i] = truth[i] + (rand_u(&rng) - 0.5) * 0.35;
    }

    lm_result_t res = lm_solve(&ctx, ba_eval, x, BA_PARAMS, BA_RES, 35, 1e-7, 1e-9);
    if (res.final_cost >= res.init_cost * 0.05) {
        return 1;
    }
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)res.iters);
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)(res.final_cost * 1000.0));
    *hash_acc = lm_simd_hash_params(x, BA_PARAMS, *hash_acc);
    return 0;
}

/* =========================================================================
 * Problem 2: Planar Homography + Radial Distortion (10 params, 120 residuals)
 * ========================================================================= */
#define HOMO_PTS 60
#define HOMO_PARAMS 10
#define HOMO_RES (HOMO_PTS * 2)

typedef struct {
    double sx[HOMO_PTS], sy[HOMO_PTS];
    double ox[HOMO_PTS], oy[HOMO_PTS];
} homo_ctx_t;

static void homo_eval(const void *vctx, const double *x, double *r_out, double *jac) {
    const homo_ctx_t *ctx = (const homo_ctx_t *)vctx;
    double h0 = x[0], h1 = x[1], h2 = x[2];
    double h3 = x[3], h4 = x[4], h5 = x[5];
    double h6 = x[6], h7 = x[7];
    double k1 = x[8], k2 = x[9];

    for (int i = 0; i < HOMO_PTS; i++) {
        double X = ctx->sx[i];
        double Y = ctx->sy[i];
        double u = h0 * X + h1 * Y + h2;
        double v = h3 * X + h4 * Y + h5;
        double w = h6 * X + h7 * Y + 1.0;
        double iw = 1.0 / w;
        double px = u * iw;
        double py = v * iw;
        double r2 = px * px + py * py;
        double r4 = r2 * r2;
        double rad = 1.0 + k1 * r2 + k2 * r4;
        double qx = px * rad;
        double qy = py * rad;

        int row0 = 2 * i;
        int row1 = row0 + 1;
        r_out[row0] = qx - ctx->ox[i];
        r_out[row1] = qy - ctx->oy[i];

        if (jac) {
            double dqx_dpx = rad + 2.0 * k1 * px * px + 4.0 * k2 * r2 * px * px;
            double dqx_dpy = 2.0 * k1 * px * py + 4.0 * k2 * r2 * px * py;
            double dqy_dpx = dqx_dpy;
            double dqy_dpy = rad + 2.0 * k1 * py * py + 4.0 * k2 * r2 * py * py;

            double dpx_dh0 = X * iw, dpx_dh1 = Y * iw, dpx_dh2 = iw;
            double dpy_dh3 = X * iw, dpy_dh4 = Y * iw, dpy_dh5 = iw;
            double dpx_dh6 = -px * X * iw, dpx_dh7 = -px * Y * iw;
            double dpy_dh6 = -py * X * iw, dpy_dh7 = -py * Y * iw;

            jac[0 * HOMO_RES + row0] = dqx_dpx * dpx_dh0;
            jac[0 * HOMO_RES + row1] = dqy_dpx * dpx_dh0;
            jac[1 * HOMO_RES + row0] = dqx_dpx * dpx_dh1;
            jac[1 * HOMO_RES + row1] = dqy_dpx * dpx_dh1;
            jac[2 * HOMO_RES + row0] = dqx_dpx * dpx_dh2;
            jac[2 * HOMO_RES + row1] = dqy_dpx * dpx_dh2;

            jac[3 * HOMO_RES + row0] = dqx_dpy * dpy_dh3;
            jac[3 * HOMO_RES + row1] = dqy_dpy * dpy_dh3;
            jac[4 * HOMO_RES + row0] = dqx_dpy * dpy_dh4;
            jac[4 * HOMO_RES + row1] = dqy_dpy * dpy_dh4;
            jac[5 * HOMO_RES + row0] = dqx_dpy * dpy_dh5;
            jac[5 * HOMO_RES + row1] = dqy_dpy * dpy_dh5;

            jac[6 * HOMO_RES + row0] = dqx_dpx * dpx_dh6 + dqx_dpy * dpy_dh6;
            jac[6 * HOMO_RES + row1] = dqy_dpx * dpx_dh6 + dqy_dpy * dpy_dh6;
            jac[7 * HOMO_RES + row0] = dqx_dpx * dpx_dh7 + dqx_dpy * dpy_dh7;
            jac[7 * HOMO_RES + row1] = dqy_dpx * dpx_dh7 + dqy_dpy * dpy_dh7;

            jac[8 * HOMO_RES + row0] = px * r2;
            jac[8 * HOMO_RES + row1] = py * r2;
            jac[9 * HOMO_RES + row0] = px * r4;
            jac[9 * HOMO_RES + row1] = py * r4;
        }
    }
}

int run_homography_calibration(uint64_t *hash_acc) {
    uint64_t rng = 0xCAFEBABE12345678ULL;
    homo_ctx_t ctx;
    double truth[HOMO_PARAMS] = {1.12, -0.24, 0.35, 0.21, 1.08, -0.28, 0.08, -0.05, -0.15, 0.04};
    for (int i = 0; i < HOMO_PTS; i++) {
        double X = (rand_u(&rng) - 0.5) * 1.8;
        double Y = (rand_u(&rng) - 0.5) * 1.8;
        ctx.sx[i] = X;
        ctx.sy[i] = Y;
        double w = truth[6] * X + truth[7] * Y + 1.0;
        double px = (truth[0] * X + truth[1] * Y + truth[2]) / w;
        double py = (truth[3] * X + truth[4] * Y + truth[5]) / w;
        double r2 = px * px + py * py;
        double rad = 1.0 + truth[8] * r2 + truth[9] * r2 * r2;
        ctx.ox[i] = px * rad + (rand_u(&rng) - 0.5) * 0.004;
        ctx.oy[i] = py * rad + (rand_u(&rng) - 0.5) * 0.004;
    }

    double x[HOMO_PARAMS] = {1.0, 0.0, 0.1, 0.0, 1.0, -0.1, 0.0, 0.0, 0.0, 0.0};
    lm_result_t res = lm_solve(&ctx, homo_eval, x, HOMO_PARAMS, HOMO_RES, 40, 1e-9, 1e-10);
    if (res.final_cost >= res.init_cost * 0.01) {
        return 2;
    }
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)res.iters);
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)(res.final_cost * 1e6));
    *hash_acc = lm_simd_hash_params(x, HOMO_PARAMS, *hash_acc);
    return 0;
}

/* =========================================================================
 * Problem 3: Coupled Trigonometric + Exponential Harmonic Fit (8 params, 64 pts)
 * f(t) = x0 + x1*exp(-x2*t)*cos(x3*t + x4) + x5*exp(-x6*t)*sin(x7*t)
 * ========================================================================= */
#define HAR_PTS 64
#define HAR_PARAMS 8

typedef struct {
    double t[HAR_PTS];
    double y[HAR_PTS];
} har_ctx_t;

static void har_eval(const void *vctx, const double *x, double *r_out, double *jac) {
    const har_ctx_t *ctx = (const har_ctx_t *)vctx;
    for (int i = 0; i < HAR_PTS; i++) {
        double t = ctx->t[i];
        double e1 = exp(-x[2] * t);
        double a1 = x[3] * t + x[4];
        double c1 = cos(a1), s1 = sin(a1);
        double e2 = exp(-x[6] * t);
        double a2 = x[7] * t;
        double s2 = sin(a2), c2 = cos(a2);
        double f = x[0] + x[1] * e1 * c1 + x[5] * e2 * s2;
        r_out[i] = f - ctx->y[i];
        if (jac) {
            jac[0 * HAR_PTS + i] = 1.0;
            jac[1 * HAR_PTS + i] = e1 * c1;
            jac[2 * HAR_PTS + i] = -x[1] * t * e1 * c1;
            jac[3 * HAR_PTS + i] = -x[1] * t * e1 * s1;
            jac[4 * HAR_PTS + i] = -x[1] * e1 * s1;
            jac[5 * HAR_PTS + i] = e2 * s2;
            jac[6 * HAR_PTS + i] = -x[5] * t * e2 * s2;
            jac[7 * HAR_PTS + i] = x[5] * t * e2 * c2;
        }
    }
}

int run_coupled_sensor_fit(uint64_t *hash_acc) {
    uint64_t rng = 0x55AA33119E3779B9ULL;
    har_ctx_t ctx;
    double truth[HAR_PARAMS] = {0.35, 1.85, 0.45, 2.40, 0.55, 1.10, 0.22, 4.10};
    for (int i = 0; i < HAR_PTS; i++) {
        double t = (double)i * 0.08;
        ctx.t[i] = t;
        ctx.y[i] = truth[0]
            + truth[1] * exp(-truth[2] * t) * cos(truth[3] * t + truth[4])
            + truth[5] * exp(-truth[6] * t) * sin(truth[7] * t)
            + (rand_u(&rng) - 0.5) * 0.01;
    }
    double x[HAR_PARAMS] = {0.1, 1.5, 0.3, 2.2, 0.3, 0.9, 0.15, 3.8};
    lm_result_t res = lm_solve(&ctx, har_eval, x, HAR_PARAMS, HAR_PTS, 50, 1e-9, 1e-10);
    if (res.final_cost >= res.init_cost * 0.01) {
        return 3;
    }
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)res.iters);
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)(res.final_cost * 1e6));
    *hash_acc = lm_simd_hash_params(x, HAR_PARAMS, *hash_acc);
    return 0;
}
