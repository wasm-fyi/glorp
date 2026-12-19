#include "vello.h"
#include <string.h>

void stripbuf_init(StripBuf *sb) {
    sb->strip_cap = 256;
    sb->strip_len = 0;
    sb->strips = (Strip *)glorp_malloc(sb->strip_cap * sizeof(Strip));

    sb->alpha_cap = 4096;
    sb->alpha_len = 0;
    sb->alphas = (uint8_t *)glorp_malloc(sb->alpha_cap);
}

void stripbuf_clear(StripBuf *sb) {
    sb->strip_len = 0;
    sb->alpha_len = 0;
}

static void stripbuf_push_strip(StripBuf *sb, Strip st) {
    if (sb->strip_len >= sb->strip_cap) {
        sb->strip_cap *= 2u;
        sb->strips = (Strip *)glorp_realloc(sb->strips, sb->strip_cap * sizeof(Strip));
    }
    sb->strips[sb->strip_len++] = st;
}

static uint32_t stripbuf_alloc_alphas(StripBuf *sb, uint32_t bytes) {
    while (sb->alpha_len + bytes > sb->alpha_cap) {
        sb->alpha_cap *= 2u;
        sb->alphas = (uint8_t *)glorp_realloc(sb->alphas, sb->alpha_cap);
    }
    uint32_t off = sb->alpha_len;
    sb->alpha_len += bytes;
    return off;
}

/* Convert 4-lane float winding/coverage to 4 uint8_t alpha values [0, 255] using Relaxed SIMD */
static inline void pack_col_alpha(v128_t area, FillRule rule, uint8_t out[4]) {
    v128_t cov;
    if (rule == FILL_NONZERO) {
        v128_t a = wasm_f32x4_abs(area);
        cov = wasm_f32x4_relaxed_min(a, wasm_f32x4_splat(1.0f));
    } else {
        /* Even-odd: |area - 2 * round(area / 2)| */
        v128_t half = wasm_f32x4_mul(area, wasm_f32x4_splat(0.5f));
        v128_t fl = wasm_f32x4_floor(wasm_f32x4_add(half, wasm_f32x4_splat(0.5f)));
        v128_t folded = wasm_f32x4_relaxed_nmadd(fl, wasm_f32x4_splat(2.0f), area);
        cov = wasm_f32x4_relaxed_min(wasm_f32x4_abs(folded), wasm_f32x4_splat(1.0f));
    }
    /* Scale to [0, 255] with rounding via relaxed_madd + relaxed_trunc */
    v128_t scaled = wasm_f32x4_relaxed_madd(cov, wasm_f32x4_splat(255.0f), wasm_f32x4_splat(0.5f));
    v128_t clamped = wasm_f32x4_relaxed_max(wasm_f32x4_splat(0.0f),
                     wasm_f32x4_relaxed_min(scaled, wasm_f32x4_splat(255.0f)));
    v128_t iv = wasm_i32x4_relaxed_trunc_f32x4(clamped);
    out[0] = (uint8_t)wasm_i32x4_extract_lane(iv, 0);
    out[1] = (uint8_t)wasm_i32x4_extract_lane(iv, 1);
    out[2] = (uint8_t)wasm_i32x4_extract_lane(iv, 2);
    out[3] = (uint8_t)wasm_i32x4_extract_lane(iv, 3);
}

static inline bool backdrop_is_filled(v128_t backdrop, FillRule rule) {
    float w = wasm_f32x4_extract_lane(backdrop, 0);
    int32_t wi = (int32_t)(w >= 0.0f ? (w + 0.5f) : (w - 0.5f));
    if (rule == FILL_NONZERO) {
        return wi != 0;
    } else {
        return (wi & 1) != 0;
    }
}

