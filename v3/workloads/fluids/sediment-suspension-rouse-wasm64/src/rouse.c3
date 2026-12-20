module rouse;

import math_util;

const double G_ACCEL = 9.80665;
const double RHO_W = 1000.0;
const double RHO_S = 2650.0;
const double SUBMERGED_RHO = 1.65; // (rho_s - rho_w) / rho_w
const double NU_W = 1.004e-6;
const double KAPPA = 0.41;         // von Karman constant
const double POROSITY = 0.40;
const double THETA_CRIT = 0.047;   // Shields critical parameter

// Rubey / van Rijn settling velocity for quartz grain diameter d50 (m)
fn double settling_velocity(double d50) {
    double d_star3 = (SUBMERGED_RHO * G_ACCEL / (NU_W * NU_W)) * d50 * d50 * d50;
    double term1 = 10.0 * NU_W / d50;
    double term2 = math_util::sqrt_d(1.0 + 0.01 * d_star3) - 1.0;
    return term1 * term2;
}

// Gauss-Legendre 6-point nodes and weights on [-1, 1]
const double[6] GL_NODES = {
    -0.9324695142031521,
    -0.6612093864662645,
    -0.2386191860831969,
     0.2386191860831969,
     0.6612093864662645,
     0.9324695142031521,
};

const double[6] GL_WEIGHTS = {
    0.1713244923791704,
    0.3607615730481386,
    0.4679139345726910,
    0.4679139345726910,
    0.3607615730481386,
    0.1713244923791704,
};

// Integrates the dimensionless Rouse concentration profile from z_a = a_ratio * h to h
// Returns depth-averaged ratio I_R = (1/h) * \int_{z_a}^h ((1 - xi)/xi * a_ratio/(1 - a_ratio))^Ro dxi
fn double integrate_rouse_factor(double ro, double a_ratio) {
    double ro_clamped = math_util::clamp_d(ro, 0.05, 4.5);
    double ref_fac = a_ratio / (1.0 - a_ratio);
    double half_len = 0.5 * (1.0 - a_ratio);
    double mid = 0.5 * (1.0 + a_ratio);

    double integral = 0.0;
    for (int k = 0; k < 6; k++) {
        double xi = mid + half_len * GL_NODES[k];
        double ratio = ((1.0 - xi) / xi) * ref_fac;
        if (ratio > 0.0) {
            double c_norm = math_util::pow_d(ratio, ro_clamped);
            integral += GL_WEIGHTS[k] * c_norm;
        }
    }
    return half_len * integral;
}

// van Rijn reference concentration C_a and depth-averaged equilibrium concentration C_eq
fn double equilibrium_concentration(double u_star, double depth, double d50, double ws, double* out_rouse_no) {
    double tau_b = RHO_W * u_star * u_star;
    double shields = tau_b / ((RHO_S - RHO_W) * G_ACCEL * d50);
    double ro = ws / (KAPPA * math_util::fmax_d(u_star, 1e-4));
    *out_rouse_no = ro;

    if (shields <= THETA_CRIT) {
        return 0.0;
    }

    double excess = (shields - THETA_CRIT) / THETA_CRIT;
    double d_star = d50 * math_util::pow_d(SUBMERGED_RHO * G_ACCEL / (NU_W * NU_W), 1.0 / 3.0);
    double a_ratio = math_util::clamp_d(0.05, 0.01, 0.15);
    double ca = 0.015 * (d50 / math_util::fmax_d(depth * a_ratio, 1e-3)) * math_util::pow_d(excess, 1.5) / math_util::pow_d(d_star, 0.3);
    ca = math_util::clamp_d(ca, 0.0, 0.12);

    double ir = integrate_rouse_factor(ro, a_ratio);
    return math_util::clamp_d(ca * ir, 0.0, 0.08);
}

// Meyer-Peter-Muller dimensionless bedload magnitude
fn double mpm_bedload_mag(double shields, double d50) {
    if (shields <= THETA_CRIT) return 0.0;
    double scale = math_util::sqrt_d(SUBMERGED_RHO * G_ACCEL * d50 * d50 * d50);
    return 8.0 * math_util::pow_d(shields - THETA_CRIT, 1.5) * scale;
}
