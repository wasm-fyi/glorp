#ifndef BSR_H
#define BSR_H

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

#define BSR_BLOCK_DIM 4
#define BSR_BLOCK_SZ  16

typedef struct {
    int32_t n_block_rows;
    int32_t n_block_cols;
    int32_t nnz_blocks;
    int32_t *row_ptr;
    int32_t *col_idx;
    float *vals;       /* 16-byte aligned, nnz_blocks * 16 floats (4x4 row-major tiles) */
    float *diag_inv;   /* 16-byte aligned, n_block_rows * 16 floats (inverse 4x4 diag blocks) */
} Bsr4Matrix;

static inline void *bsr_alloc_aligned16(size_t bytes) {
    uintptr_t raw = (uintptr_t)glorp_malloc(bytes + 16u);
    uintptr_t aligned = (raw + 15u) & ~(uintptr_t)15u;
    return (void *)aligned;
}

void bsr4_assemble_elasticity(Bsr4Matrix *A, int32_t gx, int32_t gy, float young_e, float poisson_nu);
int bsr4_invert_diag_blocks(Bsr4Matrix *A);
void bsr4_spmv_simd(const Bsr4Matrix *A, float alpha, const float *x, float beta, float *y);
void bsr4_spmv_scalar(const Bsr4Matrix *A, float alpha, const float *x, float beta, float *y);
void bsr4_apply_diag_inv_simd(const Bsr4Matrix *A, const float *x, float *y);
float bsr4_vec_dot_simd(const float *a, const float *b, int32_t n);
void bsr4_vec_axpy_simd(float *y, float alpha, const float *x, int32_t n);

#endif /* BSR_H */
