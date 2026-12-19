#include "welzl.hpp"

namespace welzl {

static inline double dist2_2d(const Pt2 &a, const Pt2 &b) {
    double dx = a.x - b.x;
    double dy = a.y - b.y;
    return dx * dx + dy * dy;
}

static inline Circle circle_from_1(const Pt2 &a) {
    return Circle{a.x, a.y, 0.0, 0.0, 1};
}

static inline Circle circle_from_2(const Pt2 &a, const Pt2 &b) {
    double cx = 0.5 * (a.x + b.x);
    double cy = 0.5 * (a.y + b.y);
    double r2 = 0.25 * dist2_2d(a, b);
    return Circle{cx, cy, sqrt(r2), r2, 2};
}

static Circle circle_from_3(const Pt2 &a, const Pt2 &b, const Pt2 &c) {
    double bx = b.x - a.x;
    double by = b.y - a.y;
    double cx = c.x - a.x;
    double cy = c.y - a.y;
    double d = 2.0 * (bx * cy - by * cx);
    if (fabs(d) < 1e-12) {
        // Collinear fallback: largest diameter pair
        Circle c1 = circle_from_2(a, b);
        Circle c2 = circle_from_2(b, c);
        Circle c3 = circle_from_2(a, c);
        Circle best = (c1.r2 >= c2.r2) ? c1 : c2;
        return (c3.r2 >= best.r2) ? c3 : best;
    }
    double b2 = bx * bx + by * by;
    double c2 = cx * cx + cy * cy;
    double ux = (cy * b2 - by * c2) / d;
    double uy = (bx * c2 - cx * b2) / d;
    double r2 = ux * ux + uy * uy;
    return Circle{a.x + ux, a.y + uy, sqrt(r2), r2, 3};
}

static inline bool contains_2d(const Circle &c, const Pt2 &p) {
    double dx = p.x - c.cx;
    double dy = p.y - c.cy;
    return dx * dx + dy * dy <= c.r2 * (1.0 + 1e-11) + 1e-12;
}

static Circle trivial_circle(const Pt2 *bnd, int32_t nb) {
    if (nb == 0) return Circle{0.0, 0.0, 0.0, 0.0, 0};
    if (nb == 1) return circle_from_1(bnd[0]);
    if (nb == 2) return circle_from_2(bnd[0], bnd[1]);
    return circle_from_3(bnd[0], bnd[1], bnd[2]);
}

// Tail-recursive outer scan helper with 2-point & 3-point boundary inner loops (exact Welzl incremental)
__attribute__((noinline))
static Circle welzl_2d_scan_tail(
    const Pt2 *pts,
    int32_t i,
    int32_t n,
    Circle c,
    int32_t *updates)
{
    if (i >= n) return c;
    const Pt2 &p = pts[i];
    if (!contains_2d(c, p)) {
        ++(*updates);
        c = circle_from_1(p);
        for (int32_t j = 0; j < i; ++j) {
            const Pt2 &q = pts[j];
            if (!contains_2d(c, q)) {
                ++(*updates);
                c = circle_from_2(p, q);
                for (int32_t k = 0; k < j; ++k) {
                    const Pt2 &r = pts[k];
                    if (!contains_2d(c, r)) {
                        ++(*updates);
                        c = circle_from_3(p, q, r);
                    }
                }
            }
        }
    }
    __attribute__((musttail))
    return welzl_2d_scan_tail(pts, i + 1, n, c, updates);
}

Circle min_enclosing_circle(Pt2 *pts, int32_t n, uint64_t seed, int32_t *out_updates) {
    if (n <= 0) {
        if (out_updates) *out_updates = 0;
        return trivial_circle(pts, 0);
    }
    // Fisher-Yates deterministic permutation
    uint64_t rng = seed ^ 0x9e3779b97f4a7c15ULL;
    for (int32_t i = n - 1; i > 0; --i) {
        int32_t j = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)(i + 1));
        Pt2 tmp = pts[i];
        pts[i] = pts[j];
        pts[j] = tmp;
    }

    int32_t updates = 0;
    Circle c = circle_from_1(pts[0]);
    c = welzl_2d_scan_tail(pts, 1, n, c, &updates);
    if (out_updates) *out_updates = updates;
    return c;
}

bool verify_circle_simd(const Pt2 *pts, int32_t n, const Circle &c, double *out_max_d2) {
    v128_t vcx = wasm_f64x2_splat(c.cx);
    v128_t vcy = wasm_f64x2_splat(c.cy);
    double max_d2 = 0.0;
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_f64x2_make(pts[i].x, pts[i + 1].x);
        v128_t vy = wasm_f64x2_make(pts[i].y, pts[i + 1].y);
        v128_t dx = wasm_f64x2_sub(vx, vcx);
        v128_t dy = wasm_f64x2_sub(vy, vcy);
        v128_t d2 = wasm_f64x2_relaxed_madd(dx, dx, wasm_f64x2_mul(dy, dy));
        double d0 = wasm_f64x2_extract_lane(d2, 0);
        double d1 = wasm_f64x2_extract_lane(d2, 1);
        if (d0 > max_d2) max_d2 = d0;
        if (d1 > max_d2) max_d2 = d1;
    }
    for (; i < n; ++i) {
        double dx = pts[i].x - c.cx;
        double dy = pts[i].y - c.cy;
        double d2 = dx * dx + dy * dy;
        if (d2 > max_d2) max_d2 = d2;
    }
    if (out_max_d2) *out_max_d2 = max_d2;
    return max_d2 <= c.r2 * (1.0 + 1e-10) + 1e-11;
}

} // namespace welzl
