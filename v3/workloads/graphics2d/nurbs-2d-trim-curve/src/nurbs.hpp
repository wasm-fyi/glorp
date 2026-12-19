#pragma once

#include <stddef.h>
#include <stdint.h>
#include <vector>

namespace nurbs {

struct alignas(16) HomoPoint {
    float wx;
    float wy;
    float w;
    float pad;
};

struct Vec2 {
    float x;
    float y;
};

struct EvalSample {
    float u;
    Vec2 pos;
    Vec2 d1;
    Vec2 d2;
    float curvature;
};

struct NurbsCurve {
    int degree;
    std::vector<float> knots;
    std::vector<HomoPoint> ctrl;

    int num_ctrl() const { return static_cast<int>(ctrl.size()); }
    float u_min() const { return knots[static_cast<size_t>(degree)]; }
    float u_max() const { return knots[ctrl.size()]; }
};

int find_knot_span(int n, int p, float u, const std::vector<float> &U);

// Cox-de Boor basis functions N_{i-p..i, p}(u) and derivatives up to order 2
void cox_de_boor_basis_derivs(
    int span,
    float u,
    int p,
    const std::vector<float> &U,
    float *ders_0,
    float *ders_1,
    float *ders_2
);

// Evaluate curve point & 1st/2nd rational derivatives via Cox-de Boor + relaxed-SIMD
EvalSample evaluate_nurbs(const NurbsCurve &curve, float u);

// Evaluate 4 parameter values simultaneously via de Boor relaxed-SIMD
void evaluate_de_boor_batch4(const NurbsCurve &curve, const float u4[4], Vec2 out_pts[4]);

// Boehm knot insertion: insert `u_new` `times` times while preserving exact geometry
NurbsCurve boehm_insert_knot(const NurbsCurve &curve, float u_new, int times);

// Refine all non-zero knot spans by inserting midpoint knots via Boehm algorithm
NurbsCurve boehm_refine_midpoints(const NurbsCurve &curve);

// Curvature-adaptive recursive subdivision into polyline points (excluding duplicated end if closed)
void subdivide_adaptive(
    const NurbsCurve &curve,
    float tol_chord,
    float tol_angle,
    int max_depth,
    std::vector<Vec2> &out_pts,
    double &out_curvature_integral
);

uint64_t run_trimmed_nurbs_pipeline();

}  // namespace nurbs
