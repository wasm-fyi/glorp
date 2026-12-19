#include "jxl_modular.h"
#include <wasm_simd128.h>

static inline int32_t floor_div2(int32_t x) {
    return (x >= 0) ? (x >> 1) : -((-x + 1) >> 1);
}

/*
 * JPEG XL Modular SmoothTendency predictor (ISO/IEC 18181-1 Section H.6.2).
 * Depends solely on the low-pass average plane (B = prev, avg = cur, next)
 * so forward and inverse Squeeze are 100% bit-exact reversible.
 */
static inline int32_t smooth_tendency(int32_t B, int32_t avg, int32_t next) {
    if (__builtin_expect(B >= avg && avg >= next, 0)) {
        int32_t diff = (4 * B - 3 * next - avg + 6) / 12;
        if (diff - (diff & 1) > 2 * (B - avg)) diff = 2 * (B - avg) + 1;
        if (diff + (diff & 1) > 2 * (avg - next)) diff = 2 * (avg - next);
        return diff;
    } else if (__builtin_expect(B <= avg && avg <= next, 0)) {
        int32_t diff = (4 * B - 3 * next - avg - 6) / 12;
        if (diff + (diff & 1) < 2 * (B - avg)) diff = 2 * (B - avg) - 1;
        if (diff - (diff & 1) < 2 * (avg - next)) diff = 2 * (avg - next);
        return diff;
    }
    return 0;
}

void jxl_image_init_rgb(JxlImage *img, const uint8_t *rgb, int32_t w, int32_t h) {
    size_t n = (size_t)w * (size_t)h;
    img->num_ch = 3;
    img->num_steps = 0;
    for (int c = 0; c < 3; c++) {
        img->ch[c].data = (int32_t *)glorp_malloc(n * sizeof(int32_t));
        img->ch[c].w = w;
        img->ch[c].h = h;
        img->ch[c].level = 0;
        img->ch[c].orig_c = c;
    }
    for (size_t i = 0; i < n; i++) {
        img->ch[0].data[i] = (int32_t)rgb[i * 3 + 0];
        img->ch[1].data[i] = (int32_t)rgb[i * 3 + 1];
        img->ch[2].data[i] = (int32_t)rgb[i * 3 + 2];
    }
}

void jxl_image_extract_rgb(const JxlImage *img, uint8_t *rgb_out) {
    size_t n = (size_t)img->ch[0].w * (size_t)img->ch[0].h;
    const int32_t *r = img->ch[0].data;
    const int32_t *g = img->ch[1].data;
    const int32_t *b = img->ch[2].data;
    const v128_t vzero = wasm_i32x4_splat(0);
    const v128_t v255  = wasm_i32x4_splat(255);

    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        /* Vectorized clamping [0, 255] via relaxed_laneselect */
        v128_t vr = wasm_v128_load(&r[i]);
        vr = wasm_i32x4_relaxed_laneselect(vzero, vr, wasm_i32x4_lt(vr, vzero));
        vr = wasm_i32x4_relaxed_laneselect(v255, vr, wasm_i32x4_gt(vr, v255));

        v128_t vg = wasm_v128_load(&g[i]);
        vg = wasm_i32x4_relaxed_laneselect(vzero, vg, wasm_i32x4_lt(vg, vzero));
        vg = wasm_i32x4_relaxed_laneselect(v255, vg, wasm_i32x4_gt(vg, v255));

        v128_t vb = wasm_v128_load(&b[i]);
        vb = wasm_i32x4_relaxed_laneselect(vzero, vb, wasm_i32x4_lt(vb, vzero));
        vb = wasm_i32x4_relaxed_laneselect(v255, vb, wasm_i32x4_gt(vb, v255));

        int32_t tr[4], tg[4], tb[4];
        wasm_v128_store(tr, vr);
        wasm_v128_store(tg, vg);
        wasm_v128_store(tb, vb);
        for (int k = 0; k < 4; k++) {
            rgb_out[(i + (size_t)k) * 3 + 0] = (uint8_t)tr[k];
            rgb_out[(i + (size_t)k) * 3 + 1] = (uint8_t)tg[k];
            rgb_out[(i + (size_t)k) * 3 + 2] = (uint8_t)tb[k];
        }
    }
    for (; i < n; i++) {
        int32_t rv = r[i]; if (rv < 0) rv = 0; if (rv > 255) rv = 255;
        int32_t gv = g[i]; if (gv < 0) gv = 0; if (gv > 255) gv = 255;
        int32_t bv = b[i]; if (bv < 0) bv = 0; if (bv > 255) bv = 255;
        rgb_out[i * 3 + 0] = (uint8_t)rv;
        rgb_out[i * 3 + 1] = (uint8_t)gv;
        rgb_out[i * 3 + 2] = (uint8_t)bv;
    }
}

