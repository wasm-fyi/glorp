#include "nurbs.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace nurbs {

int find_knot_span(int n, int p, float u, const std::vector<float> &U) {
    if (u >= U[static_cast<size_t>(n + 1)]) return n;
    if (u <= U[static_cast<size_t>(p)]) return p;
    int low = p;
    int high = n + 1;
    int mid = (low + high) >> 1;
    while (u < U[static_cast<size_t>(mid)] || u >= U[static_cast<size_t>(mid + 1)]) {
        if (u < U[static_cast<size_t>(mid)]) {
            high = mid;
        } else {
            low = mid;
        }
        mid = (low + high) >> 1;
    }
    return mid;
}

void cox_de_boor_basis_derivs(
    int span,
    float u,
    int p,
    const std::vector<float> &U,
    float *ders_0,
    float *ders_1,
    float *ders_2
) {
    constexpr int MAX_P = 8;
    float ndu[MAX_P + 1][MAX_P + 1];
    float left[MAX_P + 1];
    float right[MAX_P + 1];
    float a[2][MAX_P + 1];

    ndu[0][0] = 1.0f;
    for (int j = 1; j <= p; ++j) {
        left[j] = u - U[static_cast<size_t>(span + 1 - j)];
        right[j] = U[static_cast<size_t>(span + j)] - u;
        float saved = 0.0f;
        for (int r = 0; r < j; ++r) {
            ndu[j][r] = right[r + 1] + left[j - r];
            float temp = ndu[r][j - 1] / ndu[j][r];
            ndu[r][j] = saved + right[r + 1] * temp;
            saved = left[j - r] * temp;
        }
        ndu[j][j] = saved;
    }

    for (int j = 0; j <= p; ++j) {
        ders_0[j] = ndu[j][p];
        ders_1[j] = 0.0f;
        ders_2[j] = 0.0f;
    }

    const int n_der = p >= 2 ? 2 : p;
    for (int r = 0; r <= p; ++r) {
        int s1 = 0;
        int s2 = 1;
        a[0][0] = 1.0f;
        for (int k = 1; k <= n_der; ++k) {
            float d = 0.0f;
            int rk = r - k;
            int pk = p - k;
            if (r >= k) {
                a[s2][0] = a[s1][0] / ndu[pk + 1][rk];
                d = a[s2][0] * ndu[rk][pk];
            }
            int j1 = (rk >= -1) ? 1 : -rk;
            int j2 = (r - 1 <= pk) ? (k - 1) : (p - r);
            for (int j = j1; j <= j2; ++j) {
                a[s2][j] = (a[s1][j] - a[s1][j - 1]) / ndu[pk + 1][rk + j];
                d += a[s2][j] * ndu[rk + j][pk];
            }
            if (r <= pk) {
                a[s2][k] = -a[s1][k - 1] / ndu[pk + 1][r];
                d += a[s2][k] * ndu[r][pk];
            }
            if (k == 1) ders_1[r] = d;
            if (k == 2) ders_2[r] = d;
            int tmp = s1;
            s1 = s2;
            s2 = tmp;
        }
    }

    float fac = static_cast<float>(p);
    for (int j = 0; j <= p; ++j) ders_1[j] *= fac;
    if (p >= 2) {
        fac *= static_cast<float>(p - 1);
        for (int j = 0; j <= p; ++j) ders_2[j] *= fac;
    }
}

EvalSample evaluate_nurbs(const NurbsCurve &curve, float u) {
    const int p = curve.degree;
    const int n = curve.num_ctrl() - 1;
    const int span = find_knot_span(n, p, u, curve.knots);

    float d0[12], d1[12], d2[12];
    cox_de_boor_basis_derivs(span, u, p, curve.knots, d0, d1, d2);

    v128_t acc0 = wasm_f32x4_splat(0.0f);
    v128_t acc1 = wasm_f32x4_splat(0.0f);
    v128_t acc2 = wasm_f32x4_splat(0.0f);

    for (int j = 0; j <= p; ++j) {
        const v128_t cp = wasm_v128_load(&curve.ctrl[static_cast<size_t>(span - p + j)]);
        acc0 = wasm_f32x4_relaxed_madd(cp, wasm_f32x4_splat(d0[j]), acc0);
        acc1 = wasm_f32x4_relaxed_madd(cp, wasm_f32x4_splat(d1[j]), acc1);
        acc2 = wasm_f32x4_relaxed_madd(cp, wasm_f32x4_splat(d2[j]), acc2);
    }

    alignas(16) float A0[4], A1[4], A2[4];
    wasm_v128_store(A0, acc0);
    wasm_v128_store(A1, acc1);
    wasm_v128_store(A2, acc2);

    const float w0 = A0[2];
    const float inv_w0 = 1.0f / w0;
    const float x = A0[0] * inv_w0;
    const float y = A0[1] * inv_w0;

    // Rational quotient rule: C'(u) = (A'(u) - w'(u)*C(u)) / w(u)
    const float w1 = A1[2];
    const float dx = (A1[0] - w1 * x) * inv_w0;
    const float dy = (A1[1] - w1 * y) * inv_w0;

    // 2nd derivative: C''(u) = (A''(u) - 2*w'(u)*C'(u) - w''(u)*C(u)) / w(u)
    const float w2 = A2[2];
    const float ddx = (A2[0] - 2.0f * w1 * dx - w2 * x) * inv_w0;
    const float ddy = (A2[1] - 2.0f * w1 * dy - w2 * y) * inv_w0;

    const float speed2 = dx * dx + dy * dy;
    float kappa = 0.0f;
    if (speed2 > 1e-10f) {
        const float cross = dx * ddy - dy * ddx;
        kappa = cross / (speed2 * sqrtf(speed2));
    }

    EvalSample s;
    s.u = u;
    s.pos = {x, y};
    s.d1 = {dx, dy};
    s.d2 = {ddx, ddy};
    s.curvature = kappa;
    return s;
}

