#include <stddef.h>
#include <stdint.h>
#include <array>
#include <cmath>
#include <vector>
#include "glorp_shim.h"
#include "mapbox/earcut.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

using Point2 = std::array<double, 2>;
using Ring = std::vector<Point2>;
using Polygon = std::vector<Ring>;

namespace {

uint64_t quant_f64(double v) {
    double s = v * 1000000.0;
    int64_t q = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    return static_cast<uint64_t>(q);
}

double ring_signed_area(const Ring &r) {
    double a = 0.0;
    const size_t n = r.size();
    for (size_t i = 0; i < n; ++i) {
        const Point2 &p = r[i];
        const Point2 &q = r[(i + 1) % n];
        a += p[0] * q[1] - q[0] * p[1];
    }
    return 0.5 * a;
}

double polygon_net_area(const Polygon &poly) {
    if (poly.empty()) return 0.0;
    double area = std::abs(ring_signed_area(poly[0]));
    for (size_t i = 1; i < poly.size(); ++i) {
        area -= std::abs(ring_signed_area(poly[i]));
    }
    return area;
}

double triangulated_area(const Polygon &poly, const std::vector<uint32_t> &indices) {
    std::vector<Point2> flat;
    size_t total = 0;
    for (size_t r = 0; r < poly.size(); ++r) total += poly[r].size();
    flat.reserve(total);
    for (size_t r = 0; r < poly.size(); ++r) {
        for (size_t i = 0; i < poly[r].size(); ++i) {
            flat.push_back(poly[r][i]);
        }
    }
    double sum = 0.0;
    for (size_t i = 0; i + 2 < indices.size(); i += 3) {
        const Point2 &a = flat[indices[i]];
        const Point2 &b = flat[indices[i + 1]];
        const Point2 &c = flat[indices[i + 2]];
        sum += 0.5 * std::abs((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]));
    }
    return sum;
}

bool verify_triangulation(const Polygon &poly, std::vector<uint32_t> &out_indices) {
    out_indices = mapbox::earcut<uint32_t>(poly);
    if (out_indices.empty() || (out_indices.size() % 3) != 0) return false;

    size_t total_verts = 0;
    for (size_t i = 0; i < poly.size(); ++i) total_verts += poly[i].size();
    const size_t holes = poly.size() - 1;
    const size_t expected_tris = total_verts + 2 * holes - 2;
    if (out_indices.size() / 3 != expected_tris) return false;

    double expected_area = polygon_net_area(poly);
    double actual_area = triangulated_area(poly, out_indices);
    return std::abs(actual_area - expected_area) <= 1e-6 * (1.0 + expected_area);
}

bool verify_kat() {
    // 1. Unit square [0,10]^2 with concentric hole [2,8]^2: 8 vertices, 1 hole -> 8 tris, area = 64
    Polygon poly;
    Ring outer;
    outer.push_back({0.0, 0.0});
    outer.push_back({10.0, 0.0});
    outer.push_back({10.0, 10.0});
    outer.push_back({0.0, 10.0});
    Ring hole;
    hole.push_back({2.0, 2.0});
    hole.push_back({2.0, 8.0});
    hole.push_back({8.0, 8.0});
    hole.push_back({8.0, 2.0});
    poly.push_back(outer);
    poly.push_back(hole);

    std::vector<uint32_t> idx;
    if (!verify_triangulation(poly, idx)) return false;
    if (idx.size() != 24) return false;

    // 2. Concave C-shaped polygon with 2 disjoint triangular holes
    Polygon cpoly;
    Ring c_outer;
    c_outer.push_back({0.0, 0.0});
    c_outer.push_back({12.0, 0.0});
    c_outer.push_back({12.0, 3.0});
    c_outer.push_back({4.0, 3.0});
    c_outer.push_back({4.0, 9.0});
    c_outer.push_back({12.0, 9.0});
    c_outer.push_back({12.0, 12.0});
    c_outer.push_back({0.0, 12.0});
    Ring h1;
    h1.push_back({1.0, 1.0});
    h1.push_back({1.0, 5.0});
    h1.push_back({3.0, 1.0});
    Ring h2;
    h2.push_back({1.0, 7.0});
    h2.push_back({1.0, 11.0});
    h2.push_back({3.0, 11.0});
    cpoly.push_back(c_outer);
    cpoly.push_back(h1);
    cpoly.push_back(h2);

    return verify_triangulation(cpoly, idx);
}

