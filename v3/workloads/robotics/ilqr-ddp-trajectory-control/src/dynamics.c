#include "ddp.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void cartpole_deriv(const double *x, const double *u, double *dx) {
    /* State: [pos, theta (0 = upright), vel, omega] */
    const double mc = 1.0, mp = 0.25, l = 0.55, g = 9.81;
    double th = x[1];
    double vx = x[2];
    double om = x[3];
    double f = u[0] - 0.08 * vx;

    double s = sin(th);
    double c = cos(th);
    double denom = mc + mp * s * s;

    double acc_x = (f + mp * s * (l * om * om - g * c)) / denom;
    double acc_th = (-f * c - mp * l * om * om * c * s + (mc + mp) * g * s) / (l * denom) - 0.04 * om;

    dx[0] = vx;
    dx[1] = om;
    dx[2] = acc_x;
    dx[3] = acc_th;
}

static void quad2d_deriv(const double *x, const double *u, double *dx) {
    /* State: [px, pz, theta, vx, vz, omega]; u = [T_left, T_right] */
    const double m = 1.15, g = 9.81, Ixx = 0.028, arm = 0.22;
    double th = x[2];
    double vx = x[3];
    double vz = x[4];
    double om = x[5];

    double thrust = u[0] + u[1];
    double torque = arm * (u[1] - u[0]);
    double s = sin(th);
    double c = cos(th);

    dx[0] = vx;
    dx[1] = vz;
    dx[2] = om;
    dx[3] = -(thrust / m) * s - 0.06 * vx;
    dx[4] =  (thrust / m) * c - g - 0.06 * vz;
    dx[5] = torque / Ixx - 0.04 * om;
}

static void eval_deriv(const DdpProblem *prob, const double *x, const double *u, double *dx) {
    if (prob->sys_id == 0) cartpole_deriv(x, u, dx);
    else quad2d_deriv(x, u, dx);
}

void ddp_step_dynamics(const DdpProblem *prob, const double *x, const double *u, double *x_next) {
    /* RK2 midpoint integration */
    double k1[DDP_MAX_NX], k2[DDP_MAX_NX], xm[DDP_MAX_NX];
    double dt = prob->dt;
    int32_t nx = prob->nx;

    eval_deriv(prob, x, u, k1);
    for (int32_t i = 0; i < nx; i++) {
        xm[i] = x[i] + 0.5 * dt * k1[i];
    }
    eval_deriv(prob, xm, u, k2);
    for (int32_t i = 0; i < nx; i++) {
        x_next[i] = x[i] + dt * k2[i];
    }
}

static double softplus_barrier(double z, double sharpness) {
    double s = sharpness * z;
    if (s > 20.0) return z;
    if (s < -20.0) return 0.0;
    return log(1.0 + exp(s)) / sharpness;
}

double ddp_stage_cost(const DdpProblem *prob, const double *x, const double *u) {
    if (prob->sys_id == 0) {
        /* Cart-pole swing-up: encourage upright theta -> 0 and small position/velocity */
        double dx = x[0] - prob->x_goal[0];
        double c_th = 1.0 - cos(x[1]);
        double s_th = sin(x[1]);
        double vx = x[2], om = x[3];
        double cost = 0.35 * dx * dx + 3.2 * (c_th * c_th + 0.4 * s_th * s_th)
                    + 0.08 * vx * vx + 0.06 * om * om
                    + 0.012 * u[0] * u[0];
        return cost * prob->dt;
    } else {
        double dx = x[0] - prob->x_goal[0];
        double dz = x[1] - prob->x_goal[1];
        double th = x[2];
        double vx = x[3], vz = x[4], om = x[5];
        double u_hover = 0.5 * 1.15 * 9.81;
        double du0 = u[0] - u_hover, du1 = u[1] - u_hover;
        double cost = 0.6 * (dx * dx + dz * dz) + 1.8 * th * th
                    + 0.12 * (vx * vx + vz * vz) + 0.10 * om * om
                    + 0.04 * (du0 * du0 + du1 * du1);
        for (int32_t o = 0; o < prob->num_obs; o++) {
            double ox = x[0] - prob->obs_x[o];
            double oz = x[1] - prob->obs_z[o];
            double dist = sqrt(ox * ox + oz * oz + 1e-6);
            double pen = prob->obs_r[o] + 0.35 - dist;
            if (pen > -0.5) {
                double b = softplus_barrier(pen, 8.0);
                cost += 45.0 * b * b;
            }
        }
        return cost * prob->dt;
    }
}