void evaluate_de_boor_batch4(const NurbsCurve &curve, const float u4[4], Vec2 out_pts[4]) {
    const int p = curve.degree;
    const int n = curve.num_ctrl() - 1;
    for (int k = 0; k < 4; ++k) {
        const float u = u4[k];
        const int span = find_knot_span(n, p, u, curve.knots);
        v128_t d[12];
        for (int j = 0; j <= p; ++j) {
            d[j] = wasm_v128_load(&curve.ctrl[static_cast<size_t>(span - p + j)]);
        }
        for (int r = 1; r <= p; ++r) {
            for (int j = p; j >= r; --j) {
                const int idx = span - p + j;
                const float ui = curve.knots[static_cast<size_t>(idx)];
                const float uip = curve.knots[static_cast<size_t>(idx + p + 1 - r)];
                const float denom = uip - ui;
                const float alpha = denom > 1e-12f ? (u - ui) / denom : 0.0f;
                const v128_t va = wasm_f32x4_splat(alpha);
                const v128_t diff = wasm_f32x4_sub(d[j], d[j - 1]);
                d[j] = wasm_f32x4_relaxed_madd(diff, va, d[j - 1]);
            }
        }
        alignas(16) float res[4];
        wasm_v128_store(res, d[p]);
        const float inv_w = 1.0f / res[2];
        out_pts[k] = {res[0] * inv_w, res[1] * inv_w};
    }
}

NurbsCurve boehm_insert_knot(const NurbsCurve &curve, float u_new, int times) {
    const int p = curve.degree;
    const int n = curve.num_ctrl() - 1;
    const int mp = static_cast<int>(curve.knots.size()) - 1;

    int k = find_knot_span(n, p, u_new, curve.knots);
    int s = 0;
    for (size_t i = 0; i < curve.knots.size(); ++i) {
        if (fabsf(curve.knots[i] - u_new) < 1e-6f) ++s;
    }
    int r = times;
    if (r + s > p) r = p - s;
    if (r <= 0) return curve;

    NurbsCurve out;
    out.degree = p;
    out.knots.reserve(static_cast<size_t>(mp + 1 + r));
    for (int i = 0; i <= k; ++i) out.knots.push_back(curve.knots[static_cast<size_t>(i)]);
    for (int i = 0; i < r; ++i) out.knots.push_back(u_new);
    for (int i = k + 1; i <= mp; ++i) out.knots.push_back(curve.knots[static_cast<size_t>(i)]);

    const int nq = n + r;
    for (int i = 0; i <= nq; ++i) out.ctrl.push_back({0.0f, 0.0f, 1.0f, 0.0f});

    for (int i = 0; i <= k - p; ++i) out.ctrl[static_cast<size_t>(i)] = curve.ctrl[static_cast<size_t>(i)];
    for (int i = k - s; i <= n; ++i) out.ctrl[static_cast<size_t>(i + r)] = curve.ctrl[static_cast<size_t>(i)];

    std::vector<HomoPoint> R;
    R.reserve(static_cast<size_t>(p + 1));
    for (int i = 0; i <= p - s; ++i) {
        R.push_back(curve.ctrl[static_cast<size_t>(k - p + i)]);
    }

    int L = 0;
    for (int j = 1; j <= r; ++j) {
        L = k - p + j;
        for (int i = 0; i <= p - j - s; ++i) {
            const float denom = curve.knots[static_cast<size_t>(i + k + 1)] - curve.knots[static_cast<size_t>(L + i)];
            const float alpha = denom > 1e-12f ? (u_new - curve.knots[static_cast<size_t>(L + i)]) / denom : 0.0f;
            const v128_t p0 = wasm_v128_load(&R[static_cast<size_t>(i)]);
            const v128_t p1 = wasm_v128_load(&R[static_cast<size_t>(i + 1)]);
            const v128_t blended = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(p1, p0), wasm_f32x4_splat(alpha), p0);
            wasm_v128_store(&R[static_cast<size_t>(i)], blended);
        }
        out.ctrl[static_cast<size_t>(L)] = R[0];
        out.ctrl[static_cast<size_t>(k + r - j - s)] = R[static_cast<size_t>(p - j - s)];
    }

    for (int i = L + 1; i < k - s; ++i) {
        out.ctrl[static_cast<size_t>(i)] = R[static_cast<size_t>(i - L)];
    }

    return out;
}

