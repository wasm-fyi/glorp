#ifndef SOIL_TYPES_HPP
#define SOIL_TYPES_HPP

#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

constexpr int32_t R_NX = 18;
constexpr int32_t R_NY = 18;
constexpr int32_t R_NZ = 22;
constexpr int32_t R_TOTAL = R_NX * R_NY * R_NZ;
constexpr float R_DX = 0.06f; // 6 cm voxel resolution

enum SoilKind : int32_t {
    SOIL_SAND = 0,
    SOIL_LOAM = 1,
    SOIL_CLAY = 2
};

struct SoilHorizonParams {
    float alpha;   // 1/m
    float n;       // Van Genuchten pore-size index
    float theta_r; // residual water content
    float theta_s; // saturated water content
    float ks;      // saturated hydraulic conductivity (m/hr)
    float ss;      // specific storage (1/m)
};

struct SoilGrid {
    int32_t *soil_kind;
    float *ks_scale;
    float *psi;
    float *psi_prev;
    float *theta_n;
    float *theta_k;
    float *cap_c;
    float *cond_k;
    float *root_sink;

    // 7-point linear system & CG scratch
    float *adiag;
    float *axp;
    float *ayp;
    float *azp;
    float *rhs;
    float *dpsi;
    float *cg_r;
    float *cg_z;
    float *cg_p;
    float *cg_ap;

    uint32_t total_picard_iters;
    uint32_t total_cg_iters;
    uint32_t cutbacks;
    float cumulative_infil;
};

inline int32_t r_idx(int32_t x, int32_t y, int32_t z) {
    return (z * R_NY + y) * R_NX + x;
}

extern "C" {
    void richards_v3_reset(void);
    float richards_eval_se(int32_t kind, float psi, float alpha, float n);
    int32_t richards_guard_picard(float max_dpsi, float min_psi);
    uint64_t richards_v3_digest(void);
}

void soil_init_domain(SoilGrid &g);
void soil_update_constitutive(SoilGrid &g);
void soil_step_infiltration(SoilGrid &g, float dt, float flux_top);
float soil_total_moisture(const SoilGrid &g);

#endif // SOIL_TYPES_HPP
