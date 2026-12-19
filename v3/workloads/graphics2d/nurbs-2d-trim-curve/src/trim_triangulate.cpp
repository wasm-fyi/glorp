#include "nurbs.hpp"
#include <array>
#include "glorp_shim.h"
#include "mapbox/earcut.hpp"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

namespace nurbs {

namespace {

// Exact 9-point degree-2 rational NURBS circle of radius R centered at (cx, cy)
NurbsCurve make_rational_circle(float cx, float cy, float R, bool ccw) {
    constexpr float w_diag = 0.7071067811865475f; // sqrt(2)/2
    const float sy = ccw ? 1.0f : -1.0f;
    const float pts[9][3] = {
        {cx + R, cy, 1.0f},
        {cx + R, cy + R * sy, w_diag},
        {cx, cy + R * sy, 1.0f},
        {cx - R, cy + R * sy, w_diag},
        {cx - R, cy, 1.0f},
        {cx - R, cy - R * sy, w_diag},
        {cx, cy - R * sy, 1.0f},
        {cx + R, cy - R * sy, w_diag},
        {cx + R, cy, 1.0f},
    };
    NurbsCurve c;
    c.degree = 2;
    const float knots[12] = {0.f, 0.f, 0.f, 0.25f, 0.25f, 0.5f, 0.5f, 0.75f, 0.75f, 1.f, 1.f, 1.f};
    for (int i = 0; i < 12; ++i) c.knots.push_back(knots[i]);
    for (int i = 0; i < 9; ++i) {
        const float w = pts[i][2];
        c.ctrl.push_back({pts[i][0] * w, pts[i][1] * w, w, 0.0f});
    }
    return c;
}

// Smooth degree-3 closed rational NURBS lobed cam/turbine contour
NurbsCurve make_rational_cam_boundary(float cx, float cy, float r_base, float amp, int lobes) {
    constexpr int N = 16;
    NurbsCurve c;
    c.degree = 3;
    std::vector<HomoPoint> ring;
    for (int i = 0; i < N; ++i) {
        const float ang = static_cast<float>(i) * (2.0f * 3.14159265f / N);
        const float r = r_base + amp * cosf(static_cast<float>(lobes) * ang);
        const float w = 1.0f + 0.35f * sinf(static_cast<float>(lobes) * ang);
        const float x = cx + r * cosf(ang);
        const float y = cy + r * sinf(ang);
        ring.push_back({x * w, y * w, w, 0.0f});
    }
    // Periodic clamped degree-3 approximation by repeating end points
    for (int i = 0; i < N; ++i) c.ctrl.push_back(ring[static_cast<size_t>(i)]);
    c.ctrl.push_back(ring[0]);
    c.ctrl.push_back(ring[1]);
    c.ctrl.push_back(ring[2]);

    const int m = static_cast<int>(c.ctrl.size()) + c.degree + 1;
    for (int i = 0; i < m; ++i) {
        c.knots.push_back(static_cast<float>(i) / static_cast<float>(m - 1));
    }
    return c;
}

// Degree-3 rational teardrop hole (CW)
NurbsCurve make_rational_teardrop_hole(float cx, float cy, float scale) {
    const float raw[7][3] = {
        {cx + 1.0f * scale, cy, 1.0f},
        {cx + 0.4f * scale, cy - 0.9f * scale, 1.2f},
        {cx - 0.8f * scale, cy - 0.6f * scale, 0.9f},
        {cx - 1.1f * scale, cy, 1.4f},
        {cx - 0.8f * scale, cy + 0.6f * scale, 0.9f},
        {cx + 0.4f * scale, cy + 0.9f * scale, 1.2f},
        {cx + 1.0f * scale, cy, 1.0f},
    };
    NurbsCurve c;
    c.degree = 3;
    const float knots[11] = {0.f, 0.f, 0.f, 0.f, 0.25f, 0.5f, 0.75f, 1.f, 1.f, 1.f, 1.f};
    for (int i = 0; i < 11; ++i) c.knots.push_back(knots[i]);
    for (int i = 0; i < 7; ++i) {
        const float w = raw[i][2];
        c.ctrl.push_back({raw[i][0] * w, raw[i][1] * w, w, 0.0f});
    }
    return c;
}

double ring_area(const std::vector<std::array<double, 2>> &ring) {
    double a = 0.0;
    const size_t n = ring.size();
    for (size_t i = 0; i < n; ++i) {
        const auto &p = ring[i];
        const auto &q = ring[(i + 1) % n];
        a += p[0] * q[1] - q[0] * p[1];
    }
    return 0.5 * a;
}

std::vector<std::array<double, 2>> to_earcut_ring(const std::vector<Vec2> &pts) {
    std::vector<std::array<double, 2>> r;
    const size_t n = pts.size();
    // Drop closing duplicate vertex if identical to start
    const size_t limit = (n > 2 && fabsf(pts[0].x - pts[n - 1].x) < 1e-4f && fabsf(pts[0].y - pts[n - 1].y) < 1e-4f)
                             ? n - 1
                             : n;
    r.reserve(limit);
    for (size_t i = 0; i < limit; ++i) {
        r.push_back({static_cast<double>(pts[i].x), static_cast<double>(pts[i].y)});
    }
    return r;
}

}  // namespace

uint64_t run_trimmed_nurbs_pipeline() {
    // 1. KAT: exact rational NURBS circle + Boehm knot insertion invariance
    NurbsCurve circle = make_rational_circle(100.0f, 100.0f, 40.0f, true);
    NurbsCurve circle_refined = boehm_refine_midpoints(circle);
    for (int i = 0; i < 16; ++i) {
        const float u = static_cast<float>(i) / 16.0f;
        const EvalSample s1 = evaluate_nurbs(circle, u);
        const EvalSample s2 = evaluate_nurbs(circle_refined, u);
        const float dx = s1.pos.x - 100.0f;
        const float dy = s1.pos.y - 100.0f;
        const float r = sqrtf(dx * dx + dy * dy);
        if (fabsf(r - 40.0f) > 1e-3f) return 0ULL;
        if (fabsf(s1.pos.x - s2.pos.x) > 1e-3f || fabsf(s1.pos.y - s2.pos.y) > 1e-3f) return 0ULL;
    }

    // 2. Build outer trimmed domain (3-lobe rational cam curve) + 2 inner NURBS holes
    NurbsCurve outer_raw = make_rational_cam_boundary(256.0f, 256.0f, 165.0f, 28.0f, 5);
    NurbsCurve outer_ref = boehm_refine_midpoints(boehm_refine_midpoints(outer_raw));

    NurbsCurve hole_circle = boehm_refine_midpoints(make_rational_circle(210.0f, 220.0f, 36.0f, false));
    NurbsCurve hole_tear = boehm_refine_midpoints(make_rational_teardrop_hole(310.0f, 275.0f, 34.0f));

    // Close the periodic B-spline by matching endpoints at [u_min, u_max]
    std::vector<Vec2> outer_pts, hole1_pts, hole2_pts;
    double k_int_outer = 0.0, k_int_h1 = 0.0, k_int_h2 = 0.0;
    subdivide_adaptive(outer_ref, 0.25f, 0.08f, 6, outer_pts, k_int_outer);
    subdivide_adaptive(hole_circle, 0.20f, 0.06f, 6, hole1_pts, k_int_h1);
    subdivide_adaptive(hole_tear, 0.20f, 0.06f, 6, hole2_pts, k_int_h2);

    // Also run vectorized 4-point de Boor batch evaluation along outer curve for surface-normal checks
    Vec2 batch_pts[4];
    float u_sum = 0.0f;
    for (int b = 0; b < 32; ++b) {
        const float base = outer_ref.u_min();
        const float span = outer_ref.u_max() - base;
        float u4[4] = {
            base + span * (static_cast<float>(b * 4 + 0) / 128.0f),
            base + span * (static_cast<float>(b * 4 + 1) / 128.0f),
            base + span * (static_cast<float>(b * 4 + 2) / 128.0f),
            base + span * (static_cast<float>(b * 4 + 3) / 128.0f),
        };
        evaluate_de_boor_batch4(outer_ref, u4, batch_pts);
        for (int k = 0; k < 4; ++k) u_sum += batch_pts[k].x + batch_pts[k].y;
    }

    // 3. Triangulate trimmed NURBS domain with earcut.hpp
    using Point2 = std::array<double, 2>;
    std::vector<std::vector<Point2>> poly;
    poly.push_back(to_earcut_ring(outer_pts));
    poly.push_back(to_earcut_ring(hole1_pts));
    poly.push_back(to_earcut_ring(hole2_pts));

    std::vector<uint32_t> indices = mapbox::earcut<uint32_t>(poly);
    if (indices.empty() || (indices.size() % 3) != 0) return 0ULL;

    // Flatten vertices & verify triangulated area == outer - holes
    std::vector<Point2> flat;
    for (size_t r = 0; r < poly.size(); ++r) {
        for (size_t i = 0; i < poly[r].size(); ++i) flat.push_back(poly[r][i]);
    }
    double tri_area = 0.0;
    for (size_t i = 0; i + 2 < indices.size(); i += 3) {
        const auto &a = flat[indices[i]];
        const auto &b = flat[indices[i + 1]];
        const auto &c = flat[indices[i + 2]];
        tri_area += 0.5 * fabs((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]));
    }
    const double net_area = fabs(ring_area(poly[0])) - fabs(ring_area(poly[1])) - fabs(ring_area(poly[2]));
    if (fabs(tri_area - net_area) > 1.0) return 0ULL;

    uint64_t h = XXH64(&indices[0], indices.size() * sizeof(uint32_t), 0x4E555242533244ULL);
    h = XXH64(&outer_ref.ctrl[0], outer_ref.ctrl.size() * sizeof(HomoPoint), h);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(indices.size() / 3));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(tri_area * 100.0 + 0.5));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>((k_int_outer + k_int_h1 + k_int_h2) * 1000.0 + 0.5));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(u_sum * 10.0 + 0.5));
    return h;
}

}  // namespace nurbs