/* Integrate one downward segment (clipped to tile [tx0, tx0+4] x [ty0, ty0+4]) across 4 columns x 4 rows */
static inline void integrate_seg_in_tile(
    const LineSeg *seg,
    float tx0,
    float ty0,
    v128_t col_area[4],
    v128_t *tile_delta
) {
    float x0 = seg->x0, y0 = seg->y0;
    float x1 = seg->x1, y1 = seg->y1;
    float dir = (float)seg->dir;

    /* 1. Clip vertically to tile y band [ty0, ty0 + 4] */
    float ty1 = ty0 + 4.0f;
    if (y1 <= ty0 || y0 >= ty1) return;
    if (y0 < ty0) {
        float t = (ty0 - y0) / (y1 - y0);
        x0 = x0 + t * (x1 - x0);
        y0 = ty0;
    }
    if (y1 > ty1) {
        float t = (ty1 - y0) / (y1 - y0);
        x1 = x0 + t * (x1 - x0);
        y1 = ty1;
    }
    if (y1 - y0 < 1e-6f) return;

    /* 2. Clip horizontally to tile x band [tx0, tx0 + 4] */
    float tx1 = tx0 + 4.0f;
    float xmin = (x0 < x1) ? x0 : x1;
    float xmax = (x0 > x1) ? x0 : x1;
    if (xmax < tx0 || xmin >= tx1) return;

    if (xmin < tx0 || xmax > tx1) {
        float dx = x1 - x0;
        if (__builtin_fabsf(dx) < 1e-7f) {
            if (x0 < tx0 || x0 >= tx1) return;
        } else {
            float inv_dx = 1.0f / dx;
            float t_lo = (tx0 - x0) * inv_dx;
            float t_hi = (tx1 - x0) * inv_dx;
            if (t_lo > t_hi) {
                float tmp = t_lo; t_lo = t_hi; t_hi = tmp;
            }
            if (t_lo < 0.0f) t_lo = 0.0f;
            if (t_hi > 1.0f) t_hi = 1.0f;
            if (t_hi <= t_lo + 1e-7f) return;
            float nx0 = x0 + t_lo * dx;
            float ny0 = y0 + t_lo * (y1 - y0);
            float nx1 = x0 + t_hi * dx;
            float ny1 = y0 + t_hi * (y1 - y0);
            x0 = nx0; y0 = ny0;
            x1 = nx1; y1 = ny1;
        }
    }

    float dy_tot = y1 - y0;
    if (dy_tot < 1e-6f) return;

    /* Vectorized 4-row vertical clipping: rows r = 0,1,2,3 span [ty0+r, ty0+r+1] */
    v128_t row_y0 = wasm_f32x4_make(ty0, ty0 + 1.0f, ty0 + 2.0f, ty0 + 3.0f);
    v128_t row_y1 = wasm_f32x4_add(row_y0, wasm_f32x4_splat(1.0f));
    v128_t vy0 = wasm_f32x4_splat(y0);
    v128_t vy1 = wasm_f32x4_splat(y1);

    v128_t sy0 = wasm_f32x4_relaxed_max(vy0, row_y0);
    v128_t sy1 = wasm_f32x4_relaxed_min(vy1, row_y1);
    v128_t rdy = wasm_f32x4_relaxed_max(wasm_f32x4_splat(0.0f), wasm_f32x4_sub(sy1, sy0));
    v128_t vdir = wasm_f32x4_splat(dir);

    /* Add total signed dy per row to tile_delta (for tiles strictly right of tx) */
    *tile_delta = wasm_f32x4_relaxed_madd(rdy, vdir, *tile_delta);

    /* Compute x at sy0 and sy1 for all 4 rows in parallel */
    float slope_xy = (x1 - x0) / dy_tot;
    v128_t vslope = wasm_f32x4_splat(slope_xy);
    v128_t vx0 = wasm_f32x4_splat(x0);
    v128_t sx0 = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(sy0, vy0), vslope, vx0);
    v128_t sx1 = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(sy1, vy0), vslope, vx0);

    /* Local x relative to tile left edge tx0 */
    v128_t vtx0 = wasm_f32x4_splat(tx0);
    v128_t lx0 = wasm_f32x4_sub(sx0, vtx0);
    v128_t lx1 = wasm_f32x4_sub(sx1, vtx0);
    v128_t lmin = wasm_f32x4_relaxed_min(lx0, lx1);
    v128_t lmax = wasm_f32x4_relaxed_max(lx0, lx1);
    v128_t lspan = wasm_f32x4_sub(lmax, lmin);
    v128_t safe_inv_span = wasm_f32x4_div(
        wasm_f32x4_splat(1.0f),
        wasm_f32x4_relaxed_max(lspan, wasm_f32x4_splat(1e-6f))
    );
    v128_t signed_rdy = wasm_f32x4_mul(rdy, vdir);

    /* For each of the 4 pixel columns c = 0..3 spanning [c, c+1] */
    for (uint32_t c = 0; c < 4u; c++) {
        v128_t cx0 = wasm_f32x4_splat((float)c);
        v128_t cx1 = wasm_f32x4_splat((float)(c + 1u));

        /* Portion strictly left of column c: [lmin, min(lmax, cx0)] */
        v128_t left_end = wasm_f32x4_relaxed_min(lmax, cx0);
        v128_t left_w = wasm_f32x4_relaxed_max(wasm_f32x4_splat(0.0f), wasm_f32x4_sub(left_end, lmin));

        /* Portion inside column [cx0, cx1] */
        v128_t in_a = wasm_f32x4_relaxed_max(lmin, cx0);
        v128_t in_b = wasm_f32x4_relaxed_min(lmax, cx1);
        v128_t in_w = wasm_f32x4_relaxed_max(wasm_f32x4_splat(0.0f), wasm_f32x4_sub(in_b, in_a));

        /* Handle near-vertical sub-segments (lspan < 1e-5) without division artifacts */
        v128_t is_vert = wasm_f32x4_lt(lspan, wasm_f32x4_splat(1e-5f));

        /* Sloped branch: fraction of dy left of col + fraction inside col * (cx1 - mid_x) */
        v128_t frac_left = wasm_f32x4_mul(left_w, safe_inv_span);
        v128_t frac_in   = wasm_f32x4_mul(in_w, safe_inv_span);
        v128_t mid_in    = wasm_f32x4_mul(wasm_f32x4_add(in_a, in_b), wasm_f32x4_splat(0.5f));
        v128_t trap_w    = wasm_f32x4_sub(cx1, mid_in);
        v128_t cov_slope = wasm_f32x4_relaxed_madd(frac_in, trap_w, frac_left);

        /* Vertical branch: clamp(cx1 - lmin, 0, 1) */
        v128_t cov_vert = wasm_f32x4_relaxed_max(
            wasm_f32x4_splat(0.0f),
            wasm_f32x4_relaxed_min(wasm_f32x4_sub(cx1, lmin), wasm_f32x4_splat(1.0f))
        );

        v128_t cov_frac = wasm_i8x16_relaxed_laneselect(cov_vert, cov_slope, is_vert);
        col_area[c] = wasm_f32x4_relaxed_madd(signed_rdy, cov_frac, col_area[c]);
    }
}

