#ifndef FLUID3D_H
#define FLUID3D_H

#include <stdint.h>

#define GRID_NX 24
#define GRID_NY 32
#define GRID_NZ 24
#define GRID_CELLS (GRID_NX * GRID_NY * GRID_NZ)

typedef struct {
    float *u, *v, *w;
    float *u0, *v0, *w0;
    float *dens, *dens0;
    float *temp, *temp0;
    float *p, *div;
    float *wx, *wy, *wz, *wmag;
    int8_t *cell_kind; /* 0 = fluid, -1 = solid wall, 1 = plume emitter */
} SmokeGrid3D;

SmokeGrid3D *smoke_grid_create(void);
void smoke_step(SmokeGrid3D *g, float dt, float eps_vorticity, int step_idx,
                double *out_enstrophy, double *out_kinetic);

#endif /* FLUID3D_H */
