#include "llf.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "xxhash.h"

static float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static void synthesize_hdr_scene(FloatImage *hdr_r, FloatImage *hdr_g, FloatImage *hdr_b, int w, int h) {
    for (int y = 0; y < h; y++) {
        float fy = (float)y / (float)h;
        for (int x = 0; x < w; x++) {
            float fx = (float)x / (float)w;
            int idx = y * w + x;

            float sky_grad = expf(3.2f * (1.0f - fy)) * 1.4f;
            float cloud = stb_perlin_fbm_noise3(fx * 5.0f, fy * 4.0f, 0.35f, 2.0f, 0.5f, 4);
            float r = sky_grad * (0.95f + 0.25f * cloud);
            float g = sky_grad * (0.72f + 0.22f * cloud);
            float b = sky_grad * (0.55f + 0.28f * cloud);

            /* Bright solar disc (HDR highlight ~ 40.0) */
            float dx = (float)(x - (w * 3) / 4);
            float dy = (float)(y - h / 4);
            float dist2 = dx * dx + dy * dy;
            if (dist2 < 196.0f) {
                float glow = expf(-dist2 / 72.0f);
                r += 38.0f * glow;
                g += 33.0f * glow;
                b += 24.0f * glow;
            }

            /* Dark foreground mountain/building silhouette with fine micro-texture */
            float ridge = 0.52f + 0.14f * stb_perlin_ridge_noise3(fx * 3.2f, 0.4f, 1.1f, 2.0f, 0.5f, 1.0f, 3);
            if (fy > ridge) {
                float rock = stb_perlin_fbm_noise3(fx * 18.0f, fy * 18.0f, 2.3f, 2.1f, 0.55f, 4);
                float base = 0.035f + 0.025f * rock;
                r = base * 0.90f;
                g = base * 1.05f;
                b = base * 1.15f;

                /* Warm illuminated window grid inside dark silhouette */
                int wx = x % 14;
                int wy = y % 16;
                if (x > 20 && x < w - 20 && y > (int)(h * 0.68f) && wx >= 4 && wx <= 9 && wy >= 4 && wy <= 10) {
                    float flicker = 0.7f + 0.6f * stb_perlin_noise3(fx * 23.0f, fy * 23.0f, 0.7f, 0, 0, 0);
                    r = 6.5f * flicker;
                    g = 4.2f * flicker;
                    b = 1.6f * flicker;
                }
            }

            hdr_r->data[idx] = r < 0.005f ? 0.005f : r;
            hdr_g->data[idx] = g < 0.005f ? 0.005f : g;
            hdr_b->data[idx] = b < 0.005f ? 0.005f : b;
        }
    }
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    const int W = 128;
    const int H = 128;
    const int N = W * H;

    FloatImage hdr_r = llf_alloc_image(W, H);
    FloatImage hdr_g = llf_alloc_image(W, H);
    FloatImage hdr_b = llf_alloc_image(W, H);
    synthesize_hdr_scene(&hdr_r, &hdr_g, &hdr_b, W, H);

    FloatImage log_luma = llf_alloc_image(W, H);
    FloatImage luma_in = llf_alloc_image(W, H);
    float log_min = 1e9f, log_max = -1e9f;

    for (int i = 0; i < N; i++) {
        float lum = 0.2126f * hdr_r.data[i] + 0.7152f * hdr_g.data[i] + 0.0722f * hdr_b.data[i];
        if (lum < 1e-4f) lum = 1e-4f;
        luma_in.data[i] = lum;
        float ll = logf(lum);
        log_luma.data[i] = ll;
        if (ll < log_min) log_min = ll;
        if (ll > log_max) log_max = ll;
    }

    /* Normalize log-luma to [0, 1] for scale-invariant LLF remapping */
    float inv_span = 1.0f / (log_max - log_min + 1e-6f);
    for (int i = 0; i < N; i++) {
        log_luma.data[i] = (log_luma.data[i] - log_min) * inv_span;
    }

    FloatImage out_norm = llf_alloc_image(W, H);
    LlfParams params;
    params.alpha = 0.35f;
    params.beta = 0.48f;
    params.sigma_r = 0.14f;
    params.num_samples = LLF_SAMPLES;

    LlfStats stats;
    llf_apply_fast(&log_luma, &out_norm, &params, &stats);

    /* Self-check: dynamic range compressed while local micro-contrast boosted, minimal halo */
    if (!(stats.output_dr < stats.input_dr && stats.mean_local_contrast_out > stats.mean_local_contrast_in * 1.05f)) {
        return 0xDEAD0001ULL;
    }

    /* Reconstruct display-referred sRGB8 preserving color saturation */
    uint8_t *srgb = (uint8_t *)glorp_malloc((size_t)N * 3);
    const float sat = 0.82f;
    const float inv_gamma = 1.0f / 2.2f;
    for (int i = 0; i < N; i++) {
        float lin_out = clampf(out_norm.data[i], 0.0f, 1.0f);
        float lum_old = luma_in.data[i];
        float rr = powf(hdr_r.data[i] / lum_old, sat) * lin_out;
        float gg = powf(hdr_g.data[i] / lum_old, sat) * lin_out;
        float bb = powf(hdr_b.data[i] / lum_old, sat) * lin_out;

        srgb[i * 3 + 0] = (uint8_t)(clampf(powf(clampf(rr, 0.0f, 1.0f), inv_gamma), 0.0f, 1.0f) * 255.0f + 0.5f);
        srgb[i * 3 + 1] = (uint8_t)(clampf(powf(clampf(gg, 0.0f, 1.0f), inv_gamma), 0.0f, 1.0f) * 255.0f + 0.5f);
        srgb[i * 3 + 2] = (uint8_t)(clampf(powf(clampf(bb, 0.0f, 1.0f), inv_gamma), 0.0f, 1.0f) * 255.0f + 0.5f);
    }

    uint64_t h_img = XXH64(srgb, (size_t)N * 3, 0x4C4C465F484452ULL);
    uint64_t summary[5];
    summary[0] = h_img;
    summary[1] = (uint64_t)(stats.input_dr * 10000.0f);
    summary[2] = (uint64_t)(stats.output_dr * 10000.0f);
    summary[3] = (uint64_t)(stats.mean_local_contrast_out * 100000.0f);
    summary[4] = (uint64_t)(stats.halo_overshoot * 100000.0f);

    return XXH64(summary, sizeof(summary), 0xCAFEBABE12345678ULL);
}
