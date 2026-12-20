#include "quadrotor.hpp"

QuadParams default_quad_params() {
    QuadParams p{};
    p.J = Mat3{};
    p.J.m[0][0] = 0.021;
    p.J.m[1][1] = 0.022;
    p.J.m[2][2] = 0.039;

    p.J_inv = Mat3{};
    p.J_inv.m[0][0] = 1.0 / 0.021;
    p.J_inv.m[1][1] = 1.0 / 0.022;
    p.J_inv.m[2][2] = 1.0 / 0.039;
    return p;
}

ControlOutput lee_se3_control(const QuadState &st, const TrajSetpoint &sp, const QuadParams &p) {
    /* NED frame: +Z is down, gravity acts along +e3, thrust acts along -R*e3 */
    Vec3 e3{0.0, 0.0, 1.0};

    Vec3 ex = st.x - sp.pos;
    Vec3 ev = st.v - sp.vel;

    /* Desired force vector A = -kx*ex - kv*ev - m*g*e3 + m*x_dd_dot */
    Vec3 A = (-p.kx * ex) - (p.kv * ev) - (p.mass * p.g * e3) + (p.mass * sp.acc);

    Mat3 Rc{};
    Vec3 Wc{0.0, 0.0, 0.0};
    Vec3 Wc_dot{0.0, 0.0, 0.0};

    if (sp.use_flip_attitude) {
        Rc = sp.R_flip;
        Wc = sp.omega_flip;
    } else {
        /* Construct geometric SO(3) target attitude Rc = [b1c, b2c, b3c] */
        Vec3 b3c = normalize(-A);
        Vec3 b2c = normalize(cross(b3c, sp.b1d));
        Vec3 b1c = cross(b2c, b3c);

        Rc.m[0][0] = b1c.x; Rc.m[1][0] = b1c.y; Rc.m[2][0] = b1c.z;
        Rc.m[0][1] = b2c.x; Rc.m[1][1] = b2c.y; Rc.m[2][1] = b2c.z;
        Rc.m[0][2] = b3c.x; Rc.m[1][2] = b3c.y; Rc.m[2][2] = b3c.z;

        /* Analytic angular velocity Wc from desired jerk */
        double A_norm = norm(A);
        if (A_norm > 1e-6) {
            Vec3 b3c_dot = (-(p.mass * sp.jerk) + b3c * dot(b3c, p.mass * sp.jerk)) * (1.0 / A_norm);
            Wc = cross(b3c, b3c_dot);
        }
    }

    Mat3 Rt = st.R.transpose();
    Mat3 Rct = Rc.transpose();
    Mat3 Rct_R = mat_mul(Rct, st.R);
    Mat3 Rt_Rc = mat_mul(Rt, Rc);

    /* SO(3) configuration error function Psi = 0.5 * tr(I - Rc^T R) */
    double tr = Rct_R.m[0][0] + Rct_R.m[1][1] + Rct_R.m[2][2];
    double psi = 0.5 * (3.0 - tr);

    /* Geometric attitude error e_R = 0.5 * vee(Rc^T R - R^T Rc) */
    Vec3 eR = vee(mat_sub(Rct_R, Rt_Rc));
    Vec3 eW = st.W - mat_vec(Rt_Rc, Wc);

    Vec3 Rb3 = st.R.col(2);
    double f_total = dot(-A, Rb3);
    if (f_total < 0.0) f_total = 0.0;

    Vec3 J_W = mat_vec(p.J, st.W);
    Vec3 coriolis = cross(st.W, J_W);
    Vec3 ff_term = mat_vec(p.J, cross(st.W, mat_vec(Rt_Rc, Wc)) - mat_vec(Rt_Rc, Wc_dot));
    Vec3 M = (-p.kR * eR) - (p.kW * eW) + coriolis - ff_term;

    /* Quadrotor X-configuration motor mixer allocation */
    double d_inv = 1.0 / (4.0 * p.arm_len * 0.7071067811865475);
    double c_inv = 1.0 / (4.0 * p.c_tau);
    double f_q = 0.25 * f_total;

    ControlOutput out{};
    out.psi_error = psi;
    out.motor_thrusts[0] = f_q - M.x * d_inv + M.y * d_inv + M.z * c_inv;
    out.motor_thrusts[1] = f_q + M.x * d_inv + M.y * d_inv - M.z * c_inv;
    out.motor_thrusts[2] = f_q + M.x * d_inv - M.y * d_inv + M.z * c_inv;
    out.motor_thrusts[3] = f_q - M.x * d_inv - M.y * d_inv - M.z * c_inv;

    for (int i = 0; i < 4; ++i) {
        if (out.motor_thrusts[i] < 0.0) out.motor_thrusts[i] = 0.0;
        if (out.motor_thrusts[i] > p.max_thrust_per_motor) out.motor_thrusts[i] = p.max_thrust_per_motor;
    }

    /* Reconstruct physically saturated thrust & moments */
    out.total_thrust = out.motor_thrusts[0] + out.motor_thrusts[1] + out.motor_thrusts[2] + out.motor_thrusts[3];
    double L = p.arm_len * 0.7071067811865475;
    out.moment.x = L * (-out.motor_thrusts[0] + out.motor_thrusts[1] + out.motor_thrusts[2] - out.motor_thrusts[3]);
    out.moment.y = L * ( out.motor_thrusts[0] + out.motor_thrusts[1] - out.motor_thrusts[2] - out.motor_thrusts[3]);
    out.moment.z = p.c_tau * (out.motor_thrusts[0] - out.motor_thrusts[1] + out.motor_thrusts[2] - out.motor_thrusts[3]);
    return out;
}
