#include "jxl_modular.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#define XXH_INLINE_ALL
#define XXH_VECTOR 0
#define XXH_HAS_INCLUDE(x) 0
#include "xxhash.h"

/* Extended-const static layout constants */
static const uint32_t IMG_PIXELS = (uint32_t)JXL_IMG_W * (uint32_t)JXL_IMG_H;
static const uint32_t IMG_RGB_BYTES = (uint32_t)JXL_IMG_W * (uint32_t)JXL_IMG_H * 3u;

/*
 * Synthesize a rich 128x128 RGB photographic + graphic test image combining:
 *   - Real stb_perlin fBm cloud/terrain textures (vendored OSS stb_perlin.h)
 *   - Smooth twilight sky gradients
 *   - Sharp geometric buildings/windows and color calibration patches
 */
static void synthesize_test_image(uint8_t *rgb) {
    for (int32_t y = 0; y < JXL_IMG_H; y++) {
        float fy = (float)y * (1.0f / (float)JXL_IMG_H);
        for (int32_t x = 0; x < JXL_IMG_W; x++) {
            float fx = (float)x * (1.0f / (float)JXL_IMG_W);

            /* Natural Perlin fBm + ridge texture */
            float fbm = stb_perlin_fbm_noise3(fx * 5.0f, fy * 5.0f, 0.37f, 2.0f, 0.5f, 4);
            float ridge = stb_perlin_ridge_noise3(fx * 3.5f + 2.1f, fy * 3.5f + 1.3f, 0.71f, 2.0f, 0.5f, 1.0f, 3);

            int32_t r = (int32_t)(48.0f + 150.0f * fx + 45.0f * fbm + 22.0f * ridge);
            int32_t g = (int32_t)(64.0f + 120.0f * fy + 55.0f * fbm - 18.0f * ridge);
            int32_t b = (int32_t)(110.0f + 95.0f * (1.0f - fx) + 40.0f * ridge);

            /* Sharp architectural silhouette (tests Squeeze SmoothTendency & MA Gradient/WP) */
            if (x >= 18 && x < 54 && y >= 24 && y < 96) {
                r = 212 + ((x - 18) >> 1);
                g = 178 + ((y - 24) >> 2);
                b = 136;
                /* Window grid */
                if (((x - 22) % 10 < 5) && ((y - 30) % 12 < 7) && x >= 22 && y >= 30 && x < 50 && y < 90) {
                    r = 32; g = 48; b = 74;
                }
            }

            /* Color calibration disc */
            int32_t dx = x - 92, dy = y - 42;
            if (dx * dx + dy * dy <= 22 * 22) {
                r = 228 - ((dx + 22) << 1);
                g = 90 + ((dy + 22) * 3);
                b = 64 + ((dx * dx + dy * dy) >> 2);
            }

            /* High-contrast fine checkerboard patch */
            if (x >= 76 && x < 116 && y >= 82 && y < 116) {
                int32_t chk = (((x >> 2) ^ (y >> 2)) & 1) ? 1 : 0;
                r = chk ? 235 : 28;
                g = chk ? 230 : 34;
                b = chk ? 218 : 42;
            }

            if (r < 0) r = 0; if (r > 255) r = 255;
            if (g < 0) g = 0; if (g > 255) g = 255;
            if (b < 0) b = 0; if (b > 255) b = 255;

            size_t idx = ((size_t)y * (size_t)JXL_IMG_W + (size_t)x) * 3u;
            rgb[idx + 0] = (uint8_t)r;
            rgb[idx + 1] = (uint8_t)g;
            rgb[idx + 2] = (uint8_t)b;
        }
    }
}

/*
 * Run a complete JPEG XL Modular encode -> rANS Alias -> decode round-trip
 * at the given quantization step (1 = mathematically lossless, >1 = near-lossless).
 */
