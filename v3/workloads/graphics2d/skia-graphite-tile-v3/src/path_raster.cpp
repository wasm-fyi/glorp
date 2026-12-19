#include "graphite.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace graphite {

static inline void push_edge(FlatPath &out, float x0, float y0, float x1, float y1) {
    if (out.count >= MAX_FLAT_EDGES) return;
    out.edges[out.count++] = {x0, y0, x1, y1};
    if (x0 < out.min_x) out.min_x = x0;
    if (x1 < out.min_x) out.min_x = x1;
    if (x0 > out.max_x) out.max_x = x0;
    if (x1 > out.max_x) out.max_x = x1;
    if (y0 < out.min_y) out.min_y = y0;
    if (y1 < out.min_y) out.min_y = y1;
    if (y0 > out.max_y) out.max_y = y0;
    if (y1 > out.max_y) out.max_y = y1;
}

static void flatten_quad(FlatPath &out, Vec2 p0, Vec2 p1, Vec2 p2, int depth) {
    float err = fabsf(p0.x - 2.0f * p1.x + p2.x) + fabsf(p0.y - 2.0f * p1.y + p2.y);
    if (err <= 0.35f || depth >= 5) {
        push_edge(out, p0.x, p0.y, p2.x, p2.y);
        return;
    }
    Vec2 m0 = {0.5f * (p0.x + p1.x), 0.5f * (p0.y + p1.y)};
    Vec2 m1 = {0.5f * (p1.x + p2.x), 0.5f * (p1.y + p2.y)};
    Vec2 mid = {0.5f * (m0.x + m1.x), 0.5f * (m0.y + m1.y)};
    flatten_quad(out, p0, m0, mid, depth + 1);
    flatten_quad(out, mid, m1, p2, depth + 1);
}

static void flatten_cubic(FlatPath &out, Vec2 p0, Vec2 p1, Vec2 p2, Vec2 p3, int depth) {
    float e1 = fabsf(p0.x - 2.0f * p1.x + p2.x) + fabsf(p0.y - 2.0f * p1.y + p2.y);
    float e2 = fabsf(p1.x - 2.0f * p2.x + p3.x) + fabsf(p1.y - 2.0f * p2.y + p3.y);
    if ((e1 > e2 ? e1 : e2) <= 0.35f || depth >= 5) {
        push_edge(out, p0.x, p0.y, p3.x, p3.y);
        return;
    }
    Vec2 q0 = {0.5f * (p0.x + p1.x), 0.5f * (p0.y + p1.y)};
    Vec2 q1 = {0.5f * (p1.x + p2.x), 0.5f * (p1.y + p2.y)};
    Vec2 q2 = {0.5f * (p2.x + p3.x), 0.5f * (p2.y + p3.y)};
    Vec2 r0 = {0.5f * (q0.x + q1.x), 0.5f * (q0.y + q1.y)};
    Vec2 r1 = {0.5f * (q1.x + q2.x), 0.5f * (q1.y + q2.y)};
    Vec2 m = {0.5f * (r0.x + r1.x), 0.5f * (r0.y + r1.y)};
    flatten_cubic(out, p0, q0, r0, m, depth + 1);
    flatten_cubic(out, m, r1, q2, p3, depth + 1);
}

void flatten_path(const VectorPath &path, const Affine2D &ctm, FlatPath &out) {
    out.count = 0;
    out.min_x = 1e9f;
    out.min_y = 1e9f;
    out.max_x = -1e9f;
    out.max_y = -1e9f;

    Vec2 cur = {0.0f, 0.0f};
    Vec2 sub = {0.0f, 0.0f};
    bool has_cur = false;
    uint16_t pi = 0;

    for (uint16_t vi = 0; vi < path.verb_count; ++vi) {
        switch (path.verbs[vi]) {
            case PathVerb::MoveTo: {
                cur = ctm.apply(path.pts[pi++]);
                sub = cur;
                has_cur = true;
                break;
            }
            case PathVerb::LineTo: {
                Vec2 p = ctm.apply(path.pts[pi++]);
                if (has_cur) push_edge(out, cur.x, cur.y, p.x, p.y);
                cur = p;
                has_cur = true;
                break;
            }
            case PathVerb::QuadTo: {
                Vec2 c = ctm.apply(path.pts[pi++]);
                Vec2 p = ctm.apply(path.pts[pi++]);
                if (has_cur) flatten_quad(out, cur, c, p, 0);
                cur = p;
                has_cur = true;
                break;
            }
            case PathVerb::CubicTo: {
                Vec2 c1 = ctm.apply(path.pts[pi++]);
                Vec2 c2 = ctm.apply(path.pts[pi++]);
                Vec2 p = ctm.apply(path.pts[pi++]);
                if (has_cur) flatten_cubic(out, cur, c1, c2, p, 0);
                cur = p;
                has_cur = true;
                break;
            }
            case PathVerb::Close: {
                if (has_cur && (fabsf(cur.x - sub.x) > 1e-4f || fabsf(cur.y - sub.y) > 1e-4f)) {
                    push_edge(out, cur.x, cur.y, sub.x, sub.y);
                }
                cur = sub;
                break;
            }
        }
    }
}

