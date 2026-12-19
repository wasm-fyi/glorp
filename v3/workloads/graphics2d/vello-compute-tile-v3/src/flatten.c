#include "vello.h"
#include <math.h>
#include <string.h>

void linebuf_init(LineBuf *lb) {
    lb->cap = 1024;
    lb->len = 0;
    lb->segs = (LineSeg *)glorp_malloc(lb->cap * sizeof(LineSeg));
}

void linebuf_clear(LineBuf *lb) {
    lb->len = 0;
}

static void linebuf_push_raw(LineBuf *lb, float x0, float y0, float x1, float y1, int8_t dir) {
    if (y1 - y0 < 1e-6f) return;
    if (lb->len >= lb->cap) {
        lb->cap *= 2u;
        lb->segs = (LineSeg *)glorp_realloc(lb->segs, lb->cap * sizeof(LineSeg));
    }
    LineSeg s;
    s.x0 = x0;
    s.y0 = y0;
    s.x1 = x1;
    s.y1 = y1;
    s.dir = dir;
    lb->segs[lb->len++] = s;
}

/* Clip a single segment to y in [0, H] and project x < 0 onto x = 0 so left backdrop is exact */
static void emit_clipped_seg(LineBuf *lb, Vec2 a, Vec2 b) {
    const float H = (float)VELLO_HEIGHT;
    const float W = (float)VELLO_WIDTH;

    if (__builtin_fabsf(b.y - a.y) < 1e-6f) return;

    int8_t dir = 1;
    if (a.y > b.y) {
        Vec2 tmp = a;
        a = b;
        b = tmp;
        dir = -1;
    }

    if (b.y <= 0.0f || a.y >= H) return;

    /* Vertical clip to [0, H] */
    if (a.y < 0.0f) {
        float t = (0.0f - a.y) / (b.y - a.y);
        a.x = a.x + t * (b.x - a.x);
        a.y = 0.0f;
    }
    if (b.y > H) {
        float t = (H - a.y) / (b.y - a.y);
        b.x = a.x + t * (b.x - a.x);
        b.y = H;
    }
    if (b.y - a.y < 1e-6f) return;

    /* Horizontal discard if strictly right of viewport */
    if (a.x >= W && b.x >= W) return;

    /* Horizontal projection if completely left of viewport */
    if (a.x <= 0.0f && b.x <= 0.0f) {
        linebuf_push_raw(lb, 0.0f, a.y, 0.0f, b.y, dir);
        return;
    }

    /* Split at x = 0 if crossing left boundary */
    if (a.x < 0.0f || b.x < 0.0f) {
        float t = (0.0f - a.x) / (b.x - a.x);
        float ym = a.y + t * (b.y - a.y);
        if (a.x < 0.0f) {
            linebuf_push_raw(lb, 0.0f, a.y, 0.0f, ym, dir);
            a.x = 0.0f;
            a.y = ym;
        } else {
            linebuf_push_raw(lb, 0.0f, ym, 0.0f, b.y, dir);
            b.x = 0.0f;
            b.y = ym;
        }
    }

    /* Clip right boundary x = W (segments beyond W have no effect on pixels in [0, W)) */
    if (a.x > W || b.x > W) {
        if (a.x > W && b.x > W) return;
        float t = (W - a.x) / (b.x - a.x);
        float ym = a.y + t * (b.y - a.y);
        if (a.x > W) {
            a.x = W;
            a.y = ym;
        } else {
            b.x = W;
            b.y = ym;
        }
    }

    linebuf_push_raw(lb, a.x, a.y, b.x, b.y, dir);
}

