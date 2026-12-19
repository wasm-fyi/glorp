#include "teb_types.hpp"

namespace teb {

void init_teb_scenario(TebBand &band, int scenario_id) {
    band.cfg.dt_ref = 0.28;
    band.cfg.dt_min = 0.14;
    band.cfg.dt_max = 0.44;
    band.cfg.v_max = 1.6;
    band.cfg.omega_max = 1.8;
    band.cfg.acc_lin_max = 1.4;
    band.cfg.acc_ang_max = 2.2;
    band.cfg.min_obs_dist = 0.65;
    band.cfg.w_time = 2.2;
    band.cfg.w_kin = 45.0;
    band.cfg.w_vel = 18.0;
    band.cfg.w_acc = 10.0;
    band.cfg.w_obs = 80.0;
    band.cfg.w_smooth = 4.0;

    band.n_poses = 20;
    PoseSE2 start, goal;
    if (scenario_id == 0) {
        start = {0.0, 0.0, 0.0};
        goal  = {9.0, 1.2, 0.15};
        band.n_obs = 5;
        band.obs[0] = {2.5,  1.2,  0.00, -0.42, 0.42};
        band.obs[1] = {4.5, -1.3,  0.05,  0.48, 0.45};
        band.obs[2] = {6.2,  1.5, -0.18, -0.36, 0.40};
        band.obs[3] = {3.6,  0.1,  0.00,  0.00, 0.35}; /* static pillar */
        band.obs[4] = {7.5, -0.4, -0.12,  0.28, 0.38};
    } else {
        start = {0.0, -0.8, 0.2};
        goal  = {8.5,  1.6, -0.1};
        band.n_obs = 5;
        band.obs[0] = {2.2, -0.9,  0.10,  0.45, 0.44};
        band.obs[1] = {4.0,  1.6, -0.05, -0.50, 0.42};
        band.obs[2] = {5.8, -0.6,  0.00,  0.34, 0.40};
        band.obs[3] = {5.0,  0.5,  0.00,  0.00, 0.32};
        band.obs[4] = {7.2,  1.8, -0.15, -0.38, 0.40};
    }

    for (int32_t k = 0; k < band.n_poses; k++) {
        double alpha = (double)k / (double)(band.n_poses - 1);
        band.poses[k].x = start.x + alpha * (goal.x - start.x);
        band.poses[k].y = start.y + alpha * (goal.y - start.y) + 0.15 * sin(alpha * kPi);
        band.poses[k].theta = wrap_angle(start.theta + alpha * wrap_angle(goal.theta - start.theta));
        if (k < band.n_poses - 1) {
            band.dt[k] = band.cfg.dt_ref;
        }
    }
}

/* Dynamic Timed-Elastic-Band temporal auto-resizing (insert/delete poses to keep dt in [dt_min, dt_max]) */
void teb_auto_resize(TebBand &band) {
    /* Insert midpoint pose if any interval exceeds dt_max */
    for (int32_t k = 0; k < band.n_poses - 1; k++) {
        if (band.dt[k] > band.cfg.dt_max && band.n_poses < MAX_TEB_POSES) {
            for (int32_t j = band.n_poses; j > k + 1; j--) {
                band.poses[j] = band.poses[j - 1];
            }
            for (int32_t j = band.n_poses - 1; j > k; j--) {
                band.dt[j] = band.dt[j - 1];
            }
            band.poses[k + 1].x = 0.5 * (band.poses[k].x + band.poses[k + 2].x);
            band.poses[k + 1].y = 0.5 * (band.poses[k].y + band.poses[k + 2].y);
            band.poses[k + 1].theta = wrap_angle(
                band.poses[k].theta + 0.5 * wrap_angle(band.poses[k + 2].theta - band.poses[k].theta));
            double half_dt = 0.5 * band.dt[k];
            band.dt[k] = half_dt;
            band.dt[k + 1] = half_dt;
            band.n_poses++;
            k++;
        }
    }

    /* Remove redundant pose if interval drops below dt_min */
    for (int32_t k = 1; k < band.n_poses - 2 && band.n_poses > 12; k++) {
        if (band.dt[k] < band.cfg.dt_min) {
            band.dt[k - 1] += band.dt[k];
            for (int32_t j = k; j < band.n_poses - 1; j++) {
                band.poses[j] = band.poses[j + 1];
            }
            for (int32_t j = k; j < band.n_poses - 2; j++) {
                band.dt[j] = band.dt[j + 1];
            }
            band.n_poses--;
            k--;
        }
    }
}

static inline double hinge_upper(double val, double limit) {
    return (val > limit) ? (val - limit) : 0.0;
}

static inline double hinge_lower(double val, double limit) {
    return (val < limit) ? (limit - val) : 0.0;
}

int32_t evaluate_teb_residuals(const TebBand &band, double *res_out, double *weights_out, double *min_clr_out) {
    const int32_t n = band.n_poses;
    const TebConfig &cfg = band.cfg;
    int32_t m = 0;

    auto push = [&](double r, double w) {
        res_out[m] = r;
        weights_out[m] = w;
        m++;
    };

    double t_cum[MAX_TEB_POSES];
    t_cum[0] = 0.0;
    for (int32_t k = 0; k < n - 1; k++) {
        t_cum[k + 1] = t_cum[k] + band.dt[k];
    }

    /* 1. Time-optimality & positive dt barrier */
    for (int32_t k = 0; k < n - 1; k++) {
        push(band.dt[k], cfg.w_time);
        push(hinge_lower(band.dt[k], 0.06), 250.0);
    }

    /* 2. Nonholonomic kinematics + velocity + smoothness edges */
    double prev_v = 0.0, prev_omega = 0.0;
    for (int32_t k = 0; k < n - 1; k++) {
        const PoseSE2 &p0 = band.poses[k];
        const PoseSE2 &p1 = band.poses[k + 1];
        double dx = p1.x - p0.x;
        double dy = p1.y - p0.y;
        double dth = wrap_angle(p1.theta - p0.theta);
        double dist = sqrt(dx * dx + dy * dy + 1e-12);
        double dt = band.dt[k] > 0.02 ? band.dt[k] : 0.02;

        /* Collinearity of displacement with average tangent direction */
        double dir_x = cos(p0.theta) + cos(p1.theta);
        double dir_y = sin(p0.theta) + sin(p1.theta);
        double cross = dir_x * dy - dir_y * dx;
        push(cross, cfg.w_kin);

        /* Velocity limits */
        double v = dist / dt;
        double omega = dth / dt;
        push(hinge_upper(v, cfg.v_max), cfg.w_vel);
        push(hinge_upper(fabs(omega), cfg.omega_max), cfg.w_vel);
        push(dist, cfg.w_smooth);

        /* Acceleration limits across consecutive segments */
        if (k > 0) {
            double dt_avg = 0.5 * (band.dt[k - 1] + dt);
            double a_lin = (v - prev_v) / dt_avg;
            double a_ang = (omega - prev_omega) / dt_avg;
            push(hinge_upper(fabs(a_lin), cfg.acc_lin_max), cfg.w_acc);
            push(hinge_upper(fabs(a_ang), cfg.acc_ang_max), cfg.w_acc);
        }
        prev_v = v;
        prev_omega = omega;
    }

    /* 3. Dynamic moving obstacle avoidance edges evaluated at timestamp t_k */
    double min_clr = 1e6;
    for (int32_t k = 1; k < n - 1; k++) {
        double tk = t_cum[k];
        const PoseSE2 &pk = band.poses[k];
        for (int32_t o = 0; o < band.n_obs; o++) {
            const DynObstacle &ob = band.obs[o];
            double ox = ob.x0 + ob.vx * tk;
            double oy = ob.y0 + ob.vy * tk;
            double d = sqrt((pk.x - ox) * (pk.x - ox) + (pk.y - oy) * (pk.y - oy)) - ob.radius;
            if (d < min_clr) min_clr = d;
            push(hinge_lower(d, cfg.min_obs_dist), cfg.w_obs);
        }
    }

    if (min_clr_out) *min_clr_out = min_clr;
    return m;
}

} // namespace teb