/// Analytic subpixel scanline coverage rasterizer producing an R8 mask (w x h)
/// localized to `(origin_x, origin_y)`.
void rasterize_analytic_mask(const FlatPath &fp, int origin_x, int origin_y,
                             int w, int h, bool even_odd, uint8_t *out_r8) {
    if (w <= 0 || h <= 0) return;
    int32_t *cells = (int32_t *)glorp_calloc((size_t)(w + 1) * (size_t)h, sizeof(int32_t));
    if (!cells) return;

    const float ox = (float)origin_x;
    const float oy = (float)origin_y;

    for (uint16_t ei = 0; ei < fp.count; ++ei) {
        float x0 = fp.edges[ei].x0 - ox;
        float y0 = fp.edges[ei].y0 - oy;
        float x1 = fp.edges[ei].x1 - ox;
        float y1 = fp.edges[ei].y1 - oy;
        if (fabsf(y1 - y0) < 1e-5f) continue;

        int32_t dir = 1;
        if (y1 < y0) {
            dir = -1;
            float tx = x0; x0 = x1; x1 = tx;
            float ty = y0; y0 = y1; y1 = ty;
        }
        if (y1 <= 0.0f || y0 >= (float)h) continue;

        float inv_dy = 1.0f / (y1 - y0);
        float dx_dy = (x1 - x0) * inv_dy;

        int r0 = (int)floorf(y0);
        if (r0 < 0) r0 = 0;
        int r1 = (int)floorf(y1 - 1e-5f);
        if (r1 >= h) r1 = h - 1;

        for (int row = r0; row <= r1; ++row) {
            float sy0 = y0 > (float)row ? y0 : (float)row;
            float sy1 = y1 < (float)(row + 1) ? y1 : (float)(row + 1);
            float dy = sy1 - sy0;
            if (dy <= 0.0f) continue;

            float ym = 0.5f * (sy0 + sy1);
            float xm = x0 + (ym - y0) * dx_dy;
            int32_t cover_q12 = (int32_t)(dy * 4096.0f + 0.5f) * dir;

            if (xm <= 0.0f) {
                cells[row * (w + 1)] += cover_q12;
            } else if (xm < (float)w) {
                int ix = (int)xm;
                float fx = xm - (float)ix;
                int32_t c0 = (int32_t)((float)cover_q12 * (1.0f - fx));
                int32_t c1 = cover_q12 - c0;
                cells[row * (w + 1) + ix] += c0;
                cells[row * (w + 1) + ix + 1] += c1;
            }
        }
    }

    // Prefix-sum scanline resolution with nonzero or even-odd rule
    for (int row = 0; row < h; ++row) {
        const int32_t *src = cells + row * (w + 1);
        uint8_t *dst = out_r8 + row * w;
        int32_t acc = 0;
        for (int col = 0; col < w; ++col) {
            acc += src[col];
            int32_t v = acc < 0 ? -acc : acc;
            int32_t a = v >> 4; // Q12 -> 0..256
            if (even_odd) {
                a &= 511;
                if (a > 255) a = 511 - a;
            } else {
                if (a > 255) a = 255;
            }
            dst[col] = (uint8_t)a;
        }
    }
    glorp_free(cells);
}