static uint64_t run_jxl_modular_roundtrip(const uint8_t *orig_rgb, int32_t quant_step,
                                          uint8_t *recon_rgb, uint32_t *out_max_err,
                                          size_t *out_comp_bytes) {
    JxlImage enc_img;
    jxl_image_init_rgb(&enc_img, orig_rgb, JXL_IMG_W, JXL_IMG_H);

    /* 1. Reversible YCoCg-R color transform + 3-level multi-resolution Squeeze */
    jxl_rct_ycocg_forward(&enc_img);
    jxl_squeeze_pyramid_forward(&enc_img, 3);
    uint32_t squeeze_digest = jxl_channel_simd_checksum(&enc_img);

    /* 2. Train data-driven Meta-Adaptive (MA) decision tree on squeezed pyramid */
    MATree tree;
    ma_tree_train(&enc_img, &tree);

    /* 3. Predict pixels with MA tree + Self-Correcting WP & tokenize via Hybrid-Uint */
    CodedSym *enc_syms = (CodedSym *)glorp_malloc((size_t)IMG_RGB_BYTES * sizeof(CodedSym));
    size_t sym_count = 0;
    ma_encode_image(&enc_img, &tree, quant_step, enc_syms, &sym_count);

    /* 4. Compress token stream via 12-bit rANS + Vose Alias Tables */
    JxlBitstream bs;
    jxl_rans_encode(enc_syms, sym_count, tree.num_contexts, &bs);
    *out_comp_bytes = bs.rans_word_len * sizeof(uint16_t) + bs.raw_byte_len;

    /* 5. Decode token stream using O(1) Vose Alias Table rANS decoder */
    CodedSym *dec_syms = (CodedSym *)glorp_malloc(sym_count * sizeof(CodedSym));
    for (size_t i = 0; i < sym_count; i++) dec_syms[i].ctx = enc_syms[i].ctx;
    jxl_rans_decode(&bs, dec_syms);

    /* 6. Reconstruct empty pyramid channels with exact squeezed geometry */
    JxlImage dec_img;
    dec_img.num_ch = enc_img.num_ch;
    dec_img.num_steps = enc_img.num_steps;
    for (int32_t s = 0; s < enc_img.num_steps; s++) dec_img.steps[s] = enc_img.steps[s];
    for (int32_t c = 0; c < enc_img.num_ch; c++) {
        dec_img.ch[c].w = enc_img.ch[c].w;
        dec_img.ch[c].h = enc_img.ch[c].h;
        dec_img.ch[c].level = enc_img.ch[c].level;
        dec_img.ch[c].orig_c = enc_img.ch[c].orig_c;
        dec_img.ch[c].data = (int32_t *)glorp_calloc(
            (size_t)dec_img.ch[c].w * (size_t)dec_img.ch[c].h, sizeof(int32_t));
    }

    /* 7. Inverse MA/WP prediction -> Inverse Squeeze -> Inverse YCoCg-R -> RGB */
    ma_decode_image(&dec_img, &tree, quant_step, dec_syms, sym_count);
    jxl_squeeze_pyramid_inverse(&dec_img);
    jxl_rct_ycocg_inverse(&dec_img);
    jxl_image_extract_rgb(&dec_img, recon_rgb);

    /* 8. Verify reconstruction fidelity */
    uint32_t max_err = 0;
    uint64_t sad = 0;
    for (size_t i = 0; i < IMG_RGB_BYTES; i++) {
        int32_t d = (int32_t)recon_rgb[i] - (int32_t)orig_rgb[i];
        uint32_t ad = (uint32_t)(d < 0 ? -d : d);
        if (ad > max_err) max_err = ad;
        sad += ad;
    }
    *out_max_err = max_err;

    /* 9. Real XXH64 digest over compressed bitstream, MA tree, and decoded pixels */
    uint64_t h = XXH64(recon_rgb, IMG_RGB_BYTES, 0x9E3779B97F4A7C15ULL);
    h ^= XXH64(bs.rans_words, bs.rans_word_len * sizeof(uint16_t), 0xBF58476D1CE4E5B9ULL) * 0x9E3779B97F4A7C15ULL;
    h ^= XXH64(bs.raw_bits, bs.raw_byte_len, 0x94D049BB133111EBULL) * 0xBF58476D1CE4E5B9ULL;
    h ^= XXH64(&tree, sizeof(tree), 0x517CC1B727220A95ULL) * 0x94D049BB133111EBULL;
    h ^= ((uint64_t)squeeze_digest << 32) | (uint64_t)bs.simd_analytics;
    h ^= (sad << 16) ^ ((uint64_t)max_err << 48) ^ (uint64_t)(*out_comp_bytes);
    return h;
}

uint64_t benchmark(void) {
    /* Reset deterministic bump arena for 100% idempotency across repeated calls */
    glorp_heap_reset();

    uint8_t *orig_rgb = (uint8_t *)glorp_malloc(IMG_RGB_BYTES);
    uint8_t *lossless_rgb = (uint8_t *)glorp_malloc(IMG_RGB_BYTES);
    uint8_t *nearloss_rgb = (uint8_t *)glorp_malloc(IMG_RGB_BYTES);

    synthesize_test_image(orig_rgb);

    /* Pass 1: Strictly Lossless JPEG XL Modular */
    uint32_t ll_err = 999;
    size_t ll_bytes = 0;
    uint64_t h1 = run_jxl_modular_roundtrip(orig_rgb, 1, lossless_rgb, &ll_err, &ll_bytes);

    /* Fail loudly via sentinel perturbation if lossless round-trip is not bit-exact */
    if (__builtin_expect(ll_err != 0, 0)) {
        return 0xDEAD000000000000ULL | (uint64_t)ll_err;
    }

    /* Pass 2: Near-Lossless JPEG XL Modular (quant_step = 2 on Squeeze detail subbands) */
    uint32_t nl_err = 999;
    size_t nl_bytes = 0;
    uint64_t h2 = run_jxl_modular_roundtrip(orig_rgb, 2, nearloss_rgb, &nl_err, &nl_bytes);

    if (__builtin_expect(nl_err > 16, 0)) {
        return 0xBAD0000000000000ULL | (uint64_t)nl_err;
    }

    /* Final combined XXH3-64 verification checksum */
    uint64_t summary[6] = {
        h1, h2,
        (uint64_t)IMG_PIXELS,
        (uint64_t)ll_bytes,
        (uint64_t)nl_bytes,
        ((uint64_t)ll_err << 32) | (uint64_t)nl_err
    };
    return XXH64(summary, sizeof(summary), 0x2545F4914F6CDD1DULL);
}
