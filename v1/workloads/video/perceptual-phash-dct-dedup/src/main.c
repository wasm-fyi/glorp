#include "phash.h"
#include "glorp_shim.h"

#include <stdint.h>

#define NUM_SCENES 16
#define VARIANTS_PER_SCENE 4
#define TOTAL_FRAMES (NUM_SCENES * VARIANTS_PER_SCENE)

static uint8_t eval_scene_luma(int scene, double nx, double ny) {
    /* nx, ny in [0.0, 1.0) normalized coordinates: rich asymmetric multi-scale video scenes */
    double base = 40.0 + 70.0 * nx + 55.0 * ny;
    double cx = 0.22 + 0.14 * (double)(scene & 3);
    double cy = 0.25 + 0.16 * (double)((scene >> 2) & 3);
    double dx = nx - cx;
    double dy = ny - cy;
    double r2 = dx * dx + dy * dy;
    double val = base;

    switch (scene & 15) {
        case 0:  val = (nx < 0.45 && ny < 0.6) ? 215.0 : 30.0 + 40.0 * nx * (1.0 + ny); break;
        case 1:  val = (nx * 0.9 + ny * 0.35 > 0.58) ? 205.0 - 45.0 * ny : ((ny > 0.48 && nx < 0.42) ? 145.0 : 25.0 + 30.0 * nx * ny); break;
        case 2:  val = (r2 < 0.11) ? 220.0 - 35.0 * nx : 28.0 + 60.0 * ny * (0.5 + nx); break;
        case 3:  val = (nx * 0.8 + ny < 0.95) ? 195.0 : 35.0 + 30.0 * nx; break;
        case 4:  val = (nx - ny * 0.7 > 0.1) ? 210.0 : 40.0 + 45.0 * ny; break;
        case 5:  val = (nx < 0.35 ? 210.0 : 40.0) + (ny > 0.62 ? 85.0 : 0.0); break;
        case 6:  val = (ny > 0.25 && ny < 0.72 && nx > 0.18 && nx < 0.82) ? 45.0 + 30.0 * nx : 210.0; break;
        case 7:  val = ((nx * 0.65 + ny * 0.75) > 0.75) ? 195.0 - 50.0 * nx : (30.0 + 95.0 * nx * (1.0 - 0.5 * ny)); break;
        case 8:  val = ((nx - 0.3) * (nx - 0.3) * 1.8 + (ny - 0.65) * (ny - 0.65) < 0.14) ? 220.0 : (35.0 + 110.0 * ny * (0.4 + 0.6 * nx)); break;
        case 9:  val = ((nx < 0.32 && ny > 0.52) || (nx > 0.64 && ny < 0.42)) ? 220.0 : 32.0; break;
        case 10: val = (r2 < 0.085) ? 235.0 : 50.0 + 45.0 * nx; break;
        case 11: val = (nx > 0.2 && nx < 0.78 && ny > 0.2 && ny < 0.45) ? 230.0 : (35.0 + 80.0 * ny); break;
        case 12: val = ((nx * 1.3 - ny) > 0.25 && ny < 0.7) ? 205.0 : 38.0 + 55.0 * ny; break;
        case 13: val = ((nx > 0.2 && nx < 0.45) || (ny > 0.55 && ny < 0.8)) ? 210.0 : 24.0 + 40.0 * nx; break;
        case 14: val = ((nx - ny * 0.6) > 0.2 && (nx + ny * 0.4) < 0.95) ? 225.0 : 35.0 + 50.0 * ny; break;
        default: val = (ny < 0.28 || ny > 0.76) ? 22.0 + 30.0 * nx : ((nx < 0.54) ? 210.0 : 95.0); break;
    }
    if (val < 0.0) val = 0.0;
    if (val > 255.0) val = 255.0;
    return (uint8_t)val;
}

