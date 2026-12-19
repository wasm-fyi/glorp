#ifndef MULTIPHASE_TYPES_H
#define MULTIPHASE_TYPES_H

#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

#define MP_NPHASES 3
#define MP_MAX_P   720
#define MP_HASH_N  10
#define MP_HASH_TOTAL (MP_HASH_N * MP_HASH_N * MP_HASH_N)
#define MP_H       0.125f
#define MP_H2      (MP_H * MP_H)

typedef struct {
    int32_t count;
    float *px, *py, *pz;
    float *vx, *vy, *vz;
    float *ax, *ay, *az;
    float *rho;
    float *rho_rest;
    float *press;
    float *alpha;   /* [MP_MAX_P * 3] */
    float *dalpha;  /* [MP_MAX_P * 3] */
    float *ud_x;    /* [MP_MAX_P * 3] */
    float *ud_y;    /* [MP_MAX_P * 3] */
    float *ud_z;    /* [MP_MAX_P * 3] */
    int32_t *cell_head;
    int32_t *cell_next;

    uint32_t simplex_clamps;
    uint32_t immiscible_pairs;
    float mixing_entropy;
} MultiphaseSph;

void mp_init_domain(MultiphaseSph *s);
void mp_step(MultiphaseSph *s, float dt);
float mp_compute_mixing_entropy(const MultiphaseSph *s);

/* Wasm 3.0 branch-hinting predicates from src/mix_branch.wat */
extern int32_t mp_bh_is_immiscible_pair(float a1_i, float a1_j);
extern int32_t mp_bh_needs_simplex_clamp(float a0, float a1, float a2);
extern int32_t mp_bh_in_kernel(float r2, float h2);

#endif /* MULTIPHASE_TYPES_H */
