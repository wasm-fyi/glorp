#ifndef VIT_H
#define VIT_H

#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include <stdint.h>
#include <wasm_simd128.h>

typedef struct {
    int32_t img_h;
    int32_t img_w;
    int32_t channels;
    int32_t patch_size;
    int32_t grid_h;
    int32_t grid_w;
    int32_t num_patches;
    int32_t seq_len; /* num_patches + 1 (CLS token) */
    int32_t embed_dim;
    int32_t num_heads;
    int32_t head_dim;
    int32_t mlp_dim;
    int32_t num_layers;
    int32_t num_classes;
} ViTConfig;

typedef struct {
    float *ln1_gamma; /* [embed_dim] */
    float *ln1_beta;  /* [embed_dim] */
    float *w_qkv;     /* [3 * embed_dim, embed_dim] */
    float *b_qkv;     /* [3 * embed_dim] */
    float *w_o;       /* [embed_dim, embed_dim] */
    float *b_o;       /* [embed_dim] */
    float *ln2_gamma; /* [embed_dim] */
    float *ln2_beta;  /* [embed_dim] */
    float *w_fc1;     /* [mlp_dim, embed_dim] */
    float *b_fc1;     /* [mlp_dim] */
    float *w_fc2;     /* [embed_dim, mlp_dim] */
    float *b_fc2;     /* [embed_dim] */
} ViTLayerWeights;

typedef struct {
    ViTConfig cfg;
    float *w_patch;   /* [embed_dim, patch_dim] */
    float *b_patch;   /* [embed_dim] */
    float *cls_token; /* [embed_dim] */
    float *pos_embed; /* [seq_len, embed_dim] */
    ViTLayerWeights *layers;
    float *ln_f_gamma; /* [embed_dim] */
    float *ln_f_beta;  /* [embed_dim] */
    float *w_head;     /* [num_classes, embed_dim] */
    float *b_head;     /* [num_classes] */
} ViTModel;

typedef struct {
    uint64_t state;
} ViTRng;

static inline uint64_t vit_rng_next(ViTRng *rng) {
    rng->state += 0x9E3779B97F4A7C15ULL;
    uint64_t z = rng->state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

static inline float vit_rng_range(ViTRng *rng, float lo, float hi) {
    float u = (float)(vit_rng_next(rng) >> 40) * (1.0f / 16777216.0f);
    return lo + (hi - lo) * u;
}

/* SIMD ops (src/ops_simd.c) */
float vit_dot_relaxed(const float *a, const float *b, int32_t n);
void vit_matmul_nt_relaxed(const float *A, const float *B, const float *bias,
                           float *C, int32_t M, int32_t N, int32_t K);
void vit_layernorm_rows(const float *x, const float *gamma, const float *beta,
                        float *out, int32_t rows, int32_t dim, float eps);
void vit_softmax_row(float *x, int32_t n);
void vit_gelu_inplace(float *x, int32_t n);
void vit_residual_add(float *dst, const float *src, int32_t n);

/* Patch embed & model init (src/patch_embed.c) */
ViTModel *vit_create_model(ViTConfig cfg, uint64_t seed);
void vit_synthesize_rgb_image(float *img, const ViTConfig *cfg, int32_t pattern_id, ViTRng *rng);
void vit_patchify_and_embed(const ViTModel *m, const float *img, float *tokens_out);

/* Transformer encoder pipeline (src/encoder.c) */
void vit_forward_classify(const ViTModel *m, const float *img,
                          float *probs_out, float *cls_out, float *attn_entropy_out);

#endif
