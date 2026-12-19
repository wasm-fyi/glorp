#include "vit.h"

static float *alloc_weights(int32_t count, ViTRng *rng, float scale) {
    float *p = (float *)glorp_malloc((size_t)count * sizeof(float));
    for (int32_t i = 0; i < count; i++) {
        p[i] = vit_rng_range(rng, -scale, scale);
    }
    return p;
}

static float *alloc_filled(int32_t count, float val) {
    float *p = (float *)glorp_malloc((size_t)count * sizeof(float));
    for (int32_t i = 0; i < count; i++) {
        p[i] = val;
    }
    return p;
}

ViTModel *vit_create_model(ViTConfig cfg, uint64_t seed) {
    ViTRng rng = { seed };
    ViTModel *m = (ViTModel *)glorp_malloc(sizeof(ViTModel));
    m->cfg = cfg;

    int32_t patch_dim = cfg.patch_size * cfg.patch_size * cfg.channels;
    float p_scale = 1.0f / sqrtf((float)patch_dim);
    float d_scale = 1.0f / sqrtf((float)cfg.embed_dim);
    float m_scale = 1.0f / sqrtf((float)cfg.mlp_dim);

    m->w_patch = alloc_weights(cfg.embed_dim * patch_dim, &rng, p_scale);
    m->b_patch = alloc_weights(cfg.embed_dim, &rng, 0.02f);
    m->cls_token = alloc_weights(cfg.embed_dim, &rng, 0.05f);

    /* 2D Sinusoidal Positional Embeddings + learned perturbation for CLS + patches */
    m->pos_embed = (float *)glorp_malloc((size_t)(cfg.seq_len * cfg.embed_dim) * sizeof(float));
    for (int32_t d = 0; d < cfg.embed_dim; d++) {
        m->pos_embed[d] = vit_rng_range(&rng, -0.02f, 0.02f);
    }
    int32_t half_d = cfg.embed_dim / 2;
    for (int32_t py = 0; py < cfg.grid_h; py++) {
        for (int32_t px = 0; px < cfg.grid_w; px++) {
            int32_t tok = 1 + py * cfg.grid_w + px;
            float *pe = m->pos_embed + tok * cfg.embed_dim;
            for (int32_t i = 0; i < half_d; i += 2) {
                float freq = 1.0f / powf(10000.0f, (float)i / (float)half_d);
                float ay = (float)py * freq;
                float ax = (float)px * freq;
                pe[i] = sinf(ay);
                pe[i + 1] = cosf(ay);
                pe[half_d + i] = sinf(ax);
                pe[half_d + i + 1] = cosf(ax);
            }
        }
    }

    m->layers = (ViTLayerWeights *)glorp_malloc((size_t)cfg.num_layers * sizeof(ViTLayerWeights));
    for (int32_t l = 0; l < cfg.num_layers; l++) {
        ViTLayerWeights *lw = &m->layers[l];
        lw->ln1_gamma = alloc_filled(cfg.embed_dim, 1.0f);
        lw->ln1_beta = alloc_filled(cfg.embed_dim, 0.0f);
        lw->w_qkv = alloc_weights(3 * cfg.embed_dim * cfg.embed_dim, &rng, d_scale);
        lw->b_qkv = alloc_weights(3 * cfg.embed_dim, &rng, 0.02f);
        lw->w_o = alloc_weights(cfg.embed_dim * cfg.embed_dim, &rng, d_scale);
        lw->b_o = alloc_weights(cfg.embed_dim, &rng, 0.02f);
        lw->ln2_gamma = alloc_filled(cfg.embed_dim, 1.0f);
        lw->ln2_beta = alloc_filled(cfg.embed_dim, 0.0f);
        lw->w_fc1 = alloc_weights(cfg.mlp_dim * cfg.embed_dim, &rng, d_scale);
        lw->b_fc1 = alloc_weights(cfg.mlp_dim, &rng, 0.02f);
        lw->w_fc2 = alloc_weights(cfg.embed_dim * cfg.mlp_dim, &rng, m_scale);
        lw->b_fc2 = alloc_weights(cfg.embed_dim, &rng, 0.02f);
    }

    m->ln_f_gamma = alloc_filled(cfg.embed_dim, 1.0f);
    m->ln_f_beta = alloc_filled(cfg.embed_dim, 0.0f);
    m->w_head = alloc_weights(cfg.num_classes * cfg.embed_dim, &rng, d_scale);
    m->b_head = alloc_weights(cfg.num_classes, &rng, 0.02f);

    return m;
}

