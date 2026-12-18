#include "hough.h"
#include <math.h>

static void clear_img(uint8_t *img, int w, int h, uint8_t bg) {
    int n = w * h;
    for (int i = 0; i < n; i++) img[i] = bg;
}

static void draw_thick_line(uint8_t *img, int w, int h, int x0, int y0, int x1, int y1, uint8_t val) {
    int dx = x1 - x0;
    int dy = y1 - y0;
    int steps = (dx < 0 ? -dx : dx);
    int ady = (dy < 0 ? -dy : dy);
    if (ady > steps) steps = ady;
    if (steps == 0) return;

    for (int i = 0; i <= steps; i++) {
        int x = x0 + (dx * i) / steps;
        int y = y0 + (dy * i) / steps;
        for (int oy = -1; oy <= 1; oy++) {
            for (int ox = -1; ox <= 1; ox++) {
                int px = x + ox;
                int py = y + oy;
                if (px >= 0 && px < w && py >= 0 && py < h) {
                    int amp = (ox == 0 && oy == 0) ? val : (val * 2 / 3);
                    if (amp > img[py * w + px]) img[py * w + px] = (uint8_t)amp;
                }
            }
        }
    }
}

static void draw_ring(uint8_t *img, int w, int h, int cx, int cy, int r, uint8_t val) {
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int dx = x - cx;
            int dy = y - cy;
            double dist = sqrt((double)(dx * dx + dy * dy));
            double diff = fabs(dist - (double)r);
            if (diff < 1.6) {
                int v = (int)((double)val * (1.0 - diff / 1.8));
                if (v > img[y * w + x]) img[y * w + x] = (uint8_t)v;
            }
        }
    }
}

void gen_line_kat_scene(uint8_t *img, int w, int h) {
    clear_img(img, w, h, 20);
    // Crisp 45-degree diagonal (x + y = 96 -> theta=45 deg) and horizontal line y=28 (theta=90 deg)
    draw_thick_line(img, w, h, 10, 86, 86, 10, 235);
    draw_thick_line(img, w, h, 8, 28, 88, 28, 225);
}

void gen_circle_kat_scene(uint8_t *img, int w, int h) {
    clear_img(img, w, h, 18);
    // Concentric circles centered at (48, 48) with radii 16 and 28
    draw_ring(img, w, h, 48, 48, 16, 230);
    draw_ring(img, w, h, 48, 48, 28, 230);
}

void gen_mixed_scene(uint8_t *img, int w, int h, uint32_t round) {
    uint64_t rng = 0x9E3779B97F4A7C15ULL ^ ((uint64_t)round * 0xBF58476D1CE4E5B9ULL);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            uint64_t r = glorp_splitmix64(&rng);
            img[y * w + x] = (uint8_t)(16 + (r & 15));
        }
    }

    int off = (int)(round * 5u) % 12;
    draw_thick_line(img, w, h, 8 + off, 12, w - 10, h - 14 - off, 225);
    draw_thick_line(img, w, h, 14, h - 12 - off, w - 12 - off, 16, 215);
    draw_thick_line(img, w, h, 20 + off, 8, 20 + off, h - 8, 210);

    int cx = 44 + (int)(round % 3) * 4;
    int cy = 46 + (int)((round + 1) % 3) * 3;
    draw_ring(img, w, h, cx, cy, 14 + (int)(round & 1), 235);
    draw_ring(img, w, h, cx, cy, 26 + (int)(round & 3), 230);
}