/* Reversible YCoCg-R forward transform (SIMD128 vectorized) */
void jxl_rct_ycocg_forward(JxlImage *img) {
    size_t n = (size_t)img->ch[0].w * (size_t)img->ch[0].h;
    int32_t *c0 = img->ch[0].data;
    int32_t *c1 = img->ch[1].data;
    int32_t *c2 = img->ch[2].data;
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t R = wasm_v128_load(&c0[i]);
        v128_t G = wasm_v128_load(&c1[i]);
        v128_t B = wasm_v128_load(&c2[i]);
        v128_t Co  = wasm_i32x4_sub(R, B);
        v128_t tmp = wasm_i32x4_add(B, wasm_i32x4_shr(Co, 1));
        v128_t Cg  = wasm_i32x4_sub(G, tmp);
        v128_t Y   = wasm_i32x4_add(tmp, wasm_i32x4_shr(Cg, 1));
        wasm_v128_store(&c0[i], Y);
        wasm_v128_store(&c1[i], Co);
        wasm_v128_store(&c2[i], Cg);
    }
    for (; i < n; i++) {
        int32_t R = c0[i], G = c1[i], B = c2[i];
        int32_t Co = R - B;
        int32_t tmp = B + (Co >> 1);
        int32_t Cg = G - tmp;
        int32_t Y = tmp + (Cg >> 1);
        c0[i] = Y; c1[i] = Co; c2[i] = Cg;
    }
}

/* Reversible YCoCg-R inverse transform (bit-exact) */
void jxl_rct_ycocg_inverse(JxlImage *img) {
    size_t n = (size_t)img->ch[0].w * (size_t)img->ch[0].h;
    int32_t *c0 = img->ch[0].data;
    int32_t *c1 = img->ch[1].data;
    int32_t *c2 = img->ch[2].data;
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t Y   = wasm_v128_load(&c0[i]);
        v128_t Co  = wasm_v128_load(&c1[i]);
        v128_t Cg  = wasm_v128_load(&c2[i]);
        v128_t tmp = wasm_i32x4_sub(Y, wasm_i32x4_shr(Cg, 1));
        v128_t G   = wasm_i32x4_add(Cg, tmp);
        v128_t B   = wasm_i32x4_sub(tmp, wasm_i32x4_shr(Co, 1));
        v128_t R   = wasm_i32x4_add(B, Co);
        wasm_v128_store(&c0[i], R);
        wasm_v128_store(&c1[i], G);
        wasm_v128_store(&c2[i], B);
    }
    for (; i < n; i++) {
        int32_t Y = c0[i], Co = c1[i], Cg = c2[i];
        int32_t tmp = Y - (Cg >> 1);
        int32_t G = Cg + tmp;
        int32_t B = tmp - (Co >> 1);
        int32_t R = B + Co;
        c0[i] = R; c1[i] = G; c2[i] = B;
    }
}

/* Horizontal Squeeze: splits w into w_avg = (w+1)/2 and w_res = w/2 */
static void squeeze_horiz_fwd(JxlImage *img, int32_t c) {
    JxlChannel *src = &img->ch[c];
    int32_t w = src->w, h = src->h;
    int32_t w_avg = (w + 1) >> 1;
    int32_t w_res = w >> 1;
    if (w_res <= 0) return;

    int32_t dst_c = img->num_ch++;
    int32_t *avg = (int32_t *)glorp_malloc((size_t)w_avg * (size_t)h * sizeof(int32_t));
    int32_t *res = (int32_t *)glorp_malloc((size_t)w_res * (size_t)h * sizeof(int32_t));

    for (int32_t y = 0; y < h; y++) {
        const int32_t *row = src->data + (size_t)y * (size_t)w;
        int32_t *arow = avg + (size_t)y * (size_t)w_avg;
        int32_t *rrow = res + (size_t)y * (size_t)w_res;
        for (int32_t x = 0; x < w_res; x++) {
            int32_t p0 = row[2 * x];
            int32_t p1 = row[2 * x + 1];
            int32_t diff = p0 - p1;
            arow[x] = p1 + floor_div2(diff);
            rrow[x] = diff;
        }
        if (w & 1) arow[w_avg - 1] = row[w - 1];
        for (int32_t x = 0; x < w_res; x++) {
            int32_t B = (x > 0) ? arow[x - 1] : arow[0];
            int32_t A = arow[x];
            int32_t N = (x + 1 < w_avg) ? arow[x + 1] : A;
            rrow[x] -= smooth_tendency(B, A, N);
        }
    }

    SqueezeStep *st = &img->steps[img->num_steps++];
    st->horizontal = 1;
    st->src_ch = c;
    st->dst_ch = dst_c;
    st->orig_w = w;
    st->orig_h = h;

    img->ch[dst_c].data = res;
    img->ch[dst_c].w = w_res;
    img->ch[dst_c].h = h;
    img->ch[dst_c].level = src->level + 1;
    img->ch[dst_c].orig_c = src->orig_c;

    src->data = avg;
    src->w = w_avg;
    src->level += 1;
}

