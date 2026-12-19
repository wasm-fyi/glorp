module bgk_solver;

import core.simd;
import math_simd;
import quadrature;
import weno;

@nogc nothrow:

enum int NX = 140;
enum int NGHOST = 3;
enum int NTOT = NX + 2 * NGHOST;

struct BgkState {
    VelocityGrid vg;

    // Velocity-major layout [NV][NTOT] so WENO5 spatial stencils are contiguous!
    double[NV * NTOT] g;
    double[NV * NTOT] h;
    double[NV * NTOT] g1;
    double[NV * NTOT] h1;

    // Scratch spatial buffers for WENO5 advection
    double[NTOT] rhs_g;
    double[NTOT] rhs_h;
    double[NTOT] flux_g;
    double[NTOT] flux_h;

    // Macroscopic fields [NTOT]
    double[NTOT] rho;
    double[NTOT] u;
    double[NTOT] temp;
    double[NTOT] q_flux;
}

void applyNeumannGhost(double* arr) {
    for (int p = 0; p < NGHOST; p++) {
        arr[p] = arr[NGHOST];
        arr[NGHOST + NX + p] = arr[NGHOST + NX - 1];
    }
}

void initSodShockTube(BgkState* st) {
    double[NV] g_eq, h_eq;

    for (int i = 0; i < NTOT; i++) {
        double x = (cast(double)(i - NGHOST) + 0.5) / cast(double)NX;
        double rho0 = (x < 0.5) ? 1.0 : 0.125;
        double u0 = 0.0;
        double t0 = (x < 0.5) ? 1.0 : 0.8;

        maxwellianChu(&st.vg, rho0, u0, t0, &g_eq[0], &h_eq[0]);
        for (int k = 0; k < NV; k++) {
            st.g[k * NTOT + i] = g_eq[k];
            st.h[k * NTOT + i] = h_eq[k];
        }
    }
}

bool computeMoments(BgkState* st) {
    for (int i = NGHOST; i < NGHOST + NX; i++) {
        double m0 = 0.0;
        double m1 = 0.0;
        double m2 = 0.0;
        for (int k = 0; k < NV; k++) {
            double wk = st.vg.w[k];
            double vk = st.vg.v[k];
            double v2k = st.vg.v2[k];
            double gk = st.g[k * NTOT + i];
            double hk = st.h[k * NTOT + i];
            m0 += wk * gk;
            m1 += wk * vk * gk;
            m2 += wk * (v2k * gk + hk);
        }
        if (m0 <= 1e-10) return false;
        double u_val = m1 / m0;
        double e_int = 0.5 * m2 / m0 - 0.5 * u_val * u_val;
        double t_val = (2.0 / 3.0) * e_int;
        if (t_val <= 1e-6) t_val = 1e-6;

        double q = 0.0;
        for (int k = 0; k < NV; k++) {
            double wk = st.vg.w[k];
            double c = st.vg.v[k] - u_val;
            double gk = st.g[k * NTOT + i];
            double hk = st.h[k * NTOT + i];
            q += 0.5 * wk * c * (c * c * gk + hk);
        }

        st.rho[i] = m0;
        st.u[i] = u_val;
        st.temp[i] = t_val;
        st.q_flux[i] = q;
    }
    return true;
}

// Exact exponential BGK relaxation over half/full step dt_relax (unconditionally stable for all Kn!)
bool relaxStep(BgkState* st, double kn, double dt_relax) {
    double[NV] g_eq, h_eq;

    for (int i = NGHOST; i < NGHOST + NX; i++) {
        double m0 = 0.0, m1 = 0.0, m2 = 0.0;
        for (int k = 0; k < NV; k++) {
            double wk = st.vg.w[k];
            double gk = st.g[k * NTOT + i];
            double hk = st.h[k * NTOT + i];
            m0 += wk * gk;
            m1 += wk * st.vg.v[k] * gk;
            m2 += wk * (st.vg.v2[k] * gk + hk);
        }
        if (m0 <= 1e-10) return false;
        double u_val = m1 / m0;
        double t_val = (2.0 / 3.0) * (0.5 * m2 / m0 - 0.5 * u_val * u_val);
        if (t_val <= 1e-6) t_val = 1e-6;

        // VHS collision frequency nu = p / mu(T) = (rho * T) / (Kn * T^0.75)
        double tau = kn * pow075(t_val) / (m0 * t_val);
        double decay = exp_f64(-dt_relax / tau);
        double one_m = 1.0 - decay;

        maxwellianChu(&st.vg, m0, u_val, t_val, &g_eq[0], &h_eq[0]);
        for (int k = 0; k < NV; k++) {
            int idx = k * NTOT + i;
            st.g[idx] = decay * st.g[idx] + one_m * g_eq[k];
            st.h[idx] = decay * st.h[idx] + one_m * h_eq[k];
        }
    }
    return true;
}

