#include "quadrotor.hpp"

struct Deriv {
    Vec3 dx;
    Vec3 dv;
    Mat3 dR;
    Vec3 dW;
};

static Deriv eval_deriv(const QuadState &s, const ControlOutput &cmd, const QuadParams &p) {
    Deriv d{};
    d.dx = s.v;
    Vec3 e3{0.0, 0.0, 1.0};
    Vec3 Rb3 = s.R.col(2);
    /* Linear drag + thrust + gravity */
    Vec3 drag = s.v * (-0.08);
    d.dv = (e3 * p.g) - (Rb3 * (cmd.total_thrust / p.mass)) + (drag * (1.0 / p.mass));
    d.dR = mat_mul(s.R, hat(s.W));
    Vec3 J_W = mat_vec(p.J, s.W);
    d.dW = mat_vec(p.J_inv, cmd.moment - cross(s.W, J_W));
    return d;
}

static QuadState add_scaled(const QuadState &s, const Deriv &k, double dt) {
    QuadState n{};
    n.x = s.x + k.dx * dt;
    n.v = s.v + k.dv * dt;
    n.W = s.W + k.dW * dt;
    for (int i = 0; i < 3; ++i)
        for (int j = 0; j < 3; ++j)
            n.R.m[i][j] = s.R.m[i][j] + k.dR.m[i][j] * dt;
    return n;
}

void quad_step_rk4(QuadState &st, const ControlOutput &cmd, const QuadParams &p, double dt) {
    Deriv k1 = eval_deriv(st, cmd, p);
    Deriv k2 = eval_deriv(add_scaled(st, k1, 0.5 * dt), cmd, p);
    Deriv k3 = eval_deriv(add_scaled(st, k2, 0.5 * dt), cmd, p);
    Deriv k4 = eval_deriv(add_scaled(st, k3, dt), cmd, p);

    double c6 = dt / 6.0;
    st.x = st.x + (k1.dx + 2.0 * k2.dx + 2.0 * k3.dx + k4.dx) * c6;
    st.v = st.v + (k1.dv + 2.0 * k2.dv + 2.0 * k3.dv + k4.dv) * c6;
    st.W = st.W + (k1.dW + 2.0 * k2.dW + 2.0 * k3.dW + k4.dW) * c6;
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            st.R.m[i][j] += (k1.dR.m[i][j] + 2.0 * k2.dR.m[i][j] + 2.0 * k3.dR.m[i][j] + k4.dR.m[i][j]) * c6;
        }
    }
    st.R = orthonormalize_so3(st.R);
}
