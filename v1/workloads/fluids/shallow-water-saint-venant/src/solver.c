#include "swe.h"

static inline int idx(const SweGrid *g, int x, int y) {
    return y * g->nx + x;
}

static inline double clamp_d(double v, double lo, double hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline double max_d(double a, double b) {
    return a > b ? a : b;
}

static void safe_vel(double h, double hu, double hv, double *u, double *v) {
    if (h <= SWE_DRY_EPS) {
        *u = 0.0;
        *v = 0.0;
        return;
    }
    /* Desingularization near dry fronts prevents velocity blowup */
    double h2 = h * h;
    double eps2 = 1e-6;
    double inv_h = h / (h2 + eps2);
    *u = clamp_d(hu * inv_h, -15.0, 15.0);
    *v = clamp_d(hv * inv_h, -15.0, 15.0);
}

static double compute_dt(const SweGrid *g, double cfl) {
    double max_speed = 0.5;
    int n = g->nx * g->ny;
    for (int i = 0; i < n; i++) {
        double h = g->h[i];
        if (h <= SWE_DRY_EPS) continue;
        double u, v;
        safe_vel(h, g->hu[i], g->hv[i], &u, &v);
        double c = sqrt(SWE_GRAVITY * h);
        double sx = fabs(u) + c;
        double sy = fabs(v) + c;
        if (sx > max_speed) max_speed = sx;
        if (sy > max_speed) max_speed = sy;
    }
    double hmin = g->dx < g->dy ? g->dx : g->dy;
    return cfl * hmin / max_speed;
}

/* Well-balanced Lax-Wendroff / Richtmyer two-step predictor-corrector with hydrostatic wet/dry clamping */
double swe_step_lax_wendroff(SweGrid *g, double cfl) {
    int nx = g->nx;
    int ny = g->ny;
    double dt = compute_dt(g, cfl);
    double half_dt_dx = 0.5 * dt / g->dx;
    double half_dt_dy = 0.5 * dt / g->dy;

    /* 1. Predictor on x-staggered interfaces (between x and x+1) */
    for (int y = 0; y < ny; y++) {
        for (int x = 0; x < nx - 1; x++) {
            int l = idx(g, x, y);
            int r = idx(g, x + 1, y);

            double zb_face = max_d(g->zb[l], g->zb[r]);
            double hl = max_d(0.0, (g->h[l] + g->zb[l]) - zb_face);
            double hr = max_d(0.0, (g->h[r] + g->zb[r]) - zb_face);

            double ul, vl, ur, vr;
            safe_vel(g->h[l], g->hu[l], g->hv[l], &ul, &vl);
            safe_vel(g->h[r], g->hu[r], g->hv[r], &ur, &vr);

            double hul = hl * ul;
            double hvl = hl * vl;
            double hur = hr * ur;
            double hvr = hr * vr;

            double f_hl = hul;
            double f_hr = hur;
            double f_hul = hul * ul + 0.5 * SWE_GRAVITY * hl * hl;
            double f_hur = hur * ur + 0.5 * SWE_GRAVITY * hr * hr;
            double f_hvl = hul * vl;
            double f_hvr = hur * vr;

            double h_mid = 0.5 * (hl + hr) - half_dt_dx * (f_hr - f_hl);
            double hu_mid = 0.5 * (hul + hur) - half_dt_dx * (f_hur - f_hul);
            double hv_mid = 0.5 * (hvl + hvr) - half_dt_dx * (f_hvr - f_hvl);

            if (h_mid <= SWE_DRY_EPS) {
                h_mid = 0.0;
                hu_mid = 0.0;
                hv_mid = 0.0;
            }
            g->hx[l] = h_mid;
            g->hux[l] = hu_mid;
            g->hvx[l] = hv_mid;
            g->zbx[l] = zb_face;
        }
    }

    /* 2. Predictor on y-staggered interfaces (between y and y+1) */
    for (int y = 0; y < ny - 1; y++) {
        for (int x = 0; x < nx; x++) {
            int b = idx(g, x, y);
            int t = idx(g, x, y + 1);

            double zb_face = max_d(g->zb[b], g->zb[t]);
            double hb = max_d(0.0, (g->h[b] + g->zb[b]) - zb_face);
            double ht = max_d(0.0, (g->h[t] + g->zb[t]) - zb_face);

            double ub, vb, ut, vt;
            safe_vel(g->h[b], g->hu[b], g->hv[b], &ub, &vb);
            safe_vel(g->h[t], g->hu[t], g->hv[t], &ut, &vt);

            double hub = hb * ub;
            double hvb = hb * vb;
            double hut = ht * ut;
            double hvt = ht * vt;

            double g_hb = hvb;
            double g_ht = hvt;
            double g_hub = hub * vb;
            double g_hut = hut * vt;
            double g_hvb = hvb * vb + 0.5 * SWE_GRAVITY * hb * hb;
            double g_hvt = hvt * vt + 0.5 * SWE_GRAVITY * ht * ht;

            double h_mid = 0.5 * (hb + ht) - half_dt_dy * (g_ht - g_hb);
            double hu_mid = 0.5 * (hub + hut) - half_dt_dy * (g_hut - g_hub);
            double hv_mid = 0.5 * (hvb + hvt) - half_dt_dy * (g_hvt - g_hvb);

            if (h_mid <= SWE_DRY_EPS) {
                h_mid = 0.0;
                hu_mid = 0.0;
                hv_mid = 0.0;
            }
            g->hy[b] = h_mid;
            g->huy[b] = hu_mid;
            g->hvy[b] = hv_mid;
            g->zby[b] = zb_face;
        }
    }

    /* Enforce exact zero normal mass flux on reflective wall faces */
    for (int x = 0; x < nx; x++) {
        g->hvy[idx(g, x, 0)] = 0.0;
        g->hvy[idx(g, x, ny - 2)] = 0.0;
    }
    if (g->bc_mode == BC_REFLECTIVE) {
        for (int y = 0; y < ny; y++) {
            g->hux[idx(g, 0, y)] = 0.0;
            g->hux[idx(g, nx - 2, y)] = 0.0;
        }
    }

    /* 3. Corrector on cell centers using staggered fluxes + bathymetry slope + Manning friction */
    double dt_dx = dt / g->dx;
    double dt_dy = dt / g->dy;
    double visc_art = 0.035; /* light Lax-Friedrichs dissipation for shock-capturing stability */

    for (int y = 1; y < ny - 1; y++) {
        for (int x = 1; x < nx - 1; x++) {
            int c = idx(g, x, y);
            int l = idx(g, x - 1, y);
            int r = idx(g, x + 1, y);
            int b = idx(g, x, y - 1);
            int t = idx(g, x, y + 1);

            /* Fluxes at x+1/2 (stored in x) and x-1/2 (stored in l) */
            double u_xp, v_xp, u_xm, v_xm;
            safe_vel(g->hx[c], g->hux[c], g->hvx[c], &u_xp, &v_xp);
            safe_vel(g->hx[l], g->hux[l], g->hvx[l], &u_xm, &v_xm);

            double fx_h_r = g->hux[c];
            double fx_h_l = g->hux[l];
            double fx_hu_r = g->hux[c] * u_xp + 0.5 * SWE_GRAVITY * g->hx[c] * g->hx[c];
            double fx_hu_l = g->hux[l] * u_xm + 0.5 * SWE_GRAVITY * g->hx[l] * g->hx[l];
            double fx_hv_r = g->hux[c] * v_xp;
            double fx_hv_l = g->hux[l] * v_xm;

            /* Fluxes at y+1/2 (stored in y) and y-1/2 (stored in b) */
            double u_yp, v_yp, u_ym, v_ym;
            safe_vel(g->hy[c], g->huy[c], g->hvy[c], &u_yp, &v_yp);
            safe_vel(g->hy[b], g->huy[b], g->hvy[b], &u_ym, &v_ym);

            double fy_h_t = g->hvy[c];
            double fy_h_b = g->hvy[b];
            double fy_hu_t = g->hvy[c] * u_yp;
            double fy_hu_b = g->hvy[b] * u_ym;
            double fy_hv_t = g->hvy[c] * v_yp + 0.5 * SWE_GRAVITY * g->hy[c] * g->hy[c];
            double fy_hv_b = g->hvy[b] * v_ym + 0.5 * SWE_GRAVITY * g->hy[b] * g->hy[b];

            /* Well-balanced bed slope source using reconstructed interface heights */
            double src_x = -0.5 * SWE_GRAVITY * (g->hx[c] + g->hx[l]) * (g->zbx[c] - g->zbx[l]) / g->dx;
            double src_y = -0.5 * SWE_GRAVITY * (g->hy[c] + g->hy[b]) * (g->zby[c] - g->zby[b]) / g->dy;

            double h_new = g->h[c] - dt_dx * (fx_h_r - fx_h_l) - dt_dy * (fy_h_t - fy_h_b);
            double hu_avg = 0.25 * (g->hu[l] + g->hu[r] + g->hu[b] + g->hu[t]);
            double hv_avg = 0.25 * (g->hv[l] + g->hv[r] + g->hv[b] + g->hv[t]);

            double hu_new = (1.0 - visc_art) * g->hu[c] + visc_art * hu_avg
                          - dt_dx * (fx_hu_r - fx_hu_l) - dt_dy * (fy_hu_t - fy_hu_b) + dt * src_x;
            double hv_new = (1.0 - visc_art) * g->hv[c] + visc_art * hv_avg
                          - dt_dx * (fx_hv_r - fx_hv_l) - dt_dy * (fy_hv_t - fy_hv_b) + dt * src_y;

            if (h_new <= SWE_DRY_EPS) {
                h_new = 0.0;
                hu_new = 0.0;
                hv_new = 0.0;
            } else if (g->manning_n > 0.0) {
                double u, v;
                safe_vel(h_new, hu_new, hv_new, &u, &v);
                double spd = sqrt(u * u + v * v);
                double h43 = pow(max_d(h_new, 0.01), 4.0 / 3.0);
                double fric = dt * SWE_GRAVITY * g->manning_n * g->manning_n * spd / h43;
                double damp = 1.0 / (1.0 + fric);
                hu_new *= damp;
                hv_new *= damp;
            }

            g->h_next[c] = h_new;
            g->hu_next[c] = hu_new;
            g->hv_next[c] = hv_new;
        }
    }

    /* 4. Boundary conditions */
    for (int x = 0; x < nx; x++) {
        int b0 = idx(g, x, 0), b1 = idx(g, x, 1);
        int t0 = idx(g, x, ny - 1), t1 = idx(g, x, ny - 2);
        g->h_next[b0] = g->h_next[b1];
        g->hu_next[b0] = g->hu_next[b1];
        g->hv_next[b0] = -g->hv_next[b1];
        g->h_next[t0] = g->h_next[t1];
        g->hu_next[t0] = g->hu_next[t1];
        g->hv_next[t0] = -g->hv_next[t1];
    }
    for (int y = 0; y < ny; y++) {
        int l0 = idx(g, 0, y), l1 = idx(g, 1, y);
        int r0 = idx(g, nx - 1, y), r1 = idx(g, nx - 2, y);
        if (g->bc_mode == BC_CHANNEL_FLOW) {
            g->h_next[l0] = g->inlet_h;
            g->hu_next[l0] = g->inlet_hu;
            g->hv_next[l0] = 0.0;
            g->h_next[r0] = g->h_next[r1];
            g->hu_next[r0] = g->hu_next[r1];
            g->hv_next[r0] = g->hv_next[r1];
        } else {
            g->h_next[l0] = g->h_next[l1];
            g->hu_next[l0] = -g->hu_next[l1];
            g->hv_next[l0] = g->hv_next[l1];
            g->h_next[r0] = g->h_next[r1];
            g->hu_next[r0] = -g->hu_next[r1];
            g->hv_next[r0] = g->hv_next[r1];
        }
    }

    int n = nx * ny;
    for (int i = 0; i < n; i++) {
        g->h[i] = g->h_next[i];
        g->hu[i] = g->hu_next[i];
        g->hv[i] = g->hv_next[i];
    }
    return dt;
}
