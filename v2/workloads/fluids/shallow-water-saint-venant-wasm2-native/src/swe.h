#ifndef SWE_H
#define SWE_H

#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#include "glorp_shim.h"

#define SWE_GRAVITY 9.80665
#define SWE_DRY_EPS 1e-5

typedef enum {
    BC_REFLECTIVE = 0,
    BC_CHANNEL_FLOW = 1
} SweBoundaryMode;

typedef struct {
    int nx;
    int ny;
    double dx;
    double dy;
    double manning_n;
    double inlet_h;
    double inlet_hu;
    SweBoundaryMode bc_mode;

    /* Conservative state: water depth h, discharge hu, hv, bathymetry zb */
    double *h;
    double *hu;
    double *hv;
    double *zb;

    /* Staggered half-step predictor arrays (x-interfaces and y-interfaces) */
    double *hx;
    double *hux;
    double *hvx;
    double *zbx;

    double *hy;
    double *huy;
    double *hvy;
    double *zby;

    /* Scratch buffers for conservative update */
    double *h_next;
    double *hu_next;
    double *hv_next;
} SweGrid;

SweGrid *swe_create(int nx, int ny, double dx, double dy, double manning_n);
double swe_total_volume(const SweGrid *g);
double swe_step_lax_wendroff(SweGrid *g, double cfl);

void scenario_radial_ripple(SweGrid *g);
void scenario_partial_dam_break(SweGrid *g);
void scenario_river_over_bump(SweGrid *g);

#endif
