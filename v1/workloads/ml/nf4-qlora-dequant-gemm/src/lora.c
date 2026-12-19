#include "lora.h"
#include "glorp_shim.h"

void qlora_forward(const float *x, uint32_t m, const Nf4Matrix *base_q,
                   const LoraAdapter *lora, float *y) {
    /* 1. Base NF4 quantized GEMM: Y = X @ dequant(W_nf4) */
    nf4_dequant_gemm(x, m, base_q, y);

    /* 2. Low-rank adapter delta: Y += (alpha / r) * ((X @ A) @ B) */
    uint32_t k_dim = lora->k_dim;
    uint32_t n_dim = lora->n_dim;
    float scale = lora->alpha / (float)LORA_RANK;

    float *xa = (float *)glorp_malloc((size_t)m * LORA_RANK * sizeof(float));
    if (!xa) return;

    for (uint32_t i = 0; i < m; i++) {
        for (uint32_t r = 0; r < LORA_RANK; r++) {
            float acc = 0.0f;
            for (uint32_t k = 0; k < k_dim; k++) {
                acc += x[i * k_dim + k] * lora->a[k * LORA_RANK + r];
            }
            xa[i * LORA_RANK + r] = acc * scale;
        }
    }

    for (uint32_t i = 0; i < m; i++) {
        for (uint32_t n = 0; n < n_dim; n++) {
            float acc = 0.0f;
            for (uint32_t r = 0; r < LORA_RANK; r++) {
                acc += xa[i * LORA_RANK + r] * lora->b[r * n_dim + n];
            }
            y[i * n_dim + n] += acc;
        }
    }

    glorp_free(xa);
}

void qlora_merge_weights(const Nf4Matrix *base_q, const LoraAdapter *lora, float *w_merged) {
    nf4_dequantize_matrix(base_q, w_merged);

    uint32_t k_dim = lora->k_dim;
    uint32_t n_dim = lora->n_dim;
    float scale = lora->alpha / (float)LORA_RANK;

    for (uint32_t k = 0; k < k_dim; k++) {
        for (uint32_t n = 0; n < n_dim; n++) {
            float acc = 0.0f;
            for (uint32_t r = 0; r < LORA_RANK; r++) {
                acc += lora->a[k * LORA_RANK + r] * lora->b[r * n_dim + n];
            }
            w_merged[k * n_dim + n] += scale * acc;
        }
    }
}

void dense_gemm(const float *x, uint32_t m, uint32_t k_dim, uint32_t n_dim,
                const float *w, float *y) {
    for (uint32_t i = 0; i < m * n_dim; i++) y[i] = 0.0f;
    for (uint32_t i = 0; i < m; i++) {
        for (uint32_t k = 0; k < k_dim; k++) {
            float xv = x[i * k_dim + k];
            for (uint32_t n = 0; n < n_dim; n++) {
                y[i * n_dim + n] += xv * w[k * n_dim + n];
            }
        }
    }
}
