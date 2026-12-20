module main;

import mem;
import cr3bp;
import shooting;

const double MU_EARTH_MOON = 0.01215058560962404;
const double MU_SUN_EARTH  = 3.0034805945e-6;

fn ulong mix64(ulong h, ulong x) @inline {
    h ^= x;
    h *= 1099511628211;
    h ^= (h >> 33);
    h *= 0xff51afd7ed558ccd;
    return h ^ (h >> 33);
}

fn ulong quantize(double v, double scale) @inline {
    double s = v * scale;
    if (s > 9.0e15) s = 9.0e15;
    if (s < -9.0e15) s = -9.0e15;
    long q = (long)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return (ulong)q;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;

    // 1. Solve collinear Lagrange equilibrium points L1, L2, L3 for Earth-Moon and Sun-Earth
    double em_l1 = cr3bp::find_collinear_lagrange(MU_EARTH_MOON, 1);
    double em_l2 = cr3bp::find_collinear_lagrange(MU_EARTH_MOON, 2);
    double em_l3 = cr3bp::find_collinear_lagrange(MU_EARTH_MOON, 3);
    double se_l1 = cr3bp::find_collinear_lagrange(MU_SUN_EARTH, 1);
    double se_l2 = cr3bp::find_collinear_lagrange(MU_SUN_EARTH, 2);

    // Sanity check Earth-Moon L1/L2 well-known positions (~0.836915, ~1.155682)
    if (mem::m_fabs(em_l1 - 0.836915) > 1e-4 || mem::m_fabs(em_l2 - 1.155682) > 1e-4) {
        return 0xDEAD000700000001;
    }

    checksum = mix64(checksum, quantize(em_l1, 1e10));
    checksum = mix64(checksum, quantize(em_l2, 1e10));
    checksum = mix64(checksum, quantize(em_l3, 1e10));
    checksum = mix64(checksum, quantize(se_l1, 1e10));
    checksum = mix64(checksum, quantize(se_l2, 1e10));

    // 2. Family of Earth-Moon L1 & L2 planar Lyapunov orbits (5 amplitudes each)
    double[5] l1_x0 = { 0.825, 0.815, 0.805, 0.795, 0.785 };
    double[5] l1_vy = { 0.112, 0.200, 0.285, 0.365, 0.445 };
    for (int i = 0; i < 5; i++) {
        PeriodicOrbit orb = shooting::solve_lyapunov_orbit(MU_EARTH_MOON, l1_x0[i], l1_vy[i], 0.004);
        if (!orb.converged || orb.max_jacobi_drift > 1e-7 || orb.closure_err > 1e-6) {
            return 0xDEAD000700000010 | (ulong)i;
        }
        checksum = mix64(checksum, quantize(orb.vy0, 1e8));
        checksum = mix64(checksum, quantize(orb.half_period, 1e8));
        checksum = mix64(checksum, quantize(orb.jacobi, 1e8));
        checksum = mix64(checksum, quantize(orb.stm_trace, 1e4));
    }

    double[4] l2_x0 = { 1.170, 1.180, 1.190, 1.200 };
    double[4] l2_vy = { -0.095, -0.155, -0.210, -0.265 };
    for (int i = 0; i < 4; i++) {
        PeriodicOrbit orb = shooting::solve_lyapunov_orbit(MU_EARTH_MOON, l2_x0[i], l2_vy[i], 0.004);
        if (!orb.converged || orb.max_jacobi_drift > 1e-7 || orb.closure_err > 1e-6) {
            return 0xDEAD000700000020 | (ulong)i;
        }
        checksum = mix64(checksum, quantize(orb.vy0, 1e8));
        checksum = mix64(checksum, quantize(orb.half_period, 1e8));
        checksum = mix64(checksum, quantize(orb.jacobi, 1e8));
        checksum = mix64(checksum, quantize(orb.stm_trace, 1e4));
    }

    // 3. Family of 3D Halo orbits around Earth-Moon L1 & L2 via continuation in z0
    // Seed from canonical Earth-Moon L1 & L2 Halo states and continue across amplitudes
    double x_halo_l1 = 0.82338;
    double vy_halo_l1 = 0.12680;
    double[4] z_l1 = { 0.035, 0.060, 0.085, 0.110 };
    for (int i = 0; i < 4; i++) {
        PeriodicOrbit h = shooting::solve_halo_orbit(MU_EARTH_MOON, x_halo_l1, z_l1[i], vy_halo_l1, 0.004);
        if (!h.converged || h.max_jacobi_drift > 1e-7 || h.closure_err > 1e-5) {
            return 0xDEAD000700000030 | (ulong)i;
        }
        x_halo_l1 = h.x0;
        vy_halo_l1 = h.vy0;
        checksum = mix64(checksum, quantize(h.x0, 1e8));
        checksum = mix64(checksum, quantize(h.vy0, 1e8));
        checksum = mix64(checksum, quantize(h.half_period, 1e8));
        checksum = mix64(checksum, quantize(h.jacobi, 1e8));
        checksum = mix64(checksum, quantize(h.stm_trace, 1e4));
    }

    double x_halo_l2 = 1.18046;
    double vy_halo_l2 = -0.15586;
    double[4] z_l2 = { 0.040, 0.075, 0.110, 0.145 };
    for (int i = 0; i < 4; i++) {
        PeriodicOrbit h = shooting::solve_halo_orbit(MU_EARTH_MOON, x_halo_l2, z_l2[i], vy_halo_l2, 0.004);
        if (!h.converged || h.max_jacobi_drift > 1e-7 || h.closure_err > 1e-5) {
            return 0xDEAD000700000040 | (ulong)i;
        }
        x_halo_l2 = h.x0;
        vy_halo_l2 = h.vy0;
        checksum = mix64(checksum, quantize(h.x0, 1e8));
        checksum = mix64(checksum, quantize(h.vy0, 1e8));
        checksum = mix64(checksum, quantize(h.half_period, 1e8));
        checksum = mix64(checksum, quantize(h.jacobi, 1e8));
        checksum = mix64(checksum, quantize(h.stm_trace, 1e4));
    }

    return checksum;
}
