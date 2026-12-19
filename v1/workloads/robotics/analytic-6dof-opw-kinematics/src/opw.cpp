#include "opw.hpp"
#include <math.h>

static inline double clamp_unit(double x) {
    if (x < -1.0) return -1.0;
    if (x > 1.0) return 1.0;
    return x;
}

static inline double safe_acos(double x) {
    double c = clamp_unit(x);
    return atan2(sqrt(1.0 - c * c > 0.0 ? 1.0 - c * c : 0.0), c);
}

static inline double wrap_pi(double a) {
    while (a > M_PI) a -= 2.0 * M_PI;
    while (a < -M_PI) a += 2.0 * M_PI;
    return a;
}

static void mat3_mul(const double A[9], const double B[9], double C[9]) {
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            C[r * 3 + c] = A[r * 3 + 0] * B[0 * 3 + c] +
                           A[r * 3 + 1] * B[1 * 3 + c] +
                           A[r * 3 + 2] * B[2 * 3 + c];
        }
    }
}

static void rot_x(double a, double R[9]) {
    double ca = cos(a), sa = sin(a);
    R[0] = 1.0; R[1] = 0.0; R[2] = 0.0;
    R[3] = 0.0; R[4] = ca;  R[5] = -sa;
    R[6] = 0.0; R[7] = sa;  R[8] = ca;
}

static void rot_y(double a, double R[9]) {
    double ca = cos(a), sa = sin(a);
    R[0] = ca;  R[1] = 0.0; R[2] = sa;
    R[3] = 0.0; R[4] = 1.0; R[5] = 0.0;
    R[6] = -sa; R[7] = 0.0; R[8] = ca;
}

static void rot_z(double a, double R[9]) {
    double ca = cos(a), sa = sin(a);
    R[0] = ca;  R[1] = -sa; R[2] = 0.0;
    R[3] = sa;  R[4] = ca;  R[5] = 0.0;
    R[6] = 0.0; R[7] = 0.0; R[8] = 1.0;
}

// Compute R_0_3 from internal kinematic angles (t1, t2, t3)
static void compute_r03(double t1, double t2, double t3, double R03[9]) {
    double Rz1[9], Ry23[9];
    rot_z(t1, Rz1);
    rot_y(t2 + t3, Ry23);
    mat3_mul(Rz1, Ry23, R03);
}

void forward_kinematics(const OpwParams &p, const double q[6], Mat4 &T_out) {
    double t[6];
    for (int i = 0; i < 6; i++) {
        t[i] = (q[i] - p.offsets[i]) * static_cast<double>(p.sign_corrections[i]);
    }

    // Wrist center position in base frame
    double c1 = cos(t[0]), s1 = sin(t[0]);
    double s2 = sin(t[1]), c2 = cos(t[1]);
    double s23 = sin(t[1] + t[2]), c23 = cos(t[1] + t[2]);

    // Radial distance in the rotated shoulder plane:
    // +a1 along local x1, +c2*sin(t2) + c3*sin(t2+t3) + a2*cos(t2+t3)
    double r_plane = p.a1 + p.c2 * s2 + p.c3 * s23 + p.a2 * c23;
    double z_wc = p.c1 + p.c2 * c2 + p.c3 * c23 - p.a2 * s23;

    double px_wc = r_plane * c1 - p.b * s1;
    double py_wc = r_plane * s1 + p.b * c1;

    // Orientation R_0_6 = R_z(t1) * R_y(t2 + t3) * R_x(t4) * R_y(t5) * R_x(t6)
    double R03[9], Rx4[9], Ry5[9], Rx6[9], R35[9], R36[9], R06[9];
    compute_r03(t[0], t[1], t[2], R03);
    rot_x(t[3], Rx4);
    rot_y(t[4], Ry5);
    rot_x(t[5], Rx6);
    mat3_mul(Rx4, Ry5, R35);
    mat3_mul(R35, Rx6, R36);
    mat3_mul(R03, R36, R06);

    // Tool flange offset c4 along end-effector X axis (local link-6 X axis when t4=t5=t6=0)
    // Using R06 column 0 as wrist-to-flange axis consistent with R_x(t4)*R_y(t5)*R_x(t6)
    // Wait: at zero pose (all t_i = 0), link-6 points along +X if c4 is along X, OR +Z?
    // Let's follow OPW convention (Brandstotter et al. 2014):
    // At zero pose: arm points straight up (+Z) by c1+c2+c3 and c4 along +X (wait: in OPW,
    // c3 is along +Z at zero, and c4 is along +Z or +X? With R_x(t4)*R_y(t5)*R_x(t6),
    // the wrist roll axis is X! So tool axis e_z/e_x along +X gives c4 * R06[:,0]!).
    double px = px_wc + p.c4 * R06[0];
    double py = py_wc + p.c4 * R06[3];
    double pz = z_wc  + p.c4 * R06[6];

    T_out.m[0] = R06[0]; T_out.m[1] = R06[1]; T_out.m[2]  = R06[2]; T_out.m[3]  = px;
    T_out.m[4] = R06[3]; T_out.m[5] = R06[4]; T_out.m[6]  = R06[5]; T_out.m[7]  = py;
    T_out.m[8] = R06[6]; T_out.m[9] = R06[7]; T_out.m[10] = R06[8]; T_out.m[11] = pz;
    T_out.m[12] = 0.0;   T_out.m[13] = 0.0;   T_out.m[14] = 0.0;    T_out.m[15] = 1.0;
}

