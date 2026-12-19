#include "linkage.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void *p) noexcept { glorp_free(p); }

namespace glorp_phys {

LinkageState *create_linkage(int n_links) {
    auto *st = static_cast<LinkageState *>(glorp_calloc(1, sizeof(LinkageState)));
    st->n_links = n_links;
    st->links = static_cast<LinkParams *>(glorp_calloc(n_links, sizeof(LinkParams)));
    st->q = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->qd = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->qdd = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->theta = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->omega = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->alpha = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->joint_pos = static_cast<Vec2 *>(glorp_calloc(n_links + 1, sizeof(Vec2)));
    st->com_pos = static_cast<Vec2 *>(glorp_calloc(n_links, sizeof(Vec2)));
    st->com_vel = static_cast<Vec2 *>(glorp_calloc(n_links, sizeof(Vec2)));
    st->com_acc = static_cast<Vec2 *>(glorp_calloc(n_links, sizeof(Vec2)));
    st->ext_wrench = static_cast<Wrench2D *>(glorp_calloc(n_links, sizeof(Wrench2D)));
    st->joint_force = static_cast<Vec2 *>(glorp_calloc(n_links + 1, sizeof(Vec2)));
    st->tau_rnea = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->tri_a = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->tri_b = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->tri_c = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    st->tau_motor = static_cast<double *>(glorp_calloc(n_links, sizeof(double)));
    return st;
}

void reset_kinematics(LinkageState *st) {
    const int n = st->n_links;
    memset(st->q, 0, sizeof(double) * n);
    memset(st->qd, 0, sizeof(double) * n);
    memset(st->qdd, 0, sizeof(double) * n);
    memset(st->ext_wrench, 0, sizeof(Wrench2D) * n);
}

void forward_kinematics(LinkageState *st, Vec2 base_pos, Vec2 base_acc) {
    const int n = st->n_links;
    Vec2 cur_pos = base_pos;
    Vec2 cur_vel{0.0, 0.0};
    Vec2 cur_acc = base_acc;
    double th = 0.0;
    double om = 0.0;
    double al = 0.0;

    for (int i = 0; i < n; ++i) {
        th += st->q[i];
        om += st->qd[i];
        al += st->qdd[i];

        st->theta[i] = th;
        st->omega[i] = om;
        st->alpha[i] = al;
        st->joint_pos[i] = cur_pos;

        const double c = cos(th);
        const double s = sin(th);
        const double lc = st->links[i].com;
        const double L = st->links[i].length;
        const double om2 = om * om;

        // Position, velocity, acceleration of link i CoM:
        // r_c = r_j + lc * (c, s)
        // v_c = v_j + om * lc * (-s, c)
        // a_c = a_j + al * lc * (-s, c) - om^2 * lc * (c, s)
        st->com_pos[i] = Vec2{cur_pos.x + lc * c, cur_pos.y + lc * s};
        st->com_vel[i] = Vec2{cur_vel.x - om * lc * s, cur_vel.y + om * lc * c};
        st->com_acc[i] = Vec2{
            cur_acc.x - al * lc * s - om2 * lc * c,
            cur_acc.y + al * lc * c - om2 * lc * s
        };

        // Advance to distal joint i+1
        cur_pos = Vec2{cur_pos.x + L * c, cur_pos.y + L * s};
        cur_vel = Vec2{cur_vel.x - om * L * s, cur_vel.y + om * L * c};
        cur_acc = Vec2{
            cur_acc.x - al * L * s - om2 * L * c,
            cur_acc.y + al * L * c - om2 * L * s
        };
    }
    st->joint_pos[n] = cur_pos;
}

void inverse_dynamics_rnea(LinkageState *st, double gravity_y) {
    const int n = st->n_links;
    // Tip boundary reaction force = 0
    st->joint_force[n] = Vec2{0.0, 0.0};
    double next_torque = 0.0;

    for (int i = n - 1; i >= 0; --i) {
        const LinkParams &lp = st->links[i];
        const double th = st->theta[i];
        const double c = cos(th);
        const double s = sin(th);

        const Vec2 &ac = st->com_acc[i];
        const Wrench2D &w_ext = st->ext_wrench[i];

        // Force balance on link i (gravity acts downward with g = (0, -gravity_y)):
        // f_i - f_{i+1} + f_ext + m_i * (0, -g) = m_i * a_ci
        // => f_i = f_{i+1} - f_ext + m_i * (a_ci - (0, -g))
        const double fx_i = st->joint_force[i + 1].x - w_ext.fx + lp.mass * ac.x;
        const double fy_i = st->joint_force[i + 1].y - w_ext.fy + lp.mass * (ac.y + gravity_y);
        st->joint_force[i] = Vec2{fx_i, fy_i};

        // Moment balance about link i CoM:
        // tau_i - tau_{i+1} + M_ext
        //   + (r_ji - r_ci) x f_i - (r_{j,i+1} - r_ci) x f_{i+1}
        //   + (r_tip - r_ci) x f_ext = I_ci * alpha_i
        // Note:
        //   r_ji - r_ci = -lc * (c, s)
        //   r_{j,i+1} - r_ci = (L - lc) * (c, s)
        const double lc = lp.com;
        const double ld = lp.length - lc;
        const Vec2 &f_next = st->joint_force[i + 1];

        const double cross_j_fi = (-lc * c) * fy_i - (-lc * s) * fx_i;
        const double cross_next_fnext = (ld * c) * f_next.y - (ld * s) * f_next.x;
        const double cross_ext = (ld * c) * w_ext.fy - (ld * s) * w_ext.fx;

        const double tau_rigid = lp.inertia * st->alpha[i] + next_torque
                                 - cross_j_fi + cross_next_fnext - cross_ext - w_ext.mz;

        // Add actuator rotor inertia and viscous joint damping
        const double tau_total = tau_rigid + lp.rotor_j * st->qdd[i] + lp.damping * st->qd[i];
        st->tau_rnea[i] = tau_total;
        next_torque = tau_rigid;
    }
}

void solve_tridiagonal_motor_coupling(LinkageState *st, double coupling_k) {
    const int n = st->n_links;
    if (n <= 0) return;

    // Build tridiagonal effective torque matrix T representing inter-joint
    // drivetrain / tendon coupling: T * tau_motor = tau_rnea
    // Diagonal dominant SPD tridiagonal matrix:
    //   a[i] = -k * (1 + 0.05 * i)
    //   b[i] =  1 + 2k + 0.1 * rotor_j / max(I, 1e-4)
    //   c[i] = -k * (1 + 0.05 * i)
    for (int i = 0; i < n; ++i) {
        const double off = -coupling_k * (1.0 + 0.04 * static_cast<double>(i));
        st->tri_a[i] = (i > 0) ? off : 0.0;
        st->tri_c[i] = (i < n - 1) ? off : 0.0;
        const double diag_boost = 0.05 * st->links[i].rotor_j / (st->links[i].inertia + 0.02);
        st->tri_b[i] = 1.0 - st->tri_a[i] - st->tri_c[i] + diag_boost;
    }

    // Thomas algorithm (O(n) tridiagonal solver) using scratch in c_prime / d_prime
    double *cp = static_cast<double *>(glorp_malloc(sizeof(double) * n));
    double *dp = static_cast<double *>(glorp_malloc(sizeof(double) * n));

    cp[0] = st->tri_c[0] / st->tri_b[0];
    dp[0] = st->tau_rnea[0] / st->tri_b[0];

    for (int i = 1; i < n; ++i) {
        const double denom = st->tri_b[i] - st->tri_a[i] * cp[i - 1];
        const double inv_d = 1.0 / denom;
        cp[i] = (i < n - 1) ? st->tri_c[i] * inv_d : 0.0;
        dp[i] = (st->tau_rnea[i] - st->tri_a[i] * dp[i - 1]) * inv_d;
    }

    st->tau_motor[n - 1] = dp[n - 1];
    for (int i = n - 2; i >= 0; --i) {
        st->tau_motor[i] = dp[i] - cp[i] * st->tau_motor[i + 1];
    }

    glorp_free(dp);
    glorp_free(cp);
}

void compute_energy(const LinkageState *st, double gravity_y, double *ke_out, double *pe_out) {
    double ke = 0.0;
    double pe = 0.0;
    for (int i = 0; i < st->n_links; ++i) {
        const LinkParams &lp = st->links[i];
        const double vx = st->com_vel[i].x;
        const double vy = st->com_vel[i].y;
        const double om = st->omega[i];
        ke += 0.5 * lp.mass * (vx * vx + vy * vy) + 0.5 * lp.inertia * om * om;
        pe += lp.mass * gravity_y * st->com_pos[i].y;
    }
    *ke_out = ke;
    *pe_out = pe;
}

double compute_tridiagonal_residual(const LinkageState *st) {
    const int n = st->n_links;
    double max_res = 0.0;
    for (int i = 0; i < n; ++i) {
        double lhs = st->tri_b[i] * st->tau_motor[i];
        if (i > 0) lhs += st->tri_a[i] * st->tau_motor[i - 1];
        if (i < n - 1) lhs += st->tri_c[i] * st->tau_motor[i + 1];
        const double err = fabs(lhs - st->tau_rnea[i]);
        if (err > max_res) max_res = err;
    }
    return max_res;
}

} // namespace glorp_phys
