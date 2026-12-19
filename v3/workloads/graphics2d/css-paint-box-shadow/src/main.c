#include <wasm_simd128.h>
#include <math.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

/*
 * CSS box-shadow fast renderer:
 *  - Minimal symmetric corner-patch SDF + spread-radius scaling
 *  - 9-tap separable Gaussian blur using Wasm 3.0 relaxed-SIMD FMA
 *  - Corner-patch cache + 9-slice edge/center expansion + RGBA compositing
 */

typedef struct {
    float box_x, box_y, box_w, box_h;
    float corner_r;
    float off_x, off_y;
    float blur_r;
    float spread_r;
    uint8_t r, g, b, a;
    uint8_t inset;
} BoxShadowSpec;

typedef struct {
    uint32_t key;
    int patch_w;
    int patch_h;
    float *alpha; /* patch_w * patch_h */
} CornerPatch;

#define CACHE_CAP 16
#define CANVAS_W 96
#define CANVAS_H 96

static float clampf_01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

static uint32_t make_patch_key(float corner_r, float blur_r, float spread_r, uint8_t inset) {
    uint32_t cr = (uint32_t)(corner_r * 16.0f + 0.5f);
    uint32_t br = (uint32_t)(blur_r * 16.0f + 0.5f);
    int32_t sr = (int32_t)(spread_r * 16.0f);
    uint32_t h = 2166136261u;
    h = (h ^ cr) * 16777619u;
    h = (h ^ br) * 16777619u;
    h = (h ^ (uint32_t)sr) * 16777619u;
    h = (h ^ (uint32_t)inset) * 16777619u;
    return h;
}

static float rounded_corner_sdf(float px, float py, float corner_r) {
    /* Distance outside top-left quarter corner in local coords (0,0 = corner outer box) */
    float dx = corner_r - px;
    float dy = corner_r - py;
    float qx = dx > 0.0f ? dx : 0.0f;
    float qy = dy > 0.0f ? dy : 0.0f;
    float outside = sqrtf(qx * qx + qy * qy);
    float inside = dx < dy ? dx : dy;
    if (inside > 0.0f) inside = 0.0f;
    return outside + inside - corner_r;
}

static void build_gaussian_9tap(float sigma, float w[9]) {
    if (sigma < 0.35f) {
        for (int i = 0; i < 9; i++) w[i] = 0.0f;
        w[4] = 1.0f;
        return;
    }
    float inv_2s2 = 1.0f / (2.0f * sigma * sigma);
    float sum = 0.0f;
    for (int k = -4; k <= 4; k++) {
        float val = expf(-(float)(k * k) * inv_2s2);
        w[k + 4] = val;
        sum += val;
    }
    float inv_sum = 1.0f / sum;
    for (int i = 0; i < 9; i++) w[i] *= inv_sum;
}

