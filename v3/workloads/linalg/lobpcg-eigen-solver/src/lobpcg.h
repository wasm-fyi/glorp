#ifndef LOBPCG_H
#define LOBPCG_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int n;
    int nnz;
    int *row_ptr;
    int *col_idx;
    double *values;
    double *diag;
} CsrMatrix;

typedef struct {
    int n;
    int k;
    int iters;
    int active_p;
    int ortho_recoveries;
    double *eigvals;   /* length k */
    double *eigvecs;   /* n x k column-major */
    double *residuals; /* length k */
} LobpcgResult;

/* Wasm 3.0 exception guard imports from exn_chol.wat */
void exn_chol_reset(void);
int32_t exn_chol_verify(const double *diag_ptr, int32_t m);
int32_t exn_chol_recovery_count(void);

/* Sparse CSR matrix builders & operators (sparse_ops.c) */
CsrMatrix *build_fem_2d_csr(int nx, int ny);
CsrMatrix *build_aniso_3d_csr(int nx, int ny, int nz);
void csr_spmm(const CsrMatrix *A, const double *X, double *Y, int k);
void csr_ssor_precond(const CsrMatrix *A, const double *R, double *W, int k, double omega, int sweeps);

/* Dense block & Rayleigh-Ritz linear algebra (rayleigh_ritz.c) */
void block_gram(const double *A, const double *B, double *G, int n, int ma, int mb);
void block_lincomb(const double *S, const double *C, double *Y, int n, int m, int k);
int cholesky_factor(double *G, double *L, int m);
void tri_solve_lower_T(const double *L, double *B, int m, int cols);
void tri_solve_lower_left(const double *L, double *B, int m);
void jacobi_sym_eig(double *A, double *V, double *eigvals, int m);
int ortho_block_cholesky(double *X, int n, int k);

/* LOBPCG eigensolver driver (lobpcg.c) */
LobpcgResult run_lobpcg(const CsrMatrix *A, int k, int max_iters, double tol, uint64_t seed);

#endif
