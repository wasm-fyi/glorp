#include "welzl.hpp"

namespace welzl {

static inline double dist2_3d(const Pt3 &a, const Pt3 &b) {
    double dx = a.x - b.x;
    double dy = a.y - b.y;
    double dz = a.z - b.z;
    return dx * dx + dy * dy + dz * dz;
}

static inline Sphere sphere_from_1(const Pt3 &a) {
    return Sphere{a.x, a.y, a.z, 0.0, 0.0, 1};
}

static inline Sphere sphere_from_2(const Pt3 &a, const Pt3 &b) {
    double cx = 0.5 * (a.x + b.x);
    double cy = 0.5 * (a.y + b.y);
    double cz = 0.5 * (a.z + b.z);
    double r2 = 0.25 * dist2_3d(a, b);
    return Sphere{cx, cy, cz, sqrt(r2), r2, 2};
}

static Sphere sphere_from_3(const Pt3 &a, const Pt3 &b, const Pt3 &c) {
    double abx = b.x - a.x, aby = b.y - a.y, abz = b.z - a.z;
    double acx = c.x - a.x, acy = c.y - a.y, acz = c.z - a.z;
    double cx = aby * acz - abz * acy;
    double cy = abz * acx - abx * acz;
    double cz = abx * acy - aby * acx;
    double cross2 = cx * cx + cy * cy + cz * cz;
    if (cross2 < 1e-18) {
        Sphere s1 = sphere_from_2(a, b);
        Sphere s2 = sphere_from_2(b, c);
        Sphere s3 = sphere_from_2(a, c);
        Sphere best = (s1.r2 >= s2.r2) ? s1 : s2;
        return (s3.r2 >= best.r2) ? s3 : best;
    }
    double ab2 = abx * abx + aby * aby + abz * abz;
    double ac2 = acx * acx + acy * acy + acz * acz;
    // (|ac|^2 (cross x ab) + |ab|^2 (ac x cross)) / (2 |cross|^2)
    double t1x = cy * abz - cz * aby;
    double t1y = cz * abx - cx * abz;
    double t1z = cx * aby - cy * abx;
    double t2x = acy * cz - acz * cy;
    double t2y = acz * cx - acx * cz;
    double t2z = acx * cy - acy * cx;
    double inv = 0.5 / cross2;
    double ux = (ac2 * t1x + ab2 * t2x) * inv;
    double uy = (ac2 * t1y + ab2 * t2y) * inv;
    double uz = (ac2 * t1z + ab2 * t2z) * inv;
    double r2 = ux * ux + uy * uy + uz * uz;
    return Sphere{a.x + ux, a.y + uy, a.z + uz, sqrt(r2), r2, 3};
}

static Sphere sphere_from_4(const Pt3 &a, const Pt3 &b, const Pt3 &c, const Pt3 &d) {
    double b0 = b.x - a.x, b1 = b.y - a.y, b2 = b.z - a.z;
    double c0 = c.x - a.x, c1 = c.y - a.y, c2 = c.z - a.z;
    double d0 = d.x - a.x, d1 = d.y - a.y, d2 = d.z - a.z;

    double det = b0 * (c1 * d2 - c2 * d1)
               - b1 * (c0 * d2 - c2 * d0)
               + b2 * (c0 * d1 - c1 * d0);
    if (fabs(det) < 1e-12) {
        // Coplanar fallback: best 3-point sphere containing all 4
        Sphere cands[4] = {
            sphere_from_3(a, b, c),
            sphere_from_3(a, b, d),
            sphere_from_3(a, c, d),
            sphere_from_3(b, c, d)
        };
        const Pt3 *pts4[4] = {&a, &b, &c, &d};
        Sphere best = cands[0];
        double best_r2 = 1e300;
        for (int i = 0; i < 4; ++i) {
            bool ok = true;
            for (int j = 0; j < 4; ++j) {
                if (dist2_3d(Pt3{cands[i].cx, cands[i].cy, cands[i].cz}, *pts4[j]) >
                    cands[i].r2 * (1.0 + 1e-10) + 1e-11) {
                    ok = false;
                    break;
                }
            }
            if (ok && cands[i].r2 < best_r2) {
                best_r2 = cands[i].r2;
                best = cands[i];
            }
        }
        return best;
    }

    double rb = 0.5 * (b0 * b0 + b1 * b1 + b2 * b2);
    double rc = 0.5 * (c0 * c0 + c1 * c1 + c2 * c2);
    double rd = 0.5 * (d0 * d0 + d1 * d1 + d2 * d2);

    double ux = (rb * (c1 * d2 - c2 * d1) - b1 * (rc * d2 - c2 * rd) + b2 * (rc * d1 - c1 * rd)) / det;
    double uy = (b0 * (rc * d2 - c2 * rd) - rb * (c0 * d2 - c2 * d0) + b2 * (c0 * rd - rc * d0)) / det;
    double uz = (b0 * (c1 * rd - rc * d1) - b1 * (c0 * rd - rc * d0) + rb * (c0 * d1 - c1 * d0)) / det;
    double r2 = ux * ux + uy * uy + uz * uz;
    return Sphere{a.x + ux, a.y + uy, a.z + uz, sqrt(r2), r2, 4};
}

static inline bool contains_3d(const Sphere &s, const Pt3 &p) {
    double dx = p.x - s.cx;
    double dy = p.y - s.cy;
    double dz = p.z - s.cz;
    return dx * dx + dy * dy + dz * dz <= s.r2 * (1.0 + 1e-11) + 1e-12;
}

Sphere min_enclosing_sphere(Pt3 *pts, int32_t n, uint64_t seed, int32_t *out_updates) {
    if (n <= 0) {
        if (out_updates) *out_updates = 0;
        return Sphere{0.0, 0.0, 0.0, 0.0, 0.0, 0};
    }
    uint64_t rng = seed ^ 0xd6e8feb86659fd93ULL;
    for (int32_t i = n - 1; i > 0; --i) {
        int32_t j = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)(i + 1));
        Pt3 tmp = pts[i];
        pts[i] = pts[j];
        pts[j] = tmp;
    }

    int32_t updates = 0;
    Sphere s = sphere_from_1(pts[0]);
    for (int32_t i = 1; i < n; ++i) {
        const Pt3 &p = pts[i];
        if (!contains_3d(s, p)) {
            ++updates;
            s = sphere_from_1(p);
            for (int32_t j = 0; j < i; ++j) {
                const Pt3 &q = pts[j];
                if (!contains_3d(s, q)) {
                    ++updates;
                    s = sphere_from_2(p, q);
                    for (int32_t k = 0; k < j; ++k) {
                        const Pt3 &r = pts[k];
                        if (!contains_3d(s, r)) {
                            ++updates;
                            s = sphere_from_3(p, q, r);
                            for (int32_t l = 0; l < k; ++l) {
                                const Pt3 &w = pts[l];
                                if (!contains_3d(s, w)) {
                                    ++updates;
                                    s = sphere_from_4(p, q, r, w);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (out_updates) *out_updates = updates;
    return s;
}

bool verify_sphere_simd(const Pt3 *pts, int32_t n, const Sphere &s, double *out_max_d2) {
    v128_t vcx = wasm_f64x2_splat(s.cx);
    v128_t vcy = wasm_f64x2_splat(s.cy);
    v128_t vcz = wasm_f64x2_splat(s.cz);
    double max_d2 = 0.0;
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_f64x2_make(pts[i].x, pts[i + 1].x);
        v128_t vy = wasm_f64x2_make(pts[i].y, pts[i + 1].y);
        v128_t vz = wasm_f64x2_make(pts[i].z, pts[i + 1].z);
        v128_t dx = wasm_f64x2_sub(vx, vcx);
        v128_t dy = wasm_f64x2_sub(vy, vcy);
        v128_t dz = wasm_f64x2_sub(vz, vcz);
        v128_t d2 = wasm_f64x2_relaxed_madd(
            dx, dx,
            wasm_f64x2_relaxed_madd(dy, dy, wasm_f64x2_mul(dz, dz)));
        double d0 = wasm_f64x2_extract_lane(d2, 0);
        double d1 = wasm_f64x2_extract_lane(d2, 1);
        if (d0 > max_d2) max_d2 = d0;
        if (d1 > max_d2) max_d2 = d1;
    }
    for (; i < n; ++i) {
        double dx = pts[i].x - s.cx;
        double dy = pts[i].y - s.cy;
        double dz = pts[i].z - s.cz;
        double d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > max_d2) max_d2 = d2;
    }
    if (out_max_d2) *out_max_d2 = max_d2;
    return max_d2 <= s.r2 * (1.0 + 1e-10) + 1e-11;
}

} // namespace welzl
