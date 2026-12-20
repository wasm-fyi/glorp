#ifndef PSEUDOINV_H
#define PSEUDOINV_H

#include "svd_jacobi.h"
#include <stddef.h>

typedef struct {
    double mp_id1; /* ||J J+ J - J||_F / ||J||_F */
    double mp_id2; /* ||J+ J J+ - J+||_F / ||J+||_F */
    double mp_id3; /* ||(J J+)^T - J J+||_F */
    double mp_id4; /* ||(J+ J)^T - J+ J||_F */
    double tikhonov_normal_res;
    double sol_norm;
    double data_misfit;
    size_t eff_rank;
} PinvMetrics;

int compute_pinv_and_solve(
    const double *J,
    size_t m,
    size_t n,
    const double *b,
    double trunc_tol,
    double lambda,
    double *x_tikh,
    double *pinv_tikh,
    PinvMetrics *metrics,
    const ThinSvd *svd
);

#endif
