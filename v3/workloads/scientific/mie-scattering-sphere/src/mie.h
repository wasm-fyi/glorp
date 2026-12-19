#ifndef MIE_H
#define MIE_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

#define MIE_NANG 91

typedef struct {
    double re;
    double im;
} cpx_t;

typedef struct {
    double qext;
    double qsca;
    double qabs;
    double qback;
    double qpr;
    double g_asym;
    double phase_integral;
    double p11[MIE_NANG];
    double pol_deg[MIE_NANG];
    int nstop;
    int recovered_from_exn;
} MieResult;

void mie_downward_d_tail(
    cpx_t *d_arr,
    int n,
    double inv_z_re,
    double inv_z_im,
    double cur_re,
    double cur_im
);

void mie_simd_accum_angles(
    int nang,
    double fn_coef,
    double an_re, double an_im,
    double bn_re, double bn_im,
    const double *pi_arr,
    const double *tau_arr,
    double *s1_re, double *s1_im,
    double *s2_re, double *s2_im
);

double mie_simd_phase_quadrature(const double *p11, const double *sin_theta, int nang, double dtheta);

void bhmie_compute(double x, double m_re, double m_im, MieResult *out);

/* Implemented in C, wrapped via Wasm 3.0 try_table in mie_exn.wat */
int32_t mie_checked_eval_c(double x, double m_re, double m_im, MieResult *out);
void mie_throw_domain_err(int32_t code);
int32_t mie_try_eval(double x, double m_re, double m_im, MieResult *out);

#endif