// 2nd-order SSP-RK2 WENO5 spatial transport step
void advectSspRk2(BgkState* st, double dt, double dx) {
    double inv_dx = 1.0 / dx;

    for (int k = 0; k < NV; k++) {
        double* gk = &st.g[k * NTOT];
        double* hk = &st.h[k * NTOT];
        double* g1k = &st.g1[k * NTOT];
        double* h1k = &st.h1[k * NTOT];

        applyNeumannGhost(gk);
        applyNeumannGhost(hk);

        // Stage 1: f1 = f + dt * L(f)
        computeWeno5RhsPair(gk, hk, &st.rhs_g[0], &st.rhs_h[0], &st.flux_g[0], &st.flux_h[0], NX, NGHOST, st.vg.v[k], inv_dx);
        double2 vdt = splat2(dt);
        int i = NGHOST;
        for (; i + 1 < NGHOST + NX; i += 2) {
            double2 vg0 = load2(&gk[i]);
            double2 vrg = load2(&st.rhs_g[i]);
            double2 resg = vg0 + vdt * vrg;
            g1k[i] = resg[0];
            g1k[i + 1] = resg[1];

            double2 vh0 = load2(&hk[i]);
            double2 vrh = load2(&st.rhs_h[i]);
            double2 resh = vh0 + vdt * vrh;
            h1k[i] = resh[0];
            h1k[i + 1] = resh[1];
        }
        for (; i < NGHOST + NX; i++) {
            g1k[i] = gk[i] + dt * st.rhs_g[i];
            h1k[i] = hk[i] + dt * st.rhs_h[i];
        }

        applyNeumannGhost(g1k);
        applyNeumannGhost(h1k);

        // Stage 2: f = 0.5 * f + 0.5 * (f1 + dt * L(f1))
        computeWeno5RhsPair(g1k, h1k, &st.rhs_g[0], &st.rhs_h[0], &st.flux_g[0], &st.flux_h[0], NX, NGHOST, st.vg.v[k], inv_dx);
        double2 vhalf = splat2(0.5);
        i = NGHOST;
        for (; i + 1 < NGHOST + NX; i += 2) {
            double2 vg0 = load2(&gk[i]);
            double2 vg1 = load2(&g1k[i]);
            double2 vrg = load2(&st.rhs_g[i]);
            double2 resg = vhalf * (vg0 + vg1 + vdt * vrg);
            gk[i] = resg[0];
            gk[i + 1] = resg[1];

            double2 vh0 = load2(&hk[i]);
            double2 vh1 = load2(&h1k[i]);
            double2 vrh = load2(&st.rhs_h[i]);
            double2 resh = vhalf * (vh0 + vh1 + vdt * vrh);
            hk[i] = resh[0];
            hk[i + 1] = resh[1];
        }
        for (; i < NGHOST + NX; i++) {
            gk[i] = 0.5 * (gk[i] + g1k[i] + dt * st.rhs_g[i]);
            hk[i] = 0.5 * (hk[i] + h1k[i] + dt * st.rhs_h[i]);
        }
    }
}

bool stepStrangBgk(BgkState* st, double kn, double dt, double dx) {
    if (!relaxStep(st, kn, 0.5 * dt)) return false;
    advectSspRk2(st, dt, dx);
    if (!relaxStep(st, kn, 0.5 * dt)) return false;
    return true;
}
