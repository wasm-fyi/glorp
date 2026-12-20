#include "hough.h"
#include <math.h>

void build_trig_lut(HoughTrigLUT *lut) {
    for (int t = 0; t < THETA_BINS; t++) {
        double rad = ((double)t) * (M_PI / 180.0);
        double c = cos(rad) * 16384.0;
        double s = sin(rad) * 16384.0;
        lut->cos_q14[t] = (int16_t)(c >= 0.0 ? (c + 0.5) : (c - 0.5));
        lut->sin_q14[t] = (int16_t)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    }
}

static void insert_line_peak(LinePeak *peaks, int *count, int max_peaks, LinePeak cand) {
    int n = *count;
    int pos = n;
    for (int i = 0; i < n; i++) {
        if (cand.votes > peaks[i].votes) {
            pos = i;
            break;
        }
    }
    if (pos >= max_peaks) return;
    int limit = n < max_peaks ? n : max_peaks - 1;
    for (int i = limit; i > pos; i--) {
        peaks[i] = peaks[i - 1];
    }
    peaks[pos] = cand;
    if (n < max_peaks) (*count)++;
}

int hough_lines(
    const EdgeMap *edges,
    const HoughTrigLUT *lut,
    uint16_t min_votes,
    LinePeak *peaks,
    int max_peaks,
    uint64_t *accum_energy
) {
    int w = edges->w;
    int h = edges->h;
    int diag = (int)(sqrt((double)(w * w + h * h)) + 1.0);
    int rho_bins = 2 * diag + 1;

    uint16_t *acc = (uint16_t *)glorp_calloc((size_t)(rho_bins * THETA_BINS), sizeof(uint16_t));
    if (!acc) return 0;

    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            int idx = y * w + x;
            if (!edges->is_edge[idx]) continue;

            for (int t = 0; t < THETA_BINS; t++) {
                int32_t r_q14 = (int32_t)x * (int32_t)lut->cos_q14[t] +
                                (int32_t)y * (int32_t)lut->sin_q14[t];
                int rho = (r_q14 >= 0 ? (r_q14 + 8192) >> 14 : -((-r_q14 + 8192) >> 14)) + diag;
                if (rho >= 0 && rho < rho_bins) {
                    acc[rho * THETA_BINS + t]++;
                }
            }
        }
    }

    uint64_t energy = 0;
    int peak_count = 0;

    // 5x5 Non-Maximum Suppression across (rho, theta)
    for (int r = 2; r < rho_bins - 2; r++) {
        for (int t = 0; t < THETA_BINS; t++) {
            uint16_t v = acc[r * THETA_BINS + t];
            if (v > 0) energy += (uint64_t)v * (uint64_t)v;
            if (v < min_votes) continue;

            int is_max = 1;
            for (int dr = -2; dr <= 2 && is_max; dr++) {
                for (int dt = -2; dt <= 2; dt++) {
                    if (dr == 0 && dt == 0) continue;
                    int tt = (t + dt + THETA_BINS) % THETA_BINS;
                    uint16_t nb = acc[(r + dr) * THETA_BINS + tt];
                    if (nb > v || (nb == v && (dr < 0 || (dr == 0 && dt < 0)))) {
                        is_max = 0;
                        break;
                    }
                }
            }
            if (is_max) {
                LinePeak lp;
                lp.rho = (int16_t)(r - diag);
                lp.theta_deg = (int16_t)t;
                lp.votes = v;
                insert_line_peak(peaks, &peak_count, max_peaks, lp);
            }
        }
    }

    *accum_energy = energy;
    glorp_free(acc);
    return peak_count;
}

static void insert_circle_peak(CirclePeak *peaks, int *count, int max_peaks, CirclePeak cand) {
    int n = *count;
    int pos = n;
    for (int i = 0; i < n; i++) {
        if (cand.votes > peaks[i].votes) {
            pos = i;
            break;
        }
    }
    if (pos >= max_peaks) return;
    int limit = n < max_peaks ? n : max_peaks - 1;
    for (int i = limit; i > pos; i--) {
        peaks[i] = peaks[i - 1];
    }
    peaks[pos] = cand;
    if (n < max_peaks) (*count)++;
}