/* Stage 2 & 3: Bin line segments into 4x4 tiles, radix-sort by (ty, tx),
 * compute analytical coverage + horizontal backdrop prefix sum, emit sparse Strips */
uint32_t vello_render_strips(const LineBuf *lb, FillRule rule, StripBuf *out_strips, uint64_t *out_crossings) {
    stripbuf_clear(out_strips);
    if (lb->len == 0u) return 0u;

    /* Count crossings first (or grow dynamically) */
    uint32_t cross_cap = lb->len * 4u + 64u;
    uint32_t cross_len = 0u;
    TileCrossing *cross = (TileCrossing *)glorp_malloc(cross_cap * sizeof(TileCrossing));

    for (uint32_t i = 0; i < lb->len; i++) {
        const LineSeg *s = &lb->segs[i];
        int32_t ty0 = (int32_t)__builtin_floorf(s->y0 * 0.25f);
        int32_t ty1 = (int32_t)__builtin_floorf((s->y1 - 1e-5f) * 0.25f);
        if (ty0 < 0) ty0 = 0;
        if (ty1 >= (int32_t)VELLO_TILES_Y) ty1 = (int32_t)VELLO_TILES_Y - 1;
        if (ty1 < ty0) continue;

        float dy_tot = s->y1 - s->y0;
        float inv_dy = 1.0f / (dy_tot + 1e-12f);

        for (int32_t ty = ty0; ty <= ty1; ty++) {
            float ry0 = (float)ty * 4.0f;
            float ry1 = ry0 + 4.0f;
            float cy0 = (s->y0 > ry0) ? s->y0 : ry0;
            float cy1 = (s->y1 < ry1) ? s->y1 : ry1;
            if (cy1 <= cy0 + 1e-6f) continue;

            float t0 = (cy0 - s->y0) * inv_dy;
            float t1 = (cy1 - s->y0) * inv_dy;
            float cx0 = s->x0 + t0 * (s->x1 - s->x0);
            float cx1 = s->x0 + t1 * (s->x1 - s->x0);
            float xmin = (cx0 < cx1) ? cx0 : cx1;
            float xmax = (cx0 > cx1) ? cx0 : cx1;

            int32_t tx0 = (int32_t)__builtin_floorf(xmin * 0.25f);
            int32_t tx1 = (int32_t)__builtin_floorf(xmax * 0.25f);
            if (tx0 < 0) tx0 = 0;
            if (tx1 >= (int32_t)VELLO_TILES_X) tx1 = (int32_t)VELLO_TILES_X - 1;

            for (int32_t tx = tx0; tx <= tx1; tx++) {
                if (cross_len >= cross_cap) {
                    cross_cap *= 2u;
                    cross = (TileCrossing *)glorp_realloc(cross, cross_cap * sizeof(TileCrossing));
                }
                cross[cross_len].tile_key = ((uint32_t)ty << 16) | (uint32_t)tx;
                cross[cross_len].seg_idx = i;
                cross_len++;
            }
        }
    }

    if (out_crossings) *out_crossings += (uint64_t)cross_len;
    if (cross_len == 0u) {
        glorp_free(cross);
        return 0u;
    }

    /* 2-pass counting sort by tx (64 buckets) then ty (64 buckets) */
    TileCrossing *tmp = (TileCrossing *)glorp_malloc(cross_len * sizeof(TileCrossing));
    uint32_t cnt[VELLO_TILES_X + 1u];

    /* Pass 1: sort by tx (lower 16 bits) */
    memset(cnt, 0, sizeof(cnt));
    for (uint32_t i = 0; i < cross_len; i++) {
        cnt[(cross[i].tile_key & 0xFFFFu) + 1u]++;
    }
    for (uint32_t b = 1u; b <= VELLO_TILES_X; b++) cnt[b] += cnt[b - 1u];
    for (uint32_t i = 0; i < cross_len; i++) {
        uint32_t tx = cross[i].tile_key & 0xFFFFu;
        tmp[cnt[tx]++] = cross[i];
    }

    /* Pass 2: sort by ty (upper 16 bits) */
    uint32_t cnt_y[VELLO_TILES_Y + 1u];
    memset(cnt_y, 0, sizeof(cnt_y));
    for (uint32_t i = 0; i < cross_len; i++) {
        cnt_y[(tmp[i].tile_key >> 16) + 1u]++;
    }
    for (uint32_t b = 1u; b <= VELLO_TILES_Y; b++) cnt_y[b] += cnt_y[b - 1u];
    for (uint32_t i = 0; i < cross_len; i++) {
        uint32_t ty = tmp[i].tile_key >> 16;
        cross[cnt_y[ty]++] = tmp[i];
    }
    glorp_free(tmp);

    /* Stage 3: Sweep sorted tiles, compute 4x4 analytical coverage + backdrop prefix sum,
     * coalesce adjacent active tiles into sparse Strips and record solid interior gaps */
    uint32_t idx = 0u;
    while (idx < cross_len) {
        uint32_t ty = cross[idx].tile_key >> 16;
        v128_t backdrop = wasm_f32x4_splat(0.0f);
        uint32_t prev_tx_end = 0u;

        bool in_strip = false;
        Strip cur_strip;
        memset(&cur_strip, 0, sizeof(cur_strip));

        while (idx < cross_len && (cross[idx].tile_key >> 16) == ty) {
            uint32_t tx = cross[idx].tile_key & 0xFFFFu;
            uint32_t key = cross[idx].tile_key;

            /* Find all crossings in this tile (tx, ty) */
            uint32_t tile_start = idx;
            while (idx < cross_len && cross[idx].tile_key == key) idx++;

            /* Check if we broke adjacency with previous active tile */
            bool has_gap = (tx > prev_tx_end);
            bool gap_filled = has_gap && backdrop_is_filled(backdrop, rule);

            if (has_gap && in_strip) {
                stripbuf_push_strip(out_strips, cur_strip);
                in_strip = false;
            }

            if (!in_strip) {
                cur_strip.x = (uint16_t)(tx * 4u);
                cur_strip.y = (uint16_t)ty;
                cur_strip.col_offset = out_strips->alpha_len;
                cur_strip.col_len = 0u;
                cur_strip.winding = (int16_t)wasm_f32x4_extract_lane(backdrop, 0);
                cur_strip.fill_gap = gap_filled ? 1u : 0u;
                cur_strip.gap_x0 = (uint16_t)(prev_tx_end * 4u);
                cur_strip.gap_x1 = (uint16_t)(tx * 4u);
                in_strip = true;
            }

            /* Integrate all segments crossing (tx, ty) */
            v128_t col_area[4] = { backdrop, backdrop, backdrop, backdrop };
            v128_t tile_delta = wasm_f32x4_splat(0.0f);
            float tx0 = (float)(tx * 4u);
            float ty0 = (float)(ty * 4u);
            for (uint32_t j = tile_start; j < idx; j++) {
                integrate_seg_in_tile(&lb->segs[cross[j].seg_idx], tx0, ty0, col_area, &tile_delta);
            }

            /* Pack 4 columns x 4 rows = 16 alpha bytes */
            uint32_t aoff = stripbuf_alloc_alphas(out_strips, 16u);
            for (uint32_t c = 0; c < 4u; c++) {
                pack_col_alpha(col_area[c], rule, &out_strips->alphas[aoff + c * 4u]);
            }
            cur_strip.col_len += 4u;

            /* Advance backdrop prefix sum */
            backdrop = wasm_f32x4_add(backdrop, tile_delta);
            prev_tx_end = tx + 1u;
        }

        if (in_strip) {
            stripbuf_push_strip(out_strips, cur_strip);
        }

        /* Trailing filled interior to right edge of viewport (if shape exits right border) */
        if (prev_tx_end < VELLO_TILES_X && backdrop_is_filled(backdrop, rule)) {
            Strip tail;
            memset(&tail, 0, sizeof(tail));
            tail.x = (uint16_t)(VELLO_WIDTH);
            tail.y = (uint16_t)ty;
            tail.col_offset = out_strips->alpha_len;
            tail.col_len = 0u;
            tail.winding = (int16_t)wasm_f32x4_extract_lane(backdrop, 0);
            tail.fill_gap = 1u;
            tail.gap_x0 = (uint16_t)(prev_tx_end * 4u);
            tail.gap_x1 = (uint16_t)VELLO_WIDTH;
            stripbuf_push_strip(out_strips, tail);
        }
    }

    glorp_free(cross);
    return out_strips->strip_len;
}
