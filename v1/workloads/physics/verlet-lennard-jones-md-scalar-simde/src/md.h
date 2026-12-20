#ifndef MD_H
#define MD_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"

#define FCC_CELLS      6
#define NUM_ATOMS      (4 * FCC_CELLS * FCC_CELLS * FCC_CELLS) /* 864 atoms */
#define MAX_NEIGHBORS  160
#define CELL_DIM       3
#define TOTAL_CELLS    (CELL_DIM * CELL_DIM * CELL_DIM)
#define RDF_BINS       32

typedef struct {
    float *x, *y, *z;
    float *vx, *vy, *vz;
    float *fx, *fy, *fz;
    float *x_ref, *y_ref, *z_ref;
    float *x0, *y0, *z0;

    /* Verlet neighbor list: padded to multiples of 4 per atom for SIMD128 */
    int32_t *nlist;
    int32_t *ncount;
    int32_t *cell_head;
    int32_t *cell_next;

    float box_len;
    float inv_box_len;
    float r_cut;
    float r_skin;
    float r_list;
    float u_shift;

    float potential_e;
    float kinetic_e;
    float virial;
    uint32_t nlist_rebuilds;
} MDSystem;

static inline float mic_delta(float d, float L, float invL) {
    return d - L * __builtin_nearbyintf(d * invL);
}

void md_init_fcc(MDSystem *sys, float density, float init_temp);
void md_wrap_positions(MDSystem *sys);
bool md_needs_nlist_rebuild(const MDSystem *sys);
void md_build_neighbor_list(MDSystem *sys);

void md_compute_forces_simd(MDSystem *sys);
void md_compute_forces_scalar(const MDSystem *sys, float *out_fx, float *out_fy, float *out_fz, float *out_pot, float *out_vir);

void md_step_verlet(MDSystem *sys, float dt);
void md_apply_berendsen(MDSystem *sys, float target_temp, float tau_ratio);
void md_compute_observables(const MDSystem *sys, float *out_temp, float *out_press, float *out_msd, uint32_t *rdf_hist);

#endif /* MD_H */
