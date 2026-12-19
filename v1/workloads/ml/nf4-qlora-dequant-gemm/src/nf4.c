#include "nf4.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

/* Exact QLoRA NormalFloat4 (NF4) 16-entry quantile lookup table (Dettmers et al. 2023) */
const float NF4_LUT[16] = {
    -1.0f,
    -0.6961928009986877f,
    -0.5250730514526367f,
    -0.39491748809814453f,
    -0.28444138169288635f,
    -0.18477343022823334f,
    -0.09105003625154495f,
     0.0f,
     0.07958029955625534f,
     0.16093020141124725f,
     0.24611230194568634f,
     0.33791524171829224f,
     0.44070982933044434f,
     0.5626170039176941f,
     0.7229568362236023f,
     1.0f
};

static uint8_t nf4_find_nearest(float v) {
    /* Binary / midpoint threshold search over sorted 16-entry NF4 codebook */
    uint8_t best = 0;
    float best_err = fabsf(v - NF4_LUT[0]);
    for (uint8_t i = 1; i < 16; i++) {
        float err = fabsf(v - NF4_LUT[i]);
        if (err < best_err) {
            best_err = err;
            best = i;
        }
    }
    return best;
}

static inline float nf4_reconstruct_block_scale(const Nf4Matrix *q, uint32_t blk) {
    uint32_t sb = blk / NF4_SUPER_BLOCK_BLOCKS;
    float qf = (float)q->q_scales[blk] / 255.0f;
    return q->super_offsets[sb] + qf * q->super_scales[sb];
}

int nf4_quantize_matrix(const float *w, uint32_t rows, uint32_t cols, Nf4Matrix *out) {
    uint32_t total = rows * cols;
    if ((total % NF4_BLOCK_SIZE) != 0 || (total & 1u) != 0) return -1;

    uint32_t num_blocks = total / NF4_BLOCK_SIZE;
    uint32_t num_sb = (num_blocks + NF4_SUPER_BLOCK_BLOCKS - 1u) / NF4_SUPER_BLOCK_BLOCKS;

    out->rows = rows;
    out->cols = cols;
    out->num_blocks = num_blocks;
    out->num_super_blocks = num_sb;
    out->packed_weights = (uint8_t *)glorp_malloc(total / 2u);
    out->q_scales = (uint8_t *)glorp_malloc(num_blocks);
    out->super_scales = (float *)glorp_malloc(num_sb * sizeof(float));
    out->super_offsets = (float *)glorp_malloc(num_sb * sizeof(float));
    float *raw_scales = (float *)glorp_malloc(num_blocks * sizeof(float));

    if (!out->packed_weights || !out->q_scales || !out->super_scales ||
        !out->super_offsets || !raw_scales) {
        glorp_free(raw_scales);
        return -1;
    }

    /* Pass 1: compute per-block absmax scales */
    for (uint32_t b = 0; b < num_blocks; b++) {
        uint32_t base = b * NF4_BLOCK_SIZE;
        float amax = 1e-8f;
        for (uint32_t i = 0; i < NF4_BLOCK_SIZE; i++) {
            float av = fabsf(w[base + i]);
            if (av > amax) amax = av;
        }
        raw_scales[b] = amax;
    }

    /* Pass 2: double quantization of block scales per superblock */
    for (uint32_t sb = 0; sb < num_sb; sb++) {
        uint32_t b0 = sb * NF4_SUPER_BLOCK_BLOCKS;
        uint32_t b1 = b0 + NF4_SUPER_BLOCK_BLOCKS;
        if (b1 > num_blocks) b1 = num_blocks;

        float s_min = raw_scales[b0];
        float s_max = raw_scales[b0];
        for (uint32_t b = b0 + 1; b < b1; b++) {
            if (raw_scales[b] < s_min) s_min = raw_scales[b];
            if (raw_scales[b] > s_max) s_max = raw_scales[b];
        }
        float span = s_max - s_min;
        if (span < 1e-8f) span = 1e-8f;
        out->super_offsets[sb] = s_min;
        out->super_scales[sb] = span;

        for (uint32_t b = b0; b < b1; b++) {
            float norm = (raw_scales[b] - s_min) / span;
            int qv = (int)(norm * 255.0f + 0.5f);
            if (qv < 0) qv = 0;
            if (qv > 255) qv = 255;
            out->q_scales[b] = (uint8_t)qv;
        }
    }

    /* Pass 3: quantize weights using reconstructed double-quant scales and pack 2 per byte */
    for (uint32_t b = 0; b < num_blocks; b++) {
        float scale = nf4_reconstruct_block_scale(out, b);
        float inv_scale = 1.0f / scale;
        uint32_t base = b * NF4_BLOCK_SIZE;
        for (uint32_t i = 0; i < NF4_BLOCK_SIZE; i += 2) {
            uint8_t q0 = nf4_find_nearest(w[base + i] * inv_scale);
            uint8_t q1 = nf4_find_nearest(w[base + i + 1] * inv_scale);
            out->packed_weights[(base + i) >> 1] = (uint8_t)((q1 << 4) | (q0 & 0x0Fu));
        }
    }

    glorp_free(raw_scales);
    return 0;
}