static void blur_9tap_relaxed_simd(const float *src, float *dst, float *tmp,
                                    int w, int h, const float k[9]) {
    const v128_t vk0 = wasm_f32x4_splat(k[0]);
    const v128_t vk1 = wasm_f32x4_splat(k[1]);
    const v128_t vk2 = wasm_f32x4_splat(k[2]);
    const v128_t vk3 = wasm_f32x4_splat(k[3]);
    const v128_t vk4 = wasm_f32x4_splat(k[4]);
    const v128_t vk5 = wasm_f32x4_splat(k[5]);
    const v128_t vk6 = wasm_f32x4_splat(k[6]);
    const v128_t vk7 = wasm_f32x4_splat(k[7]);
    const v128_t vk8 = wasm_f32x4_splat(k[8]);

    /* Horizontal pass: border clamp for edges, relaxed FMA in interior */
    for (int y = 0; y < h; y++) {
        const float *row = src + y * w;
        float *out = tmp + y * w;
        int x = 0;
        for (; x < 4 && x < w; x++) {
            float acc = 0.0f;
            for (int t = -4; t <= 4; t++) {
                int sx = x + t;
                if (sx < 0) sx = 0;
                if (sx >= w) sx = w - 1;
                acc += row[sx] * k[t + 4];
            }
            out[x] = acc;
        }
        for (; x + 4 <= w - 4; x += 4) {
            v128_t acc = wasm_f32x4_mul(wasm_v128_load(row + x), vk4);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x - 4), vk0, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x - 3), vk1, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x - 2), vk2, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x - 1), vk3, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x + 1), vk5, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x + 2), vk6, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x + 3), vk7, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(row + x + 4), vk8, acc);
            wasm_v128_store(out + x, acc);
        }
        for (; x < w; x++) {
            float acc = 0.0f;
            for (int t = -4; t <= 4; t++) {
                int sx = x + t;
                if (sx < 0) sx = 0;
                if (sx >= w) sx = w - 1;
                acc += row[sx] * k[t + 4];
            }
            out[x] = acc;
        }
    }

    /* Vertical pass: vectorize 4 columns at a time */
    for (int y = 0; y < h; y++) {
        float *out = dst + y * w;
        int y_m4 = (y - 4 < 0) ? 0 : y - 4;
        int y_m3 = (y - 3 < 0) ? 0 : y - 3;
        int y_m2 = (y - 2 < 0) ? 0 : y - 2;
        int y_m1 = (y - 1 < 0) ? 0 : y - 1;
        int y_p1 = (y + 1 >= h) ? h - 1 : y + 1;
        int y_p2 = (y + 2 >= h) ? h - 1 : y + 2;
        int y_p3 = (y + 3 >= h) ? h - 1 : y + 3;
        int y_p4 = (y + 4 >= h) ? h - 1 : y + 4;

        const float *rm4 = tmp + y_m4 * w;
        const float *rm3 = tmp + y_m3 * w;
        const float *rm2 = tmp + y_m2 * w;
        const float *rm1 = tmp + y_m1 * w;
        const float *r0  = tmp + y * w;
        const float *rp1 = tmp + y_p1 * w;
        const float *rp2 = tmp + y_p2 * w;
        const float *rp3 = tmp + y_p3 * w;
        const float *rp4 = tmp + y_p4 * w;

        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t acc = wasm_f32x4_mul(wasm_v128_load(r0 + x), vk4);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rm4 + x), vk0, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rm3 + x), vk1, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rm2 + x), vk2, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rm1 + x), vk3, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rp1 + x), vk5, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rp2 + x), vk6, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rp3 + x), vk7, acc);
            acc = wasm_f32x4_relaxed_madd(wasm_v128_load(rp4 + x), vk8, acc);
            wasm_v128_store(out + x, acc);
        }
        for (; x < w; x++) {
            out[x] = rm4[x] * k[0] + rm3[x] * k[1] + rm2[x] * k[2] + rm1[x] * k[3] +
                     r0[x]  * k[4] + rp1[x] * k[5] + rp2[x] * k[6] + rp3[x] * k[7] +
                     rp4[x] * k[8];
        }
    }
}

static const CornerPatch *get_or_build_patch(CornerPatch cache[CACHE_CAP],
                                             int *cache_len,
                                             int *cache_hits,
                                             const BoxShadowSpec *spec) {
    uint32_t key = make_patch_key(spec->corner_r, spec->blur_r, spec->spread_r, spec->inset);
    for (int i = 0; i < *cache_len; i++) {
        if (cache[i].key == key) {
            (*cache_hits)++;
            return &cache[i];
        }
    }

    float sigma = spec->blur_r * 0.5f;
    float spread_cr = spec->inset
        ? (spec->corner_r - spec->spread_r)
        : (spec->corner_r + spec->spread_r);
    if (spread_cr < 0.0f) spread_cr = 0.0f;

    int pad = (int)ceilf(sigma * 3.0f) + 4;
    if (pad < 6) pad = 6;
    if (pad > 28) pad = 28;
    int dim = (int)ceilf(spread_cr) + pad + 4;
    if (dim < 16) dim = 16;
    if (dim > 48) dim = 48;

    float *buf_a = (float *)glorp_malloc((size_t)(dim * dim) * sizeof(float));
    float *buf_b = (float *)glorp_malloc((size_t)(dim * dim) * sizeof(float));
    float *tmp   = (float *)glorp_malloc((size_t)(dim * dim) * sizeof(float));

    for (int py = 0; py < dim; py++) {
        for (int px = 0; px < dim; px++) {
            float lx = (float)px + 0.5f - (float)pad;
            float ly = (float)py + 0.5f - (float)pad;
            float dist = rounded_corner_sdf(lx, ly, spread_cr);
            float cov = spec->inset ? clampf_01(0.5f + dist) : clampf_01(0.5f - dist);
            buf_a[py * dim + px] = cov;
        }
    }

    float kernel[9];
    int passes = (sigma > 3.5f) ? 3 : ((sigma > 1.6f) ? 2 : 1);
    build_gaussian_9tap(sigma / sqrtf((float)passes), kernel);

    for (int p = 0; p < passes; p++) {
        blur_9tap_relaxed_simd(buf_a, buf_b, tmp, dim, dim, kernel);
        float *swap = buf_a;
        buf_a = buf_b;
        buf_b = swap;
    }

    int slot = (*cache_len < CACHE_CAP) ? (*cache_len)++ : (int)(key % CACHE_CAP);
    cache[slot].key = key;
    cache[slot].patch_w = dim;
    cache[slot].patch_h = dim;
    cache[slot].alpha = buf_a;
    return &cache[slot];
}