void inverse_kinematics(const OpwParams &p, const Mat4 &T, OpwSolutions &out) {
    for (int i = 0; i < 8; i++) {
        out.valid[i] = false;
        for (int j = 0; j < 6; j++) out.q[i][j] = 0.0;
    }
    out.valid_count = 0;

    // Wrist center from flange position minus c4 along tool X axis (column 0 of R)
    double R06[9] = {
        T.m[0], T.m[1], T.m[2],
        T.m[4], T.m[5], T.m[6],
        T.m[8], T.m[9], T.m[10],
    };
    double c_x = T.m[3]  - p.c4 * R06[0];
    double c_y = T.m[7]  - p.c4 * R06[3];
    double c_z = T.m[11] - p.c4 * R06[6];

    double nx1 = c_x * c_x + c_y * c_y;
    double r_xy = sqrt(nx1);
    if (r_xy < fabs(p.b) - 1e-12) {
        return; // Wrist center inside lateral shoulder offset cylinder
    }

    double psi = atan2(c_y, c_x);
    double sin_alpha = p.b / (r_xy > 1e-12 ? r_xy : 1e-12);
    double alpha = atan2(sin_alpha, sqrt(1.0 - clamp_unit(sin_alpha * sin_alpha) * clamp_unit(sin_alpha * sin_alpha) > 0.0
        ? 1.0 - clamp_unit(sin_alpha * sin_alpha) * clamp_unit(sin_alpha * sin_alpha) : 0.0));
    // Note: since py_wc = r_plane*s1 + b*c1 and px_wc = r_plane*c1 - b*s1,
    // c_x + i*c_y = (r_plane + i*b) * exp(i*t1).
    // Let r_plane >= 0: t1 = atan2(c_y, c_x) - atan2(b, sqrt(c_x^2 + c_y^2 - b^2)).
    // Let r_plane <= 0 (shoulder flipped): t1 = atan2(c_y, c_x) + atan2(b, sqrt(...)) + pi.
    double r_plane_mag = sqrt(nx1 - p.b * p.b > 0.0 ? nx1 - p.b * p.b : 0.0);
    double beta_b = atan2(p.b, r_plane_mag);
    double theta1_branches[2] = {
        wrap_pi(psi - beta_b),
        wrap_pi(psi + beta_b + M_PI)
    };
    (void)alpha;

    double k_arm = sqrt(p.a2 * p.a2 + p.c3 * p.c3);
    double phi_k = atan2(p.a2, p.c3); // since r_plane_part = c3*s23 + a2*c23 = k*sin(t2+t3+phi_k)

    for (int i1 = 0; i1 < 2; i1++) {
        double t1 = theta1_branches[i1];
        double c1 = cos(t1), s1 = sin(t1);
        double r_plane = c_x * c1 + c_y * s1;
        double s1_x = r_plane - p.a1;
        double s1_z = c_z - p.c1;

        double s_sq = s1_x * s1_x + s1_z * s1_z;
        double s_dist = sqrt(s_sq);

        // Check triangle reachability between c2 and k_arm
        if (s_dist > p.c2 + k_arm + 1e-9 || s_dist < fabs(p.c2 - k_arm) - 1e-9 || s_dist < 1e-12) {
            continue;
        }

        double cos_g = (p.c2 * p.c2 + s_sq - k_arm * k_arm) / (2.0 * p.c2 * s_dist);
        if (cos_g < -1.0 - 1e-9 || cos_g > 1.0 + 1e-9) continue;
        double gamma = safe_acos(cos_g);
        double atan_xz = atan2(s1_x, s1_z);

        double t2_branches[2] = {
            wrap_pi(atan_xz - gamma),
            wrap_pi(atan_xz + gamma)
        };

        double cos_e = (p.c2 * p.c2 + k_arm * k_arm - s_sq) / (2.0 * p.c2 * k_arm);
        if (cos_e < -1.0 - 1e-9 || cos_e > 1.0 + 1e-9) continue;
        double eta = safe_acos(cos_e);

        // Elbow-up vs elbow-down corresponding to t2 - gamma vs t2 + gamma
        double t3_branches[2] = {
            wrap_pi(M_PI - eta - phi_k),
            wrap_pi(eta - M_PI - phi_k)
        };

        for (int i23 = 0; i23 < 2; i23++) {
            double t2 = t2_branches[i23];
            double t3 = t3_branches[i23];

            double R03[9], R03_T[9], R36[9];
            compute_r03(t1, t2, t3, R03);
            for (int r = 0; r < 3; r++) {
                for (int c = 0; c < 3; c++) {
                    R03_T[r * 3 + c] = R03[c * 3 + r];
                }
            }
            mat3_mul(R03_T, R06, R36);

            // Extract Euler X-Y-X angles from R36:
            // R36[0] = cos(t5)
            // R36[3] = sin(t4)*sin(t5), R36[6] = -cos(t4)*sin(t5)
            // R36[1] = sin(t5)*sin(t6), R36[2] = cos(t6)*sin(t5)
            double c5 = clamp_unit(R36[0]);
            double t5_pos = safe_acos(c5);

            double t4_0, t5_0, t6_0;
            double t4_1, t5_1, t6_1;

            if (fabs(sin(t5_pos)) > 1e-7) {
                t5_0 = t5_pos;
                t4_0 = atan2(R36[3], -R36[6]);
                t6_0 = atan2(R36[1], R36[2]);

                t5_1 = -t5_pos;
                t4_1 = wrap_pi(t4_0 + M_PI);
                t6_1 = wrap_pi(t6_0 + M_PI);
            } else {
                // Spherical wrist singularity (t5 ~= 0 or pi):
                // R36 represents pure X-rotation of (t4 + sign*t6)
                t5_0 = t5_pos;
                t4_0 = 0.0;
                t6_0 = atan2(R36[7], R36[4]);
                if (c5 < 0.0) t6_0 = atan2(-R36[7], R36[4]);

                t5_1 = -t5_pos;
                t4_1 = M_PI;
                t6_1 = wrap_pi(t6_0 - M_PI);
            }

            double wrist[2][3] = {
                { t4_0, t5_0, t6_0 },
                { t4_1, t5_1, t6_1 },
            };

            for (int iw = 0; iw < 2; iw++) {
                int idx = (i1 << 2) | (i23 << 1) | iw;
                double t_sol[6] = { t1, t2, t3, wrist[iw][0], wrist[iw][1], wrist[iw][2] };
                bool in_limits = true;
                for (int j = 0; j < 6; j++) {
                    double qj = wrap_pi(t_sol[j] * static_cast<double>(p.sign_corrections[j]) + p.offsets[j]);
                    out.q[idx][j] = qj;
                    if (qj < p.q_min[j] - 1e-7 || qj > p.q_max[j] + 1e-7) {
                        in_limits = false;
                    }
                }
                out.valid[idx] = in_limits;
                if (in_limits) out.valid_count++;
            }
        }
    }
}

double se3_frobenius_error(const Mat4 &a, const Mat4 &b) {
    double sum = 0.0;
    for (int i = 0; i < 12; i++) {
        double d = a.m[i] - b.m[i];
        sum += d * d;
    }
    return sqrt(sum);
}

int select_nearest_solution(const OpwParams &p, const OpwSolutions &sols, const double q_prev[6]) {
    (void)p;
    int best_idx = -1;
    double best_cost = 1e30;
    const double weights[6] = { 1.2, 1.1, 1.0, 0.5, 0.5, 0.3 };

    for (int i = 0; i < 8; i++) {
        if (!sols.valid[i]) continue;
        double cost = 0.0;
        for (int j = 0; j < 6; j++) {
            double d = wrap_pi(sols.q[i][j] - q_prev[j]);
            cost += weights[j] * d * d;
        }
        if (cost < best_cost) {
            best_cost = cost;
            best_idx = i;
        }
    }
    return best_idx;
}
