#include "hough.h"
#include <math.h>

void compute_sobel_edges(const uint8_t *img, int w, int h, EdgeMap *out, uint16_t edge_thresh) {
    out->w = w;
    out->h = h;
    out->edge_count = 0;

    int total = w * h;
    for (int i = 0; i < total; i++) {
        out->grads[i].gx = 0;
        out->grads[i].gy = 0;
        out->grads[i].mag = 0;
        out->is_edge[i] = 0;
    }

    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            int p00 = img[(y - 1) * w + (x - 1)];
            int p01 = img[(y - 1) * w + x];
            int p02 = img[(y - 1) * w + (x + 1)];
            int p10 = img[y * w + (x - 1)];
            int p12 = img[y * w + (x + 1)];
            int p20 = img[(y + 1) * w + (x - 1)];
            int p21 = img[(y + 1) * w + x];
            int p22 = img[(y + 1) * w + (x + 1)];

            int gx = (-p00 + p02) + 2 * (-p10 + p12) + (-p20 + p22);
            int gy = (-p00 - 2 * p01 - p02) + (p20 + 2 * p21 + p22);

            uint32_t mag2 = (uint32_t)(gx * gx + gy * gy);
            uint16_t mag = (uint16_t)(sqrt((double)mag2) + 0.5);

            int idx = y * w + x;
            out->grads[idx].gx = (int16_t)gx;
            out->grads[idx].gy = (int16_t)gy;
            out->grads[idx].mag = mag;
            if (mag >= edge_thresh) {
                out->is_edge[idx] = 1;
                out->edge_count++;
            }
        }
    }
}