static float sample_nine_slice(const CornerPatch *p, float sx, float sy,
                               float shadow_w, float shadow_h, float pad) {
    /* Map canvas point relative to shadow box into symmetric quarter corner patch */
    float dx = (sx < shadow_w * 0.5f) ? (sx + pad) : ((shadow_w - sx) + pad);
    float dy = (sy < shadow_h * 0.5f) ? (sy + pad) : ((shadow_h - sy) + pad);
    int ix = (int)dx;
    int iy = (int)dy;
    if (ix < 0 || iy < 0) return 0.0f;
    if (ix >= p->patch_w) ix = p->patch_w - 1;
    if (iy >= p->patch_h) iy = p->patch_h - 1;
    return p->alpha[iy * p->patch_w + ix];
}

static void render_box_shadow(uint8_t *rgba, const BoxShadowSpec *spec,
                              const CornerPatch *patch) {
    float sigma = spec->blur_r * 0.5f;
    int pad = (int)ceilf(sigma * 3.0f) + 4;
    if (pad < 6) pad = 6;
    if (pad > 28) pad = 28;

    float sh_x = spec->box_x + spec->off_x - (spec->inset ? 0.0f : spec->spread_r);
    float sh_y = spec->box_y + spec->off_y - (spec->inset ? 0.0f : spec->spread_r);
    float sh_w = spec->box_w + (spec->inset ? 0.0f : 2.0f * spec->spread_r);
    float sh_h = spec->box_h + (spec->inset ? 0.0f : 2.0f * spec->spread_r);
    if (sh_w < 1.0f) sh_w = 1.0f;
    if (sh_h < 1.0f) sh_h = 1.0f;

    float sr = (float)spec->r;
    float sg = (float)spec->g;
    float sb = (float)spec->b;
    float sa = (float)spec->a / 255.0f;

    const v128_t v_color = wasm_f32x4_make(sr, sg, sb, 255.0f);

    for (int y = 0; y < CANVAS_H; y++) {
        float fy = (float)y + 0.5f;
        uint8_t *row = rgba + y * CANVAS_W * 4;
        for (int x = 0; x < CANVAS_W; x++) {
            float fx = (float)x + 0.5f;

            /* Box rounded-rect clip coverage */
            float bx = (fx < spec->box_x + spec->box_w * 0.5f)
                ? (fx - spec->box_x)
                : ((spec->box_x + spec->box_w) - fx);
            float by = (fy < spec->box_y + spec->box_h * 0.5f)
                ? (fy - spec->box_y)
                : ((spec->box_y + spec->box_h) - fy);
            float box_cov = clampf_01(0.5f - rounded_corner_sdf(bx, by, spec->corner_r));

            float sh_cov = sample_nine_slice(patch, fx - sh_x, fy - sh_y, sh_w, sh_h, (float)pad);
            float mask = spec->inset ? (sh_cov * box_cov) : (sh_cov * (1.0f - box_cov));
            float a = clampf_01(mask * sa);
            if (a > 0.002f) {
                uint8_t *px = row + x * 4;
                v128_t dst_f = wasm_f32x4_make((float)px[0], (float)px[1], (float)px[2], (float)px[3]);
                v128_t va = wasm_f32x4_splat(a);
                v128_t vinv = wasm_f32x4_splat(1.0f - a);
                v128_t blended = wasm_f32x4_relaxed_madd(v_color, va, wasm_f32x4_mul(dst_f, vinv));
                v128_t q = wasm_i32x4_relaxed_trunc_f32x4(
                    wasm_f32x4_add(blended, wasm_f32x4_splat(0.5f)));
                int32_t c0 = wasm_i32x4_extract_lane(q, 0);
                int32_t c1 = wasm_i32x4_extract_lane(q, 1);
                int32_t c2 = wasm_i32x4_extract_lane(q, 2);
                int32_t c3 = wasm_i32x4_extract_lane(q, 3);
                px[0] = (uint8_t)(c0 < 0 ? 0 : (c0 > 255 ? 255 : c0));
                px[1] = (uint8_t)(c1 < 0 ? 0 : (c1 > 255 ? 255 : c1));
                px[2] = (uint8_t)(c2 < 0 ? 0 : (c2 > 255 ? 255 : c2));
                px[3] = (uint8_t)(c3 < 0 ? 0 : (c3 > 255 ? 255 : c3));
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    static const BoxShadowSpec specs[] = {
        { 18.0f, 18.0f, 60.0f, 52.0f, 10.0f,  0.0f,  6.0f, 12.0f,  2.0f,  18,  28,  45, 110, 0 },
        { 18.0f, 18.0f, 60.0f, 52.0f, 10.0f,  0.0f,  2.0f,  4.0f, -1.0f,  18,  28,  45, 140, 0 },
        { 14.0f, 20.0f, 68.0f, 44.0f, 14.0f,  4.0f,  8.0f, 16.0f,  3.5f,  30,  64, 175,  96, 0 },
        { 14.0f, 20.0f, 68.0f, 44.0f, 14.0f, -2.0f, -2.0f,  8.0f,  1.5f, 255, 255, 255, 180, 1 },
        { 22.0f, 16.0f, 52.0f, 58.0f,  6.0f,  3.0f,  5.0f, 10.0f,  0.0f,  15,  23,  42, 130, 0 },
        { 22.0f, 16.0f, 52.0f, 58.0f,  6.0f,  0.0f,  0.0f,  6.0f,  2.0f,  59, 130, 246, 160, 1 },
        { 16.0f, 16.0f, 64.0f, 64.0f, 10.0f,  0.0f,  6.0f, 12.0f,  2.0f,  18,  28,  45, 110, 0 }, /* cache hit */
        { 16.0f, 16.0f, 64.0f, 64.0f, 10.0f,  0.0f,  2.0f,  4.0f, -1.0f,  18,  28,  45, 140, 0 }, /* cache hit */
        { 12.0f, 24.0f, 72.0f, 38.0f, 19.0f,  0.0f, 10.0f, 18.0f, -2.5f, 124,  58, 237, 125, 0 },
        { 12.0f, 24.0f, 72.0f, 38.0f, 19.0f,  1.0f,  2.0f,  5.0f,  1.0f,  17,  24,  39, 150, 1 },
    };

    CornerPatch cache[CACHE_CAP];
    int cache_len = 0;
    int cache_hits = 0;

    uint8_t *canvas = (uint8_t *)glorp_malloc((size_t)(CANVAS_W * CANVAS_H * 4));
    uint64_t h = 14695981039346656037ULL;

    int num_specs = (int)(sizeof(specs) / sizeof(specs[0]));
    for (int i = 0; i < num_specs; i++) {
        memset(canvas, 242, (size_t)(CANVAS_W * CANVAS_H * 4));
        const CornerPatch *patch = get_or_build_patch(cache, &cache_len, &cache_hits, &specs[i]);
        render_box_shadow(canvas, &specs[i], patch);
        h = XXH64(canvas, (size_t)(CANVAS_W * CANVAS_H * 4), h);
    }

    h = glorp_fnv1a64_u64(h, (uint64_t)cache_len);
    h = glorp_fnv1a64_u64(h, (uint64_t)cache_hits);
    return h;
}
