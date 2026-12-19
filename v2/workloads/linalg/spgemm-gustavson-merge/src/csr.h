#ifndef SPGEMM_CSR_H
#define SPGEMM_CSR_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t nrows;
    int32_t ncols;
    int32_t nnz;
    int32_t *row_ptr; /* length nrows + 1 */
    int32_t *col_idx; /* length nnz */
    double  *values;  /* length nnz */
} CsrMat;

typedef struct {
    int32_t r;
    int32_t c;
    double  v;
} Triplet;

CsrMat csr_from_triplets(int32_t nrows, int32_t ncols, Triplet *tris, int32_t count);
CsrMat csr_transpose(const CsrMat *a);
void   csr_spmv_simd(const CsrMat *a, const double *x, double *y);
double vec_l2_diff_simd(const double *a, const double *b, int32_t n);
double vec_norm2_simd(const double *a, int32_t n);

/* Procedural sparse test matrix generators */
CsrMat gen_fem_9pt_2d(int32_t nx, int32_t ny, uint64_t seed);
CsrMat gen_powerlaw_graph(int32_t nrows, int32_t ncols, int32_t avg_deg, uint64_t seed);
CsrMat gen_banded_skew(int32_t nrows, int32_t ncols, int32_t bw, uint64_t seed);

#endif /* SPGEMM_CSR_H */
