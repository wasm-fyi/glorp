#ifndef LM_H
#define LM_H

#include <stddef.h>
#include <stdint.h>

typedef void (*lm_eval_fn)(const void *ctx, const double *x, double *r_out, double *jac_col_major);

typedef struct {
    int iters;
    int accepted_steps;
    double init_cost;
    double final_cost;
    double final_grad_inf;
} lm_result_t;

lm_result_t lm_solve(
    const void *ctx,
    lm_eval_fn eval,
    double *x,
    int p,
    int m,
    int max_iters,
    double tol_grad,
    double tol_step
);

uint64_t lm_simd_hash_params(const double *x, int p, uint64_t h);

/* Problem runners returning 0 on success, non-zero error code on check failure */
int run_bundle_adjustment(uint64_t *hash_acc);
int run_homography_calibration(uint64_t *hash_acc);
int run_coupled_sensor_fit(uint64_t *hash_acc);

#endif