static void render_keyframe(uint8_t* buf, int scene, int variant, uint16_t* out_w, uint16_t* out_h) {
    /* Variant 0: native 128x96
       Variant 1: rescaled 96x72 + softened edges
       Variant 2: brightness/contrast shifted 128x96
       Variant 3: quantized (blocky 4x4) + deterministic dithering 160x120 */
    uint16_t w = 128, h = 96;
    if (variant == 1) { w = 96; h = 72; }
    else if (variant == 3) { w = 160; h = 120; }

    *out_w = w;
    *out_h = h;

    for (uint16_t y = 0; y < h; y++) {
        for (uint16_t x = 0; x < w; x++) {
            double nx = ((double)x + 0.5) / (double)w;
            double ny = ((double)y + 0.5) / (double)h;
            int v = (int)eval_scene_luma(scene, nx, ny);

            if (variant == 1) {
                /* Gentle 3-tap horizontal blur */
                double nx_l = ((double)(x > 0 ? x - 1 : 0) + 0.5) / (double)w;
                double nx_r = ((double)(x + 1 < w ? x + 1 : x) + 0.5) / (double)w;
                v = (v * 2 + (int)eval_scene_luma(scene, nx_l, ny) + (int)eval_scene_luma(scene, nx_r, ny)) >> 2;
            } else if (variant == 2) {
                /* Exposure/gamma-like linear shift */
                v = (v * 82) / 100 + 28;
            } else if (variant == 3) {
                /* Quantize to multiples of 8 + subtle checkerboard dither */
                v = (v & ~7) + (((x ^ y) & 1) ? 3 : -2);
            }
            if (v < 0) v = 0;
            if (v > 255) v = 255;
            buf[(size_t)y * w + x] = (uint8_t)v;
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    PhashCtx ctx;
    phash_init(&ctx);

    uint8_t* frame_buf = (uint8_t*)glorp_malloc(160u * 120u);
    uint64_t* hashes = (uint64_t*)glorp_malloc(sizeof(uint64_t) * TOTAL_FRAMES);
    int16_t* cluster_id = (int16_t*)glorp_malloc(sizeof(int16_t) * TOTAL_FRAMES);

    for (int s = 0; s < NUM_SCENES; s++) {
        for (int v = 0; v < VARIANTS_PER_SCENE; v++) {
            uint16_t w = 0, h = 0;
            render_keyframe(frame_buf, s, v, &w, &h);
            hashes[s * VARIANTS_PER_SCENE + v] = phash_compute_luma(&ctx, frame_buf, w, h, w);
        }
    }

    /* Deduplicate keyframes via Hamming distance <= 10 */
    int16_t next_cluster = 0;
    for (int i = 0; i < TOTAL_FRAMES; i++) cluster_id[i] = -1;

    uint32_t max_intra_dist = 0;
    uint32_t min_inter_dist = 64;

    for (int i = 0; i < TOTAL_FRAMES; i++) {
        if (cluster_id[i] < 0) {
            cluster_id[i] = next_cluster++;
        }
        int s_i = i / VARIANTS_PER_SCENE;
        for (int j = i + 1; j < TOTAL_FRAMES; j++) {
            int s_j = j / VARIANTS_PER_SCENE;
            uint32_t d = phash_hamming(hashes[i], hashes[j]);
            if (s_i == s_j) {
                if (d > max_intra_dist) max_intra_dist = d;
            } else {
                if (d < min_inter_dist) min_inter_dist = d;
            }
            if (d <= 10u && cluster_id[j] < 0) {
                cluster_id[j] = cluster_id[i];
            }
        }
    }

    /* Verify perceptual hash separation invariants:
       - All near-duplicate variants map to their scene cluster (next_cluster == NUM_SCENES)
       - Intra-scene max Hamming distance <= 10
       - Inter-scene min Hamming distance > 10 */
    if (max_intra_dist > 10u) __builtin_trap();
    if (min_inter_dist <= 10u) __builtin_trap();
    if (next_cluster != NUM_SCENES) __builtin_trap();

    uint64_t h = glorp_fnv1a64_init();
    for (int i = 0; i < TOTAL_FRAMES; i++) {
        h = glorp_fnv1a64_u64(h, hashes[i]);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint16_t)cluster_id[i]);
    }
    h = glorp_fnv1a64_u64(h, ((uint64_t)max_intra_dist << 32) | min_inter_dist);

    glorp_free(cluster_id);
    glorp_free(hashes);
    glorp_free(frame_buf);
    return h;
}
