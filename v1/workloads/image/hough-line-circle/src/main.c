#include "hough.h"
#include "xxhash.h"

static int iabs(int v) { return v < 0 ? -v : v; }

static int angle_diff_deg(int a, int b) {
    int d = iabs(a - b);
    return d > 90 ? 180 - d : d;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *img = (uint8_t *)glorp_malloc((size_t)(IMG_W * IMG_H));
    EdgeMap edges;
    edges.grads = (EdgeGrad *)glorp_malloc((size_t)(IMG_W * IMG_H) * sizeof(EdgeGrad));
    edges.is_edge = (uint8_t *)glorp_malloc((size_t)(IMG_W * IMG_H));
    if (!img || !edges.grads || !edges.is_edge) return 0xDEAD0001ULL;

    HoughTrigLUT lut;
    build_trig_lut(&lut);

    LinePeak lpeaks[16];
    CirclePeak cpeaks[16];
    uint64_t energy = 0;

    // 1. Line Hough KAT: diagonal (theta=45) and horizontal (theta=90)
    gen_line_kat_scene(img, IMG_W, IMG_H);
    compute_sobel_edges(img, IMG_W, IMG_H, &edges, 120);
    int nl = hough_lines(&edges, &lut, 30, lpeaks, 16, &energy);
    if (nl < 2) return 0xDEAD0002ULL;
    int found_45 = 0, found_90 = 0;
    for (int i = 0; i < nl && i < 6; i++) {
        if (angle_diff_deg(lpeaks[i].theta_deg, 45) <= 3) found_45 = 1;
        if (angle_diff_deg(lpeaks[i].theta_deg, 90) <= 3) found_90 = 1;
    }
    if (!found_45 || !found_90) return 0xDEAD0003ULL;

    // 2. Concentric Circle Hough KAT: center (48, 48), radii 16 and 28
    gen_circle_kat_scene(img, IMG_W, IMG_H);
    compute_sobel_edges(img, IMG_W, IMG_H, &edges, 120);
    int nc = hough_circles_gradient(&edges, 10, 34, 25, cpeaks, 16, &energy);
    if (nc < 2) return 0xDEAD0004ULL;
    int found_r16 = 0, found_r28 = 0;
    for (int i = 0; i < nc; i++) {
        if (iabs(cpeaks[i].cx - 48) <= 2 && iabs(cpeaks[i].cy - 48) <= 2) {
            if (iabs(cpeaks[i].r - 16) <= 2) found_r16 = 1;
            if (iabs(cpeaks[i].r - 28) <= 2) found_r28 = 1;
        }
    }
    if (!found_r16 || !found_r28) return 0xDEAD0005ULL;

    // 3. Procedural multi-feature rounds
    uint64_t acc_hash = 0x9E3779B97F4A7C15ULL;
    for (uint32_t round = 0; round < 4; round++) {
        gen_mixed_scene(img, IMG_W, IMG_H, round);
        compute_sobel_edges(img, IMG_W, IMG_H, &edges, 110);

        uint64_t e_line = 0, e_circ = 0;
        int n_lines = hough_lines(&edges, &lut, 35, lpeaks, 12, &e_line);
        int n_circs = hough_circles_gradient(&edges, 10, 34, 25, cpeaks, 12, &e_circ);

        acc_hash = XXH64(lpeaks, (size_t)n_lines * sizeof(LinePeak), acc_hash ^ e_line);
        acc_hash = XXH64(cpeaks, (size_t)n_circs * sizeof(CirclePeak), acc_hash ^ e_circ);
        acc_hash ^= ((uint64_t)edges.edge_count << 32) ^ (uint64_t)(n_lines * 131 + n_circs);
        acc_hash *= 1099511628211ULL;
    }

    return acc_hash;
}
