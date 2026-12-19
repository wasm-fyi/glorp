#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

#define FGRID_N 16
#define FGRID_MASK (FGRID_N - 1)
#define IMG_W 96
#define IMG_H 96

typedef struct {
    float px[FGRID_N * FGRID_N];
    float py[FGRID_N * FGRID_N];
    uint8_t biome[FGRID_N * FGRID_N];
} FeatureGrid;

typedef struct {
    uint16_t f1_q[IMG_W * IMG_H];
    uint16_t ridge_q[IMG_W * IMG_H];
    uint8_t biome_id[IMG_W * IMG_H];
} WorleyField;

static inline uint32_t cell_hash(int32_t cx, int32_t cy, uint32_t seed) {
    uint32_t h = (uint32_t)(cx * 374761393 + cy * 668265263) ^ seed;
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}

static void init_feature_grid(FeatureGrid *fg, uint32_t seed, float jitter) {
    for (int32_t cy = 0; cy < FGRID_N; cy++) {
        for (int32_t cx = 0; cx < FGRID_N; cx++) {
            uint32_t h1 = cell_hash(cx, cy, seed);
            uint32_t h2 = cell_hash(cx, cy, seed ^ 0x9E3779B9u);
            float rx = (float)(h1 & 0xFFFFu) / 65535.0f;
            float ry = (float)(h2 & 0xFFFFu) / 65535.0f;
            float ox = 0.5f + (rx - 0.5f) * jitter;
            float oy = 0.5f + (ry - 0.5f) * jitter;
            int32_t idx = cy * FGRID_N + cx;
            fg->px[idx] = (float)cx + ox;
            fg->py[idx] = (float)cy + oy;
            fg->biome[idx] = (uint8_t)((h1 >> 20) & 3u);
        }
    }
}

/*
 * Performs one Lloyd-style centroid relaxation pass by sampling a 3x3 subgrid per
 * cell and nudging each feature point toward the centroid of samples closest to it.
 */
static void relax_feature_grid(FeatureGrid *fg, float alpha) {
    float acc_x[FGRID_N * FGRID_N];
    float acc_y[FGRID_N * FGRID_N];
    int32_t cnt[FGRID_N * FGRID_N];
    memset(acc_x, 0, sizeof(acc_x));
    memset(acc_y, 0, sizeof(acc_y));
    memset(cnt, 0, sizeof(cnt));

    const int32_t samples = FGRID_N * 3;
    const float inv_scale = (float)FGRID_N / (float)samples;

    for (int32_t sy = 0; sy < samples; sy++) {
        float y = ((float)sy + 0.5f) * inv_scale;
        int32_t cy = (int32_t)floorf(y);
        for (int32_t sx = 0; sx < samples; sx++) {
            float x = ((float)sx + 0.5f) * inv_scale;
            int32_t cx = (int32_t)floorf(x);

            float best_d2 = 1e30f;
            int32_t best_id = 0;
            for (int32_t dy = -1; dy <= 1; dy++) {
                int32_t ny = (cy + dy) & FGRID_MASK;
                float wrap_y = (float)((cy + dy) - ny);
                for (int32_t dx = -1; dx <= 1; dx++) {
                    int32_t nx = (cx + dx) & FGRID_MASK;
                    float wrap_x = (float)((cx + dx) - nx);
                    int32_t id = ny * FGRID_N + nx;
                    float fx = fg->px[id] + wrap_x;
                    float fy = fg->py[id] + wrap_y;
                    float ddx = fx - x;
                    float ddy = fy - y;
                    float d2 = ddx * ddx + ddy * ddy;
                    if (d2 < best_d2) {
                        best_d2 = d2;
                        best_id = id;
                    }
                }
            }
            /* Map sample relative to best_id without periodic distortion */
            float bx = fg->px[best_id];
            float by = fg->py[best_id];
            float dxw = x - bx;
            float dyw = y - by;
            if (dxw > (float)FGRID_N * 0.5f) dxw -= (float)FGRID_N;
            if (dxw < -(float)FGRID_N * 0.5f) dxw += (float)FGRID_N;
            if (dyw > (float)FGRID_N * 0.5f) dyw -= (float)FGRID_N;
            if (dyw < -(float)FGRID_N * 0.5f) dyw += (float)FGRID_N;

            acc_x[best_id] += bx + dxw;
            acc_y[best_id] += by + dyw;
            cnt[best_id]++;
        }
    }

    for (int32_t i = 0; i < FGRID_N * FGRID_N; i++) {
        if (cnt[i] > 0) {
            float mx = acc_x[i] / (float)cnt[i];
            float my = acc_y[i] / (float)cnt[i];
            int32_t cx = i & FGRID_MASK;
            int32_t cy = i / FGRID_N;
            float nx = fg->px[i] + (mx - fg->px[i]) * alpha;
            float ny = fg->py[i] + (my - fg->py[i]) * alpha;
            /* Clamp feature point inside its cell [c, c+1) */
            if (nx < (float)cx + 0.05f) nx = (float)cx + 0.05f;
            if (nx > (float)cx + 0.95f) nx = (float)cx + 0.95f;
            if (ny < (float)cy + 0.05f) ny = (float)cy + 0.05f;
            if (ny > (float)cy + 0.95f) ny = (float)cy + 0.95f;
            fg->px[i] = nx;
            fg->py[i] = ny;
        }
    }
}

