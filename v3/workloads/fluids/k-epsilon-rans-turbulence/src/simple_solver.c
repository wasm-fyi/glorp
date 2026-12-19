#include "rans_types.h"

static double* alloc_f64(int n) {
    return (double*)glorp_calloc((size_t)n, sizeof(double));
}

void rans_allocate(RansDomain* d) {
    d->u = alloc_f64(RANS_CELLS);
    d->v = alloc_f64(RANS_CELLS);
    d->p = alloc_f64(RANS_CELLS);
    d->p_corr = alloc_f64(RANS_CELLS);
    d->apu = alloc_f64(RANS_CELLS);
    d->apv = alloc_f64(RANS_CELLS);
    d->k = alloc_f64(RANS_CELLS);
    d->eps = alloc_f64(RANS_CELLS);
    d->mut = alloc_f64(RANS_CELLS);
    d->pk = alloc_f64(RANS_CELLS);
    d->yw = alloc_f64(RANS_CELLS);
    d->solid = (uint8_t*)glorp_calloc((size_t)RANS_CELLS, sizeof(uint8_t));

    d->b_rhs = alloc_f64(RANS_CELLS);
    d->a_w = alloc_f64(RANS_CELLS);
    d->a_e = alloc_f64(RANS_CELLS);
    d->a_s = alloc_f64(RANS_CELLS);
    d->a_n = alloc_f64(RANS_CELLS);
    d->a_p = alloc_f64(RANS_CELLS);
    d->phi_tmp = alloc_f64(RANS_CELLS);

    d->rho = 1.225;
    d->mu0 = 1.8e-4; // Effective Re ~ 6,800 channel/diffuser flow
    d->u_in = 1.5;
    d->dx = 0.05;
    d->dy = 0.03;
    d->c_mu = 0.09;
    d->c1_eps = 1.44;
    d->c2_eps = 1.92;
    d->sigma_k = 1.0;
    d->sigma_eps = 1.3;
    d->kappa_vk = 0.41;
    d->e_wall = 9.793;
    d->exn_clamp_events = 0;
}

void rans_init_diffuser_bend(RansDomain* d) {
    // Geometry: inlet constriction (x < 18, lower half blocked -> diffuser expansion at x = 18)
    // plus upper bend deflector baffle at x in [38..44], y in [22..35]
    for (int y = 0; y < RANS_NY; y++) {
        for (int x = 0; x < RANS_NX; x++) {
            int id = ridx(x, y);
            uint8_t is_sol = 0;
            if (y == 0 || y == RANS_NY - 1) is_sol = 1;
            if (x < 18 && y < 12) is_sol = 1;          // Step/diffuser throat
            if (x >= 18 && x < 28 && y < (12 - (x - 18))) is_sol = 1; // Sloped diffuser ramp
            if (x >= 38 && x <= 43 && y >= 22) is_sol = 1; // Turning bend guide vane
            d->solid[id] = is_sol;
        }
    }

    // Compute approximate distance to nearest solid wall
    for (int y = 0; y < RANS_NY; y++) {
        for (int x = 0; x < RANS_NX; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->yw[id] = 0.0;
                continue;
            }
            double min_d = 1e9;
            int rx0 = (x > 10) ? x - 10 : 0;
            int rx1 = (x + 10 < RANS_NX) ? x + 10 : RANS_NX - 1;
            int ry0 = (y > 10) ? y - 10 : 0;
            int ry1 = (y + 10 < RANS_NY) ? y + 10 : RANS_NY - 1;
            for (int sy = ry0; sy <= ry1; sy++) {
                for (int sx = rx0; sx <= rx1; sx++) {
                    if (d->solid[ridx(sx, sy)]) {
                        double dxw = (double)(x - sx) * d->dx;
                        double dyw = (double)(y - sy) * d->dy;
                        double dist = sqrt(dxw * dxw + dyw * dyw);
                        if (dist < min_d) min_d = dist;
                    }
                }
            }
            d->yw[id] = (min_d < 1e8) ? min_d : 0.5 * d->dy;
        }
    }

    double k_in = 1.5 * (0.05 * d->u_in) * (0.05 * d->u_in);
    double l_t = 0.07 * ((double)(RANS_NY - 12) * d->dy);
    double eps_in = pow(d->c_mu, 0.75) * pow(k_in, 1.5) / l_t;

    for (int y = 0; y < RANS_NY; y++) {
        for (int x = 0; x < RANS_NX; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->u[id] = 0.0;
                d->v[id] = 0.0;
                d->k[id] = 1e-6;
                d->eps[id] = 1e-6;
                d->mut[id] = 0.0;
            } else {
                // Inlet profile in throat
                double profile = (y >= 12) ? 1.0 : 0.65;
                d->u[id] = d->u_in * profile * 0.95;
                d->v[id] = 0.0;
                d->k[id] = k_in;
                d->eps[id] = eps_in;
                d->mut[id] = d->rho * d->c_mu * k_in * k_in / eps_in;
            }
            d->p[id] = 0.0;
            d->p_corr[id] = 0.0;
            d->apu[id] = 1.0;
            d->apv[id] = 1.0;
        }
    }
}

