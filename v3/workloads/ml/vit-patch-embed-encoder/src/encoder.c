#include "vit.h"

static float run_mhsa(const ViTConfig *cfg, const ViTLayerWeights *lw,
                      const float *x_norm, float *qkv, float *scores,
                      float *attn_ctx, float *proj_out) {
    int32_t S = cfg->seq_len;
    int32_t D = cfg->embed_dim;
    int32_t H = cfg->num_heads;
    int32_t Dh = cfg->head_dim;
    float inv_sqrt_dk = 1.0f / sqrtf((float)Dh);

    /* QKV fused projection: [S, D] -> [S, 3*D] */
    vit_matmul_nt_relaxed(x_norm, lw->w_qkv, lw->b_qkv, qkv, S, 3 * D, D);
    memset(attn_ctx, 0, (size_t)(S * D) * sizeof(float));

    float cls_attn_entropy = 0.0f;

    for (int32_t h = 0; h < H; h++) {
        int32_t h_off = h * Dh;

        for (int32_t i = 0; i < S; i++) {
            const float *qi = qkv + i * 3 * D + h_off;
            for (int32_t j = 0; j < S; j++) {
                const float *kj = qkv + j * 3 * D + D + h_off;
                scores[j] = vit_dot_relaxed(qi, kj, Dh) * inv_sqrt_dk;
            }
            vit_softmax_row(scores, S);

            if (i == 0) {
                for (int32_t j = 0; j < S; j++) {
                    float p = scores[j];
                    if (p > 1e-12f) {
                        cls_attn_entropy -= p * logf(p);
                    }
                }
            }

            float *out_i = attn_ctx + i * D + h_off;
            for (int32_t j = 0; j < S; j++) {
                float p = scores[j];
                v128_t vp = wasm_f32x4_splat(p);
                const float *vj = qkv + j * 3 * D + 2 * D + h_off;
                int32_t d = 0;
                for (; d + 4 <= Dh; d += 4) {
                    v128_t acc = wasm_v128_load(out_i + d);
                    v128_t vv = wasm_v128_load(vj + d);
                    wasm_v128_store(out_i + d, wasm_f32x4_relaxed_madd(vp, vv, acc));
                }
                for (; d < Dh; d++) {
                    out_i[d] += p * vj[d];
                }
            }
        }
    }

    vit_matmul_nt_relaxed(attn_ctx, lw->w_o, lw->b_o, proj_out, S, D, D);
    return cls_attn_entropy / (float)H;
}

void vit_forward_classify(const ViTModel *m, const float *img,
                          float *probs_out, float *cls_out, float *attn_entropy_out) {
    const ViTConfig *cfg = &m->cfg;
    int32_t S = cfg->seq_len;
    int32_t D = cfg->embed_dim;
    int32_t M = cfg->mlp_dim;

    float *tokens = (float *)glorp_malloc((size_t)(S * D) * sizeof(float));
    float *norm_buf = (float *)glorp_malloc((size_t)(S * D) * sizeof(float));
    float *qkv = (float *)glorp_malloc((size_t)(S * 3 * D) * sizeof(float));
    float *scores = (float *)glorp_malloc((size_t)S * sizeof(float));
    float *attn_ctx = (float *)glorp_malloc((size_t)(S * D) * sizeof(float));
    float *proj_out = (float *)glorp_malloc((size_t)(S * D) * sizeof(float));
    float *mlp_hidden = (float *)glorp_malloc((size_t)(S * M) * sizeof(float));

    vit_patchify_and_embed(m, img, tokens);

    float total_entropy = 0.0f;
    for (int32_t l = 0; l < cfg->num_layers; l++) {
        const ViTLayerWeights *lw = &m->layers[l];

        /* Sub-block 1: Pre-LN + MHSA + Residual */
        vit_layernorm_rows(tokens, lw->ln1_gamma, lw->ln1_beta, norm_buf, S, D, 1e-6f);
        total_entropy += run_mhsa(cfg, lw, norm_buf, qkv, scores, attn_ctx, proj_out);
        vit_residual_add(tokens, proj_out, S * D);

        /* Sub-block 2: Pre-LN + MLP(GELU) + Residual */
        vit_layernorm_rows(tokens, lw->ln2_gamma, lw->ln2_beta, norm_buf, S, D, 1e-6f);
        vit_matmul_nt_relaxed(norm_buf, lw->w_fc1, lw->b_fc1, mlp_hidden, S, M, D);
        vit_gelu_inplace(mlp_hidden, S * M);
        vit_matmul_nt_relaxed(mlp_hidden, lw->w_fc2, lw->b_fc2, proj_out, S, D, M);
        vit_residual_add(tokens, proj_out, S * D);
    }

    /* Final LayerNorm on [CLS] token (index 0) + Linear Classification Head */
    vit_layernorm_rows(tokens, m->ln_f_gamma, m->ln_f_beta, cls_out, 1, D, 1e-6f);
    vit_matmul_nt_relaxed(cls_out, m->w_head, m->b_head, probs_out, 1, cfg->num_classes, D);
    vit_softmax_row(probs_out, cfg->num_classes);

    *attn_entropy_out = total_entropy / (float)cfg->num_layers;
}