/*
 * Synthesizes 4 horizontal pixels in parallel using Wasm 3.0 relaxed SIMD
 * (`wasm_f32x4_relaxed_madd`, `wasm_f32x4_relaxed_min`, `wasm_i32x4_relaxed_laneselect`).
 * metric_mode: 0 = Euclidean, 1 = Manhattan, 2 = Blended Stone/Water hybrid.
 */
static void synthesize_worley_field(
    const FeatureGrid *fg,
    WorleyField *out,
    int32_t metric_mode,
    float ridge_width
) {
    const float scale = (float)FGRID_N / (float)IMG_W;
    const v128_t v_step = wasm_f32x4_make(0.0f, scale, 2.0f * scale, 3.0f * scale);
    const v128_t v_abs_mask = wasm_i32x4_splat(0x7FFFFFFF);
    const v128_t v_inv_ridge = wasm_f32x4_splat(1.0f / ridge_width);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);

    for (int32_t py = 0; py < IMG_H; py++) {
        float y = ((float)py + 0.5f) * scale;
        int32_t cy = (int32_t)floorf(y);
        v128_t vy = wasm_f32x4_splat(y);

        for (int32_t px = 0; px < IMG_W; px += 4) {
            float x0 = ((float)px + 0.5f) * scale;
            v128_t vx = wasm_f32x4_add(wasm_f32x4_splat(x0), v_step);

            v128_t best1 = wasm_f32x4_splat(1e30f);
            v128_t best2 = wasm_f32x4_splat(1e30f);
            v128_t best_id = wasm_i32x4_splat(0);

            int32_t cx_base = (int32_t)floorf(x0);
            int32_t cx_max = (int32_t)floorf(x0 + 3.0f * scale);

            for (int32_t dy = -1; dy <= 1; dy++) {
                int32_t ny = (cy + dy) & FGRID_MASK;
                float wrap_y = (float)((cy + dy) - ny);

                for (int32_t cx_scan = cx_base - 1; cx_scan <= cx_max + 1; cx_scan++) {
                    int32_t nx = cx_scan & FGRID_MASK;
                    float wrap_x = (float)(cx_scan - nx);
                    int32_t id = ny * FGRID_N + nx;

                    v128_t vfx = wasm_f32x4_splat(fg->px[id] + wrap_x);
                    v128_t vfy = wasm_f32x4_splat(fg->py[id] + wrap_y);
                    v128_t ddx = wasm_f32x4_sub(vfx, vx);
                    v128_t ddy = wasm_f32x4_sub(vfy, vy);

                    v128_t dist;
                    if (metric_mode == 0) {
                        v128_t d2 = wasm_f32x4_relaxed_madd(ddx, ddx, wasm_f32x4_mul(ddy, ddy));
                        dist = wasm_f32x4_sqrt(d2);
                    } else if (metric_mode == 1) {
                        v128_t ax = wasm_v128_and(ddx, v_abs_mask);
                        v128_t ay = wasm_v128_and(ddy, v_abs_mask);
                        dist = wasm_f32x4_add(ax, ay);
                    } else {
                        v128_t d2 = wasm_f32x4_relaxed_madd(ddx, ddx, wasm_f32x4_mul(ddy, ddy));
                        v128_t euc = wasm_f32x4_sqrt(d2);
                        v128_t ax = wasm_v128_and(ddx, v_abs_mask);
                        v128_t ay = wasm_v128_and(ddy, v_abs_mask);
                        v128_t man = wasm_f32x4_add(ax, ay);
                        dist = wasm_f32x4_relaxed_madd(euc, wasm_f32x4_splat(0.65f), wasm_f32x4_mul(man, wasm_f32x4_splat(0.35f)));
                    }

                    v128_t lt1 = wasm_f32x4_lt(dist, best1);
                    /* Old best1 becomes candidate for best2 where dist < best1 */
                    v128_t cand2 = wasm_i32x4_relaxed_laneselect(best1, dist, lt1);
                    best2 = wasm_f32x4_relaxed_min(best2, cand2);
                    best1 = wasm_f32x4_relaxed_min(best1, dist);

                    v128_t vid = wasm_i32x4_splat((int32_t)fg->biome[id]);
                    best_id = wasm_i32x4_relaxed_laneselect(vid, best_id, lt1);
                }
            }

            /* Ridge crack intensity = clamp(1.0 - (F2 - F1) / ridge_width, 0, 1) */
            v128_t diff = wasm_f32x4_sub(best2, best1);
            v128_t norm_r = wasm_f32x4_sub(v_one, wasm_f32x4_mul(diff, v_inv_ridge));
            v128_t ridge = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(norm_r, v_zero), v_one);

            float f1_arr[4], rg_arr[4];
            int32_t id_arr[4];
            wasm_v128_store(f1_arr, best1);
            wasm_v128_store(rg_arr, ridge);
            wasm_v128_store(id_arr, best_id);

            int32_t row_off = py * IMG_W + px;
            for (int lane = 0; lane < 4; lane++) {
                float f1c = f1_arr[lane] < 0.0f ? 0.0f : (f1_arr[lane] > 2.0f ? 2.0f : f1_arr[lane]);
                out->f1_q[row_off + lane] = (uint16_t)(f1c * 30000.0f + 0.5f);
                out->ridge_q[row_off + lane] = (uint16_t)(rg_arr[lane] * 65535.0f + 0.5f);
                out->biome_id[row_off + lane] = (uint8_t)id_arr[lane];
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    FeatureGrid *fg = (FeatureGrid *)glorp_malloc(sizeof(FeatureGrid));
    WorleyField *field = (WorleyField *)glorp_malloc(sizeof(WorleyField));
    if (!fg || !field) return 0;

    XXH64_hash_t digest = 0x574F524C45593031ULL;

    for (int32_t pass = 0; pass < 3; pass++) {
        init_feature_grid(fg, 0xA5A51234u + (uint32_t)pass * 0x13579BDFu, 0.88f);
        relax_feature_grid(fg, 0.55f);
        relax_feature_grid(fg, 0.45f);

        float ridge_w = (pass == 0) ? 0.14f : ((pass == 1) ? 0.22f : 0.18f);
        synthesize_worley_field(fg, field, pass, ridge_w);

        digest = XXH64(field->f1_q, sizeof(field->f1_q), digest);
        digest = XXH64(field->ridge_q, sizeof(field->ridge_q), digest);
        digest = XXH64(field->biome_id, sizeof(field->biome_id), digest);
    }

    return (uint64_t)digest;
}
