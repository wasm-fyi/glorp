#ifndef LS_TYPES_H
#define LS_TYPES_H

#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>
#include <stdbool.h>

#define LS_NX 24
#define LS_NY 24
#define LS_NZ 24
#define LS_TOTAL (LS_NX * LS_NY * LS_NZ)
#define LS_DX (1.0f / 24.0f)
#define LS_INV_DX 24.0f

#define FMM_FAR    0
#define FMM_TRIAL  1
#define FMM_FROZEN 2

typedef struct {
    float minus_d;
    float plus_d;
} DualDeriv;

typedef struct {
    int32_t idx;
    float dist;
} FmmHeapItem;

typedef struct {
    float *phi;
    float *phi0;
    float *phi1;
    float *phi2;
    float *rhs;
    float *vx;
    float *vy;
    float *vz;
    float *fmm_dist;
    FmmHeapItem *heap;
    int32_t heap_size;
    uint32_t pinch_events;
    uint32_t fmm_updates;
    float initial_vol;
} LevelSetGrid;

static inline int32_t ls_idx(int32_t x, int32_t y, int32_t z) {
    return (z * LS_NY + y) * LS_NX + x;
}

static inline int32_t clamp_i(int32_t v, int32_t lo, int32_t hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

/* Multi-value + WENO5 advection functions */
DualDeriv weno5_deriv_x(const float *f, int32_t x, int32_t y, int32_t z);
DualDeriv weno5_deriv_y(const float *f, int32_t x, int32_t y, int32_t z);
DualDeriv weno5_deriv_z(const float *f, int32_t x, int32_t y, int32_t z);

void ls_init_fields(LevelSetGrid *g);
void ls_update_velocity(LevelSetGrid *g, float t);
float ls_advect_rk3(LevelSetGrid *g, float dt);

/* Sussman PDE reinitialization & 3D Fast Marching Method */
void ls_sussman_reinit(LevelSetGrid *g, int32_t iters, float dtau);
void ls_fmm_reinit(LevelSetGrid *g);
float ls_compute_volume(const LevelSetGrid *g);
float ls_eikonal_residual(const LevelSetGrid *g);

/* External functions from src/ls_exn_mm.wat (multi-memory + Wasm 3.0 exceptions) */
extern void mm_fmm_reset(int32_t total_cells);
extern void mm_fmm_set_state(int32_t idx, int32_t state);
extern int32_t mm_fmm_get_state(int32_t idx);
extern void mm_fmm_set_heap_pos(int32_t idx, int32_t pos);
extern int32_t mm_fmm_get_heap_pos(int32_t idx);
extern void mm_fmm_record_band(int32_t idx, float dist, float curv);
extern float ls_guard_eikonal_solve(float a0, float a1, float a2, int32_t ndims, float dx);
extern float ls_guard_cfl_dt(float max_vel, float dx, float cfl_target);
extern uint64_t mm_fmm_digest(int32_t total_cells);

#endif /* LS_TYPES_H */
