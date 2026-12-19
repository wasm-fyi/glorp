#ifndef MIC0_GRID_H
#define MIC0_GRID_H

#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

#define MIC_NX 24
#define MIC_NY 24
#define MIC_NZ 24
#define MIC_TOTAL (MIC_NX * MIC_NY * MIC_NZ)
#define MIC_DX (1.0f / 24.0f)

#define CELL_AIR   0
#define CELL_FLUID 1
#define CELL_SOLID 2

typedef struct {
    uint8_t *cell_type;
    float *Adiag;
    float *Ax;
    float *Ay;
    float *Az;
    float *precon;

    float *u;
    float *v;
    float *w;
    float *rhs;
    float *press;

    float *cg_r;
    float *cg_z;
    float *cg_p;
    float *cg_s;
    float *cg_q;

    uint32_t total_pcg_iters;
    float initial_div_l2;
    float final_div_l2;
} Mic0Domain;

static inline int32_t m_idx(int32_t x, int32_t y, int32_t z) {
    return (z * MIC_NY + y) * MIC_NX + x;
}

void mic0_build_domain(Mic0Domain *d);
void mic0_assemble_matrix(Mic0Domain *d, float dt_over_rho);
void mic0_factorize(Mic0Domain *d, float tau);
void mic0_apply(const Mic0Domain *d, const float *r, float *z);

void mic0_compute_divergence(Mic0Domain *d, float *div_l2_out);
uint32_t mic0_pcg_solve(Mic0Domain *d, int32_t max_iters, float tol);
void mic0_project_velocities(Mic0Domain *d, float dt_over_rho);

#endif /* MIC0_GRID_H */