/* Vertical Squeeze: splits h into h_avg = (h+1)/2 and h_res = h/2 */
static void squeeze_vert_fwd(JxlImage *img, int32_t c) {
    JxlChannel *src = &img->ch[c];
    int32_t w = src->w, h = src->h;
    int32_t h_avg = (h + 1) >> 1;
    int32_t h_res = h >> 1;
    if (h_res <= 0) return;

    int32_t dst_c = img->num_ch++;
    int32_t *avg = (int32_t *)glorp_malloc((size_t)w * (size_t)h_avg * sizeof(int32_t));
    int32_t *res = (int32_t *)glorp_malloc((size_t)w * (size_t)h_res * sizeof(int32_t));

    for (int32_t y = 0; y < h_res; y++) {
        const int32_t *r0 = src->data + (size_t)(2 * y) * (size_t)w;
        const int32_t *r1 = src->data + (size_t)(2 * y + 1) * (size_t)w;
        int32_t *arow = avg + (size_t)y * (size_t)w;
        int32_t *rrow = res + (size_t)y * (size_t)w;
        for (int32_t x = 0; x < w; x++) {
            int32_t diff = r0[x] - r1[x];
            arow[x] = r1[x] + floor_div2(diff);
            rrow[x] = diff;
        }
    }
    if (h & 1) {
        const int32_t *rlast = src->data + (size_t)(h - 1) * (size_t)w;
        int32_t *alast = avg + (size_t)(h_avg - 1) * (size_t)w;
        for (int32_t x = 0; x < w; x++) alast[x] = rlast[x];
    }
    for (int32_t y = 0; y < h_res; y++) {
        const int32_t *prev = avg + (size_t)((y > 0) ? (y - 1) : 0) * (size_t)w;
        const int32_t *curr = avg + (size_t)y * (size_t)w;
        const int32_t *next = avg + (size_t)((y + 1 < h_avg) ? (y + 1) : y) * (size_t)w;
        int32_t *rrow = res + (size_t)y * (size_t)w;
        for (int32_t x = 0; x < w; x++) {
            rrow[x] -= smooth_tendency(prev[x], curr[x], next[x]);
        }
    }

    SqueezeStep *st = &img->steps[img->num_steps++];
    st->horizontal = 0;
    st->src_ch = c;
    st->dst_ch = dst_c;
    st->orig_w = w;
    st->orig_h = h;

    img->ch[dst_c].data = res;
    img->ch[dst_c].w = w;
    img->ch[dst_c].h = h_res;
    img->ch[dst_c].level = src->level + 1;
    img->ch[dst_c].orig_c = src->orig_c;

    src->data = avg;
    src->h = h_avg;
    src->level += 1;
}

void jxl_squeeze_pyramid_forward(JxlImage *img, int32_t levels) {
    /* Apply multi-resolution H+V Squeeze across Y, Co, Cg channels (3 levels -> 21 channels) */
    for (int32_t lv = 0; lv < levels; lv++) {
        for (int32_t c = 0; c < 3; c++) {
            squeeze_horiz_fwd(img, c);
            squeeze_vert_fwd(img, c);
        }
    }
}

