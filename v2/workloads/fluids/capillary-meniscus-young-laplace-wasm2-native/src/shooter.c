#include "young_laplace.h"
#include <math.h>

static double eval_sessile_vol(double bond, double angle, double b, DropProfileResult *res) {
    ShootingConfig cfg = {
        .regime = REGIME_SESSILE_DROP,
        .bond = bond,
        .apex_curv = b,
        .target_angle = angle,
        .target_radius = 0.0,
        .bridge_height = 0.0,
        .ds = 0.005,
        .max_steps = 2000
    };
    yl_integrate_drop(&cfg, res);
    return res->volume;
}

bool yl_shoot_sessile_for_volume(double bond, double contact_angle_rad, double target_vol,
                                 double *out_b, DropProfileResult *out_res) {
    /* Larger apex curvature b => smaller drop volume; monotonic in b > 0 */
    double lo = 0.15;
    double hi = 6.0;
    DropProfileResult r_lo, r_hi;
    double f_lo = eval_sessile_vol(bond, contact_angle_rad, lo, &r_lo) - target_vol;
    double f_hi = eval_sessile_vol(bond, contact_angle_rad, hi, &r_hi) - target_vol;

    if (f_lo < 0.0 || f_hi > 0.0) {
        return false;
    }

    for (int iter = 0; iter < 42; iter++) {
        double mid = 0.5 * (lo + hi);
        double f_mid = eval_sessile_vol(bond, contact_angle_rad, mid, out_res) - target_vol;
        if (fabs(f_mid) < 1e-7) {
            *out_b = mid;
            out_res->converged = true;
            return true;
        }
        if (f_mid > 0.0) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    *out_b = 0.5 * (lo + hi);
    eval_sessile_vol(bond, contact_angle_rad, *out_b, out_res);
    out_res->converged = fabs(out_res->volume - target_vol) < 1e-4;
    return out_res->converged;
}

static double eval_pendant_r(double bond, double height, double b, DropProfileResult *res) {
    ShootingConfig cfg = {
        .regime = REGIME_PENDANT_DROP,
        .bond = bond,
        .apex_curv = b,
        .target_angle = M_PI,
        .target_radius = 0.0,
        .bridge_height = height,
        .ds = 0.005,
        .max_steps = 2000
    };
    yl_integrate_drop(&cfg, res);
    return res->r_end;
}

bool yl_shoot_pendant_to_radius(double bond, double needle_radius, double target_height,
                                double *out_b, DropProfileResult *out_res) {
    /* For moderate height, smaller b gives wider radius at target_height */
    double lo = 0.65;
    double hi = 2.60;
    double f_lo = eval_pendant_r(bond, target_height, lo, out_res) - needle_radius;
    double f_hi = eval_pendant_r(bond, target_height, hi, out_res) - needle_radius;
    if (f_lo * f_hi > 0.0) {
        return false;
    }

    for (int iter = 0; iter < 42; iter++) {
        double mid = 0.5 * (lo + hi);
        double f_mid = eval_pendant_r(bond, target_height, mid, out_res) - needle_radius;
        if (fabs(f_mid) < 1e-7) {
            *out_b = mid;
            out_res->converged = true;
            return true;
        }
        if ((f_lo > 0.0 && f_mid > 0.0) || (f_lo < 0.0 && f_mid < 0.0)) {
            lo = mid;
            f_lo = f_mid;
        } else {
            hi = mid;
        }
    }
    *out_b = 0.5 * (lo + hi);
    eval_pendant_r(bond, target_height, *out_b, out_res);
    out_res->converged = fabs(out_res->r_end - needle_radius) < 1e-4;
    return out_res->converged;
}

static double eval_bridge_r1(double r0, double height, double bond, double p0, double phi0, DropProfileResult *res) {
    ShootingConfig cfg = {
        .regime = REGIME_LIQUID_BRIDGE,
        .bond = bond,
        .apex_curv = p0,
        .target_angle = 0.0,
        .target_radius = 0.0,
        .bridge_height = height,
        .ds = 0.004,
        .max_steps = 2000
    };
    yl_integrate_bridge(&cfg, r0, phi0, res);
    if (!res->converged) return -1.0;
    return res->r_end;
}

bool yl_shoot_liquid_bridge(double r0, double r1, double height, double bond,
                            double *out_phi0, DropProfileResult *out_res) {
    /* Shoot initial tangent angle phi0 around pi/2 to match upper plate radius r1 */
    double p0 = 0.85;
    double lo = 1.25;
    double hi = 2.05;

    double r_lo = eval_bridge_r1(r0, height, bond, p0, lo, out_res);
    double r_hi = eval_bridge_r1(r0, height, bond, p0, hi, out_res);
    if (r_lo < 0.0 || r_hi < 0.0) return false;

    double f_lo = r_lo - r1;
    double f_hi = r_hi - r1;
    if (f_lo * f_hi > 0.0) return false;

    for (int iter = 0; iter < 42; iter++) {
        double mid = 0.5 * (lo + hi);
        double r_mid = eval_bridge_r1(r0, height, bond, p0, mid, out_res);
        double f_mid = r_mid - r1;
        if (fabs(f_mid) < 1e-7) {
            *out_phi0 = mid;
            out_res->converged = true;
            return true;
        }
        if ((f_lo < 0.0 && f_mid < 0.0) || (f_lo > 0.0 && f_mid > 0.0)) {
            lo = mid;
            f_lo = f_mid;
        } else {
            hi = mid;
        }
    }
    *out_phi0 = 0.5 * (lo + hi);
    eval_bridge_r1(r0, height, bond, p0, *out_phi0, out_res);
    out_res->converged = fabs(out_res->r_end - r1) < 1e-4;
    return out_res->converged;
}
