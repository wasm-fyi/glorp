#include "matting.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static RgbImageD alloc_rgb_image(int w, int h) {
    RgbImageD img;
    img.width = w;
    img.height = h;
    size_t n = (size_t)w * (size_t)h;
    img.r = (double *)glorp_calloc(n, sizeof(double));
    img.g = (double *)glorp_calloc(n, sizeof(double));
    img.b = (double *)glorp_calloc(n, sizeof(double));
    return img;
}

/* Synthesizes a realistic 96x96 composite image with natural Perlin foreground/background
 * textures, soft wispy translucent alpha matte, and a sparse user scribble trimap. */
void matting_build_scene(MattingProblem *prob) {
    prob->img = alloc_rgb_image(MAT_W, MAT_H);
    prob->trimap = (uint8_t *)glorp_calloc(MAT_N, sizeof(uint8_t));
    prob->gt_alpha = (double *)glorp_calloc(MAT_N, sizeof(double));
    prob->rhs = (double *)glorp_calloc(MAT_N, sizeof(double));
    prob->alpha = (double *)glorp_calloc(MAT_N, sizeof(double));
    prob->unknown_count = 0;
    prob->fg_count = 0;
    prob->bg_count = 0;

    const double cx = (double)MAT_W * 0.5;
    const double cy = (double)MAT_H * 0.5;

    for (int y = 0; y < MAT_H; y++) {
        double fy = (double)y / (double)MAT_H;
        for (int x = 0; x < MAT_W; x++) {
            double fx = (double)x / (double)MAT_W;
            size_t idx = (size_t)y * MAT_W + (size_t)x;

            /* Warm textured foreground (amber/crimson/gold botanical subject) */
            float fn1 = stb_perlin_fbm_noise3((float)(fx * 6.5), (float)(fy * 6.5), 0.4f, 2.0f, 0.5f, 3);
            float fn2 = stb_perlin_noise3((float)(fx * 14.0), (float)(fy * 14.0), 1.9f, 0, 0, 0);
            double fr = mat_clampd(0.76 + 0.16 * fn1 + 0.06 * fn2, 0.05, 0.98);
            double fg = mat_clampd(0.38 + 0.18 * fn1 - 0.05 * fn2, 0.05, 0.95);
            double fb = mat_clampd(0.18 + 0.10 * fn2 + 0.08 * fy, 0.03, 0.85);

            /* Cool textured background (deep teal/slate sky & foliage) */
            float bn1 = stb_perlin_fbm_noise3((float)(fx * 5.0), (float)(fy * 5.0), 3.1f, 2.0f, 0.5f, 3);
            float bn2 = stb_perlin_ridge_noise3((float)(fx * 9.0), (float)(fy * 9.0), 0.8f, 2.0f, 0.5f, 1.0f, 2);
            double br = mat_clampd(0.12 + 0.14 * bn2 + 0.08 * fx, 0.02, 0.85);
            double bg = mat_clampd(0.32 + 0.18 * bn1 + 0.12 * fy, 0.05, 0.92);
            double bb = mat_clampd(0.58 + 0.22 * bn1 - 0.10 * bn2, 0.08, 0.98);

            /* Organic feathered silhouette with wispy fur/hair boundary */
            double dx = ((double)x - cx) / 28.0;
            double dy = ((double)y - cy) / 24.0;
            double ang = atan2(dy, dx);
            double r = sqrt(dx * dx + dy * dy);
            double wobble = 0.16 * sin(ang * 5.0 + 0.4) + 0.09 * cos(ang * 9.0 - 0.7);
            float wisp = stb_perlin_noise3((float)(fx * 18.0), (float)(fy * 18.0), 5.2f, 0, 0, 0);
            double dist = r - (0.88 + wobble + 0.08 * (double)wisp);

            /* Soft transition band across dist in [-0.22, +0.22] */
            double alpha;
            if (dist <= -0.22) {
                alpha = 1.0;
            } else if (dist >= 0.22) {
                alpha = 0.0;
            } else {
                double t = (0.22 - dist) / 0.44;
                /* Smoothstep + fine wispy modulation */
                alpha = mat_clampd(t * t * (3.0 - 2.0 * t) + 0.08 * (double)wisp * t * (1.0 - t), 0.0, 1.0);
            }

            /* Semi-transparent diagonal veil lobe extending toward lower-right */
            double vx = ((double)x - (cx + 18.0)) / 15.0;
            double vy = ((double)y - (cy + 14.0)) / 12.0;
            double vr2 = vx * vx + vy * vy;
            if (vr2 < 1.0) {
                double veil = 0.55 * (1.0 - vr2) * (1.0 - vr2);
                if (veil > alpha) alpha = veil;
            }

            prob->gt_alpha[idx] = alpha;

            /* Composite I = alpha * F + (1 - alpha) * B */
            prob->img.r[idx] = alpha * fr + (1.0 - alpha) * br;
            prob->img.g[idx] = alpha * fg + (1.0 - alpha) * bg;
            prob->img.b[idx] = alpha * fb + (1.0 - alpha) * bb;

            /* Construct realistic user trimap: definite FG core, definite BG exterior, wide unknown band */
            if (dist < -0.34 && vr2 >= 1.0) {
                prob->trimap[idx] = TRIMAP_FG;
                prob->fg_count++;
            } else if (dist > 0.36 && vr2 > 1.25) {
                prob->trimap[idx] = TRIMAP_BG;
                prob->bg_count++;
            } else {
                prob->trimap[idx] = TRIMAP_UNKNOWN;
                prob->unknown_count++;
            }
        }
    }
}
