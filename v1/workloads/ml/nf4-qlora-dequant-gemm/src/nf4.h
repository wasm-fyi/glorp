#ifndef NF4_H
#define NF4_H

#include <stddef.h>
#include <stdint.h>

#define NF4_BLOCK_SIZE 64u
#define NF4_SUPER_BLOCK_BLOCKS 16u

typedef struct {
    uint32_t rows; /* K */
    uint32_t cols; /* N */
    uint32_t num_blocks;
    uint32_t num_super_blocks;
    uint8_t *packed_weights; /* (rows * cols) / 2 bytes */
    uint8_t *q_scales;       /* 8-bit double-quantized block absmax */
    float *super_scales;     /* 2nd-level scale per superblock */
    float *super_offsets;    /* 2nd-level offset per superblock */
} Nf4Matrix;

extern const float NF4_LUT[16];

int nf4_quantize_matrix(const float *w, uint32_t rows, uint32_t cols, Nf4Matrix *out);
void nf4_dequantize_matrix(const Nf4Matrix *q, float *out_w);
void nf4_dequant_gemm(const float *x, uint32_t m, const Nf4Matrix *q, float *y);
void nf4_free_matrix(Nf4Matrix *q);

#endif
