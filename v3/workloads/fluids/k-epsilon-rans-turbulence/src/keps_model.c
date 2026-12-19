#include "rans_types.h"

static inline double max_d(double a, double b) { return a > b ? a : b; }

void rans_keps_step(RansDomain* d) {
    const double dx = d->dx;
    const double dy = d->dy;
    const double rho = d->rho;
    const double alpha_k = 0.70;
    const double alpha_e = 0.70;

    // 1. Compute strain rate invariant & turbulent production P_k
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->pk[id] = 0.0;
                continue;
            }
            double dudx = (d->u[ridx(x + 1, y)] - d->u[ridx(x - 1, y)]) / (2.0 * dx);
            double dvdy = (d->v[ridx(x, y + 1)] - d->v[ridx(x, y - 1)]) / (2.0 * dy);
            double dudy = (d->u[ridx(x, y + 1)] - d->u[ridx(x, y - 1)]) / (2.0 * dy);
            double dvdx = (d->v[ridx(x + 1, y)] - d->v[ridx(x - 1, y)]) / (2.0 * dx);
            double s_sq = 2.0 * (dudx * dudx + dvdy * dvdy) + (dudy + dvdx) * (dudy + dvdx);
            double pk = d->mut[id] * s_sq;

            // Near-wall cells use Wasm 3.0 call_ref + multivalue wall law
            if (d->solid[ridx(x, y - 1)] || d->solid[ridx(x, y + 1)] ||
                d->solid[ridx(x - 1, y)] || d->solid[ridx(x + 1, y)]) {
                double u_mag = sqrt(d->u[id] * d->u[id] + d->v[id] * d->v[id]);
                double eps_w = d->eps[id];
                int mode = (u_mag > 0.15) ? 1 : 0; // log-law vs viscous sublayer
                double pk_w = rans_wall_law_step(mode, u_mag, d->k[id], d->yw[id],
                                                 rho, d->mu0, &eps_w);
                pk = 0.5 * (pk + pk_w);
                d->eps[id] = 0.5 * d->eps[id] + 0.5 * eps_w;
            }
            d->pk[id] = pk;
        }
    }

    // 2. Transport equation for turbulent kinetic energy k
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->a_p[id] = 1.0;
                d->b_rhs[id] = 0.0;
                d->a_w[id] = d->a_e[id] = d->a_s[id] = d->a_n[id] = 0.0;
                continue;
            }
            double gamma = d->mu0 + d->mut[id] / d->sigma_k;
            double fw = rho * 0.5 * (d->u[ridx(x - 1, y)] + d->u[id]) * dy;
            double fe = rho * 0.5 * (d->u[id] + d->u[ridx(x + 1, y)]) * dy;
            double fs = rho * 0.5 * (d->v[ridx(x, y - 1)] + d->v[id]) * dx;
            double fn = rho * 0.5 * (d->v[id] + d->v[ridx(x, y + 1)]) * dx;

            double aw = gamma * dy / dx + max_d(fw, 0.0);
            double ae = gamma * dy / dx + max_d(-fe, 0.0);
            double as = gamma * dx / dy + max_d(fs, 0.0);
            double an = gamma * dx / dy + max_d(-fn, 0.0);

            if (d->solid[ridx(x - 1, y)]) aw = 0.0;
            if (d->solid[ridx(x + 1, y)]) ae = 0.0;
            if (d->solid[ridx(x, y - 1)]) as = 0.0;
            if (d->solid[ridx(x, y + 1)]) an = 0.0;

            double vol = dx * dy;
            double sp = rho * d->eps[id] / max_d(d->k[id], 1e-6) * vol;
            double ap = (aw + ae + as + an + sp) / alpha_k;
            double rhs = d->pk[id] * vol + ((1.0 - alpha_k) * ap) * d->k[id];

            d->a_w[id] = aw;
            d->a_e[id] = ae;
            d->a_s[id] = as;
            d->a_n[id] = an;
            d->a_p[id] = ap;
            d->b_rhs[id] = rhs;
        }
    }

    for (int sw = 0; sw < 5; sw++) {
        for (int y = 1; y < RANS_NY - 1; y++) {
            for (int x = 1; x < RANS_NX - 1; x++) {
                int id = ridx(x, y);
                if (d->solid[id]) continue;
                double nbr = d->b_rhs[id]
                    + d->a_w[id] * d->k[ridx(x - 1, y)]
                    + d->a_e[id] * d->k[ridx(x + 1, y)]
                    + d->a_s[id] * d->k[ridx(x, y - 1)]
                    + d->a_n[id] * d->k[ridx(x, y + 1)];
                d->k[id] = rans_guarded_keps_update(
                    d->k[id], nbr, d->a_p[id], 1e-5, 2.5, &d->exn_clamp_events
                );
            }
        }
    }

    // 3. Transport equation for dissipation rate epsilon
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) continue;
            double gamma = d->mu0 + d->mut[id] / d->sigma_eps;
            double fw = rho * 0.5 * (d->u[ridx(x - 1, y)] + d->u[id]) * dy;
            double fe = rho * 0.5 * (d->u[id] + d->u[ridx(x + 1, y)]) * dy;
            double fs = rho * 0.5 * (d->v[ridx(x, y - 1)] + d->v[id]) * dx;
            double fn = rho * 0.5 * (d->v[id] + d->v[ridx(x, y + 1)]) * dx;

            double aw = gamma * dy / dx + max_d(fw, 0.0);
            double ae = gamma * dy / dx + max_d(-fe, 0.0);
            double as = gamma * dx / dy + max_d(fs, 0.0);
            double an = gamma * dx / dy + max_d(-fn, 0.0);

            if (d->solid[ridx(x - 1, y)]) aw = 0.0;
            if (d->solid[ridx(x + 1, y)]) ae = 0.0;
            if (d->solid[ridx(x, y - 1)]) as = 0.0;
            if (d->solid[ridx(x, y + 1)]) an = 0.0;

            double vol = dx * dy;
            double ratio = d->eps[id] / max_d(d->k[id], 1e-5);
            double sp = rho * d->c2_eps * ratio * vol;
            double ap = (aw + ae + as + an + sp) / alpha_e;
            double rhs = d->c1_eps * ratio * d->pk[id] * vol + ((1.0 - alpha_e) * ap) * d->eps[id];

            d->a_w[id] = aw;
            d->a_e[id] = ae;
            d->a_s[id] = as;
            d->a_n[id] = an;
            d->a_p[id] = ap;
            d->b_rhs[id] = rhs;
        }
    }

    for (int sw = 0; sw < 5; sw++) {
        for (int y = 1; y < RANS_NY - 1; y++) {
            for (int x = 1; x < RANS_NX - 1; x++) {
                int id = ridx(x, y);
                if (d->solid[id]) continue;
                double nbr = d->b_rhs[id]
                    + d->a_w[id] * d->eps[ridx(x - 1, y)]
                    + d->a_e[id] * d->eps[ridx(x + 1, y)]
                    + d->a_s[id] * d->eps[ridx(x, y - 1)]
                    + d->a_n[id] * d->eps[ridx(x, y + 1)];
                d->eps[id] = rans_guarded_keps_update(
                    d->eps[id], nbr, d->a_p[id], 1e-5, 40.0, &d->exn_clamp_events
                );
            }
        }
    }

    // 4. Update eddy viscosity mu_t = rho * C_mu * k^2 / eps
    for (int y = 1; y < RANS_NY - 1; y++) {
        for (int x = 1; x < RANS_NX - 1; x++) {
            int id = ridx(x, y);
            if (d->solid[id]) {
                d->mut[id] = 0.0;
                continue;
            }
            double mu_new = rho * d->c_mu * d->k[id] * d->k[id] / max_d(d->eps[id], 1e-5);
            if (mu_new > 200.0 * d->mu0) mu_new = 200.0 * d->mu0;
            d->mut[id] = 0.6 * d->mut[id] + 0.4 * mu_new;
        }
    }
}