NurbsCurve boehm_refine_midpoints(const NurbsCurve &curve) {
    std::vector<float> mids;
    for (size_t i = static_cast<size_t>(curve.degree); i + 1 < curve.knots.size() - static_cast<size_t>(curve.degree); ++i) {
        const float a = curve.knots[i];
        const float b = curve.knots[i + 1];
        if (b - a > 1e-5f) {
            mids.push_back(0.5f * (a + b));
        }
    }
    NurbsCurve cur = curve;
    for (size_t i = 0; i < mids.size(); ++i) {
        cur = boehm_insert_knot(cur, mids[i], 1);
    }
    return cur;
}

namespace {

void subdivide_span(
    const NurbsCurve &curve,
    const EvalSample &sa,
    const EvalSample &sb,
    float tol_chord,
    float tol_angle,
    int depth,
    int max_depth,
    std::vector<Vec2> &out_pts,
    double &out_curvature_integral
) {
    const float um = 0.5f * (sa.u + sb.u);
    const EvalSample sm = evaluate_nurbs(curve, um);

    const float dx = sb.pos.x - sa.pos.x;
    const float dy = sb.pos.y - sa.pos.y;
    const float chord_len = sqrtf(dx * dx + dy * dy);
    float chord_err = 0.0f;
    if (chord_len > 1e-6f) {
        const float cross = fabsf((sm.pos.x - sa.pos.x) * dy - (sm.pos.y - sa.pos.y) * dx);
        chord_err = cross / chord_len;
    }

    const float d1a_len = sqrtf(sa.d1.x * sa.d1.x + sa.d1.y * sa.d1.y);
    const float d1b_len = sqrtf(sb.d1.x * sb.d1.x + sb.d1.y * sb.d1.y);
    float cos_ang = 1.0f;
    if (d1a_len > 1e-6f && d1b_len > 1e-6f) {
        cos_ang = (sa.d1.x * sb.d1.x + sa.d1.y * sb.d1.y) / (d1a_len * d1b_len);
    }

    const float min_cos = 1.0f - 0.5f * tol_angle * tol_angle;
    const float ka = fabsf(sa.curvature);
    const float kb = fabsf(sb.curvature);
    const float km = fabsf(sm.curvature);
    const float k_ab = ka > kb ? ka : kb;
    const float peak_k = km > k_ab ? km : k_ab;
    const bool need_split = depth < 2 ||
                            (depth < max_depth && (chord_err > tol_chord || cos_ang < min_cos || peak_k * chord_len > 0.22f));

    if (need_split) {
        subdivide_span(curve, sa, sm, tol_chord, tol_angle, depth + 1, max_depth, out_pts, out_curvature_integral);
        subdivide_span(curve, sm, sb, tol_chord, tol_angle, depth + 1, max_depth, out_pts, out_curvature_integral);
    } else {
        out_curvature_integral += 0.5 * (fabs(sa.curvature) + fabs(sb.curvature)) * static_cast<double>(chord_len);
        out_pts.push_back(sm.pos);
        out_pts.push_back(sb.pos);
    }
}

}  // namespace

void subdivide_adaptive(
    const NurbsCurve &curve,
    float tol_chord,
    float tol_angle,
    int max_depth,
    std::vector<Vec2> &out_pts,
    double &out_curvature_integral
) {
    out_pts.clear();
    out_curvature_integral = 0.0;
    const float u0 = curve.u_min();
    const float u1 = curve.u_max();

    // Split across unique knot intervals so C^0/C^1 corners are never missed
    std::vector<float> breaks;
    breaks.push_back(u0);
    for (size_t i = static_cast<size_t>(curve.degree); i < curve.knots.size() - static_cast<size_t>(curve.degree); ++i) {
        const float uk = curve.knots[i];
        if (uk > breaks[breaks.size() - 1] + 1e-5f && uk <= u1 + 1e-5f) {
            breaks.push_back(uk < u1 ? uk : u1);
        }
    }
    if (breaks[breaks.size() - 1] < u1 - 1e-5f) breaks.push_back(u1);

    EvalSample prev = evaluate_nurbs(curve, breaks[0]);
    out_pts.push_back(prev.pos);
    for (size_t i = 1; i < breaks.size(); ++i) {
        EvalSample next = evaluate_nurbs(curve, breaks[i]);
        subdivide_span(curve, prev, next, tol_chord, tol_angle, 0, max_depth, out_pts, out_curvature_integral);
        prev = next;
    }
}

}  // namespace nurbs
