#ifndef LORA_H
#define LORA_H

#include "nf4.h"
#include <stdint.h>

#define LORA_RANK 16u

typedef struct {
    uint32_t k_dim;
    uint32_t n_dim;
    float alpha;
    float *a; /* [k_dim, LORA_RANK] */
    float *b; /* [LORA_RANK, n_dim] */
} LoraAdapter;

void qlora_forward(const float *x, uint32_t m, const Nf4Matrix *base_q,
                   const LoraAdapter *lora, float *y);

void qlora_merge_weights(const Nf4Matrix *base_q, const LoraAdapter *lora, float *w_merged);

void dense_gemm(const float *x, uint32_t m, uint32_t k_dim, uint32_t n_dim,
                const float *w, float *y);

#endif