/* Adaptive flattening using Wang's formula (tolerance = 0.25 px) */
static void flatten_quad(LineBuf *lb, Vec2 p0, Vec2 p1, Vec2 p2) {
    float ex = p0.x - 2.0f * p1.x + p2.x;
    float ey = p0.y - 2.0f * p1.y + p2.y;
    float err = __builtin_sqrtf(ex * ex + ey * ey);
    /* Wang's formula: n = ceil(sqrt(err / (4 * tol))) with tol = 0.25 => n = ceil(sqrt(err)) */
    uint32_t steps = (uint32_t)__builtin_ceilf(__builtin_sqrtf(err));
    if (steps < 1u) steps = 1u;
    if (steps > 48u) steps = 48u;

    Vec2 prev = p0;
    float inv = 1.0f / (float)steps;
    for (uint32_t i = 1u; i <= steps; i++) {
        float t = (float)i * inv;
        float mt = 1.0f - t;
        Vec2 cur;
        cur.x = mt * mt * p0.x + 2.0f * mt * t * p1.x + t * t * p2.x;
        cur.y = mt * mt * p0.y + 2.0f * mt * t * p1.y + t * t * p2.y;
        emit_clipped_seg(lb, prev, cur);
        prev = cur;
    }
}

static void flatten_cubic(LineBuf *lb, Vec2 p0, Vec2 p1, Vec2 p2, Vec2 p3) {
    float d1x = p0.x - 2.0f * p1.x + p2.x;
    float d1y = p0.y - 2.0f * p1.y + p2.y;
    float d2x = p1.x - 2.0f * p2.x + p3.x;
    float d2y = p1.y - 2.0f * p2.y + p3.y;
    float e1 = d1x * d1x + d1y * d1y;
    float e2 = d2x * d2x + d2y * d2y;
    float emax = (e1 > e2) ? e1 : e2;
    /* Wang's formula for cubic: n = ceil(sqrt(0.75 * sqrt(emax) / tol)), tol = 0.25 => 3.0 * sqrt(emax) */
    uint32_t steps = (uint32_t)__builtin_ceilf(__builtin_sqrtf(3.0f * __builtin_sqrtf(emax)));
    if (steps < 1u) steps = 1u;
    if (steps > 64u) steps = 64u;

    Vec2 prev = p0;
    float inv = 1.0f / (float)steps;
    for (uint32_t i = 1u; i <= steps; i++) {
        float t = (float)i * inv;
        float mt = 1.0f - t;
        float mt2 = mt * mt;
        float t2 = t * t;
        Vec2 cur;
        cur.x = mt2 * mt * p0.x + 3.0f * mt2 * t * p1.x + 3.0f * mt * t2 * p2.x + t2 * t * p3.x;
        cur.y = mt2 * mt * p0.y + 3.0f * mt2 * t * p1.y + 3.0f * mt * t2 * p2.y + t2 * t * p3.y;
        emit_clipped_seg(lb, prev, cur);
        prev = cur;
    }
}

void vello_flatten_fill(const PathCmd *cmds, uint32_t count, Affine2D xform, LineBuf *out) {
    linebuf_clear(out);
    Vec2 start = {0.0f, 0.0f};
    Vec2 cur = {0.0f, 0.0f};
    bool has_subpath = false;

    for (uint32_t i = 0; i < count; i++) {
        PathCmd c = cmds[i];
        switch (c.tag) {
            case CMD_MOVE: {
                if (has_subpath) {
                    emit_clipped_seg(out, cur, start);
                }
                start = affine_apply(xform, c.p1);
                cur = start;
                has_subpath = true;
                break;
            }
            case CMD_LINE: {
                Vec2 p1 = affine_apply(xform, c.p1);
                emit_clipped_seg(out, cur, p1);
                cur = p1;
                break;
            }
            case CMD_QUAD: {
                Vec2 p1 = affine_apply(xform, c.p1);
                Vec2 p2 = affine_apply(xform, c.p2);
                flatten_quad(out, cur, p1, p2);
                cur = p2;
                break;
            }
            case CMD_CUBIC: {
                Vec2 p1 = affine_apply(xform, c.p1);
                Vec2 p2 = affine_apply(xform, c.p2);
                Vec2 p3 = affine_apply(xform, c.p3);
                flatten_cubic(out, cur, p1, p2, p3);
                cur = p3;
                break;
            }
            case CMD_CLOSE: {
                if (has_subpath) {
                    emit_clipped_seg(out, cur, start);
                    cur = start;
                    has_subpath = false;
                }
                break;
            }
        }
    }
    if (has_subpath) {
        emit_clipped_seg(out, cur, start);
    }
}

