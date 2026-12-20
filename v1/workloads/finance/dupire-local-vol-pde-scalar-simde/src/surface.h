#ifndef DUPIRE_SURFACE_H
#define DUPIRE_SURFACE_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    double s0;
    double r;
    double q;
    double atm_var_slope;  /* annualized ATM variance level */
    double term_tilt;      /* term-structure tilt */
    double svi_b;          /* wing slope */
    double svi_rho;        /* skew correlation */
    double svi_m;          /* translation */
    double svi_sigma;      /* ATM curvature */
    double vol_bump;       /* parallel local-vol shift for vega */
} SviSurfaceParams;

typedef enum {
    PAYOFF_EURO_CALL = 0,
    PAYOFF_EURO_PUT = 1,
    PAYOFF_AMER_PUT = 2,
    PAYOFF_UP_AND_OUT_CALL = 3,
    PAYOFF_DOUBLE_NO_TOUCH = 4
} ExoticPayoffKind;

typedef struct {
    ExoticPayoffKind kind;
    double strike;
    double maturity;
    double barrier_low;
    double barrier_high;
    double rebate;
} ExoticSpec;

typedef struct {
    double price;
    double delta;
    double gamma;
    double theta;
    int min_butterfly_ok;
} PdeResult;

typedef struct {
    size_t nx;
    size_t nt;
    double x_min;
    double x_max;
    double dx;
    double *x_grid;
    double *s_grid;
    double *v_cur;
    double *v_next;
    double *rhs;
    double *tri_a;
    double *tri_b;
    double *tri_c;
    double *tri_c_prime;
    double *tri_d_prime;
    double *alpha;
    double *beta;
    double *gamma_coef;
    double *intrinsic;
} PdeWorkspace;

double dupire_local_vol_sq(const SviSurfaceParams *p, double spot, double t, int *out_arb_ok);
double bsm_analytical(double s0, double k, double t, double r, double q, double vol, int is_call);

PdeWorkspace pde_workspace_alloc(size_t nx, size_t nt);
PdeResult pde_solve_crank_nicolson(
    PdeWorkspace *ws,
    const SviSurfaceParams *surf,
    const ExoticSpec *spec
);
uint64_t run_exotics_suite(uint64_t h);

#endif
