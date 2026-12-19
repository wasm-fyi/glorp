#include "darcy.h"
#include "glorp_shim.h"
#include <math.h>

DarcyGrid *darcy_create(int nx, int nz, double dx, double dz, double h_left, double h_right) {
    size_t n = (size_t)nx * (size_t)nz;
    DarcyGrid *g = (DarcyGrid *)glorp_malloc(sizeof(DarcyGrid));
    g->nx = nx;
    g->nz = nz;
    g->dx = dx;
    g->dz = dz;
    g->h_left = h_left;
    g->h_right = h_right;
    g->perm = (double *)glorp_calloc(n, sizeof(double));
    g->head = (double *)glorp_calloc(n, sizeof(double));
    g->tx = (double *)glorp_calloc(n, sizeof(double));
    g->tz = (double *)glorp_calloc(n, sizeof(double));
    g->fixed = (uint8_t *)glorp_calloc(n, sizeof(uint8_t));
    return g;
}

void darcy_setup_scenario(DarcyGrid *g, int scenario_id) {
    int nx = g->nx;
    int nz = g->nz;

    for (int z = 0; z < nz; z++) {
        double zn = (double)z / (double)(nz - 1);
        for (int x = 0; x < nx; x++) {
            double xn = (double)x / (double)(nx - 1);
            int idx = z * nx + x;
            double k = 1e-4;

            if (scenario_id == 0) {
                /* Inclined sedimentary beds: sand, silt, fractured shale, clay lenses */
                double bed = zn + 0.14 * sin(6.283185307 * xn) + 0.18 * (xn - 0.5);
                if (bed < 0.30) {
                    k = 2.5e-3; /* coarse sand */
                } else if (bed < 0.55) {
                    k = 8.0e-5; /* silty sand */
                } else if (bed < 0.80) {
                    k = 4.0e-6; /* siltstone */
                } else {
                    k = 6.0e-4; /* basal gravel */
                }
                /* Two low-permeability clay lenses */
                double d1 = (xn - 0.38) * (xn - 0.38) / 0.018 + (zn - 0.42) * (zn - 0.42) / 0.008;
                double d2 = (xn - 0.68) * (xn - 0.68) / 0.020 + (zn - 0.62) * (zn - 0.62) / 0.010;
                if (d1 < 1.0 || d2 < 1.0) {
                    k = 1.5e-7;
                }
            } else if (scenario_id == 1) {
                /* Dam foundation with impermeable sheet-pile cutoff wall and two strata */
                k = (zn < 0.45) ? 1.8e-3 : 1.2e-4;
                if (xn > 0.46 && xn < 0.50 && zn < 0.65) {
                    k = 0.0; /* impermeable sheet-pile cutoff */
                }
                if (xn > 0.72 && xn < 0.86 && zn > 0.25 && zn < 0.40) {
                    k = 2.0e-7; /* clay pocket downstream */
                }
            } else {
                /* Meandering paleochannel sand ribbons in low-K floodplain clay */
                k = 5.0e-6;
                double ch1 = 0.32 + 0.10 * sin(9.42477796 * xn + 0.4);
                double ch2 = 0.68 + 0.09 * cos(7.85398163 * xn - 0.3);
                if (fabs(zn - ch1) < 0.085 || fabs(zn - ch2) < 0.075) {
                    k = 4.0e-3;
                }
                /* High-K vertical fracture connecting channels */
                if (fabs(xn - 0.52) < 0.025 && zn > 0.28 && zn < 0.72) {
                    k = 2.0e-3;
                }
            }

            g->perm[idx] = k;
            g->fixed[idx] = 0;

            /* Linear initial head guess */
            g->head[idx] = g->h_left + (g->h_right - g->h_left) * xn;

            if (k > 0.0) {
                if (x == 0) {
                    g->fixed[idx] = 1;
                    g->head[idx] = g->h_left;
                } else if (x == nx - 1) {
                    g->fixed[idx] = 1;
                    g->head[idx] = g->h_right;
                }
            }
        }
    }

    darcy_build_harmonic_faces(g);
}

void darcy_build_harmonic_faces(DarcyGrid *g) {
    int nx = g->nx;
    int nz = g->nz;
    double idx2 = g->dz / g->dx; /* face area (dz) / distance (dx) */
    double idz2 = g->dx / g->dz; /* face area (dx) / distance (dz) */

    for (int z = 0; z < nz; z++) {
        for (int x = 0; x < nx; x++) {
            int idx = z * nx + x;
            double k0 = g->perm[idx];
            if (x + 1 < nx && k0 > 0.0) {
                double k1 = g->perm[idx + 1];
                if (k1 > 0.0) {
                    double kh = (2.0 * k0 * k1) / (k0 + k1);
                    g->tx[idx] = kh * idx2;
                } else {
                    g->tx[idx] = 0.0;
                }
            } else {
                g->tx[idx] = 0.0;
            }

            if (z + 1 < nz && k0 > 0.0) {
                double k2 = g->perm[idx + nx];
                if (k2 > 0.0) {
                    double kh = (2.0 * k0 * k2) / (k0 + k2);
                    g->tz[idx] = kh * idz2;
                } else {
                    g->tz[idx] = 0.0;
                }
            } else {
                g->tz[idx] = 0.0;
            }
        }
    }
}
