#ifndef POLAR_H
#define POLAR_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t n;
    double *X;      /* n x n current orthogonal iterate */
    double *X_invT; /* n x n inverse-transpose workspace */
    double *G;      /* n x n Gram / intermediate product */
    double *T;      /* n x n scratch matrix */
    double *LU;     /* n x n LU factorization scratch */
    int32_t *piv;   /* n pivot indices */
    double *frob_hist;
    int32_t hist_len;
} PolarWorkspace;

PolarWorkspace *polar_workspace_create(int32_t n, int32_t max_iters);
void mat_mul(int32_t n, const double *A, const double *B, double *C);
void mat_mul_tn(int32_t n, const double *A, const double *B, double *C);
void mat_symmetrize(int32_t n, double *H);
double mat_frob_norm(int32_t n, const double *A);
double mat_frob_diff(int32_t n, const double *A, const double *B);
void mat_norms_1_inf(int32_t n, const double *A, double *norm1, double *norm_inf);
int32_t mat_invert_transpose(int32_t n, const double *A, double *invT, double *LU, int32_t *piv);

#endif