static inline double max_d(double a, double b) { return a > b ? a : b; }
static inline double min_d(double a, double b) { return a < b ? a : b; }

static void solve_gs(double* phi, const double* aw, const double* ae,
                     const double* as, const double* an, const double* ap,
                     const double* rhs, const uint8_t* solid, int sweeps) {
    for (int sw = 0; sw < sweeps; sw++) {
        for (int y = 1; y < RANS_NY - 1; y++) {
            for (int x = 1; x < RANS_NX - 1; x++) {
                int id = ridx(x, y);
                if (solid[id] || ap[id] <= 1e-12) continue;
                double num = rhs[id]
                    + aw[id] * phi[ridx(x - 1, y)]
                    + ae[id] * phi[ridx(x + 1, y)]
                    + as[id] * phi[ridx(x, y - 1)]
                    + an[id] * phi[ridx(x, y + 1)];
                phi[id] = num / ap[id];
            }
        }
    }
}

double rans_simple_step(RansDomain* d, int iter) {
    (void)iter;
    const double dx = d->dx;
    const double dy = d->dy;
    const double rho = d->rho;
    const double alpha_uv = 0.62;
    const double alpha_p = 0.28;

    // 1. Assemble and relax u-momentum
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->a_p[id] = 1.0;
                d->apu[id] = 1.0;
                d->b_rhs[id] = 0.0;
                d->a_w[id] = d->a_e[id] = d->a_s[id] = d->a_n[id] = 0.0;
                continue;
            }
            double mu_n = d->mu0 + 0.5 * (d->mut[id] + d->mut[ridx(x, y + 1)]);
            double mu_s = d->mu0 + 0.5 * (d->mut[id] + d->mut[ridx(x, y - 1)]);
            double mu_e = d->mu0 + 0.5 * (d->mut[id] + d->mut[ridx(x + 1, y)]);
            double mu_w = d->mu0 + 0.5 * (d->mut[id] + d->mut[ridx(x - 1, y)]);

            double fw = rho * 0.5 * (d->u[ridx(x - 1, y)] + d->u[id]) * dy;
            double fe = rho * 0.5 * (d->u[id] + d->u[ridx(x + 1, y)]) * dy;
            double fs = rho * 0.5 * (d->v[ridx(x, y - 1)] + d->v[id]) * dx;
            double fn = rho * 0.5 * (d->v[id] + d->v[ridx(x, y + 1)]) * dx;

            double dw = mu_w * dy / dx;
            double de = mu_e * dy / dx;
            double ds = mu_s * dx / dy;
            double dn = mu_n * dx / dy;

            double aw = dw + max_d(fw, 0.0);
            double ae = de + max_d(-fe, 0.0);
            double as = ds + max_d(fs, 0.0);
            double an = dn + max_d(-fn, 0.0);

            if (d->solid[ridx(x - 1, y)]) aw = 0.0;
            if (d->solid[ridx(x + 1, y)]) ae = 0.0;
            if (d->solid[ridx(x, y - 1)]) as = 0.0;
            if (d->solid[ridx(x, y + 1)]) an = 0.0;

            double ap0 = aw + ae + as + an + (fe - fw + fn - fs);
            if (ap0 < 1e-6) ap0 = 1e-6;
            // Wall drag source if adjacent to solid
            double sp = 0.0;
            if (d->solid[ridx(x, y - 1)] || d->solid[ridx(x, y + 1)]) {
                sp += (d->mu0 + d->mut[id]) * dx / (0.5 * dy);
            }
            double ap = (ap0 + sp) / alpha_uv;
            double dp_dx = (d->p[ridx(x + 1, y)] - d->p[ridx(x - 1, y)]) * 0.5 * dy;

            d->a_w[id] = aw;
            d->a_e[id] = ae;
            d->a_s[id] = as;
            d->a_n[id] = an;
            d->a_p[id] = ap;
            d->apu[id] = ap;
            d->b_rhs[id] = -dp_dx + ((1.0 - alpha_uv) * ap) * d->u[id];
        }
    }
    solve_gs(d->u, d->a_w, d->a_e, d->a_s, d->a_n, d->a_p, d->b_rhs, d->solid, 6);

    // Inlet & outlet BCs for u
    for (int y = 1; y < RANS_NY - 1; y++) {
        if (!d->solid[ridx(0, y)]) {
            double frac = (double)(y - 12) / (double)(RANS_NY - 13);
            double par = 6.0 * frac * (1.0 - frac);
            d->u[ridx(0, y)] = d->u_in * (0.55 + 0.45 * par);
        }
        if (!d->solid[ridx(RANS_NX - 1, y)]) {
            d->u[ridx(RANS_NX - 1, y)] = d->u[ridx(RANS_NX - 2, y)];
        }
    }

    // 2. Assemble and relax v-momentum
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->a_p[id] = 1.0;
                d->apv[id] = 1.0;
                d->b_rhs[id] = 0.0;
                d->a_w[id] = d->a_e[id] = d->a_s[id] = d->a_n[id] = 0.0;
                continue;
            }
            double mu_eff = d->mu0 + d->mut[id];
            double fw = rho * 0.5 * (d->u[ridx(x - 1, y)] + d->u[id]) * dy;
            double fe = rho * 0.5 * (d->u[id] + d->u[ridx(x + 1, y)]) * dy;
            double fs = rho * 0.5 * (d->v[ridx(x, y - 1)] + d->v[id]) * dx;
            double fn = rho * 0.5 * (d->v[id] + d->v[ridx(x, y + 1)]) * dx;

            double dw = mu_eff * dy / dx;
            double de = dw;
            double ds = mu_eff * dx / dy;
            double dn = ds;

            double aw = dw + max_d(fw, 0.0);
            double ae = de + max_d(-fe, 0.0);
            double as = ds + max_d(fs, 0.0);
            double an = dn + max_d(-fn, 0.0);

            if (d->solid[ridx(x - 1, y)]) aw = 0.0;
            if (d->solid[ridx(x + 1, y)]) ae = 0.0;
            if (d->solid[ridx(x, y - 1)]) as = 0.0;
            if (d->solid[ridx(x, y + 1)]) an = 0.0;

            double ap0 = aw + ae + as + an + (fe - fw + fn - fs);
            if (ap0 < 1e-6) ap0 = 1e-6;
            double sp = 0.0;
            if (d->solid[ridx(x - 1, y)] || d->solid[ridx(x + 1, y)]) {
                sp += mu_eff * dy / (0.5 * dx);
            }
            double ap = (ap0 + sp) / alpha_uv;
            double dp_dy = (d->p[ridx(x, y + 1)] - d->p[ridx(x, y - 1)]) * 0.5 * dx;

            d->a_w[id] = aw;
            d->a_e[id] = ae;
            d->a_s[id] = as;
            d->a_n[id] = an;
            d->a_p[id] = ap;
            d->apv[id] = ap;
            d->b_rhs[id] = -dp_dy + ((1.0 - alpha_uv) * ap) * d->v[id];
        }
    }
    solve_gs(d->v, d->a_w, d->a_e, d->a_s, d->a_n, d->a_p, d->b_rhs, d->solid, 6);

    for (int y = 1; y < RANS_NY - 1; y++) {
        d->v[ridx(0, y)] = 0.0;
        d->v[ridx(RANS_NX - 1, y)] = d->v[ridx(RANS_NX - 2, y)] * 0.9;
    }

    // 3. Pressure-correction equation (SIMPLE continuity)
    double mass_imb = 0.0;
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            d->p_corr[id] = 0.0;
            if (d->solid[id]) {
                d->a_p[id] = 1.0;
                d->b_rhs[id] = 0.0;
                d->a_w[id] = d->a_e[id] = d->a_s[id] = d->a_n[id] = 0.0;
                continue;
            }
            double du_w = d->solid[ridx(x - 1, y)] ? 0.0 : dy / max_d(d->apu[ridx(x - 1, y)], 1e-4);
            double du_e = d->solid[ridx(x + 1, y)] ? 0.0 : dy / max_d(d->apu[ridx(x + 1, y)], 1e-4);
            double dv_s = d->solid[ridx(x, y - 1)] ? 0.0 : dx / max_d(d->apv[ridx(x, y - 1)], 1e-4);
            double dv_n = d->solid[ridx(x, y + 1)] ? 0.0 : dx / max_d(d->apv[ridx(x, y + 1)], 1e-4);

            double aw = rho * du_w * dy;
            double ae = rho * du_e * dy;
            double as = rho * dv_s * dx;
            double an = rho * dv_n * dx;

            double u_w = d->solid[ridx(x - 1, y)] ? 0.0 : 0.5 * (d->u[ridx(x - 1, y)] + d->u[id]);
            double u_e = d->solid[ridx(x + 1, y)] ? 0.0 : 0.5 * (d->u[id] + d->u[ridx(x + 1, y)]);
            double v_s = d->solid[ridx(x, y - 1)] ? 0.0 : 0.5 * (d->v[ridx(x, y - 1)] + d->v[id]);
            double v_n = d->solid[ridx(x, y + 1)] ? 0.0 : 0.5 * (d->v[id] + d->v[ridx(x, y + 1)]);

            double b = rho * ((u_w - u_e) * dy + (v_s - v_n) * dx);
            mass_imb += fabs(b);

            d->a_w[id] = aw;
            d->a_e[id] = ae;
            d->a_s[id] = as;
            d->a_n[id] = an;
            d->a_p[id] = max_d(aw + ae + as + an, 1e-8);
            d->b_rhs[id] = b;
        }
    }
    solve_gs(d->p_corr, d->a_w, d->a_e, d->a_s, d->a_n, d->a_p, d->b_rhs, d->solid, 14);

    // Pin outlet pressure correction to 0
    for (int y = 0; y < RANS_NY; y++) {
        d->p_corr[ridx(RANS_NX - 1, y)] = 0.0;
    }

    // 4. Correct pressure and velocities
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) continue;
            d->p[id] += alpha_p * d->p_corr[id];
            double dp_dx = 0.5 * (d->p_corr[ridx(x + 1, y)] - d->p_corr[ridx(x - 1, y)]);
            double dp_dy = 0.5 * (d->p_corr[ridx(x, y + 1)] - d->p_corr[ridx(x, y - 1)]);
            d->u[id] -= (dy / max_d(d->apu[id], 1e-4)) * dp_dx;
            d->v[id] -= (dx / max_d(d->apv[id], 1e-4)) * dp_dy;
            d->u[id] = min_d(max_d(d->u[id], -6.0), 6.0);
            d->v[id] = min_d(max_d(d->v[id], -6.0), 6.0);
        }
    }
    return mass_imb;
}
