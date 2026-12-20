#include "hiz.h"
#include <wasm_simd128.h>

/* Static storage for 256x256 down to 1x1: 65536 + 16384 + ... + 1 = 87381 floats */
#define HIZ_TOTAL_TEXELS 87381
static float g_hiz_storage[HIZ_TOTAL_TEXELS];

static inline float fminf_fast(float a, float b) { return a < b ? a : b; }
static inline float fmaxf_fast(float a, float b) { return a > b ? a : b; }
static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline Vec3 vec3_sub(Vec3 a, Vec3 b) {
    return (Vec3){ a.x - b.x, a.y - b.y, a.z - b.z };
}

static inline Vec3 vec3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline float vec3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline Vec3 vec3_norm(Vec3 v) {
    float len2 = vec3_dot(v, v);
    if (len2 <= 1e-20f) return (Vec3){ 0.0f, 0.0f, 1.0f };
    float inv = 1.0f / __builtin_sqrtf(len2);
    return (Vec3){ v.x * inv, v.y * inv, v.z * inv };
}

/* Taylor/range-reduced tanf(x/2) for freestanding Wasm without libm */
static float tan_half_fov(float x) {
    float h = x * 0.5f;
    float h2 = h * h;
    float s = h * (1.0f + h2 * (-1.0f / 6.0f + h2 * (1.0f / 120.0f - h2 / 5040.0f)));
    float c = 1.0f + h2 * (-0.5f + h2 * (1.0f / 24.0f - h2 / 720.0f));
    return s / c;
}

Mat4 mat4_look_at(Vec3 eye, Vec3 target, Vec3 up) {
    Vec3 f = vec3_norm(vec3_sub(target, eye));
    Vec3 r = vec3_norm(vec3_cross(f, up));
    Vec3 u = vec3_cross(r, f);

    Mat4 out = {{
         r.x,  r.y,  r.z, -vec3_dot(r, eye),
         u.x,  u.y,  u.z, -vec3_dot(u, eye),
        -f.x, -f.y, -f.z,  vec3_dot(f, eye),
        0.0f, 0.0f, 0.0f,  1.0f
    }};
    return out;
}

Mat4 mat4_perspective(float fov_y_rad, float aspect, float znear, float zfar) {
    float t = tan_half_fov(fov_y_rad);
    float f = 1.0f / t;
    float q = zfar / (znear - zfar);
    Mat4 out = {{
        f / aspect, 0.0f, 0.0f,          0.0f,
        0.0f,       f,    0.0f,          0.0f,
        0.0f,       0.0f, q,             q * znear,
        0.0f,       0.0f, -1.0f,         0.0f
    }};
    return out;
}

Mat4 mat4_mul(const Mat4 *a, const Mat4 *b) {
    Mat4 out;
    for (int r = 0; r < 4; r++) {
        v128_t row = wasm_v128_load(&a->m[r * 4]);
        for (int c = 0; c < 4; c++) {
            v128_t col = wasm_f32x4_make(
                b->m[0 * 4 + c], b->m[1 * 4 + c], b->m[2 * 4 + c], b->m[3 * 4 + c]
            );
            v128_t prod = wasm_f32x4_mul(row, col);
            float sum = wasm_f32x4_extract_lane(prod, 0)
                      + wasm_f32x4_extract_lane(prod, 1)
                      + wasm_f32x4_extract_lane(prod, 2)
                      + wasm_f32x4_extract_lane(prod, 3);
            out.m[r * 4 + c] = sum;
        }
    }
    return out;
}

void hiz_init(HiZPyramid *pyr) {
    int offset = 0;
    int w = HIZ_WIDTH;
    int h = HIZ_HEIGHT;
    for (int lvl = 0; lvl < HIZ_LEVELS; lvl++) {
        pyr->levels[lvl] = &g_hiz_storage[offset];
        pyr->widths[lvl] = w;
        pyr->heights[lvl] = h;
        offset += w * h;
        w = w > 1 ? (w >> 1) : 1;
        h = h > 1 ? (h >> 1) : 1;
    }
}