void vit_synthesize_rgb_image(float *img, const ViTConfig *cfg, int32_t pattern_id, ViTRng *rng) {
    int32_t H = cfg->img_h;
    int32_t W = cfg->img_w;
    int32_t C = cfg->channels;
    float cx = (float)W * 0.5f;
    float cy = (float)H * 0.5f;

    for (int32_t y = 0; y < H; y++) {
        for (int32_t x = 0; x < W; x++) {
            float nx = ((float)x - cx) / cx;
            float ny = ((float)y - cy) / cy;
            float r = 0.0f, g = 0.0f, b = 0.0f;

            if (pattern_id % 3 == 0) {
                /* Radial Gaussian blob + concentric wave */
                float rad = sqrtf(nx * nx + ny * ny);
                r = expf(-3.0f * rad * rad);
                g = 0.5f * cosf(6.0f * rad);
                b = nx * ny;
            } else if (pattern_id % 3 == 1) {
                /* Oriented Gabor grating */
                float proj = 0.8f * nx + 0.6f * ny;
                r = sinf(8.0f * proj);
                g = cosf(8.0f * proj);
                b = expf(-2.5f * (nx * nx + ny * ny));
            } else {
                /* Smooth spatial checkerboard + diagonal ramp */
                r = sinf(5.0f * nx) * cosf(5.0f * ny);
                g = 0.5f * (nx + ny);
                b = 0.5f * (nx - ny);
            }

            int32_t idx = (y * W + x) * C;
            img[idx + 0] = r + vit_rng_range(rng, -0.05f, 0.05f);
            img[idx + 1] = g + vit_rng_range(rng, -0.05f, 0.05f);
            img[idx + 2] = b + vit_rng_range(rng, -0.05f, 0.05f);
        }
    }
}

void vit_patchify_and_embed(const ViTModel *m, const float *img, float *tokens_out) {
    const ViTConfig *cfg = &m->cfg;
    int32_t P = cfg->patch_size;
    int32_t C = cfg->channels;
    int32_t D = cfg->embed_dim;
    int32_t patch_dim = P * P * C;

    float *patch_buf = (float *)glorp_malloc((size_t)patch_dim * sizeof(float));

    /* Token 0: [CLS] + pos_embed[0] */
    for (int32_t d = 0; d < D; d++) {
        tokens_out[d] = m->cls_token[d] + m->pos_embed[d];
    }

    /* Tokens 1..num_patches: strided patch extraction -> linear projection + pos_embed */
    for (int32_t py = 0; py < cfg->grid_h; py++) {
        for (int32_t px = 0; px < cfg->grid_w; px++) {
            int32_t k = 0;
            for (int32_t dy = 0; dy < P; dy++) {
                int32_t iy = py * P + dy;
                for (int32_t dx = 0; dx < P; dx++) {
                    int32_t ix = px * P + dx;
                    const float *pix = img + (iy * cfg->img_w + ix) * C;
                    for (int32_t c = 0; c < C; c++) {
                        patch_buf[k++] = pix[c];
                    }
                }
            }

            int32_t tok_idx = 1 + py * cfg->grid_w + px;
            float *tok_ptr = tokens_out + tok_idx * D;
            const float *pe = m->pos_embed + tok_idx * D;
            vit_matmul_nt_relaxed(patch_buf, m->w_patch, m->b_patch, tok_ptr, 1, D, patch_dim);
            vit_residual_add(tok_ptr, pe, D);
        }
    }
}
