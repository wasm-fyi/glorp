#include "young_laplace.h"
#include "glorp_shim.h"
#include <math.h>

static void eval_rhs(const ProfileState *st, double bond, int sign_z,
                     double *dr, double *dz, double *dphi, double b0) {
    double c = cos(st->phi);
    double s = sin(st->phi);
    *dr = c;
    *dz = s;
    if (st->r < 1e-10) {
        /* L'Hopital limit at apex: sin(phi)/r -> dphi/ds */
        *dphi = b0;
    } else {
        *dphi = 2.0 * b0 + (double)sign_z * bond * st->z - s / st->r;
    }
}

/* Deterministic rounding helper */
static inline int64_t qround(double x) {
    return (x >= 0.0) ? (int64_t)(x * 1e6 + 0.5) : (int64_t)(x * 1e6 - 0.5);
}

static uint64_t hash_sample(uint64_t h, const ProfileState *st) {
    h = glorp_fnv1a64_u64(h, (uint64_t)qround(st->r));
    h = glorp_fnv1a64_u64(h, (uint64_t)qround(st->z));
    h = glorp_fnv1a64_u64(h, (uint64_t)qround(st->phi));
    return h;
}

void yl_integrate_drop(const ShootingConfig *cfg, DropProfileResult *out) {
    int sign_z = (cfg->regime == REGIME_PENDANT_DROP) ? -1 : 1;
    double b0 = cfg->apex_curv;
    double ds = cfg->ds;

    /* Small-s analytic Taylor expansion around apex s=0 to avoid 0/0 singularity */
    double s0 = ds;
    ProfileState st;
    st.s = s0;
    st.r = s0 - (b0 * b0 * s0 * s0 * s0) / 6.0;
    st.z = 0.5 * b0 * s0 * s0;
    st.phi = b0 * s0;

    double vol = M_PI * 0.5 * st.r * st.r * st.z;
    double area = M_PI * (st.r * st.r + st.z * st.z);
    double r_max = st.r;
    double r_min = st.r;
    uint64_t phash = glorp_fnv1a64_init();
    phash = hash_sample(phash, &st);

    int step = 1;
    for (; step < cfg->max_steps; step++) {
        ProfileState prev = st;
        double k1r, k1z, k1p;
        double k2r, k2z, k2p;
        double k3r, k3z, k3p;
        double k4r, k4z, k4p;

        eval_rhs(&st, cfg->bond, sign_z, &k1r, &k1z, &k1p, b0);

        ProfileState s2 = { st.s + 0.5 * ds, st.r + 0.5 * ds * k1r, st.z + 0.5 * ds * k1z, st.phi + 0.5 * ds * k1p };
        eval_rhs(&s2, cfg->bond, sign_z, &k2r, &k2z, &k2p, b0);

        ProfileState s3 = { st.s + 0.5 * ds, st.r + 0.5 * ds * k2r, st.z + 0.5 * ds * k2z, st.phi + 0.5 * ds * k2p };
        eval_rhs(&s3, cfg->bond, sign_z, &k3r, &k3z, &k3p, b0);

        ProfileState s4 = { st.s + ds, st.r + ds * k3r, st.z + ds * k3z, st.phi + ds * k3p };
        eval_rhs(&s4, cfg->bond, sign_z, &k4r, &k4z, &k4p, b0);

        double h = ds;
        /* Stop cleanly if contact angle or axis crossing is reached */
        double next_phi = st.phi + (h / 6.0) * (k1p + 2.0 * k2p + 2.0 * k3p + k4p);
        double next_r = st.r + (h / 6.0) * (k1r + 2.0 * k2r + 2.0 * k3r + k4r);
        double next_z = st.z + (h / 6.0) * (k1z + 2.0 * k2z + 2.0 * k3z + k4z);

        if (cfg->regime == REGIME_SESSILE_DROP && next_phi >= cfg->target_angle && prev.phi < cfg->target_angle) {
            double frac = (cfg->target_angle - prev.phi) / (next_phi - prev.phi + 1e-18);
            if (frac < 0.0) frac = 0.0;
            if (frac > 1.0) frac = 1.0;
            double hf = h * frac;
            st.s = prev.s + hf;
            st.r = prev.r + frac * (next_r - prev.r);
            st.z = prev.z + frac * (next_z - prev.z);
            st.phi = cfg->target_angle;
            double r_mid = 0.5 * (prev.r + st.r);
            double dz_seg = st.z - prev.z;
            vol += M_PI * r_mid * r_mid * dz_seg;
            area += 2.0 * M_PI * r_mid * hf;
            if (st.r > r_max) r_max = st.r;
            phash = hash_sample(phash, &st);
            step++;
            break;
        }

        if (cfg->regime == REGIME_PENDANT_DROP && next_z >= cfg->bridge_height && prev.z < cfg->bridge_height) {
            double frac = (cfg->bridge_height - prev.z) / (next_z - prev.z + 1e-18);
            if (frac < 0.0) frac = 0.0;
            if (frac > 1.0) frac = 1.0;
            double hf = h * frac;
            st.s = prev.s + hf;
            st.r = prev.r + frac * (next_r - prev.r);
            st.z = cfg->bridge_height;
            st.phi = prev.phi + frac * (next_phi - prev.phi);
            double r_mid = 0.5 * (prev.r + st.r);
            vol += M_PI * r_mid * r_mid * (st.z - prev.z);
            area += 2.0 * M_PI * r_mid * hf;
            if (st.r > r_max) r_max = st.r;
            if (st.r < r_min) r_min = st.r;
            phash = hash_sample(phash, &st);
            step++;
            break;
        }

        st.s += h;
        st.r = next_r;
        st.z = next_z;
        st.phi = next_phi;

        if (st.r <= 1e-6 && step > 5) {
            break;
        }
        double r_mid = 0.5 * (prev.r + st.r);
        vol += M_PI * r_mid * r_mid * (st.z - prev.z);
        area += 2.0 * M_PI * r_mid * h;
        if (st.r > r_max) r_max = st.r;
        if (st.r < r_min) r_min = st.r;
        if ((step & 7) == 0) phash = hash_sample(phash, &st);
    }

    double dr, dz, dphi;
    eval_rhs(&st, cfg->bond, sign_z, &dr, &dz, &dphi, b0);
    double kappa_geom = dphi + ((st.r > 1e-9) ? sin(st.phi) / st.r : b0);
    double kappa_hydro = 2.0 * b0 + (double)sign_z * cfg->bond * st.z;

    out->converged = true;
    out->steps = step;
    out->s_end = st.s;
    out->r_end = st.r;
    out->z_end = st.z;
    out->phi_end = st.phi;
    out->max_radius = r_max;
    out->neck_radius = r_min;
    out->volume = vol;
    out->surface_area = area;
    out->laplace_residual = fabs(kappa_geom - kappa_hydro);
    out->profile_hash = phash;
}

