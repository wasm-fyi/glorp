#include "rgss.h"
#include "glorp_shim.h"
#include <string.h>

/*
 * 4x4 Rotated Grid Super-Sampling (RGSS) sample table on a 16x16 sub-pixel grid.
 * Indexed by sub-row sy in 0..15, each entry gives the unique X sub-offset sx in 0..15.
 * Mapping: for i,j in 0..3: sx = 4*i + j, sy = 4*j + (3 - i).
 * Sorting by sy yields an exact bijection (Latin Hypercube / N-rooks 4x4 rotated grid).
 */
static const uint8_t RGSS_SX_FOR_SY[16] = {
    12, 8, 4, 0,
    13, 9, 5, 1,
    14, 10, 6, 2,
    15, 11, 7, 3
};

typedef struct {
    double y_top;
    double y_bot;
    double x_at_top;
    double inv_slope;
    int8_t dir; // +1 downward, -1 upward
} Edge;

typedef struct {
    double x;
    int8_t dir;
} Crossing;

static double fsqrt_nr(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 8; i++) g = 0.5 * (g + x / g);
    return g;
}

RgssCanvas *rgss_create(uint32_t w, uint32_t h) {
    RgssCanvas *c = (RgssCanvas *)glorp_calloc(1, sizeof(RgssCanvas));
    c->width = w;
    c->height = h;
    c->rgba = (uint32_t *)glorp_calloc((size_t)w * h, sizeof(uint32_t));
    c->cov_masks = (uint16_t *)glorp_calloc((size_t)w * h, sizeof(uint16_t));

    for (uint32_t i = 0; i < 256; i++) {
        uint32_t v = i;
        uint8_t cnt = 0;
        while (v) {
            cnt += (uint8_t)(v & 1u);
            v >>= 1;
        }
        c->popcnt8[i] = cnt;
    }

    for (uint32_t i = 0; i < 256; i++) {
        double u = (double)i / 255.0;
        double lin = u <= 0.04045 ? (u / 12.92) : (u * u * fsqrt_nr(fsqrt_nr(u)));
        uint32_t q = (uint32_t)(lin * 65536.0 + 0.5);
        c->srgb_to_lin[i] = q > 65536u ? 65536u : q;
    }

    for (uint32_t i = 0; i <= 4096; i++) {
        double target = (double)i / 4096.0;
        double lo = 0.0, hi = 1.0;
        for (int it = 0; it < 14; it++) {
            double mid = 0.5 * (lo + hi);
            double lin = mid <= 0.04045 ? (mid / 12.92) : (mid * mid * fsqrt_nr(fsqrt_nr(mid)));
            if (lin < target) lo = mid;
            else hi = mid;
        }
        int s = (int)(0.5 * (lo + hi) * 255.0 + 0.5);
        c->lin_to_srgb[i] = (uint8_t)(s < 0 ? 0 : (s > 255 ? 255 : s));
    }

    return c;
}

void rgss_clear(RgssCanvas *c, uint32_t rgba) {
    size_t n = (size_t)c->width * c->height;
    for (size_t i = 0; i < n; i++) c->rgba[i] = rgba;
}

static inline uint32_t mask_popcnt16(const RgssCanvas *c, uint16_t m) {
    return (uint32_t)c->popcnt8[m & 0xFFu] + (uint32_t)c->popcnt8[(m >> 8) & 0xFFu];
}

