#ifndef QZ_TYPES_H
#define QZ_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define QZ_AT(M, n, r, c) ((M)[(size_t)(r) * (size_t)(n) + (size_t)(c)])

typedef struct {
    double c;
    double s;
    double r;
} QzGivens;

typedef struct {
    int n;
    double *A;        /* Input A -> becomes generalized real Schur form S (quasi-upper-triangular) */
    double *B;        /* Input B -> becomes upper triangular T */
    double *Q;        /* Left orthogonal matrix (n x n): Q^T * A_orig * Z = S */
    double *Z;        /* Right orthogonal matrix (n x n): Q^T * B_orig * Z = T */
    double *alpha_r;  /* Real part of generalized eigenvalue numerator alpha */
    double *alpha_i;  /* Imag part of alpha (non-zero for 2x2 complex conjugate blocks) */
    double *beta;     /* Denominator beta (0 => infinite eigenvalue) */
    int8_t *block_tag;/* 0 = 1x1 real, +1 = first of 2x2 complex, -1 = second of 2x2 complex */
    double *VR_re;    /* Right eigenvectors real part (n x n, column k = eigenvector k) */
    double *VR_im;    /* Right eigenvectors imag part (n x n) */
    int total_iters;
    int deflations_inf;
    int complex_pairs;
} QzPencil;

/* Kernel operations (src/qz_kernels.c) */
QzGivens qz_givens(double a, double b);
void qz_apply_givens_left(double *M, int n, int r1, int r2, int col_start, int col_end, double c, double s);
void qz_apply_givens_right(double *M, int n, int c1, int c2, int row_start, int row_end, double c, double s);
bool qz_house3_gen(double x0, double x1, double x2, double *v1, double *v2, double *tau);
void qz_apply_house3_left(double *M, int n, int r0, int col_start, int col_end, double v1, double v2, double tau);
void qz_apply_house3_right(double *M, int n, int c0, int row_start, int row_end, double v1, double v2, double tau);

void qz_mat_eye(double *M, int n);
void qz_dgemm_simd(double *C, const double *A, const double *B, int n);
void qz_dgemm_tn_simd(double *C, const double *A, const double *B, int n);
double qz_frobenius_norm(const double *M, int n);
double qz_frobenius_diff(const double *A, const double *B, int n);
double qz_ortho_error(const double *U, int n);
double qz_schur_equiv_error(const double *Orig, const double *Q, const double *Z, const double *Schur, int n);

/* Stage 1: Hessenberg-Triangular reduction (src/qz_reduce.c) */
void qz_hessenberg_triangular(QzPencil *p);

/* Stage 2: Implicit QZ bulge chasing & 2x2 standardization (src/qz_iterate.c) */
void qz_schur_iterate(QzPencil *p);

/* Stage 3: Deflated generalized eigenvector back-substitution (src/qz_eigvec.c) */
double qz_compute_eigenvectors(QzPencil *p, const double *A_orig, const double *B_orig);

#endif /* QZ_TYPES_H */
