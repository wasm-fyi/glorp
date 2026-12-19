#include "min_snap.hpp"
#include <math.h>
#include <string.h>

static Vec3 v3_sub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static Vec3 v3_cross(Vec3 a, Vec3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
static double v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static double v3_norm(Vec3 a) { return sqrt(v3_dot(a, a)); }
static Vec3 v3_scale(Vec3 a, double s) { return {a.x * s, a.y * s, a.z * s}; }

static double eval_poly_deriv_high(const double *c, double t, int deriv) {
    double acc = 0.0;
    for (int k = 7; k >= deriv; k--) {
        double fac = 1.0;
        for (int d = 0; d < deriv; d++) fac *= static_cast<double>(k - d);
        acc = acc * t + fac * c[k];
    }
    return acc;
}

static FlatnessState invert_differential_flatness(Vec3 acc, Vec3 jerk, Vec3 snap,
                                                   double yaw, double yaw_dot) {
    const double mass = 1.12;
    const double g = 9.81;

    /* Required thrust vector in world frame: f = m * (acc + g*e3) */
    Vec3 t_vec = {acc.x, acc.y, acc.z + g};
    double t_norm = v3_norm(t_vec);
    if (t_norm < 1e-6) t_norm = 1e-6;
    Vec3 z_b = v3_scale(t_vec, 1.0 / t_norm);

    Vec3 x_c = {cos(yaw), sin(yaw), 0.0};
    Vec3 y_b = v3_cross(z_b, x_c);
    double yb_norm = v3_norm(y_b);
    if (yb_norm < 1e-6) {
        y_b = {0.0, 1.0, 0.0};
    } else {
        y_b = v3_scale(y_b, 1.0 / yb_norm);
    }
    Vec3 x_b = v3_cross(y_b, z_b);

    /* Body angular rates from jerk: h_w = (jerk - (z_b . jerk) * z_b) / ||t_vec|| */
    double z_dot_j = v3_dot(z_b, jerk);
    Vec3 h_w = v3_scale(v3_sub(jerk, v3_scale(z_b, z_dot_j)), 1.0 / t_norm);

    Vec3 omega;
    omega.x = -v3_dot(h_w, y_b);
    omega.y =  v3_dot(h_w, x_b);
    Vec3 e3_yaw = {0.0, 0.0, yaw_dot};
    omega.z = v3_dot(e3_yaw, z_b);

    double cos_tilt = z_b.z;
    if (cos_tilt > 1.0) cos_tilt = 1.0;
    if (cos_tilt < -1.0) cos_tilt = -1.0;
    double tilt = atan2(sqrt(1.0 - cos_tilt * cos_tilt), cos_tilt);

    FlatnessState fs;
    fs.thrust = mass * t_norm;
    fs.omega = omega;
    fs.tilt_rad = tilt;
    fs.snap_norm = v3_norm(snap);
    return fs;
}

TrajectoryResult run_quadrotor_mission(const Waypoint *wps, int32_t num_wps,
                                       const CorridorBox *corridors,
                                       const double *init_times, int32_t refine_time_steps) {
    TrajectoryResult res;
    memset(&res, 0, sizeof(res));
    const int32_t num_segs = num_wps - 1;
    res.num_segments = num_segs;

    double wpx[MAX_SEGS + 1], wpy[MAX_SEGS + 1], wpz[MAX_SEGS + 1];
    double lox[MAX_SEGS], hix[MAX_SEGS];
    double loy[MAX_SEGS], hiy[MAX_SEGS];
    double loz[MAX_SEGS], hiz[MAX_SEGS];
    double T[MAX_SEGS];

    for (int32_t i = 0; i < num_wps; i++) {
        wpx[i] = wps[i].pos.x;
        wpy[i] = wps[i].pos.y;
        wpz[i] = wps[i].pos.z;
    }
    for (int32_t s = 0; s < num_segs; s++) {
        lox[s] = corridors[s].lo.x; hix[s] = corridors[s].hi.x;
        loy[s] = corridors[s].lo.y; hiy[s] = corridors[s].hi.y;
        loz[s] = corridors[s].lo.z; hiz[s] = corridors[s].hi.z;
        T[s] = init_times[s];
    }

    double *cx = static_cast<double *>(glorp_malloc(static_cast<size_t>(num_segs * ORDER7) * sizeof(double)));
    double *cy = static_cast<double *>(glorp_malloc(static_cast<size_t>(num_segs * ORDER7) * sizeof(double)));
    double *cz = static_cast<double *>(glorp_malloc(static_cast<size_t>(num_segs * ORDER7) * sizeof(double)));

    auto eval_total_cost = [&](const double *times, int32_t *br_out, int32_t *it_out) -> double {
        double jx = 0.0, jy = 0.0, jz = 0.0;
        int32_t bx = 0, by = 0, bz = 0;
        int32_t ix = 0, iy = 0, iz = 0;
        solve_min_snap_axis(wpx, times, num_segs, lox, hix, cx, &jx, &bx, &ix);
        solve_min_snap_axis(wpy, times, num_segs, loy, hiy, cy, &jy, &by, &iy);
        solve_min_snap_axis(wpz, times, num_segs, loz, hiz, cz, &jz, &bz, &iz);
        if (br_out) *br_out = bx + by + bz;
        if (it_out) *it_out = ix + iy + iz;
        return jx + jy + jz;
    };

    int32_t breaches = 0, iters = 0;
    double cur_cost = eval_total_cost(T, &breaches, &iters);
    res.corridor_breaches_caught += breaches;
    res.active_set_iters += iters;

    /* Projected-gradient segment time allocation refinement (total time fixed) */
    for (int32_t step = 0; step < refine_time_steps; step++) {
        double grad[MAX_SEGS];
        double eps = 1e-3;
        double mean_g = 0.0;
        for (int32_t s = 0; s < num_segs; s++) {
            double Tp[MAX_SEGS];
            memcpy(Tp, T, static_cast<size_t>(num_segs) * sizeof(double));
            Tp[s] += eps;
            double cp = eval_total_cost(Tp, nullptr, nullptr);
            grad[s] = (cp - cur_cost) / eps;
            mean_g += grad[s];
        }
        mean_g /= static_cast<double>(num_segs);

        double T_cand[MAX_SEGS];
        double lr = 0.004;
        for (int32_t s = 0; s < num_segs; s++) {
            T_cand[s] = T[s] - lr * (grad[s] - mean_g);
            if (T_cand[s] < 0.45) T_cand[s] = 0.45;
        }
        double sum_orig = 0.0, sum_cand = 0.0;
        for (int32_t s = 0; s < num_segs; s++) {
            sum_orig += T[s];
            sum_cand += T_cand[s];
        }
        for (int32_t s = 0; s < num_segs; s++) T_cand[s] *= (sum_orig / sum_cand);

        int32_t cb = 0, ci = 0;
        double cand_cost = eval_total_cost(T_cand, &cb, &ci);
        if (cand_cost < cur_cost) {
            memcpy(T, T_cand, static_cast<size_t>(num_segs) * sizeof(double));
            cur_cost = cand_cost;
            res.corridor_breaches_caught += cb;
            res.active_set_iters += ci;
        }
    }

    /* Final solve with refined times & differential flatness rollout */
    cur_cost = eval_total_cost(T, &breaches, &iters);
    res.total_snap_cost = cur_cost;
    res.corridor_breaches_caught += breaches;
    res.active_set_iters += iters;

    double flat_acc = 0.0;
    for (int32_t s = 0; s < num_segs; s++) {
        const double *sx = &cx[s * ORDER7];
        const double *sy = &cy[s * ORDER7];
        const double *sz = &cz[s * ORDER7];
        double Ts = T[s];
        double yaw0 = wps[s].yaw;
        double yaw_rate = (wps[s + 1].yaw - wps[s].yaw) / Ts;

        for (int32_t k = 0; k < 40; k++) {
            double t = Ts * (static_cast<double>(k) / 40.0);
            /* Use Wasm 3.0 typed-function-reference evaluators for pos, vel, acc */
            double px = minsnap_eval_poly_ref(sx, t, 0);
            double py = minsnap_eval_poly_ref(sy, t, 0);
            double pz = minsnap_eval_poly_ref(sz, t, 0);
            (void)px; (void)py; (void)pz;

            Vec3 acc = {
                minsnap_eval_poly_ref(sx, t, 2),
                minsnap_eval_poly_ref(sy, t, 2),
                minsnap_eval_poly_ref(sz, t, 2)
            };
            Vec3 jerk = {
                eval_poly_deriv_high(sx, t, 3),
                eval_poly_deriv_high(sy, t, 3),
                eval_poly_deriv_high(sz, t, 3)
            };
            Vec3 snap = {
                eval_poly_deriv_high(sx, t, 4),
                eval_poly_deriv_high(sy, t, 4),
                eval_poly_deriv_high(sz, t, 4)
            };
            FlatnessState fs = invert_differential_flatness(acc, jerk, snap, yaw0 + yaw_rate * t, yaw_rate);
            if (fs.thrust > res.max_thrust) res.max_thrust = fs.thrust;
            if (fs.tilt_rad > res.max_tilt_rad) res.max_tilt_rad = fs.tilt_rad;
            flat_acc += fs.thrust * 0.01 + fs.tilt_rad + v3_norm(fs.omega) * 0.1 + fs.snap_norm * 1e-3;
        }
    }
    res.flatness_checksum = flat_acc;

    glorp_free(cz);
    glorp_free(cy);
    glorp_free(cx);
    return res;
}