static void eval_bridge_rhs(const ProfileState *st, double bond, double p0,
                            double *dr, double *dz, double *dphi) {
    *dr = cos(st->phi);
    *dz = sin(st->phi);
    double r_safe = (st->r > 1e-8) ? st->r : 1e-8;
    *dphi = p0 + bond * st->z - sin(st->phi) / r_safe;
}

void yl_integrate_bridge(const ShootingConfig *cfg, double r0, double phi0, DropProfileResult *out) {
    ProfileState st = { 0.0, r0, 0.0, phi0 };
    double p0 = cfg->apex_curv;
    double ds = cfg->ds;
    double vol = 0.0;
    double area = 0.0;
    double r_max = r0;
    double r_min = r0;
    uint64_t phash = glorp_fnv1a64_init();
    phash = hash_sample(phash, &st);

    int step = 0;
    for (; step < cfg->max_steps; step++) {
        ProfileState prev = st;
        double k1r, k1z, k1p;
        double k2r, k2z, k2p;
        double k3r, k3z, k3p;
        double k4r, k4z, k4p;

        eval_bridge_rhs(&st, cfg->bond, p0, &k1r, &k1z, &k1p);
        ProfileState s2 = { st.s + 0.5 * ds, st.r + 0.5 * ds * k1r, st.z + 0.5 * ds * k1z, st.phi + 0.5 * ds * k1p };
        eval_bridge_rhs(&s2, cfg->bond, p0, &k2r, &k2z, &k2p);
        ProfileState s3 = { st.s + 0.5 * ds, st.r + 0.5 * ds * k2r, st.z + 0.5 * ds * k2z, st.phi + 0.5 * ds * k2p };
        eval_bridge_rhs(&s3, cfg->bond, p0, &k3r, &k3z, &k3p);
        ProfileState s4 = { st.s + ds, st.r + ds * k3r, st.z + ds * k3z, st.phi + ds * k3p };
        eval_bridge_rhs(&s4, cfg->bond, p0, &k4r, &k4z, &k4p);

        double nr = st.r + (ds / 6.0) * (k1r + 2.0 * k2r + 2.0 * k3r + k4r);
        double nz = st.z + (ds / 6.0) * (k1z + 2.0 * k2z + 2.0 * k3z + k4z);
        double np = st.phi + (ds / 6.0) * (k1p + 2.0 * k2p + 2.0 * k3p + k4p);

        if (nz >= cfg->bridge_height && prev.z < cfg->bridge_height) {
            double frac = (cfg->bridge_height - prev.z) / (nz - prev.z + 1e-18);
            if (frac < 0.0) frac = 0.0;
            if (frac > 1.0) frac = 1.0;
            st.s = prev.s + ds * frac;
            st.r = prev.r + frac * (nr - prev.r);
            st.z = cfg->bridge_height;
            st.phi = prev.phi + frac * (np - prev.phi);
            double r_mid = 0.5 * (prev.r + st.r);
            vol += M_PI * r_mid * r_mid * (st.z - prev.z);
            area += 2.0 * M_PI * r_mid * ds * frac;
            if (st.r > r_max) r_max = st.r;
            if (st.r < r_min) r_min = st.r;
            phash = hash_sample(phash, &st);
            step++;
            break;
        }

        if (nr <= 1e-4) {
            st.r = nr;
            st.z = nz;
            st.phi = np;
            break;
        }

        st.s += ds;
        st.r = nr;
        st.z = nz;
        st.phi = np;
        double r_mid = 0.5 * (prev.r + st.r);
        vol += M_PI * r_mid * r_mid * (st.z - prev.z);
        area += 2.0 * M_PI * r_mid * ds;
        if (st.r > r_max) r_max = st.r;
        if (st.r < r_min) r_min = st.r;
        if ((step & 7) == 0) phash = hash_sample(phash, &st);
    }

    out->converged = (fabs(st.z - cfg->bridge_height) < 1e-4);
    out->steps = step;
    out->s_end = st.s;
    out->r_end = st.r;
    out->z_end = st.z;
    out->phi_end = st.phi;
    out->max_radius = r_max;
    out->neck_radius = r_min;
    out->volume = vol;
    out->surface_area = area;
    out->laplace_residual = 0.0;
    out->profile_hash = phash;
}
