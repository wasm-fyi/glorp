#include "swe.h"

SweGrid *swe_create(int nx, int ny, double dx, double dy, double manning_n) {
    SweGrid *g = (SweGrid *)glorp_calloc(1, sizeof(SweGrid));
    g->nx = nx;
    g->ny = ny;
    g->dx = dx;
    g->dy = dy;
    g->manning_n = manning_n;
    g->bc_mode = BC_REFLECTIVE;

    size_t n = (size_t)nx * (size_t)ny;
    g->h = (double *)glorp_calloc(n, sizeof(double));
    g->hu = (double *)glorp_calloc(n, sizeof(double));
    g->hv = (double *)glorp_calloc(n, sizeof(double));
    g->zb = (double *)glorp_calloc(n, sizeof(double));

    g->hx = (double *)glorp_calloc(n, sizeof(double));
    g->hux = (double *)glorp_calloc(n, sizeof(double));
    g->hvx = (double *)glorp_calloc(n, sizeof(double));
    g->zbx = (double *)glorp_calloc(n, sizeof(double));

    g->hy = (double *)glorp_calloc(n, sizeof(double));
    g->huy = (double *)glorp_calloc(n, sizeof(double));
    g->hvy = (double *)glorp_calloc(n, sizeof(double));
    g->zby = (double *)glorp_calloc(n, sizeof(double));

    g->h_next = (double *)glorp_calloc(n, sizeof(double));
    g->hu_next = (double *)glorp_calloc(n, sizeof(double));
    g->hv_next = (double *)glorp_calloc(n, sizeof(double));
    return g;
}

double swe_total_volume(const SweGrid *g) {
    double vol = 0.0;
    double cell_area = g->dx * g->dy;
    for (int y = 1; y < g->ny - 1; y++) {
        for (int x = 1; x < g->nx - 1; x++) {
            vol += g->h[y * g->nx + x] * cell_area;
        }
    }
    return vol;
}