void jxl_squeeze_pyramid_inverse(JxlImage *img) {
    for (int32_t s = img->num_steps - 1; s >= 0; s--) {
        const SqueezeStep *st = &img->steps[s];
        JxlChannel *avg_ch = &img->ch[st->src_ch];
        JxlChannel *res_ch = &img->ch[st->dst_ch];
        int32_t ow = st->orig_w, oh = st->orig_h;
        int32_t *out = (int32_t *)glorp_malloc((size_t)ow * (size_t)oh * sizeof(int32_t));

        if (st->horizontal) {
            int32_t w_avg = avg_ch->w, w_res = res_ch->w;
            for (int32_t y = 0; y < oh; y++) {
                const int32_t *arow = avg_ch->data + (size_t)y * (size_t)w_avg;
                const int32_t *rrow = res_ch->data + (size_t)y * (size_t)w_res;
                int32_t *orow = out + (size_t)y * (size_t)ow;
                for (int32_t x = 0; x < w_res; x++) {
                    int32_t B = (x > 0) ? arow[x - 1] : arow[0];
                    int32_t A = arow[x];
                    int32_t N = (x + 1 < w_avg) ? arow[x + 1] : A;
                    int32_t diff = rrow[x] + smooth_tendency(B, A, N);
                    int32_t p1 = A - floor_div2(diff);
                    orow[2 * x]     = p1 + diff;
                    orow[2 * x + 1] = p1;
                }
                if (ow & 1) orow[ow - 1] = arow[w_avg - 1];
            }
        } else {
            int32_t h_avg = avg_ch->h, h_res = res_ch->h;
            for (int32_t y = 0; y < h_res; y++) {
                const int32_t *prev = avg_ch->data + (size_t)((y > 0) ? (y - 1) : 0) * (size_t)ow;
                const int32_t *curr = avg_ch->data + (size_t)y * (size_t)ow;
                const int32_t *next = avg_ch->data + (size_t)((y + 1 < h_avg) ? (y + 1) : y) * (size_t)ow;
                const int32_t *rrow = res_ch->data + (size_t)y * (size_t)ow;
                int32_t *o0 = out + (size_t)(2 * y) * (size_t)ow;
                int32_t *o1 = out + (size_t)(2 * y + 1) * (size_t)ow;
                for (int32_t x = 0; x < ow; x++) {
                    int32_t diff = rrow[x] + smooth_tendency(prev[x], curr[x], next[x]);
                    int32_t p1 = curr[x] - floor_div2(diff);
                    o0[x] = p1 + diff;
                    o1[x] = p1;
                }
            }
            if (oh & 1) {
                const int32_t *alast = avg_ch->data + (size_t)(h_avg - 1) * (size_t)ow;
                int32_t *olast = out + (size_t)(oh - 1) * (size_t)ow;
                for (int32_t x = 0; x < ow; x++) olast[x] = alast[x];
            }
        }

        avg_ch->data = out;
        avg_ch->w = ow;
        avg_ch->h = oh;
        avg_ch->level -= 1;
    }
    img->num_ch = 3;
    img->num_steps = 0;
}

/* Vectorized relaxed-SIMD energy digest over all squeezed subband channels */
uint32_t jxl_channel_simd_checksum(const JxlImage *img) {
    const v128_t lut = wasm_i8x16_const(7, 13, 19, 29, 37, 43, 53, 61, 67, 73, 83, 89, 97, 103, 109, 113);
    const v128_t mask0f = wasm_i8x16_splat(0x0F);
    const v128_t weights = wasm_i8x16_const(1, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53);
    v128_t acc = wasm_i32x4_splat(0);

    for (int32_t c = 0; c < img->num_ch; c++) {
        size_t n = (size_t)img->ch[c].w * (size_t)img->ch[c].h;
        const int32_t *p = img->ch[c].data;
        uint8_t tmp[16];
        for (size_t i = 0; i + 16 <= n; i += 16) {
            for (int k = 0; k < 16; k++) tmp[k] = (uint8_t)(p[i + (size_t)k] & 0x0F);
            v128_t idx = wasm_v128_and(wasm_v128_load(tmp), mask0f);
            v128_t mapped = wasm_i8x16_relaxed_swizzle(lut, idx);
            /* weights strictly in [1, 53] <= 127 (deterministic i7x16 domain) */
            acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(mapped, weights, acc);
        }
    }
    int32_t lanes[4];
    wasm_v128_store(lanes, acc);
    return (uint32_t)(lanes[0] ^ (lanes[1] * 2654435761u) ^ (lanes[2] * 2246822519u) ^ (lanes[3] * 3266489917u));
}
