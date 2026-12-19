#include "vit.h"
#include "xxhash.h"

static inline int32_t quantize_f32(float v, float scale) {
    if (!isfinite(v)) return 0;
    double s = (double)v * (double)scale;
    if (s > 2000000000.0) s = 2000000000.0;
    if (s < -2000000000.0) s = -2000000000.0;
    return (s >= 0.0) ? (int32_t)(s + 0.5) : (int32_t)(s - 0.5);
}

static uint64_t run_vit_suite(ViTConfig cfg, int32_t num_images, uint64_t seed) {
    ViTModel *model = vit_create_model(cfg, seed);
    float *img = (float *)glorp_malloc((size_t)(cfg.img_h * cfg.img_w * cfg.channels) * sizeof(float));
    float *probs = (float *)glorp_malloc((size_t)cfg.num_classes * sizeof(float));
    float *cls_vec = (float *)glorp_malloc((size_t)cfg.embed_dim * sizeof(float));

    ViTRng img_rng = { seed ^ 0xCAFEBABE12345678ULL };
    int32_t word_cap = num_images * (cfg.num_classes + cfg.embed_dim + 4);
    int32_t *q_words = (int32_t *)glorp_malloc((size_t)word_cap * sizeof(int32_t));
    int32_t w_idx = 0;

    for (int32_t im = 0; im < num_images; im++) {
        vit_synthesize_rgb_image(img, &cfg, im, &img_rng);
        float attn_entropy = 0.0f;
        vit_forward_classify(model, img, probs, cls_vec, &attn_entropy);

        int32_t pred_class = 0;
        float best_p = probs[0];
        for (int32_t c = 1; c < cfg.num_classes; c++) {
            if (probs[c] > best_p) {
                best_p = probs[c];
                pred_class = c;
            }
        }

        q_words[w_idx++] = pred_class;
        q_words[w_idx++] = quantize_f32(attn_entropy, 10000.0f);
        for (int32_t c = 0; c < cfg.num_classes; c++) {
            q_words[w_idx++] = quantize_f32(probs[c], 100000.0f);
        }
        for (int32_t d = 0; d < cfg.embed_dim; d++) {
            q_words[w_idx++] = quantize_f32(cls_vec[d], 10000.0f);
        }
    }

    return (uint64_t)XXH64(q_words, (size_t)w_idx * sizeof(int32_t), seed);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    /* ViT-Tiny-32: 32x32 RGB, 8x8 patches -> 17 tokens, dim=64, 4 heads, 4 layers */
    ViTConfig cfg_a = {
        .img_h = 32,
        .img_w = 32,
        .channels = 3,
        .patch_size = 8,
        .grid_h = 4,
        .grid_w = 4,
        .num_patches = 16,
        .seq_len = 17,
        .embed_dim = 64,
        .num_heads = 4,
        .head_dim = 16,
        .mlp_dim = 192,
        .num_layers = 4,
        .num_classes = 10,
    };

    /* ViT-Tiny-48: 48x48 RGB, 8x8 patches -> 37 tokens, dim=64, 4 heads, 3 layers */
    ViTConfig cfg_b = {
        .img_h = 48,
        .img_w = 48,
        .channels = 3,
        .patch_size = 8,
        .grid_h = 6,
        .grid_w = 6,
        .num_patches = 36,
        .seq_len = 37,
        .embed_dim = 64,
        .num_heads = 4,
        .head_dim = 16,
        .mlp_dim = 128,
        .num_layers = 3,
        .num_classes = 10,
    };

    uint64_t h0 = run_vit_suite(cfg_a, 3, 0x5649543100000001ULL);
    uint64_t h1 = run_vit_suite(cfg_b, 2, 0x5649543200000002ULL);
    return h0 ^ ((h1 << 19) | (h1 >> 45));
}