uint64_t hash_triangulation(uint64_t acc, const Polygon &poly, const std::vector<uint32_t> &indices) {
    std::vector<Point2> flat;
    for (size_t r = 0; r < poly.size(); ++r) {
        for (size_t i = 0; i < poly[r].size(); ++i) {
            flat.push_back(poly[r][i]);
        }
    }
    acc = glorp_fnv1a64_u64(acc, indices.size());
    for (size_t i = 0; i + 2 < indices.size(); i += 3) {
        const Point2 &a = flat[indices[i]];
        const Point2 &b = flat[indices[i + 1]];
        const Point2 &c = flat[indices[i + 2]];
        acc = glorp_fnv1a64_u64(acc, (static_cast<uint64_t>(indices[i]) << 32) |
                                     (static_cast<uint64_t>(indices[i + 1]) << 16) |
                                      static_cast<uint64_t>(indices[i + 2]));
        acc = glorp_fnv1a64_u64(acc, quant_f64((a[0] + b[0] + c[0]) / 3.0));
        acc = glorp_fnv1a64_u64(acc, quant_f64((a[1] + b[1] + c[1]) / 3.0));
    }
    return acc;
}

Ring make_star_ring(double cx, double cy, double r_base, double r_amp, int spikes, int n_pts, bool cw) {
    Ring ring;
    ring.reserve(static_cast<size_t>(n_pts));
    for (int i = 0; i < n_pts; ++i) {
        int idx = cw ? (n_pts - 1 - i) : i;
        double th = (2.0 * M_PI * static_cast<double>(idx)) / static_cast<double>(n_pts);
        double r = r_base + r_amp * std::cos(static_cast<double>(spikes) * th)
                          + 0.35 * r_amp * std::sin(static_cast<double>(spikes * 2 + 1) * th);
        ring.push_back({cx + r * std::cos(th), cy + r * std::sin(th)});
    }
    return ring;
}

} // namespace

extern "C" uint32_t benchmark() {
    glorp_heap_reset();

    if (!verify_kat()) {
        return 0xDEAD0001u;
    }

    uint64_t acc = glorp_fnv1a64_init();
    std::vector<uint32_t> indices;

    // 1. Concave 128-vertex fjord/star island with 3 non-convex holes (triggers Z-order Morton index)
    {
        Polygon fjord;
        fjord.push_back(make_star_ring(0.0, 0.0, 50.0, 14.0, 7, 128, false));
        fjord.push_back(make_star_ring(-14.0,  6.0, 7.5, 2.2, 5, 24, true));
        fjord.push_back(make_star_ring( 16.0, -5.0, 8.0, 2.5, 4, 24, true));
        fjord.push_back(make_star_ring(  2.0, 18.0, 6.0, 1.5, 6, 20, true));
        if (!verify_triangulation(fjord, indices)) return 0xDEAD0002u;
        acc = hash_triangulation(acc, fjord, indices);
    }

    // 2. Comb/serrated rectilinear gear polygon (120 outer vertices) with 4 holes
    {
        Polygon gear;
        Ring outer;
        const int teeth = 30;
        for (int i = 0; i < teeth; ++i) {
            double a0 = (2.0 * M_PI * i) / teeth;
            double a1 = (2.0 * M_PI * (i + 0.25)) / teeth;
            double a2 = (2.0 * M_PI * (i + 0.50)) / teeth;
            double a3 = (2.0 * M_PI * (i + 0.75)) / teeth;
            double r_in = 34.0;
            double r_out = 42.0 + 3.0 * std::sin(a0 * 3.0);
            outer.push_back({r_in * std::cos(a0), r_in * std::sin(a0)});
            outer.push_back({r_out * std::cos(a1), r_out * std::sin(a1)});
            outer.push_back({r_out * std::cos(a2), r_out * std::sin(a2)});
            outer.push_back({r_in * std::cos(a3), r_in * std::sin(a3)});
        }
        gear.push_back(outer);
        for (int h = 0; h < 4; ++h) {
            double ha = (2.0 * M_PI * h) / 4.0 + 0.35;
            gear.push_back(make_star_ring(16.0 * std::cos(ha), 16.0 * std::sin(ha), 5.5, 1.2, 3, 18, true));
        }
        if (!verify_triangulation(gear, indices)) return 0xDEAD0003u;
        acc = hash_triangulation(acc, gear, indices);
    }

    // 3. Spiral concave ribbon with 2 diamond holes
    {
        Polygon spiral;
        Ring outer;
        const int N = 48;
        for (int i = 0; i < N; ++i) {
            double t = static_cast<double>(i) / static_cast<double>(N - 1);
            double ang = t * 2.6 * M_PI;
            double rad = 14.0 + 26.0 * t;
            outer.push_back({rad * std::cos(ang), rad * std::sin(ang)});
        }
        for (int i = N - 1; i >= 0; --i) {
            double t = static_cast<double>(i) / static_cast<double>(N - 1);
            double ang = t * 2.6 * M_PI;
            double rad = 10.0 + 26.0 * t;
            outer.push_back({rad * std::cos(ang), rad * std::sin(ang)});
        }
        spiral.push_back(outer);
        if (!verify_triangulation(spiral, indices)) return 0xDEAD0004u;
        acc = hash_triangulation(acc, spiral, indices);
    }

    return static_cast<uint32_t>(acc ^ (acc >> 32));
}