/* Polyline buffer for stroke expansion */
typedef struct {
    Vec2 *pts;
    uint32_t len;
    uint32_t cap;
} PolyBuf;

static void poly_push(PolyBuf *pb, Vec2 p) {
    if (pb->len > 0) {
        float dx = p.x - pb->pts[pb->len - 1u].x;
        float dy = p.y - pb->pts[pb->len - 1u].y;
        if (dx * dx + dy * dy < 1e-4f) return;
    }
    if (pb->len >= pb->cap) {
        pb->cap *= 2u;
        pb->pts = (Vec2 *)glorp_realloc(pb->pts, pb->cap * sizeof(Vec2));
    }
    pb->pts[pb->len++] = p;
}

static void expand_polyline_stroke(const PolyBuf *pb, bool closed, StrokeStyle style, LineBuf *out) {
    if (pb->len < 2u) return;
    float hw = 0.5f * style.width;
    uint32_t n = pb->len;
    Vec2 *left_pts = (Vec2 *)glorp_malloc((n + 2u) * sizeof(Vec2));
    Vec2 *right_pts = (Vec2 *)glorp_malloc((n + 2u) * sizeof(Vec2));
    uint32_t ln = 0, rn = 0;

    for (uint32_t i = 0; i < n; i++) {
        Vec2 p = pb->pts[i];
        Vec2 n_prev = {0.0f, 0.0f};
        Vec2 n_next = {0.0f, 0.0f};
        bool has_prev = (i > 0u) || closed;
        bool has_next = (i + 1u < n) || closed;

        if (has_prev) {
            Vec2 q = pb->pts[(i == 0u) ? (n - 1u) : (i - 1u)];
            float dx = p.x - q.x, dy = p.y - q.y;
            float inv_l = 1.0f / (__builtin_sqrtf(dx * dx + dy * dy) + 1e-7f);
            n_prev = (Vec2){-dy * inv_l, dx * inv_l};
        }
        if (has_next) {
            Vec2 q = pb->pts[(i + 1u == n) ? 0u : (i + 1u)];
            float dx = q.x - p.x, dy = q.y - p.y;
            float inv_l = 1.0f / (__builtin_sqrtf(dx * dx + dy * dy) + 1e-7f);
            n_next = (Vec2){-dy * inv_l, dx * inv_l};
        }

        Vec2 n_avg;
        float scale = hw;
        if (has_prev && has_next) {
            float bx = n_prev.x + n_next.x;
            float by = n_prev.y + n_next.y;
            float bl = __builtin_sqrtf(bx * bx + by * by);
            if (bl > 1e-4f) {
                n_avg = (Vec2){bx / bl, by / bl};
                float denom = n_avg.x * n_next.x + n_avg.y * n_next.y;
                if (denom > 0.25f && style.join == JOIN_MITER) {
                    float m = hw / denom;
                    if (m > hw * style.miter_limit) m = hw * style.miter_limit;
                    scale = m;
                }
            } else {
                n_avg = n_next;
            }
        } else {
            n_avg = has_next ? n_next : n_prev;
            if (style.cap == CAP_SQUARE) {
                Vec2 tang = {-n_avg.y, n_avg.x};
                float sign = has_next ? -1.0f : 1.0f;
                p.x += sign * tang.x * hw;
                p.y += sign * tang.y * hw;
            }
        }
        left_pts[ln++]  = (Vec2){p.x + n_avg.x * scale, p.y + n_avg.y * scale};
        right_pts[rn++] = (Vec2){p.x - n_avg.x * scale, p.y - n_avg.y * scale};
    }

    if (closed) {
        for (uint32_t i = 0; i < ln; i++) {
            emit_clipped_seg(out, left_pts[i], left_pts[(i + 1u) % ln]);
        }
        for (uint32_t i = rn; i > 0u; i--) {
            emit_clipped_seg(out, right_pts[i - 1u], right_pts[(i == 1u) ? (rn - 1u) : (i - 2u)]);
        }
    } else {
        for (uint32_t i = 0; i + 1u < ln; i++) {
            emit_clipped_seg(out, left_pts[i], left_pts[i + 1u]);
        }
        emit_clipped_seg(out, left_pts[ln - 1u], right_pts[rn - 1u]);
        for (uint32_t i = rn - 1u; i > 0u; i--) {
            emit_clipped_seg(out, right_pts[i], right_pts[i - 1u]);
        }
        emit_clipped_seg(out, right_pts[0], left_pts[0]);
    }

    glorp_free(left_pts);
    glorp_free(right_pts);
}

