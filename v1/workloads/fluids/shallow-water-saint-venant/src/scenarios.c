#include "swe.h"

static inline int idx(const SweGrid *g, int x, int y) {
    return y * g->nx + x;
}

void scenario_radial_ripple(SweGrid *g) {
    g->bc_mode = BC_REFLECTIVE;
    g->manning_n = 0.005;
    double cx = 0.5 * (double)g->nx * g->dx;
    double cy = 0.5 * (double)g->ny * g->dy;
    for (int y = 0; y < g->ny; y++) {
        for (int x = 0; x < g->nx; x++) {
            int i = idx(g, x, y);
            double px = ((double)x + 0.5) * g->dx - cx;
            double py = ((double)y + 0.5) * g->dy - cy;
            double r2 = px * px + py * py;
            g->zb[i] = 0.0;
            g->h[i] = 1.2 + 0.45 * exp(-r2 / 18.0);
            g->hu[i] = 0.0;
            g->hv[i] = 0.0;
        }
    }
}

void scenario_partial_dam_break(SweGrid *g) {
    g->bc_mode = BC_REFLECTIVE;
    g->manning_n = 0.022;
    int dam_x = g->nx / 3;
    int breach_lo = g->ny / 3;
    int breach_hi = (2 * g->ny) / 3;

    for (int y = 0; y < g->ny; y++) {
        for (int x = 0; x < g->nx; x++) {
            int i = idx(g, x, y);
            double px = ((double)x + 0.5) * g->dx;
            double py = ((double)y + 0.5) * g->dy;

            /* Sloped downstream floodplain + submerged elliptical shoal */
            double sx = px - 28.0;
            double sy = py - 24.0;
            double shoal = 0.42 * exp(-(sx * sx / 24.0 + sy * sy / 36.0));
            double bed = (x > dam_x) ? (0.012 * (double)(x - dam_x) + shoal) : 0.0;

            /* Dam wall outside the breach represented as elevated barrier */
            if (x == dam_x && (y < breach_lo || y > breach_hi)) {
                bed = 3.5;
                g->h[i] = 0.0;
            } else if (x < dam_x) {
                g->h[i] = 2.4;
            } else {
                g->h[i] = (bed < 0.35) ? (0.35 - bed) : 0.0;
            }
            g->zb[i] = bed;
            g->hu[i] = 0.0;
            g->hv[i] = 0.0;
        }
    }
}

void scenario_river_over_bump(SweGrid *g) {
    g->bc_mode = BC_CHANNEL_FLOW;
    g->manning_n = 0.018;
    g->inlet_h = 1.6;
    g->inlet_hu = 1.92; /* subcritical inlet Fr < 1 */

    double bx = 0.5 * (double)g->nx * g->dx;
    for (int y = 0; y < g->ny; y++) {
        for (int x = 0; x < g->nx; x++) {
            int i = idx(g, x, y);
            double px = ((double)x + 0.5) * g->dx;
            double dx_b = px - bx;
            double bump = (fabs(dx_b) < 7.5) ? (0.32 * (1.0 - (dx_b * dx_b) / (7.5 * 7.5))) : 0.0;
            g->zb[i] = bump;
            g->h[i] = 1.6 - bump;
            g->hu[i] = 1.92;
            g->hv[i] = 0.0;
        }
    }
}
