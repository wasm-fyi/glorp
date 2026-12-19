#include "rotsprite.h"
#include "glorp_shim.h"
#include <math.h>

static inline uint32_t sample_8x_nearest(const Sprite *up, int ix, int iy) {
    if (ix < 0 || iy < 0 || ix >= up->width || iy >= up->height) {
        return 0u;
    }
    return up->pixels[iy * up->width + ix];
}

static uint32_t sample_8x_majority(const Sprite *up, int cx, int cy) {
    uint32_t candidates[9];
    int counts[9];
    int n = 0;

    for (int oy = -1; oy <= 1; oy++) {
        for (int ox = -1; ox <= 1; ox++) {
            uint32_t col = sample_8x_nearest(up, cx + ox, cy + oy);
            int weight = (ox == 0 && oy == 0) ? 2 : 1;
            int found = 0;
            for (int i = 0; i < n; i++) {
                if (candidates[i] == col) {
                    counts[i] += weight;
                    found = 1;
                    break;
                }
            }
            if (!found) {
                candidates[n] = col;
                counts[n] = weight;
                n++;
            }
        }
    }

    uint32_t best_col = candidates[0];
    int best_cnt = counts[0];
    for (int i = 1; i < n; i++) {
        if (counts[i] > best_cnt) {
            best_cnt = counts[i];
            best_col = candidates[i];
        }
    }
    return best_col;
}

Sprite rotsprite_rotate(const Sprite *src, double angle_rad, uint32_t color_thresh, int majority_clean) {
    Sprite dst = {0, 0, NULL};
    if (!src || !src->pixels || src->width <= 0 || src->height <= 0) {
        return dst;
    }

    Sprite up = scale8x_epx(src, color_thresh);
    if (!up.pixels) return dst;

    double c = cos(angle_rad);
    double s = sin(angle_rad);
    double ac = fabs(c);
    double as = fabs(s);

    int dst_w = (int)ceil((double)src->width * ac + (double)src->height * as);
    int dst_h = (int)ceil((double)src->width * as + (double)src->height * ac);
    if (dst_w < 1) dst_w = 1;
    if (dst_h < 1) dst_h = 1;

    dst.width = dst_w;
    dst.height = dst_h;
    dst.pixels = (uint32_t *)glorp_malloc((size_t)dst_w * (size_t)dst_h * sizeof(uint32_t));
    if (!dst.pixels) {
        glorp_free(up.pixels);
        dst.width = 0;
        dst.height = 0;
        return dst;
    }

    double cx_dst = 0.5 * (double)dst_w;
    double cy_dst = 0.5 * (double)dst_h;
    double cx_up = 0.5 * (double)up.width;
    double cy_up = 0.5 * (double)up.height;

    /* Inverse rotation from destination pixel centers into 8x upscaled space */
    for (int dy = 0; dy < dst_h; dy++) {
        double py = ((double)dy + 0.5 - cy_dst) * 8.0;
        uint32_t *out_row = dst.pixels + dy * dst_w;
        for (int dx = 0; dx < dst_w; dx++) {
            double px = ((double)dx + 0.5 - cx_dst) * 8.0;
            double ux = cx_up + px * c + py * s;
            double uy = cy_up - px * s + py * c;
            int ix = (int)floor(ux);
            int iy = (int)floor(uy);
            if (majority_clean) {
                out_row[dx] = sample_8x_majority(&up, ix, iy);
            } else {
                out_row[dx] = sample_8x_nearest(&up, ix, iy);
            }
        }
    }

    glorp_free(up.pixels);
    return dst;
}
