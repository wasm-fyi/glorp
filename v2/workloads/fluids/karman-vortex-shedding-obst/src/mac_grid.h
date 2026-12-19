#ifndef MAC_GRID_H
#define MAC_GRID_H

#include <stdint.h>
#include <stddef.h>

#define NX 96
#define NY 48
#define CELL_COUNT (NX * NY)
#define U_STRIDE 100 /* >= NX + 1, padded to multiple of 4 for SIMD128 */
#define U_COUNT (U_STRIDE * NY)
#define V_COUNT (NX * (NY + 1))

typedef enum {
    OBST_CYLINDER = 0,
    OBST_BRIDGE_DECK = 1
} ObstacleKind;

typedef struct {
    float *u;
    float *v;
    float *u_star;
    float *v_star;
    float *p;
    float *rhs;
    float *vort;
    float *mask_u;
    float *mask_v;
    float dx;
    float inv_dx;
    float nu;
    float u_in;
    float dt;
} MacGrid;

typedef struct {
    float drag_force;
    float lift_force;
    float max_div;
    float wake_enstrophy;
} StepMetrics;

MacGrid *mac_grid_create(ObstacleKind obst, float reynolds);
void mac_grid_build_obstacle(MacGrid *g, ObstacleKind obst);
StepMetrics mac_step_ibm(MacGrid *g, uint32_t step_idx);
void mac_compute_vorticity(MacGrid *g);
uint64_t mac_quantize_simd_digest(const MacGrid *g, int32_t *scratch, uint64_t seed);

#endif /* MAC_GRID_H */