void nf4_dequantize_matrix(const Nf4Matrix *q, float *out_w) {
    for (uint32_t b = 0; b < q->num_blocks; b++) {
        float scale = nf4_reconstruct_block_scale(q, b);
        uint32_t base = b * NF4_BLOCK_SIZE;
        for (uint32_t i = 0; i < NF4_BLOCK_SIZE; i += 2) {
            uint8_t byte = q->packed_weights[(base + i) >> 1];
            out_w[base + i]     = NF4_LUT[byte & 0x0Fu] * scale;
            out_w[base + i + 1] = NF4_LUT[byte >> 4] * scale;
        }
    }
}

/* On-the-fly NF4 dequantization fused into Y = X[m x rows] * W[rows x cols] */
void nf4_dequant_gemm(const float *x, uint32_t m, const Nf4Matrix *q, float *y) {
    uint32_t k_dim = q->rows;
    uint32_t n_dim = q->cols;

    /* Zero output buffer */
    for (uint32_t i = 0; i < m * n_dim; i++) y[i] = 0.0f;

    /* Cache dequantized row block-by-block so NF4 nibble unpack happens once across all M rows */
    float *w_row = (float *)glorp_malloc(n_dim * sizeof(float));
    if (!w_row) return;

    for (uint32_t k = 0; k < k_dim; k++) {
        uint32_t row_elem_base = k * n_dim;
        for (uint32_t n = 0; n < n_dim; n += 2) {
            uint32_t idx = row_elem_base + n;
            uint32_t blk0 = idx / NF4_BLOCK_SIZE;
            uint32_t blk1 = (idx + 1u) / NF4_BLOCK_SIZE;
            float s0 = nf4_reconstruct_block_scale(q, blk0);
            float s1 = (blk1 == blk0) ? s0 : nf4_reconstruct_block_scale(q, blk1);
            uint8_t byte = q->packed_weights[idx >> 1];
            w_row[n]     = NF4_LUT[byte & 0x0Fu] * s0;
            w_row[n + 1] = NF4_LUT[byte >> 4] * s1;
        }

        for (uint32_t row = 0; row < m; row++) {
            float xv = x[row * k_dim + k];
            float *y_row = y + row * n_dim;
            for (uint32_t n = 0; n < n_dim; n++) {
                y_row[n] += xv * w_row[n];
            }
        }
    }

    glorp_free(w_row);
}

void nf4_free_matrix(Nf4Matrix *q) {
    glorp_free(q->packed_weights);
    glorp_free(q->q_scales);
    glorp_free(q->super_scales);
    glorp_free(q->super_offsets);
    memset(q, 0, sizeof(*q));
}
