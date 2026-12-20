#ifndef MGS_H
#define MGS_H

#include <stddef.h>

typedef struct {
    double ortho_loss;     /* ||I - Q^T Q||_F */
    double fact_residual;  /* ||A - Q R||_F / ||A||_F */
    double normal_residual;/* ||A^T(Ax - b)||_2 / ||A^T b||_2 */
} QrMetrics;

/* Column-major A (m x n): Q (m x n col-major), R (n x n row-major). */
void mgs_factor(const double *A, size_t m, size_t n, int passes, double *Q, double *R);
void mgs_solve_lstsq(const double *Q, const double *R, size_t m, size_t n, const double *b, double *x, double *work);
void mgs_verify(const double *A, const double *Q, const double *R, size_t m, size_t n, const double *b, const double *x, QrMetrics *out);

#endif
