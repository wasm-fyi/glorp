#include <wasm_simd128.h>
#include <math.h>
#include <stdint.h>

typedef struct {
    double x;
    double y;
} Vec2D;

double simd_poly_area_and_centroid(const Vec2D *verts, int nv, Vec2D *out_centroid) {
    double area2 = 0.0;
    double cx = 0.0;
    double cy = 0.0;
    for (int i = 0; i < nv; i++) {
        int j = (i + 1 == nv) ? 0 : i + 1;
        v128_t va = wasm_v128_load(&verts[i]);
        v128_t vb = wasm_v128_load(&verts[j]);
        // cross = va.x * vb.y - va.y * vb.x
        v128_t vb_swap = wasm_i64x2_shuffle(vb, vb, 1, 0);
        v128_t prod = wasm_f64x2_mul(va, vb_swap);
        double cross = wasm_f64x2_extract_lane(prod, 0) - wasm_f64x2_extract_lane(prod, 1);
        v128_t sum = wasm_f64x2_add(va, vb);
        area2 += cross;
        cx += wasm_f64x2_extract_lane(sum, 0) * cross;
        cy += wasm_f64x2_extract_lane(sum, 1) * cross;
    }
    if (fabs(area2) > 1e-12) {
        out_centroid->x = cx / (3.0 * area2);
        out_centroid->y = cy / (3.0 * area2);
    } else {
        out_centroid->x = verts[0].x;
        out_centroid->y = verts[0].y;
    }
    return 0.5 * area2;
}

int simd_point_in_convex_poly(const Vec2D *verts, int nv, double px, double py) {
    v128_t p = wasm_f64x2_make(px, py);
    for (int i = 0; i < nv; i++) {
        int j = (i + 1 == nv) ? 0 : i + 1;
        v128_t a = wasm_v128_load(&verts[i]);
        v128_t b = wasm_v128_load(&verts[j]);
        v128_t ab = wasm_f64x2_sub(b, a);
        v128_t ap = wasm_f64x2_sub(p, a);
        v128_t ap_swap = wasm_i64x2_shuffle(ap, ap, 1, 0);
        v128_t prod = wasm_f64x2_mul(ab, ap_swap);
        double cross = wasm_f64x2_extract_lane(prod, 0) - wasm_f64x2_extract_lane(prod, 1);
        if (cross < -1e-9) return 0;
    }
    return 1;
}

double simd_polyline_length(const Vec2D *pts, int n) {
    double total = 0.0;
    int i = 0;
    for (; i + 1 < n; i++) {
        v128_t a = wasm_v128_load(&pts[i]);
        v128_t b = wasm_v128_load(&pts[i + 1]);
        v128_t d = wasm_f64x2_sub(b, a);
        v128_t d2 = wasm_f64x2_mul(d, d);
        double dist2 = wasm_f64x2_extract_lane(d2, 0) + wasm_f64x2_extract_lane(d2, 1);
        total += sqrt(dist2);
    }
    return total;
}
