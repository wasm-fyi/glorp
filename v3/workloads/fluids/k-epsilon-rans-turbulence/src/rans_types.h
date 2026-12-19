#ifndef RANS_TYPES_H
#define RANS_TYPES_H

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include "glorp_shim.h"

#define RANS_NX 72
#define RANS_NY 36
#define RANS_CELLS (RANS_NX * RANS_NY)

static inline int ridx(int x, int y) {
    return y * RANS_NX + x;
}

typedef struct {
    double* u;
    double* v;
    double* p;
    double* p_corr;
    double* apu;
    double* apv;
    double* k;
    double* eps;
    double* mut;
    double* pk;
    double* yw;
    uint8_t* solid;

    // Scratch arrays for linear solves
    double* b_rhs;
    double* a_w;
    double* a_e;
    double* a_s;
    double* a_n;
    double* a_p;
    double* phi_tmp;

    // Physical & model parameters
    double rho;
    double mu0;
    double u_in;
    double dx;
    double dy;
    double c_mu;
    double c1_eps;
    double c2_eps;
    double sigma_k;
    double sigma_eps;
    double kappa_vk;
    double e_wall;

    uint64_t exn_clamp_events;
} RansDomain;

void rans_allocate(RansDomain* d);
void rans_init_diffuser_bend(RansDomain* d);
double rans_simple_step(RansDomain* d, int iter);
void rans_keps_step(RansDomain* d);

// Wasm 3.0 typed-function-references (call_ref) + multivalue + exceptions in src/rans_v3_rt.wat
extern double rans_wall_law_step(int mode, double u_tan, double k_val, double y_w,
                                 double rho, double mu0, double* out_eps_wall);
extern double rans_guarded_keps_update(double val, double rhs, double ap,
                                       double floor_val, double ceil_val,
                                       uint64_t* clamp_counter);

#endif