static void sort_crossings(Crossing *arr, uint32_t n) {
    for (uint32_t i = 1; i < n; i++) {
        Crossing key = arr[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && arr[j].x > key.x) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

static void blend_pixel_cov16(RgssCanvas *c, uint32_t idx, uint32_t rgba, uint32_t cov16) {
    if (cov16 == 0) return;
    uint32_t sa = (rgba >> 24) & 0xFFu;
    uint32_t eff_a_q16 = (cov16 * 4096u * sa + 127u) / 255u;
    if (eff_a_q16 > 65536u) eff_a_q16 = 65536u;
    if (eff_a_q16 == 0) return;

    uint32_t dst = c->rgba[idx];
    uint32_t sr = rgba & 0xFFu;
    uint32_t sg = (rgba >> 8) & 0xFFu;
    uint32_t sb = (rgba >> 16) & 0xFFu;

    uint32_t dr = dst & 0xFFu;
    uint32_t dg = (dst >> 8) & 0xFFu;
    uint32_t db = (dst >> 16) & 0xFFu;
    uint32_t da = (dst >> 24) & 0xFFu;

    uint32_t inv_a = 65536u - eff_a_q16;
    uint32_t lr = (c->srgb_to_lin[sr] * eff_a_q16 + c->srgb_to_lin[dr] * inv_a) >> 16;
    uint32_t lg = (c->srgb_to_lin[sg] * eff_a_q16 + c->srgb_to_lin[dg] * inv_a) >> 16;
    uint32_t lb = (c->srgb_to_lin[sb] * eff_a_q16 + c->srgb_to_lin[db] * inv_a) >> 16;

    uint32_t or_c = c->lin_to_srgb[(lr + 8u) >> 4];
    uint32_t og_c = c->lin_to_srgb[(lg + 8u) >> 4];
    uint32_t ob_c = c->lin_to_srgb[(lb + 8u) >> 4];
    uint32_t oa_c = (eff_a_q16 * 255u + inv_a * da) >> 16;
    if (oa_c > 255u) oa_c = 255u;

    c->rgba[idx] = or_c | (og_c << 8) | (ob_c << 16) | (oa_c << 24);
}

uint64_t rgss_rasterize_path(RgssCanvas *c, const PolygonPath *path, FillRule rule, uint32_t rgba) {
    size_t n_pix = (size_t)c->width * c->height;
    memset(c->cov_masks, 0, n_pix * sizeof(uint16_t));

    // Build edge list
    uint32_t max_edges = path->num_pts + 8;
    Edge *edges = (Edge *)glorp_malloc(max_edges * sizeof(Edge));
    uint32_t n_edges = 0;

    double min_y = (double)c->height;
    double max_y = 0.0;

    for (uint32_t ct = 0; ct < path->num_contours; ct++) {
        uint32_t s = path->contour_starts[ct];
        uint32_t len = path->contour_lens[ct];
        for (uint32_t i = 0; i < len; i++) {
            Vec2 a = path->pts[s + i];
            Vec2 b = path->pts[s + ((i + 1 < len) ? (i + 1) : 0)];
            double dy = b.y - a.y;
            if (dy > -1e-12 && dy < 1e-12) continue; // ignore horizontal edges
            Edge e;
            if (a.y < b.y) {
                e.y_top = a.y;
                e.y_bot = b.y;
                e.x_at_top = a.x;
                e.inv_slope = (b.x - a.x) / dy;
                e.dir = 1;
            } else {
                e.y_top = b.y;
                e.y_bot = a.y;
                e.x_at_top = b.x;
                e.inv_slope = (a.x - b.x) / (-dy);
                e.dir = -1;
            }
            if (e.y_bot <= 0.0 || e.y_top >= (double)c->height) continue;
            if (e.y_top < min_y) min_y = e.y_top;
            if (e.y_bot > max_y) max_y = e.y_bot;
            edges[n_edges++] = e;
        }
    }

    if (n_edges == 0) {
        glorp_free(edges);
        return 0;
    }

    int32_t y_start = (int32_t)min_y;
    if (y_start < 0) y_start = 0;
    int32_t y_end = (int32_t)max_y + 1;
    if (y_end > (int32_t)c->height) y_end = (int32_t)c->height;

    Crossing *crossings = (Crossing *)glorp_malloc(n_edges * sizeof(Crossing));
    uint64_t mask_hash = 14695981039346656037ULL;

    // Step across pixel rows and all 16 RGSS sub-pixel scanlines per row
    for (int32_t py = y_start; py < y_end; py++) {
        uint16_t *row_masks = &c->cov_masks[(uint32_t)py * c->width];
        for (uint32_t sy = 0; sy < 16; sy++) {
            double y_sample = (double)py + ((double)sy + 0.5) / 16.0;
            double x_off = ((double)RGSS_SX_FOR_SY[sy] + 0.5) / 16.0;
            uint16_t bit = (uint16_t)(1u << sy);

            uint32_t nc = 0;
            for (uint32_t ei = 0; ei < n_edges; ei++) {
                const Edge *e = &edges[ei];
                if (y_sample >= e->y_top && y_sample < e->y_bot) {
                    double x_hit = e->x_at_top + (y_sample - e->y_top) * e->inv_slope;
                    crossings[nc++] = (Crossing){ x_hit, e->dir };
                }
            }
            if (nc < 2) continue;
            sort_crossings(crossings, nc);

            if (rule == FILL_EVEN_ODD) {
                for (uint32_t k = 0; k + 1 < nc; k += 2) {
                    // Sub-sample (px + x_off) lies in [crossings[k].x, crossings[k+1].x) iff:
                    // ceil(crossings[k].x - x_off) <= px < ceil(crossings[k+1].x - x_off)
                    double s0 = crossings[k].x - x_off;
                    double s1 = crossings[k + 1].x - x_off;
                    int32_t i0 = (int32_t)s0;
                    if ((double)i0 < s0) i0++;
                    int32_t i1 = (int32_t)s1;
                    if ((double)i1 < s1) i1++;
                    if (i0 < 0) i0 = 0;
                    if (i1 > (int32_t)c->width) i1 = (int32_t)c->width;
                    for (int32_t px = i0; px < i1; px++) {
                        row_masks[px] |= bit;
                    }
                }
            } else {
                int32_t winding = 0;
                for (uint32_t k = 0; k + 1 < nc; k++) {
                    winding += crossings[k].dir;
                    if (winding != 0) {
                        double s0 = crossings[k].x - x_off;
                        double s1 = crossings[k + 1].x - x_off;
                        int32_t i0 = (int32_t)s0;
                        if ((double)i0 < s0) i0++;
                        int32_t i1 = (int32_t)s1;
                        if ((double)i1 < s1) i1++;
                        if (i0 < 0) i0 = 0;
                        if (i1 > (int32_t)c->width) i1 = (int32_t)c->width;
                        for (int32_t px = i0; px < i1; px++) {
                            row_masks[px] |= bit;
                        }
                    }
                }
            }
        }

        for (uint32_t px = 0; px < c->width; px++) {
            uint16_t m = row_masks[px];
            if (m != 0) {
                uint32_t cov16 = mask_popcnt16(c, m);
                blend_pixel_cov16(c, (uint32_t)py * c->width + px, rgba, cov16);
                mask_hash ^= ((uint64_t)py << 32) ^ ((uint64_t)px << 16) ^ (uint64_t)m;
                mask_hash *= 1099511628211ULL;
            }
        }
    }

    glorp_free(crossings);
    glorp_free(edges);
    return mask_hash;
}

double rgss_total_coverage_pixels(const RgssCanvas *c) {
    uint64_t sum = 0;
    size_t n = (size_t)c->width * c->height;
    for (size_t i = 0; i < n; i++) {
        uint16_t m = c->cov_masks[i];
        if (m) sum += mask_popcnt16(c, m);
    }
    return (double)sum / 16.0;
}
