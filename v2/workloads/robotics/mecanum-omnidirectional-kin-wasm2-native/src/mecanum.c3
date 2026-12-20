module mecanum;

struct Twist2D {
    double vx;
    double vy;
    double omega;
}

struct WheelSpeeds {
    double fl;
    double fr;
    double rl;
    double rr;
}

struct MecanumKinematics {
    double wheel_radius;
    double lx;
    double ly;
    double max_wheel_rad_s;
    double[3][4] j_ik;    // 4x3 Jacobian mapping Twist2D -> WheelSpeeds
    double[4][3] j_pinv;  // 3x4 Moore-Penrose pseudoinverse J^+
    double[4] null_vec;   // 4th orthogonal mode for wheel slip/conflict residual
}

fn double m_fabs(double x) {
    return x < 0.0 ? -x : x;
}

fn void kin_init(MecanumKinematics* k, double wheel_radius, double lx, double ly, double max_wheel_rad_s) {
    k.wheel_radius = wheel_radius;
    k.lx = lx;
    k.ly = ly;
    k.max_wheel_rad_s = max_wheel_rad_s;

    double inv_r = 1.0 / wheel_radius;
    double geom = lx + ly;
    double r_4 = 0.25 * wheel_radius;
    double r_4g = r_4 / geom;

    // 4x3 Inverse Kinematics Jacobian J
    k.j_ik[0] = { inv_r, -inv_r, -geom * inv_r }; // FL
    k.j_ik[1] = { inv_r,  inv_r,  geom * inv_r }; // FR
    k.j_ik[2] = { inv_r,  inv_r, -geom * inv_r }; // RL
    k.j_ik[3] = { inv_r, -inv_r,  geom * inv_r }; // RR

    // 3x4 Moore-Penrose Pseudoinverse J^+ = (J^T J)^-1 J^T
    k.j_pinv[0] = {  r_4,  r_4,  r_4,  r_4 };
    k.j_pinv[1] = { -r_4,  r_4,  r_4, -r_4 };
    k.j_pinv[2] = { -r_4g, r_4g, -r_4g, r_4g };

    // Orthogonal nullspace basis vector (orthogonal to all 3 columns of J: [+1, +1, -1, -1])
    k.null_vec = { r_4, r_4, -r_4, -r_4 };
}

fn WheelSpeeds kin_ik(MecanumKinematics* k, Twist2D t) {
    double[3] tv = { t.vx, t.vy, t.omega };
    double[4] w = { 0.0, 0.0, 0.0, 0.0 };
    for (uint i = 0; i < 4; i++) {
        w[i] = k.j_ik[i][0] * tv[0] + k.j_ik[i][1] * tv[1] + k.j_ik[i][2] * tv[2];
    }
    return (WheelSpeeds) { w[0], w[1], w[2], w[3] };
}

// Uniform proportional desaturation preserving twist direction when any wheel exceeds max_wheel_rad_s
fn WheelSpeeds kin_desaturate(MecanumKinematics* k, WheelSpeeds w) {
    double m = m_fabs(w.fl);
    double a = m_fabs(w.fr);
    if (a > m) m = a;
    a = m_fabs(w.rl);
    if (a > m) m = a;
    a = m_fabs(w.rr);
    if (a > m) m = a;

    if (m <= k.max_wheel_rad_s || m < 1e-12) return w;
    double scale = k.max_wheel_rad_s / m;
    return (WheelSpeeds) {
        w.fl * scale,
        w.fr * scale,
        w.rl * scale,
        w.rr * scale,
    };
}

fn Twist2D kin_fk(MecanumKinematics* k, WheelSpeeds w) {
    double[4] wv = { w.fl, w.fr, w.rl, w.rr };
    double[3] t = { 0.0, 0.0, 0.0 };
    for (uint r = 0; r < 3; r++) {
        t[r] = k.j_pinv[r][0] * wv[0] +
               k.j_pinv[r][1] * wv[1] +
               k.j_pinv[r][2] * wv[2] +
               k.j_pinv[r][3] * wv[3];
    }
    return (Twist2D) { t[0], t[1], t[2] };
}

fn double kin_slip_residual(MecanumKinematics* k, WheelSpeeds w) {
    return k.null_vec[0] * w.fl +
           k.null_vec[1] * w.fr +
           k.null_vec[2] * w.rl +
           k.null_vec[3] * w.rr;
}