void hiz_clear(HiZPyramid *pyr) {
    float *base = pyr->levels[0];
    int count = pyr->widths[0] * pyr->heights[0];
    v128_t one = wasm_f32x4_splat(1.0f);
    for (int i = 0; i < count; i += 4) {
        wasm_v128_store(&base[i], one);
    }
}

static inline void transform_point(const Mat4 *m, Vec3 p, float out[4]) {
    v128_t v = wasm_f32x4_make(p.x, p.y, p.z, 1.0f);
    for (int r = 0; r < 4; r++) {
        v128_t row = wasm_v128_load(&m->m[r * 4]);
        v128_t prod = wasm_f32x4_mul(row, v);
        out[r] = wasm_f32x4_extract_lane(prod, 0)
               + wasm_f32x4_extract_lane(prod, 1)
               + wasm_f32x4_extract_lane(prod, 2)
               + wasm_f32x4_extract_lane(prod, 3);
    }
}

static inline float edge_fn(float ax, float ay, float bx, float by, float cx, float cy) {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

static void rasterize_tri_screen(
    float *zbuf,
    float x0, float y0, float z0,
    float x1, float y1, float z1,
    float x2, float y2, float z2
) {
    float area = edge_fn(x0, y0, x1, y1, x2, y2);
    if (__builtin_fabsf(area) < 1e-4f) return;
    if (area < 0.0f) {
        /* Flip winding so front/back faces of occluder boxes both rasterize */
        float tx = x1, ty = y1, tz = z1;
        x1 = x2; y1 = y2; z1 = z2;
        x2 = tx; y2 = ty; z2 = tz;
        area = -area;
    }
    float inv_area = 1.0f / area;

    int min_x = (int)__builtin_floorf(fminf_fast(x0, fminf_fast(x1, x2)));
    int max_x = (int)__builtin_ceilf(fmaxf_fast(x0, fmaxf_fast(x1, x2)));
    int min_y = (int)__builtin_floorf(fminf_fast(y0, fminf_fast(y1, y2)));
    int max_y = (int)__builtin_ceilf(fmaxf_fast(y0, fmaxf_fast(y1, y2)));

    if (min_x < 0) min_x = 0;
    if (min_y < 0) min_y = 0;
    if (max_x >= HIZ_WIDTH) max_x = HIZ_WIDTH - 1;
    if (max_y >= HIZ_HEIGHT) max_y = HIZ_HEIGHT - 1;
    if (min_x > max_x || min_y > max_y) return;

    float dx12 = x2 - x1, dy12 = y2 - y1;
    float dx20 = x0 - x2, dy20 = y0 - y2;
    float dx01 = x1 - x0, dy01 = y1 - y0;

    v128_t step_x = wasm_f32x4_make(0.0f, 1.0f, 2.0f, 3.0f);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    v128_t v_one  = wasm_f32x4_splat(1.0f);
    v128_t v_inv_area = wasm_f32x4_splat(inv_area);
    v128_t v_z0 = wasm_f32x4_splat(z0);
    v128_t v_z1 = wasm_f32x4_splat(z1);
    v128_t v_z2 = wasm_f32x4_splat(z2);

    for (int y = min_y; y <= max_y; y++) {
        float py = (float)y + 0.5f;
        float *row = &zbuf[y * HIZ_WIDTH];

        int x = min_x;
        /* SIMD128 4-pixel-wide horizontal span evaluation */
        for (; x + 3 <= max_x; x += 4) {
            v128_t px = wasm_f32x4_add(wasm_f32x4_splat((float)x + 0.5f), step_x);
            v128_t vpy = wasm_f32x4_splat(py);

            v128_t w0 = wasm_f32x4_sub(
                wasm_f32x4_mul(wasm_f32x4_splat(dx12), wasm_f32x4_sub(vpy, wasm_f32x4_splat(y1))),
                wasm_f32x4_mul(wasm_f32x4_splat(dy12), wasm_f32x4_sub(px, wasm_f32x4_splat(x1)))
            );
            v128_t w1 = wasm_f32x4_sub(
                wasm_f32x4_mul(wasm_f32x4_splat(dx20), wasm_f32x4_sub(vpy, wasm_f32x4_splat(y2))),
                wasm_f32x4_mul(wasm_f32x4_splat(dy20), wasm_f32x4_sub(px, wasm_f32x4_splat(x2)))
            );
            v128_t w2 = wasm_f32x4_sub(
                wasm_f32x4_mul(wasm_f32x4_splat(dx01), wasm_f32x4_sub(vpy, wasm_f32x4_splat(y0))),
                wasm_f32x4_mul(wasm_f32x4_splat(dy01), wasm_f32x4_sub(px, wasm_f32x4_splat(x0)))
            );

            v128_t mask = wasm_v128_and(
                wasm_f32x4_ge(w0, v_zero),
                wasm_v128_and(wasm_f32x4_ge(w1, v_zero), wasm_f32x4_ge(w2, v_zero))
            );
            if (!wasm_v128_any_true(mask)) continue;

            v128_t b0 = wasm_f32x4_mul(w0, v_inv_area);
            v128_t b1 = wasm_f32x4_mul(w1, v_inv_area);
            v128_t b2 = wasm_f32x4_mul(w2, v_inv_area);
            v128_t z = wasm_f32x4_add(
                wasm_f32x4_mul(b0, v_z0),
                wasm_f32x4_add(wasm_f32x4_mul(b1, v_z1), wasm_f32x4_mul(b2, v_z2))
            );
            mask = wasm_v128_and(mask, wasm_v128_and(wasm_f32x4_ge(z, v_zero), wasm_f32x4_le(z, v_one)));

            v128_t cur = wasm_v128_load(&row[x]);
            v128_t best = wasm_f32x4_min(cur, z);
            v128_t out = wasm_v128_bitselect(best, cur, mask);
            wasm_v128_store(&row[x], out);
        }

        for (; x <= max_x; x++) {
            float px = (float)x + 0.5f;
            float w0 = dx12 * (py - y1) - dy12 * (px - x1);
            float w1 = dx20 * (py - y2) - dy20 * (px - x2);
            float w2 = dx01 * (py - y0) - dy01 * (px - x0);
            if (w0 >= 0.0f && w1 >= 0.0f && w2 >= 0.0f) {
                float z = (w0 * z0 + w1 * z1 + w2 * z2) * inv_area;
                if (z >= 0.0f && z <= 1.0f && z < row[x]) {
                    row[x] = z;
                }
            }
        }
    }
}

void hiz_rasterize_box(HiZPyramid *pyr, const Mat4 *vp, const Aabb *box) {
    static const uint8_t tri_idx[12][3] = {
        {0, 2, 3}, {0, 3, 1}, /* -Z */
        {4, 5, 7}, {4, 7, 6}, /* +Z */
        {0, 1, 5}, {0, 5, 4}, /* -Y */
        {2, 6, 7}, {2, 7, 3}, /* +Y */
        {0, 4, 6}, {0, 6, 2}, /* -X */
        {1, 3, 7}, {1, 7, 5}  /* +X */
    };

    float sx[8], sy[8], sz[8];
    bool valid[8];
    for (int i = 0; i < 8; i++) {
        Vec3 c = {
            (i & 1) ? box->max.x : box->min.x,
            (i & 2) ? box->max.y : box->min.y,
            (i & 4) ? box->max.z : box->min.z
        };
        float clip[4];
        transform_point(vp, c, clip);
        if (clip[3] <= 0.05f) {
            valid[i] = false;
        } else {
            valid[i] = true;
            float inv_w = 1.0f / clip[3];
            float ndc_x = clip[0] * inv_w;
            float ndc_y = clip[1] * inv_w;
            float ndc_z = clip[2] * inv_w;
            sx[i] = (ndc_x * 0.5f + 0.5f) * (float)HIZ_WIDTH;
            sy[i] = (0.5f - ndc_y * 0.5f) * (float)HIZ_HEIGHT;
            sz[i] = clampf(ndc_z, 0.0f, 1.0f);
        }
    }

    float *zbuf = pyr->levels[0];
    for (int t = 0; t < 12; t++) {
        uint8_t i0 = tri_idx[t][0];
        uint8_t i1 = tri_idx[t][1];
        uint8_t i2 = tri_idx[t][2];
        if (valid[i0] && valid[i1] && valid[i2]) {
            rasterize_tri_screen(
                zbuf,
                sx[i0], sy[i0], sz[i0],
                sx[i1], sy[i1], sz[i1],
                sx[i2], sy[i2], sz[i2]
            );
        }
    }
}

void hiz_build_pyramid(HiZPyramid *pyr) {
    for (int lvl = 1; lvl < HIZ_LEVELS; lvl++) {
        const float *src = pyr->levels[lvl - 1];
        float *dst = pyr->levels[lvl];
        int sw = pyr->widths[lvl - 1];
        int dw = pyr->widths[lvl];
        int dh = pyr->heights[lvl];

        if (dw >= 4) {
            for (int y = 0; y < dh; y++) {
                const float *r0 = &src[(y * 2) * sw];
                const float *r1 = &src[(y * 2 + 1) * sw];
                float *drow = &dst[y * dw];
                for (int x = 0; x < dw; x += 4) {
                    int sx = x * 2;
                    v128_t a0 = wasm_v128_load(&r0[sx]);
                    v128_t a1 = wasm_v128_load(&r0[sx + 4]);
                    v128_t b0 = wasm_v128_load(&r1[sx]);
                    v128_t b1 = wasm_v128_load(&r1[sx + 4]);

                    v128_t m0 = wasm_f32x4_max(a0, b0);
                    v128_t m1 = wasm_f32x4_max(a1, b1);

                    v128_t even = wasm_i32x4_shuffle(m0, m1, 0, 2, 4, 6);
                    v128_t odd  = wasm_i32x4_shuffle(m0, m1, 1, 3, 5, 7);
                    v128_t res  = wasm_f32x4_max(even, odd);
                    wasm_v128_store(&drow[x], res);
                }
            }
        } else {
            for (int y = 0; y < dh; y++) {
                const float *r0 = &src[(y * 2) * sw];
                const float *r1 = &src[(y * 2 + 1) * sw];
                float *drow = &dst[y * dw];
                for (int x = 0; x < dw; x++) {
                    int sx = x * 2;
                    float m = fmaxf_fast(
                        fmaxf_fast(r0[sx], r0[sx + 1]),
                        fmaxf_fast(r1[sx], r1[sx + 1])
                    );
                    drow[x] = m;
                }
            }
        }
    }
}

CullResult hiz_test_aabb(const HiZPyramid *pyr, const Mat4 *vp, const Aabb *box) {
    v128_t col0 = wasm_f32x4_make(vp->m[0], vp->m[4], vp->m[8],  vp->m[12]);
    v128_t col1 = wasm_f32x4_make(vp->m[1], vp->m[5], vp->m[9],  vp->m[13]);
    v128_t col2 = wasm_f32x4_make(vp->m[2], vp->m[6], vp->m[10], vp->m[14]);
    v128_t col3 = wasm_f32x4_make(vp->m[3], vp->m[7], vp->m[11], vp->m[15]);

    v128_t v_min = wasm_f32x4_splat( 1e9f);
    v128_t v_max = wasm_f32x4_splat(-1e9f);

    int behind_count = 0;
    for (int i = 0; i < 8; i++) {
        float cx = (i & 1) ? box->max.x : box->min.x;
        float cy = (i & 2) ? box->max.y : box->min.y;
        float cz = (i & 4) ? box->max.z : box->min.z;

        v128_t clip = wasm_f32x4_add(
            wasm_f32x4_add(wasm_f32x4_mul(col0, wasm_f32x4_splat(cx)),
                           wasm_f32x4_mul(col1, wasm_f32x4_splat(cy))),
            wasm_f32x4_add(wasm_f32x4_mul(col2, wasm_f32x4_splat(cz)), col3)
        );

        float w = wasm_f32x4_extract_lane(clip, 3);
        if (w <= 0.05f) {
            behind_count++;
            continue;
        }
        v128_t ndc = wasm_f32x4_div(clip, wasm_f32x4_splat(w));
        v_min = wasm_f32x4_min(v_min, ndc);
        v_max = wasm_f32x4_max(v_max, ndc);
    }

    if (behind_count == 8) return CULL_FRUSTUM;
    if (behind_count > 0) return CULL_VISIBLE; /* Near-plane straddle: conservatively visible */

    float min_nx = wasm_f32x4_extract_lane(v_min, 0);
    float max_nx = wasm_f32x4_extract_lane(v_max, 0);
    float min_ny = wasm_f32x4_extract_lane(v_min, 1);
    float max_ny = wasm_f32x4_extract_lane(v_max, 1);
    float min_nz = wasm_f32x4_extract_lane(v_min, 2);

    if (max_nx < -1.0f || min_nx > 1.0f || max_ny < -1.0f || min_ny > 1.0f || min_nz > 1.0f) {
        return CULL_FRUSTUM;
    }

    float sx0 = clampf((min_nx * 0.5f + 0.5f) * (float)HIZ_WIDTH,  0.0f, (float)(HIZ_WIDTH - 1));
    float sx1 = clampf((max_nx * 0.5f + 0.5f) * (float)HIZ_WIDTH,  0.0f, (float)(HIZ_WIDTH - 1));
    float sy0 = clampf((0.5f - max_ny * 0.5f) * (float)HIZ_HEIGHT, 0.0f, (float)(HIZ_HEIGHT - 1));
    float sy1 = clampf((0.5f - min_ny * 0.5f) * (float)HIZ_HEIGHT, 0.0f, (float)(HIZ_HEIGHT - 1));

    float span = fmaxf_fast(sx1 - sx0, sy1 - sy0);
    int lvl = 0;
    float s = span;
    /* Keep screen footprint <= 4x4 mip texels so sky pixels outside occluders don't pollute coarse mips */
    while (s > 3.0f && lvl < HIZ_LEVELS - 1) {
        s *= 0.5f;
        lvl++;
    }

    int mw = pyr->widths[lvl];
    int mh = pyr->heights[lvl];
    int tx0 = ((int)__builtin_floorf(sx0)) >> lvl;
    int tx1 = ((int)__builtin_floorf(sx1)) >> lvl;
    int ty0 = ((int)__builtin_floorf(sy0)) >> lvl;
    int ty1 = ((int)__builtin_floorf(sy1)) >> lvl;

    if (tx0 < 0) tx0 = 0;
    if (ty0 < 0) ty0 = 0;
    if (tx1 >= mw) tx1 = mw - 1;
    if (ty1 >= mh) ty1 = mh - 1;

    const float *mip = pyr->levels[lvl];
    float max_hiz = 0.0f;
    for (int ty = ty0; ty <= ty1; ty++) {
        const float *row = &mip[ty * mw];
        for (int tx = tx0; tx <= tx1; tx++) {
            if (row[tx] > max_hiz) max_hiz = row[tx];
        }
    }

    float aabb_min_z = clampf(min_nz, 0.0f, 1.0f);
    if (aabb_min_z > max_hiz + 1e-4f) {
        return CULL_OCCLUDED;
    }
    return CULL_VISIBLE;
}