/// Wasm 3.0 `relaxed-simd` analytic SDF stroke distance-field generator.
/// Evaluates exact unsigned distance from 4 pixel centers `(px+0.5 .. px+3.5, py+0.5)`
/// to every polyline segment (with optional dash modulation along cumulative arc length),
/// returning Q8.8 signed distance values in `out_q88`.
void generate_analytic_sdf_simd(const FlatPath &fp, int origin_x, int origin_y,
                                int w, int h, float dash_period, int16_t *out_q88) {
    if (w <= 0 || h <= 0) return;

    // Precompute localized segment parameters and cumulative arc length for dashing
    struct SegParam {
        float ax, ay, bx, by;
        float dx, dy, inv_len2, len;
        float cum_s;
    };
    SegParam *segs = (SegParam *)glorp_malloc((size_t)(fp.count + 1) * sizeof(SegParam));
    if (!segs) return;

    int n_segs = 0;
    float cum = 0.0f;
    const float ox = (float)origin_x;
    const float oy = (float)origin_y;
    for (uint16_t i = 0; i < fp.count; ++i) {
        float ax = fp.edges[i].x0 - ox;
        float ay = fp.edges[i].y0 - oy;
        float bx = fp.edges[i].x1 - ox;
        float by = fp.edges[i].y1 - oy;
        float dx = bx - ax;
        float dy = by - ay;
        float l2 = dx * dx + dy * dy;
        if (l2 < 1e-6f) continue;
        float len = sqrtf(l2);
        segs[n_segs++] = {ax, ay, bx, by, dx, dy, 1.0f / l2, len, cum};
        cum += len;
    }

    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_q88 = wasm_f32x4_splat(256.0f);
    const v128_t v_maxd = wasm_f32x4_splat(127.0f);
    const v128_t v_offsets = wasm_f32x4_make(0.5f, 1.5f, 2.5f, 3.5f);
    const bool has_dash = dash_period > 1.0f;
    const float half_dash = 0.55f * dash_period;

    for (int y = 0; y < h; ++y) {
        v128_t v_py = wasm_f32x4_splat((float)y + 0.5f);
        int16_t *row_out = out_q88 + y * w;

        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t v_px = wasm_f32x4_add(wasm_f32x4_splat((float)x), v_offsets);
            v128_t best_d2 = wasm_f32x4_splat(1e12f);

            for (int si = 0; si < n_segs; ++si) {
                const SegParam &s = segs[si];
                v128_t pax = wasm_f32x4_sub(v_px, wasm_f32x4_splat(s.ax));
                v128_t pay = wasm_f32x4_sub(v_py, wasm_f32x4_splat(s.ay));

                // t = clamp((pax*dx + pay*dy) * inv_len2, 0, 1) via relaxed FMA & relaxed min/max
                v128_t dot = wasm_f32x4_relaxed_madd(
                    pax, wasm_f32x4_splat(s.dx),
                    wasm_f32x4_mul(pay, wasm_f32x4_splat(s.dy)));
                v128_t t = wasm_f32x4_mul(dot, wasm_f32x4_splat(s.inv_len2));
                t = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(t, v_zero), v_one);

                // rx = pax - dx*t, ry = pay - dy*t via relaxed nmadd
                v128_t rx = wasm_f32x4_relaxed_nmadd(t, wasm_f32x4_splat(s.dx), pax);
                v128_t ry = wasm_f32x4_relaxed_nmadd(t, wasm_f32x4_splat(s.dy), pay);
                v128_t d2 = wasm_f32x4_relaxed_madd(rx, rx, wasm_f32x4_mul(ry, ry));

                if (has_dash) {
                    // Penalize dash-off intervals along segment arc length
                    float t_lanes[4];
                    wasm_v128_store(t_lanes, t);
                    float pen[4];
                    for (int k = 0; k < 4; ++k) {
                        float arc_s = s.cum_s + t_lanes[k] * s.len;
                        float phase = arc_s - floorf(arc_s / dash_period) * dash_period;
                        if (phase > half_dash) {
                            float gap = (phase - half_dash);
                            float gap_end = dash_period - phase;
                            float dg = gap < gap_end ? gap : gap_end;
                            pen[k] = dg * dg;
                        } else {
                            pen[k] = 0.0f;
                        }
                    }
                    d2 = wasm_f32x4_add(d2, wasm_v128_load(pen));
                }

                best_d2 = wasm_f32x4_relaxed_min(best_d2, d2);
            }

            v128_t dist = wasm_f32x4_sqrt(best_d2);
            dist = wasm_f32x4_relaxed_min(dist, v_maxd);
            v128_t q = wasm_i32x4_relaxed_trunc_f32x4(
                wasm_f32x4_relaxed_madd(dist, v_q88, wasm_f32x4_splat(0.5f)));

            int32_t ql[4];
            wasm_v128_store(ql, q);
            row_out[x + 0] = (int16_t)ql[0];
            row_out[x + 1] = (int16_t)ql[1];
            row_out[x + 2] = (int16_t)ql[2];
            row_out[x + 3] = (int16_t)ql[3];
        }

        // Scalar tail for non-multiple-of-4 widths
        for (; x < w; ++x) {
            float px = (float)x + 0.5f;
            float py = (float)y + 0.5f;
            float best_d2 = 1e12f;
            for (int si = 0; si < n_segs; ++si) {
                const SegParam &s = segs[si];
                float pax = px - s.ax;
                float pay = py - s.ay;
                float t = (pax * s.dx + pay * s.dy) * s.inv_len2;
                if (t < 0.0f) t = 0.0f;
                if (t > 1.0f) t = 1.0f;
                float rx = pax - s.dx * t;
                float ry = pay - s.dy * t;
                float d2 = rx * rx + ry * ry;
                if (has_dash) {
                    float arc_s = s.cum_s + t * s.len;
                    float phase = arc_s - floorf(arc_s / dash_period) * dash_period;
                    if (phase > half_dash) {
                        float gap = phase - half_dash;
                        float gap_end = dash_period - phase;
                        float dg = gap < gap_end ? gap : gap_end;
                        d2 += dg * dg;
                    }
                }
                if (d2 < best_d2) best_d2 = d2;
            }
            float dist = sqrtf(best_d2);
            if (dist > 127.0f) dist = 127.0f;
            row_out[x] = (int16_t)(dist * 256.0f + 0.5f);
        }
    }

    glorp_free(segs);
}

} // namespace graphite
