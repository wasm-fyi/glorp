#include "poisson.h"
#include "glorp_shim.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline float clamp01(float x) {
    if (x < 0.0f) return 0.0f;
    if (x > 1.0f) return 1.0f;
    return x;
}

static inline float fabs_f(float x) {
    return x < 0.0f ? -x : x;
}

void synthesize_clone_scene(uint32_t scene_id, PoissonWorkspace *ws, CloneMode *out_mode) {
    for (int y = 0; y < IMG_H; ++y) {
        float fy = (float)y / (float)IMG_H;
        for (int x = 0; x < IMG_W; ++x) {
            float fx = (float)x / (float)IMG_W;
            int idx = y * IMG_W + x;

            float tr = 0.0f, tg = 0.0f, tb = 0.0f;
            float sr = 0.0f, sg = 0.0f, sb = 0.0f;
            uint8_t m = 0;

            if (scene_id == 0) {
                /* Scene 0: Sunset cloudscape target + textured moon/nebula emblem source (Normal Clone) */
                *out_mode = CLONE_NORMAL;
                float n1 = stb_perlin_fbm_noise3(fx * 4.5f, fy * 4.5f, 0.35f, 2.0f, 0.5f, 4);
                float cloud = clamp01(0.5f + 0.5f * n1);
                tr = clamp01(0.18f + 0.55f * (1.0f - fy) + 0.25f * cloud);
                tg = clamp01(0.14f + 0.36f * (1.0f - fy) + 0.20f * cloud);
                tb = clamp01(0.32f + 0.35f * fy + 0.15f * cloud);

                /* Source patch has a cool blue-silver palette and sharp ridge craters */
                float crater = stb_perlin_ridge_noise3(fx * 9.0f, fy * 9.0f, 1.7f, 2.1f, 0.5f, 1.0f, 4);
                float dx = fx - 0.52f;
                float dy = fy - 0.44f;
                float r2 = dx * dx + dy * dy;
                sr = clamp01(0.22f + 0.45f * crater + 0.15f * (1.0f - r2 * 8.0f));
                sg = clamp01(0.28f + 0.48f * crater + 0.12f * fx);
                sb = clamp01(0.45f + 0.42f * crater + 0.10f * fy);

                /* Star-modulated ellipse mask inside border */
                float angle_approx = (dx * dx - dy * dy) / (r2 + 1e-4f);
                float rad_limit = 0.26f + 0.035f * angle_approx;
                if (x >= 4 && x < IMG_W - 4 && y >= 4 && y < IMG_H - 4) {
                    if (r2 < rad_limit * rad_limit) m = 1;
                }
            } else if (scene_id == 1) {
                /* Scene 1: Rough stone wall target + carved relief emblem (Mixed Gradient Clone) */
                *out_mode = CLONE_MIXED;
                float stone = stb_perlin_turbulence_noise3(fx * 10.0f, fy * 10.0f, 2.1f, 2.0f, 0.55f, 4);
                float mortar = ((y % 16) == 0 || ((x + ((y / 16) & 1) * 16) % 32) == 0) ? -0.14f : 0.0f;
                tr = clamp01(0.42f + 0.22f * stone + mortar);
                tg = clamp01(0.40f + 0.20f * stone + mortar);
                tb = clamp01(0.36f + 0.18f * stone + mortar);

                /* High-contrast geometric emblem on flat bright background -> Mixed keeps wall cracks */
                float dx = fx - 0.50f;
                float dy = fy - 0.50f;
                float ring = fabs_f(dx) + fabs_f(dy);
                bool in_glyph = (ring > 0.08f && ring < 0.20f) || (dx * dx + dy * dy < 0.0045f);
                if (in_glyph) {
                    sr = 0.85f; sg = 0.24f; sb = 0.18f;
                } else {
                    sr = 0.72f; sg = 0.72f; sb = 0.72f;
                }

                if (x >= 6 && x < IMG_W - 6 && y >= 6 && y < IMG_H - 6) {
                    /* Crescent-cut rounded box mask */
                    bool in_box = (fx > 0.22f && fx < 0.78f && fy > 0.22f && fy < 0.78f);
                    bool cutout = ((fx - 0.76f) * (fx - 0.76f) + (fy - 0.24f) * (fy - 0.24f)) < 0.025f;
                    if (in_box && !cutout) m = 1;
                }
            } else {
                /* Scene 2: Ocean caustic water target + tinted island crest (Tinted Gradient Clone) */
                *out_mode = CLONE_TINTED;
                float wave = stb_perlin_fbm_noise3(fx * 6.5f, fy * 8.0f, 4.4f, 2.0f, 0.5f, 4);
                tr = clamp01(0.08f + 0.18f * wave + 0.12f * fy);
                tg = clamp01(0.32f + 0.30f * wave + 0.10f * fx);
                tb = clamp01(0.55f + 0.32f * wave);

                float crest = stb_perlin_ridge_noise3(fx * 7.5f, fy * 7.5f, 5.2f, 2.0f, 0.5f, 1.0f, 4);
                sr = clamp01(0.35f + 0.50f * crest);
                sg = clamp01(0.42f + 0.38f * crest);
                sb = clamp01(0.28f + 0.22f * crest);

                float dx = fx - 0.48f;
                float dy = fy - 0.52f;
                if (x >= 4 && x < IMG_W - 4 && y >= 4 && y < IMG_H - 4) {
                    if ((dx * dx * 0.8f + dy * dy * 1.25f) < 0.075f) m = 1;
                }
            }

            ws->target.ch[0][idx] = tr;
            ws->target.ch[1][idx] = tg;
            ws->target.ch[2][idx] = tb;

            ws->source.ch[0][idx] = sr;
            ws->source.ch[1][idx] = sg;
            ws->source.ch[2][idx] = sb;

            ws->mask[idx] = m;
        }
    }
}