void vello_flatten_stroke(const PathCmd *cmds, uint32_t count, Affine2D xform, StrokeStyle style, LineBuf *out) {
    linebuf_clear(out);
    PolyBuf pb;
    pb.cap = 256;
    pb.len = 0;
    pb.pts = (Vec2 *)glorp_malloc(pb.cap * sizeof(Vec2));

    Vec2 cur = {0.0f, 0.0f};
    for (uint32_t i = 0; i < count; i++) {
        PathCmd c = cmds[i];
        switch (c.tag) {
            case CMD_MOVE: {
                if (pb.len >= 2u) {
                    expand_polyline_stroke(&pb, false, style, out);
                }
                pb.len = 0;
                cur = affine_apply(xform, c.p1);
                poly_push(&pb, cur);
                break;
            }
            case CMD_LINE: {
                cur = affine_apply(xform, c.p1);
                poly_push(&pb, cur);
                break;
            }
            case CMD_QUAD: {
                Vec2 p0 = cur;
                Vec2 p1 = affine_apply(xform, c.p1);
                Vec2 p2 = affine_apply(xform, c.p2);
                for (uint32_t s = 1u; s <= 12u; s++) {
                    float t = (float)s / 12.0f;
                    float mt = 1.0f - t;
                    Vec2 q = {
                        mt * mt * p0.x + 2.0f * mt * t * p1.x + t * t * p2.x,
                        mt * mt * p0.y + 2.0f * mt * t * p1.y + t * t * p2.y
                    };
                    poly_push(&pb, q);
                }
                cur = p2;
                break;
            }
            case CMD_CUBIC: {
                Vec2 p0 = cur;
                Vec2 p1 = affine_apply(xform, c.p1);
                Vec2 p2 = affine_apply(xform, c.p2);
                Vec2 p3 = affine_apply(xform, c.p3);
                for (uint32_t s = 1u; s <= 16u; s++) {
                    float t = (float)s / 16.0f;
                    float mt = 1.0f - t;
                    float mt2 = mt * mt;
                    float t2 = t * t;
                    Vec2 q = {
                        mt2 * mt * p0.x + 3.0f * mt2 * t * p1.x + 3.0f * mt * t2 * p2.x + t2 * t * p3.x,
                        mt2 * mt * p0.y + 3.0f * mt2 * t * p1.y + 3.0f * mt * t2 * p2.y + t2 * t * p3.y
                    };
                    poly_push(&pb, q);
                }
                cur = p3;
                break;
            }
            case CMD_CLOSE: {
                if (pb.len >= 2u) {
                    expand_polyline_stroke(&pb, true, style, out);
                }
                pb.len = 0;
                break;
            }
        }
    }
    if (pb.len >= 2u) {
        expand_polyline_stroke(&pb, false, style, out);
    }
    glorp_free(pb.pts);
}
