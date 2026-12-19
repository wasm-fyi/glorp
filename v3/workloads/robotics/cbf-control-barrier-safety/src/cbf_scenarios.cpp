#include "cbf.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

namespace cbf {

static inline void add_box_bounds(ConstraintSet &cs, int dim, const double u_min[3], const double u_max[3]) {
    for (int d = 0; d < dim; d++) {
        if (cs.count + 2 > MAX_CONSTRAINTS) break;
        int i0 = cs.count++;
        cs.a[i0][0] = cs.a[i0][1] = cs.a[i0][2] = 0.0;
        cs.a[i0][d] = 1.0;
        cs.b[i0] = u_min[d];

        int i1 = cs.count++;
        cs.a[i1][0] = cs.a[i1][1] = cs.a[i1][2] = 0.0;
        cs.a[i1][d] = -1.0;
        cs.b[i1] = -u_max[d];
    }
}

// Scenario 1: 2D Holonomic + Yaw Warehouse Teleop with Moving AGVs & Static Pillars
static uint64_t scenario_warehouse_teleop() {
    DynamicObstacle obs[8] = {
        {2.4,  0.35, 0.0,  0.0,  0.0, 0.0, 0.55, 0.25},
        {4.8, -0.45, 0.0,  0.0,  0.0, 0.0, 0.60, 0.25},
        {7.2,  0.50, 0.0,  0.0,  0.0, 0.0, 0.55, 0.25},
        {3.5,  1.60, 0.0,  0.0, -0.55, 0.0, 0.45, 0.25},
        {6.1, -1.80, 0.0, -0.35, 0.65, 0.0, 0.45, 0.25},
        {8.5,  1.40, 0.0, -0.50, -0.40, 0.0, 0.50, 0.25},
        {1.5, -1.10, 0.0,  0.20, 0.25, 0.0, 0.40, 0.25},
        {9.6, -0.20, 0.0, -0.25, 0.15, 0.0, 0.50, 0.25}
    };

    double px = 0.0, py = 0.0, theta = 0.0;
    const double dt = 0.025;
    const double alpha = 4.5;
    const double weights[3] = {1.0, 1.0, 0.25};
    const double u_min[3] = {-1.8, -1.8, -2.5};
    const double u_max[3] = { 1.8,  1.8,  2.5};

    double min_h_seen = 1e9;
    double total_interv = 0.0;
    uint64_t active_sum = 0;
    uint64_t iter_sum = 0;

    alignas(16) HalfSpaceBatch4 batches[4];

    for (int step = 0; step < 500; step++) {
        double t = step * dt;
        // Aggressive human teleop trying to sprint diagonally through obstacles
        double gx = 10.5, gy = 0.1 * sin(0.7 * t);
        double dx_g = gx - px, dy_g = gy - py;
        double dist_g = sqrt(dx_g * dx_g + dy_g * dy_g) + 1e-6;
        double u_nom[3] = {
            1.65 * (dx_g / dist_g) + 0.35 * sin(1.3 * t),
            1.65 * (dy_g / dist_g) + 0.55 * cos(0.9 * t),
            0.8 * (atan2(dy_g, dx_g) - theta)
        };

        ConstraintSet cs{};
        cs.dim = 3;
        cs.count = 0;

        for (int k = 0; k < 8; k++) {
            double rx = px - obs[k].px;
            double ry = py - obs[k].py;
            double R = obs[k].radius + obs[k].safety_margin;
            double h = rx * rx + ry * ry - R * R;
            if (h < min_h_seen) min_h_seen = h;

            // dh/dt = 2*rx*(vx - obs_vx) + 2*ry*(vy - obs_vy) >= -alpha * h
            int ci = cs.count++;
            cs.a[ci][0] = 2.0 * rx;
            cs.a[ci][1] = 2.0 * ry;
            cs.a[ci][2] = 0.0;
            cs.b[ci] = -alpha * h + 2.0 * (rx * obs[k].vx + ry * obs[k].vy);
        }

        // Corridor side walls y in [-2.3, 2.3]
        double h_top = 2.3 - py;
        double h_bot = py + 2.3;
        if (h_top < min_h_seen) min_h_seen = h_top;
        if (h_bot < min_h_seen) min_h_seen = h_bot;
        cs.a[cs.count][0] = 0.0; cs.a[cs.count][1] = -1.0; cs.a[cs.count][2] = 0.0;
        cs.b[cs.count++] = -alpha * h_top;
        cs.a[cs.count][0] = 0.0; cs.a[cs.count][1] =  1.0; cs.a[cs.count][2] = 0.0;
        cs.b[cs.count++] = -alpha * h_bot;

        add_box_bounds(cs, 3, u_min, u_max);

        QpSolution sol = solve_cbf_qp(cs, u_nom, weights, 8000.0);

        // Verify filtered command using relaxed-SIMD batch evaluator
        int nb = (cs.count + 3) / 4;
        for (int b = 0; b < nb; b++) {
            for (int l = 0; l < 4; l++) {
                int idx = b * 4 + l;
                if (idx < cs.count) {
                    batches[b].ax[l] = (float)cs.a[idx][0];
                    batches[b].ay[l] = (float)cs.a[idx][1];
                    batches[b].az[l] = (float)cs.a[idx][2];
                    batches[b].b[l]  = (float)cs.b[idx];
                } else {
                    batches[b].ax[l] = 0.0f;
                    batches[b].ay[l] = 0.0f;
                    batches[b].az[l] = 0.0f;
                    batches[b].b[l]  = -1e6f;
                }
            }
        }
        float margin = eval_batch_min_margin_simd(batches, nb, (float)sol.u[0], (float)sol.u[1], (float)sol.u[2]);
        total_interv += sqrt(
            (sol.u[0] - u_nom[0]) * (sol.u[0] - u_nom[0]) +
            (sol.u[1] - u_nom[1]) * (sol.u[1] - u_nom[1]) +
            (sol.u[2] - u_nom[2]) * (sol.u[2] - u_nom[2])
        ) + (margin < 0.0f ? -0.001 * margin : 0.0);

        px += sol.u[0] * dt;
        py += sol.u[1] * dt;
        theta += sol.u[2] * dt;

        // Bounce dynamic obstacles within corridor
        for (int k = 3; k < 8; k++) {
            obs[k].px += obs[k].vx * dt;
            obs[k].py += obs[k].vy * dt;
            if (obs[k].py > 2.0 || obs[k].py < -2.0) obs[k].vy = -obs[k].vy;
            if (obs[k].px > 10.5 || obs[k].px < 1.0) obs[k].vx = -obs[k].vx;
        }
        active_sum += (uint64_t)sol.active_count;
        iter_sum += (uint64_t)sol.iterations;
    }

    struct {
        double px, py, theta, min_h, total_interv;
        uint64_t active_sum, iter_sum;
    } summary = {px, py, theta, min_h_seen, total_interv, active_sum, iter_sum};
    return XXH64(&summary, sizeof(summary), 0xCBF001ULL);
}

// Scenario 2: 3D End-Effector Manipulator Workspace Cage + Capsules + Table
static uint64_t scenario_3d_manipulator_cage() {
    CapsuleObstacle caps[4] = {
        {0.45, -0.35, 0.25,  0.45,  0.35, 0.65, 0.14},
        {0.70,  0.10, 0.15,  0.85, -0.25, 0.70, 0.13},
        {0.35,  0.40, 0.45,  0.80,  0.40, 0.45, 0.12},
        {0.55, -0.45, 0.55,  0.90,  0.15, 0.55, 0.12}
    };

    double ex = 0.25, ey = 0.0, ez = 0.45;
    const double dt = 0.015;
    const double alpha = 6.0;
    const double weights[3] = {1.0, 1.0, 1.2};
    const double u_min[3] = {-1.2, -1.2, -1.2};
    const double u_max[3] = { 1.2,  1.2,  1.2};

    double min_h_seen = 1e9;
    double interv = 0.0;
    uint64_t slack_events = 0;

    for (int step = 0; step < 600; step++) {
        double t = step * dt;
        // Sinusoidal 3D figure-8 RL reference passing dangerously near capsules and table
        double tx = 0.62 + 0.34 * sin(1.1 * t);
        double ty = 0.42 * sin(2.2 * t);
        double tz = 0.35 + 0.28 * cos(1.5 * t);
        double u_nom[3] = {
            3.0 * (tx - ex),
            3.0 * (ty - ey),
            3.0 * (tz - ez)
        };

        ConstraintSet cs{};
        cs.dim = 3;
        cs.count = 0;

        // Capsule distance CBFs
        for (int c = 0; c < 4; c++) {
            double abx = caps[c].bx - caps[c].ax;
            double aby = caps[c].by - caps[c].ay;
            double abz = caps[c].bz - caps[c].az;
            double apx = ex - caps[c].ax;
            double apy = ey - caps[c].ay;
            double apz = ez - caps[c].az;
            double ab_sq = abx * abx + aby * aby + abz * abz;
            double s = (apx * abx + apy * aby + apz * abz) / ab_sq;
            if (s < 0.0) s = 0.0;
            if (s > 1.0) s = 1.0;

            double cx = caps[c].ax + s * abx;
            double cy = caps[c].ay + s * aby;
            double cz = caps[c].az + s * abz;
            double dx = ex - cx, dy = ey - cy, dz = ez - cz;
            double R = caps[c].radius + 0.06;
            double h = dx * dx + dy * dy + dz * dz - R * R;
            if (h < min_h_seen) min_h_seen = h;

            int ci = cs.count++;
            cs.a[ci][0] = 2.0 * dx;
            cs.a[ci][1] = 2.0 * dy;
            cs.a[ci][2] = 2.0 * dz;
            cs.b[ci] = -alpha * h;
        }

        // Table plane z >= 0.14
        double h_tab = ez - 0.14;
        if (h_tab < min_h_seen) min_h_seen = h_tab;
        cs.a[cs.count][0] = 0.0; cs.a[cs.count][1] = 0.0; cs.a[cs.count][2] = 1.0;
        cs.b[cs.count++] = -alpha * h_tab;

        // Spherical workspace reach cage ||e - (0.55, 0, 0.45)|| <= 0.55
        double wx = ex - 0.55, wy = ey, wz = ez - 0.45;
        double h_cage = 0.55 * 0.55 - (wx * wx + wy * wy + wz * wz);
        if (h_cage < min_h_seen) min_h_seen = h_cage;
        cs.a[cs.count][0] = -2.0 * wx;
        cs.a[cs.count][1] = -2.0 * wy;
        cs.a[cs.count][2] = -2.0 * wz;
        cs.b[cs.count++] = -alpha * h_cage;

        add_box_bounds(cs, 3, u_min, u_max);

        QpSolution sol = solve_cbf_qp(cs, u_nom, weights, 12000.0);
        ex += sol.u[0] * dt;
        ey += sol.u[1] * dt;
        ez += sol.u[2] * dt;

        interv += fabs(sol.u[0] - u_nom[0]) + fabs(sol.u[1] - u_nom[1]) + fabs(sol.u[2] - u_nom[2]);
        slack_events += (uint64_t)sol.used_slack;
    }

    struct {
        double ex, ey, ez, min_h, interv;
        uint64_t slack_events;
    } summary = {ex, ey, ez, min_h_seen, interv, slack_events};
    return XXH64(&summary, sizeof(summary), 0xCBF002ULL);
}

// Scenario 3: High-density 2D squeeze testing active-set switching & soft-CBF slack
static uint64_t scenario_squeeze_fallback() {
    uint64_t h_acc = 0x9e3779b97f4a7c15ULL;
    double px = 0.0, py = 0.0;
    const double dt = 0.02;
    const double weights[3] = {1.0, 2.0, 1.0};
    const double u_min[3] = {-1.5, -1.5, 0.0};
    const double u_max[3] = { 1.5,  1.5, 0.0};

    // 16 tightly spaced posts forming a narrow slalom
    double ox[16], oy[16], orad[16];
    for (int i = 0; i < 16; i++) {
        ox[i] = 1.2 + i * 0.65;
        oy[i] = (i % 2 == 0) ? 0.42 : -0.42;
        orad[i] = 0.36;
    }

    for (int step = 0; step < 450; step++) {
        double t = step * dt;
        double u_nom[3] = {1.4, 0.9 * sin(3.0 * t), 0.0};
        ConstraintSet cs{};
        cs.dim = 2;
        cs.count = 0;

        for (int i = 0; i < 16; i++) {
            double dx = px - ox[i];
            double dy = py - oy[i];
            if (dx * dx + dy * dy > 9.0) continue;
            double R = orad[i] + 0.14;
            double h = dx * dx + dy * dy - R * R;
            int ci = cs.count++;
            cs.a[ci][0] = 2.0 * dx;
            cs.a[ci][1] = 2.0 * dy;
            cs.a[ci][2] = 0.0;
            cs.b[ci] = -5.5 * h;
        }
        add_box_bounds(cs, 2, u_min, u_max);

        QpSolution sol = solve_cbf_qp(cs, u_nom, weights, 5000.0);
        px += sol.u[0] * dt;
        py += sol.u[1] * dt;

        double sx = px * 10000.0;
        double sy = py * 10000.0;
        int64_t qx = (int64_t)(sx >= 0.0 ? sx + 0.5 : sx - 0.5);
        int64_t qy = (int64_t)(sy >= 0.0 ? sy + 0.5 : sy - 0.5);
        h_acc = glorp_fnv1a64_u64(h_acc, (uint64_t)qx);
        h_acc = glorp_fnv1a64_u64(h_acc, (uint64_t)qy);
        h_acc = glorp_fnv1a64_u64(h_acc, (uint64_t)sol.active_count);
    }
    return h_acc;
}

uint64_t run_all_scenarios() {
    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, scenario_warehouse_teleop());
    digest = glorp_fnv1a64_u64(digest, scenario_3d_manipulator_cage());
    digest = glorp_fnv1a64_u64(digest, scenario_squeeze_fallback());
    return digest;
}

} // namespace cbf
