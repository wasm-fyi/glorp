#ifndef VISCO_TYPES_HPP
#define VISCO_TYPES_HPP

#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

constexpr int32_t VP_MAX = 600;
constexpr int32_t VP_HASH_N = 10;
constexpr int32_t VP_HASH_TOTAL = VP_HASH_N * VP_HASH_N * VP_HASH_N;
constexpr float VP_H = 0.135f;
constexpr float VP_H2 = VP_H * VP_H;

// Symmetric 3x3 deviatoric stress tensor: [xx, yy, zz, xy, yz, xz]
struct SymStress {
    float xx, yy, zz;
    float xy, yz, xz;
};

struct ViscoSph {
    int32_t count;
    float *px, *py, *pz;
    float *vx, *vy, *vz;
    float *ax, *ay, *az;
    float *rho;
    float *press;
    float *lambda_thix; // structural thixotropy parameter in [0, 1]
    float *eta_eff;     // effective Herschel-Bulkley viscosity
    SymStress *tau;     // deviatoric viscoelastic stress tensor
    float *grad_v;      // 9 floats per particle: row-major d(v_a)/d(x_b)
    int32_t *cell_head;
    int32_t *cell_next;

    uint32_t tail_visits;
    uint32_t wi_substeps;
    float max_n1_climb;
};

extern "C" {
    void visco_exn_reset(void);
    int32_t visco_guard_weissenberg(float trace_tau, float shear_rate);
    uint64_t visco_exn_digest(void);
}

void visco_init_domain(ViscoSph &s);
void visco_step(ViscoSph &s, float dt, float omega_rod);

#endif // VISCO_TYPES_HPP