int hough_circles_gradient(
    const EdgeMap *edges,
    int r_min,
    int r_max,
    uint16_t min_votes,
    CirclePeak *peaks,
    int max_peaks,
    uint64_t *accum_energy
) {
    int w = edges->w;
    int h = edges->h;
    int r_count = r_max - r_min + 1;
    if (r_count <= 0) return 0;

    size_t plane = (size_t)(w * h);
    uint16_t *acc = (uint16_t *)glorp_calloc((size_t)r_count * plane, sizeof(uint16_t));
    if (!acc) return 0;

    // Gradient-directed circle voting along both +grad and -grad rays
    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            int idx = y * w + x;
            if (!edges->is_edge[idx]) continue;

            int32_t gx = edges->grads[idx].gx;
            int32_t gy = edges->grads[idx].gy;
            int32_t mag = edges->grads[idx].mag;
            if (mag == 0) continue;

            // Normalized direction in Q14 fixed point
            int32_t ux_q14 = (gx * 16384) / mag;
            int32_t uy_q14 = (gy * 16384) / mag;

            for (int ri = 0; ri < r_count; ri++) {
                int r = r_min + ri;
                int32_t dx = (r * ux_q14 + (ux_q14 >= 0 ? 8192 : -8192)) / 16384;
                int32_t dy = (r * uy_q14 + (uy_q14 >= 0 ? 8192 : -8192)) / 16384;
                uint16_t *rplane = acc + (size_t)ri * plane;

                int cx1 = x + dx;
                int cy1 = y + dy;
                if (cx1 >= 0 && cx1 < w && cy1 >= 0 && cy1 < h) {
                    rplane[cy1 * w + cx1]++;
                }
                int cx2 = x - dx;
                int cy2 = y - dy;
                if (cx2 >= 0 && cx2 < w && cy2 >= 0 && cy2 < h) {
                    rplane[cy2 * w + cx2]++;
                }
            }
        }
    }

    uint64_t energy = 0;
    int peak_count = 0;

    // 3D NMS across (r, y, x) with radius +/-2 and spatial +/-4
    for (int ri = 0; ri < r_count; ri++) {
        uint16_t *rplane = acc + (size_t)ri * plane;
        for (int y = 4; y < h - 4; y++) {
            for (int x = 4; x < w - 4; x++) {
                uint16_t v = rplane[y * w + x];
                if (v > 0) energy += (uint64_t)v * (uint64_t)v;
                if (v < min_votes) continue;

                int is_max = 1;
                for (int dr = -2; dr <= 2 && is_max; dr++) {
                    int nr = ri + dr;
                    if (nr < 0 || nr >= r_count) continue;
                    uint16_t *nplane = acc + (size_t)nr * plane;
                    for (int dy = -4; dy <= 4 && is_max; dy++) {
                        for (int dx = -4; dx <= 4; dx++) {
                            if (dr == 0 && dy == 0 && dx == 0) continue;
                            uint16_t nb = nplane[(y + dy) * w + (x + dx)];
                            if (nb > v || (nb == v && (dr < 0 || (dr == 0 && (dy < 0 || (dy == 0 && dx < 0)))))) {
                                is_max = 0;
                                break;
                            }
                        }
                    }
                }
                if (is_max) {
                    CirclePeak cp;
                    cp.cx = (int16_t)x;
                    cp.cy = (int16_t)y;
                    cp.r = (int16_t)(r_min + ri);
                    cp.votes = v;
                    insert_circle_peak(peaks, &peak_count, max_peaks, cp);
                }
            }
        }
    }

    *accum_energy = energy;
    glorp_free(acc);
    return peak_count;
}
