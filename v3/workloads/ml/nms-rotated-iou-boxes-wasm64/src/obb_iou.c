#include "obb.h"
#include <math.h>
#include <wasm_simd128.h>

void obb_prepare(ObbBox *box) {
    float hw = 0.5f * box->w;
    float hh = 0.5f * box->h;
    box->area = box->w * box->h;

    float c = cosf(box->angle);
    float s = sinf(box->angle);

    /* CCW local corners: (-hw,-hh), (+hw,-hh), (+hw,+hh), (-hw,+hh) */
    v128_t lx = wasm_f32x4_make(-hw,  hw, hw, -hw);
    v128_t ly = wasm_f32x4_make(-hh, -hh, hh,  hh);
    v128_t vc = wasm_f32x4_splat(c);
    v128_t vs = wasm_f32x4_splat(s);
    v128_t vcx = wasm_f32x4_splat(box->cx);
    v128_t vcy = wasm_f32x4_splat(box->cy);

    v128_t wx = wasm_f32x4_add(vcx, wasm_f32x4_sub(wasm_f32x4_mul(lx, vc), wasm_f32x4_mul(ly, vs)));
    v128_t wy = wasm_f32x4_add(vcy, wasm_f32x4_add(wasm_f32x4_mul(lx, vs), wasm_f32x4_mul(ly, vc)));

    wasm_v128_store(box->vx, wx);
    wasm_v128_store(box->vy, wy);

    float minx = box->vx[0], maxx = box->vx[0];
    float miny = box->vy[0], maxy = box->vy[0];
    for (int i = 1; i < 4; i++) {
        if (box->vx[i] < minx) minx = box->vx[i];
        if (box->vx[i] > maxx) maxx = box->vx[i];
        if (box->vy[i] < miny) miny = box->vy[i];
        if (box->vy[i] > maxy) maxy = box->vy[i];
    }
    box->xmin = minx;
    box->xmax = maxx;
    box->ymin = miny;
    box->ymax = maxy;
}

bool obb_aabb_overlap_simd(const ObbBox *a, const ObbBox *b) {
    v128_t a_max = wasm_f32x4_make(a->xmax, a->ymax, b->xmax, b->ymax);
    v128_t b_min = wasm_f32x4_make(b->xmin, b->ymin, a->xmin, a->ymin);
    v128_t cmp = wasm_f32x4_le(a_max, b_min);
    return wasm_i32x4_bitmask(cmp) == 0;
}

float obb_aabb_iou(const ObbBox *a, const ObbBox *b) {
    float ix0 = a->xmin > b->xmin ? a->xmin : b->xmin;
    float iy0 = a->ymin > b->ymin ? a->ymin : b->ymin;
    float ix1 = a->xmax < b->xmax ? a->xmax : b->xmax;
    float iy1 = a->ymax < b->ymax ? a->ymax : b->ymax;
    float iw = ix1 - ix0;
    float ih = iy1 - iy0;
    if (iw <= 0.0f || ih <= 0.0f) return 0.0f;
    float inter = iw * ih;
    float uni = a->area + b->area - inter;
    return uni > 1e-12f ? inter / uni : 0.0f;
}

typedef struct {
    float x;
    float y;
} Pt2;

static inline float cross2(Pt2 o, Pt2 a, Pt2 b) {
    return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
}

static inline Pt2 line_intersect(Pt2 p1, Pt2 p2, Pt2 e1, Pt2 e2) {
    float a1 = p2.y - p1.y;
    float b1 = p1.x - p2.x;
    float c1 = a1 * p1.x + b1 * p1.y;

    float a2 = e2.y - e1.y;
    float b2 = e1.x - e2.x;
    float c2 = a2 * e1.x + b2 * e1.y;

    float det = a1 * b2 - a2 * b1;
    if (fabsf(det) < 1e-12f) {
        return p1;
    }
    Pt2 out;
    out.x = (b2 * c1 - b1 * c2) / det;
    out.y = (a1 * c2 - a2 * c1) / det;
    return out;
}

/* Exact Sutherland-Hodgman convex polygon clipping for two CCW oriented boxes. */
float obb_polygon_iou(const ObbBox *a, const ObbBox *b) {
    if (!obb_aabb_overlap_simd(a, b)) {
        return 0.0f;
    }
    if (fabsf(a->angle) < 1e-6f && fabsf(b->angle) < 1e-6f) {
        return obb_aabb_iou(a, b);
    }

    Pt2 poly[12];
    Pt2 next[12];
    int n = 4;
    for (int i = 0; i < 4; i++) {
        poly[i].x = a->vx[i];
        poly[i].y = a->vy[i];
    }

    for (int e = 0; e < 4; e++) {
        if (n == 0) return 0.0f;
        Pt2 e1 = { b->vx[e], b->vy[e] };
        Pt2 e2 = { b->vx[(e + 1) & 3], b->vy[(e + 1) & 3] };

        int out_n = 0;
        Pt2 prev = poly[n - 1];
        bool prev_in = cross2(e1, e2, prev) >= -1e-6f;

        for (int i = 0; i < n; i++) {
            Pt2 curr = poly[i];
            bool curr_in = cross2(e1, e2, curr) >= -1e-6f;

            if (curr_in) {
                if (!prev_in && out_n < 12) {
                    next[out_n++] = line_intersect(prev, curr, e1, e2);
                }
                if (out_n < 12) {
                    next[out_n++] = curr;
                }
            } else if (prev_in && out_n < 12) {
                next[out_n++] = line_intersect(prev, curr, e1, e2);
            }
            prev = curr;
            prev_in = curr_in;
        }

        n = out_n;
        for (int i = 0; i < n; i++) {
            poly[i] = next[i];
        }
    }

    if (n < 3) return 0.0f;

    /* Shoelace area */
    float area2 = 0.0f;
    for (int i = 0; i < n; i++) {
        int j = (i + 1 == n) ? 0 : i + 1;
        area2 += poly[i].x * poly[j].y - poly[j].x * poly[i].y;
    }
    float inter = 0.5f * fabsf(area2);
    float uni = a->area + b->area - inter;
    if (uni <= 1e-12f) return 0.0f;
    float iou = inter / uni;
    if (iou > 1.0f) iou = 1.0f;
    return iou;
}
