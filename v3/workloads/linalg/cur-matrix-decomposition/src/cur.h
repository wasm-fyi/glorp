#ifndef CUR_H
#define CUR_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    size_t rows;
    size_t cols;
    double *data; /* row-major, rows * cols */
} Matrix;

Matrix mat_alloc(size_t rows, size_t cols);
void mat_mul_relaxed(const Matrix *A, const Matrix *B, Matrix *C);
void mat_mul_at_b_relaxed(const Matrix *A, const Matrix *B, Matrix *C);
void mat_mul_a_bt_relaxed(const Matrix *A, const Matrix *B, Matrix *C);
double mat_frob_norm_relaxed(const Matrix *A);
double mat_diff_frob_norm_relaxed(const Matrix *A, const Matrix *B);

/* Symmetric Jacobi eigendecomposition: S = V * diag(evals) * V^T (descending evals) */
void jacobi_sym_eigen(const Matrix *S, double *evals, Matrix *V, int max_sweeps);

/* Truncated Moore-Penrose pseudoinverse via thin Jacobi SVD on A^T A or A A^T */
void mat_pinv_svd(const Matrix *A, Matrix *A_pinv, double rel_tol);

/* Leverage-score CUR skeleton decomposition */
typedef struct {
    size_t c_count;
    size_t r_count;
    size_t *col_idx;
    size_t *row_idx;
    Matrix C;      /* m x c */
    Matrix U;      /* c x r */
    Matrix R;      /* r x n */
    double rel_err_cur;
    double rel_err_skel;
} CurResult;

CurResult cur_decompose(const Matrix *A, size_t target_rank, size_t c_count, size_t r_count, uint64_t seed);

#endif /* CUR_H */