double ddp_terminal_cost(const DdpProblem *prob, const double *x) {
    if (prob->sys_id == 0) {
        double dx = x[0] - prob->x_goal[0];
        double c_th = 1.0 - cos(x[1]);
        double s_th = sin(x[1]);
        double vx = x[2], om = x[3];
        return 12.0 * dx * dx + 60.0 * (c_th * c_th + 0.5 * s_th * s_th)
             + 4.5 * vx * vx + 5.0 * om * om;
    } else {
        double dx = x[0] - prob->x_goal[0];
        double dz = x[1] - prob->x_goal[1];
        double th = x[2], vx = x[3], vz = x[4], om = x[5];
        return 35.0 * (dx * dx + dz * dz) + 25.0 * th * th
             + 8.0 * (vx * vx + vz * vz) + 6.0 * om * om;
    }
}

/* Relaxed-SIMD dot product over up to 6 elements */
static double dot_n_relaxed(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) sum += a[i] * b[i];
    return sum;
}

void ddp_linearize_stage(const DdpProblem *prob, const double *x, const double *u,
                         double *fx, double *fu, double *cx, double *cu,
                         double *cxx, double *cuu, double *cxu,
                         double *fxx_vx, double *fuu_vx, double *fxu_vx, const double *vx) {
    const int32_t nx = prob->nx;
    const int32_t nu = prob->nu;
    const double eps = 1e-5;
    const double inv2e = 1.0 / (2.0 * eps);
    const double inv_e2 = 1.0 / (eps * eps);

    double x_p[DDP_MAX_NX], x_m[DDP_MAX_NX];
    double u_p[DDP_MAX_NU], u_m[DDP_MAX_NU];
    double f_0[DDP_MAX_NX], f_p[DDP_MAX_NX], f_m[DDP_MAX_NX];
    double c_0 = ddp_stage_cost(prob, x, u);
    ddp_step_dynamics(prob, x, u, f_0);

    /* First derivatives & diagonal 2nd derivatives along state */
    for (int32_t j = 0; j < nx; j++) {
        memcpy(x_p, x, (size_t)nx * sizeof(double));
        memcpy(x_m, x, (size_t)nx * sizeof(double));
        x_p[j] += eps;
        x_m[j] -= eps;
        ddp_step_dynamics(prob, x_p, u, f_p);
        ddp_step_dynamics(prob, x_m, u, f_m);
        double cp = ddp_stage_cost(prob, x_p, u);
        double cm = ddp_stage_cost(prob, x_m, u);

        cx[j] = (cp - cm) * inv2e;
        cxx[j * nx + j] = (cp - 2.0 * c_0 + cm) * inv_e2;

        double diff2_vx = 0.0;
        for (int32_t r = 0; r < nx; r++) {
            fx[r * nx + j] = (f_p[r] - f_m[r]) * inv2e;
            diff2_vx += vx[r] * ((f_p[r] - 2.0 * f_0[r] + f_m[r]) * inv_e2);
        }
        fxx_vx[j * nx + j] = diff2_vx;
    }

    /* Off-diagonal state Hessians & 2nd-order DDP tensor contractions Vx * f_xx */
    for (int32_t j = 0; j < nx; j++) {
        for (int32_t k = j + 1; k < nx; k++) {
            double x_pp[DDP_MAX_NX], x_pm[DDP_MAX_NX], x_mp[DDP_MAX_NX], x_mm[DDP_MAX_NX];
            memcpy(x_pp, x, (size_t)nx * sizeof(double));
            memcpy(x_pm, x, (size_t)nx * sizeof(double));
            memcpy(x_mp, x, (size_t)nx * sizeof(double));
            memcpy(x_mm, x, (size_t)nx * sizeof(double));
            x_pp[j] += eps; x_pp[k] += eps;
            x_pm[j] += eps; x_pm[k] -= eps;
            x_mp[j] -= eps; x_mp[k] += eps;
            x_mm[j] -= eps; x_mm[k] -= eps;

            double cpp = ddp_stage_cost(prob, x_pp, u);
            double cpm = ddp_stage_cost(prob, x_pm, u);
            double cmp = ddp_stage_cost(prob, x_mp, u);
            double cmm = ddp_stage_cost(prob, x_mm, u);
            double hjk = (cpp - cpm - cmp + cmm) * (0.25 * inv_e2);
            cxx[j * nx + k] = hjk;
            cxx[k * nx + j] = hjk;

            double fpp[DDP_MAX_NX], fpm[DDP_MAX_NX], fmp[DDP_MAX_NX], fmm[DDP_MAX_NX];
            ddp_step_dynamics(prob, x_pp, u, fpp);
            ddp_step_dynamics(prob, x_pm, u, fpm);
            ddp_step_dynamics(prob, x_mp, u, fmp);
            ddp_step_dynamics(prob, x_mm, u, fmm);
            double f2[DDP_MAX_NX];
            for (int32_t r = 0; r < nx; r++) {
                f2[r] = (fpp[r] - fpm[r] - fmp[r] + fmm[r]) * (0.25 * inv_e2);
            }
            double vdot = dot_n_relaxed(vx, f2, nx);
            fxx_vx[j * nx + k] = vdot;
            fxx_vx[k * nx + j] = vdot;
        }
    }

    /* Control first & second derivatives */
    for (int32_t j = 0; j < nu; j++) {
        memcpy(u_p, u, (size_t)nu * sizeof(double));
        memcpy(u_m, u, (size_t)nu * sizeof(double));
        u_p[j] += eps;
        u_m[j] -= eps;
        ddp_step_dynamics(prob, x, u_p, f_p);
        ddp_step_dynamics(prob, x, u_m, f_m);
        double cp = ddp_stage_cost(prob, x, u_p);
        double cm = ddp_stage_cost(prob, x, u_m);
        cu[j] = (cp - cm) * inv2e;
        cuu[j * nu + j] = (cp - 2.0 * c_0 + cm) * inv_e2;

        double diff2_vx = 0.0;
        for (int32_t r = 0; r < nx; r++) {
            fu[r * nu + j] = (f_p[r] - f_m[r]) * inv2e;
            diff2_vx += vx[r] * ((f_p[r] - 2.0 * f_0[r] + f_m[r]) * inv_e2);
        }
        fuu_vx[j * nu + j] = diff2_vx;
    }

    for (int32_t j = 0; j < nu; j++) {
        for (int32_t k = j + 1; k < nu; k++) {
            cuu[j * nu + k] = 0.0;
            cuu[k * nu + j] = 0.0;
            fuu_vx[j * nu + k] = 0.0;
            fuu_vx[k * nu + j] = 0.0;
        }
    }

    /* Mixed state-control terms cxu and Vx * f_xu */
    for (int32_t j = 0; j < nx; j++) {
        for (int32_t k = 0; k < nu; k++) {
            cxu[j * nu + k] = 0.0;
            double xp[DDP_MAX_NX], xm[DDP_MAX_NX], up[DDP_MAX_NU], um[DDP_MAX_NU];
            memcpy(xp, x, (size_t)nx * sizeof(double));
            memcpy(xm, x, (size_t)nx * sizeof(double));
            memcpy(up, u, (size_t)nu * sizeof(double));
            memcpy(um, u, (size_t)nu * sizeof(double));
            xp[j] += eps; xm[j] -= eps;
            up[k] += eps; um[k] -= eps;

            double fpp[DDP_MAX_NX], fpm[DDP_MAX_NX], fmp[DDP_MAX_NX], fmm[DDP_MAX_NX];
            ddp_step_dynamics(prob, xp, up, fpp);
            ddp_step_dynamics(prob, xp, um, fpm);
            ddp_step_dynamics(prob, xm, up, fmp);
            ddp_step_dynamics(prob, xm, um, fmm);
            double f2[DDP_MAX_NX];
            for (int32_t r = 0; r < nx; r++) {
                f2[r] = (fpp[r] - fpm[r] - fmp[r] + fmm[r]) * (0.25 * inv_e2);
            }
            fxu_vx[j * nu + k] = dot_n_relaxed(vx, f2, nx);
        }
    }
}
