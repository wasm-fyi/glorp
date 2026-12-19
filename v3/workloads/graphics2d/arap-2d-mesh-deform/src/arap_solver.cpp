#include "arap.hpp"
#include "xxhash.h"
#include <cmath>
#include <wasm_simd128.h>

namespace {

struct Mat2 {
    double a, b, c, d; // [a b; c d]
};

// Closed-form 2x2 closest proper rotation R in SO(2) minimizing ||R - S||_F
// Given covariance S = sum w_ij (p_i - p_j)(p'_i - p'_j)^T,
// S = R * U with R = [cos -sin; sin cos], U symmetric PSD.
inline Mat2 fit_rotation_2d(double s00, double s01, double s10, double s11) {
    // Wait: we want R maximizing tr(R^T S) = cos*(s00 + s11) + sin*(s10 - s01)
    // (or trace of R * S^T depending on convention).
    // For S = sum w_ij e_ij * e'_ij^T, we want R * e_ij approx e'_ij:
    // tr(R^T * sum w_ij e'_ij e_ij^T) = sum w_ij e'_ij^T R e_ij
    // Note: if S = sum w_ij e'_ij e_ij^T, then R = [c -s; s c] maximizes
    // c*(s00 + s11) + s*(s10 - s01).
    double x = s00 + s11;
    double y = s10 - s01;
    double n = std::sqrt(x * x + y * y);
    if (n < 1e-14) {
        return Mat2{1.0, 0.0, 0.0, 1.0};
    }
    double c = x / n;
    double s = y / n;
    return Mat2{c, -s, s, c};
}

inline double compute_arap_energy(const SpriteMesh &mesh, const std::vector<Mat2> &rots) {
    const size_t n = mesh.rest.size();
    double energy = 0.0;
    for (size_t i = 0; i < n; ++i) {
        const Mat2 &Ri = rots[i];
        uint32_t beg = mesh.row_ptr[i];
        uint32_t end = mesh.row_ptr[i + 1];
        for (uint32_t e = beg; e < end; ++e) {
            uint32_t j = mesh.adj[e].to;
            double w = mesh.adj[e].weight;
            double px = mesh.rest[i].x - mesh.rest[j].x;
            double py = mesh.rest[i].y - mesh.rest[j].y;
            double qx = mesh.pos[i].x - mesh.pos[j].x;
            double qy = mesh.pos[i].y - mesh.pos[j].y;
            double rx = Ri.a * px + Ri.b * py;
            double ry = Ri.c * px + Ri.d * py;
            double dx = qx - rx;
            double dy = qy - ry;
            energy += w * (dx * dx + dy * dy);
        }
    }
    for (size_t h = 0; h < mesh.handles.size(); ++h) {
        const HandlePin &hp = mesh.handles[h];
        double dx = mesh.pos[hp.vid].x - hp.tx;
        double dy = mesh.pos[hp.vid].y - hp.ty;
        energy += hp.weight * (dx * dx + dy * dy);
    }
    return 0.5 * energy;
}

void local_step(const SpriteMesh &mesh, std::vector<Mat2> &rots) {
    const size_t n = mesh.rest.size();
    for (size_t i = 0; i < n; ++i) {
        v128_t acc0 = wasm_f64x2_splat(0.0); // [s00, s01]
        v128_t acc1 = wasm_f64x2_splat(0.0); // [s10, s11]
        uint32_t beg = mesh.row_ptr[i];
        uint32_t end = mesh.row_ptr[i + 1];
        for (uint32_t e = beg; e < end; ++e) {
            uint32_t j = mesh.adj[e].to;
            double w = mesh.adj[e].weight;
            double px = mesh.rest[i].x - mesh.rest[j].x;
            double py = mesh.rest[i].y - mesh.rest[j].y;
            double qx = mesh.pos[i].x - mesh.pos[j].x;
            double qy = mesh.pos[i].y - mesh.pos[j].y;
            // S = sum w * q * p^T = [w*qx*px, w*qx*py; w*qy*px, w*qy*py]
            v128_t vp = wasm_f64x2_make(px, py);
            v128_t vqx = wasm_f64x2_splat(w * qx);
            v128_t vqy = wasm_f64x2_splat(w * qy);
            acc0 = wasm_f64x2_relaxed_madd(vqx, vp, acc0);
            acc1 = wasm_f64x2_relaxed_madd(vqy, vp, acc1);
        }
        double s00 = wasm_f64x2_extract_lane(acc0, 0);
        double s01 = wasm_f64x2_extract_lane(acc0, 1);
        double s10 = wasm_f64x2_extract_lane(acc1, 0);
        double s11 = wasm_f64x2_extract_lane(acc1, 1);
        rots[i] = fit_rotation_2d(s00, s01, s10, s11);
    }
}

void global_step(SpriteMesh &mesh, const std::vector<Mat2> &rots,
                 std::vector<double> &bx, std::vector<double> &by,
                 std::vector<double> &ox, std::vector<double> &oy) {
    const size_t n = mesh.rest.size();
    for (size_t i = 0; i < n; ++i) {
        const Mat2 &Ri = rots[i];
        v128_t b_acc = wasm_f64x2_splat(0.0);
        uint32_t beg = mesh.row_ptr[i];
        uint32_t end = mesh.row_ptr[i + 1];
        for (uint32_t e = beg; e < end; ++e) {
            uint32_t j = mesh.adj[e].to;
            const Mat2 &Rj = rots[j];
            double hw = 0.5 * mesh.adj[e].weight;
            double px = mesh.rest[i].x - mesh.rest[j].x;
            double py = mesh.rest[i].y - mesh.rest[j].y;
            v128_t r_sum_0 = wasm_f64x2_make(Ri.a + Rj.a, Ri.c + Rj.c);
            v128_t r_sum_1 = wasm_f64x2_make(Ri.b + Rj.b, Ri.d + Rj.d);
            v128_t term = wasm_f64x2_relaxed_madd(r_sum_0, wasm_f64x2_splat(hw * px),
                          wasm_f64x2_mul(r_sum_1, wasm_f64x2_splat(hw * py)));
            b_acc = wasm_f64x2_add(b_acc, term);
        }
        bx[i] = wasm_f64x2_extract_lane(b_acc, 0);
        by[i] = wasm_f64x2_extract_lane(b_acc, 1);
    }
    for (size_t h = 0; h < mesh.handles.size(); ++h) {
        const HandlePin &hp = mesh.handles[h];
        bx[hp.vid] += hp.weight * hp.tx;
        by[hp.vid] += hp.weight * hp.ty;
    }

    cholesky_solve(mesh, &bx[0], &by[0], &ox[0], &oy[0]);
    for (size_t i = 0; i < n; ++i) {
        mesh.pos[i].x = ox[i];
        mesh.pos[i].y = oy[i];
    }
}

__attribute__((noinline))
void arap_iter_tail(SpriteMesh &mesh, std::vector<Mat2> &rots,
                    std::vector<double> &bx, std::vector<double> &by,
                    std::vector<double> &ox, std::vector<double> &oy,
                    uint32_t iter, uint32_t max_iters) {
    if (iter >= max_iters) return;
    local_step(mesh, rots);
    global_step(mesh, rots, bx, by, ox, oy);
    __attribute__((musttail)) return arap_iter_tail(mesh, rots, bx, by, ox, oy, iter + 1, max_iters);
}

inline double tri_signed_area(Vec2 a, Vec2 b, Vec2 c) {
    return 0.5 * ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x));
}

inline int32_t quant_i32(double v) {
    double s = v * 1000.0;
    return static_cast<int32_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
}

} // namespace

ArapStats run_arap_deform(SpriteMesh &mesh, uint32_t num_iters) {
    const size_t n = mesh.rest.size();
    std::vector<Mat2> rots;
    std::vector<double> bx, by, ox, oy;
    for (size_t i = 0; i < n; ++i) {
        rots.push_back(Mat2{1.0, 0.0, 0.0, 1.0});
        bx.push_back(0.0);
        by.push_back(0.0);
        ox.push_back(0.0);
        oy.push_back(0.0);
    }

    // Initial harmonic solve from identity rotations
    global_step(mesh, rots, bx, by, ox, oy);
    local_step(mesh, rots);
    double initial_e = compute_arap_energy(mesh, rots);

    // Tail-recursive ARAP local-global alternating iterations
    arap_iter_tail(mesh, rots, bx, by, ox, oy, 0, num_iters);

    local_step(mesh, rots);
    double final_e = compute_arap_energy(mesh, rots);

    double rest_area = 0.0;
    double def_area = 0.0;
    uint32_t inverted = 0;
    for (size_t t = 0; t < mesh.tris.size(); ++t) {
        const Tri &tr = mesh.tris[t];
        rest_area += tri_signed_area(mesh.rest[tr.v[0]], mesh.rest[tr.v[1]], mesh.rest[tr.v[2]]);
        double da = tri_signed_area(mesh.pos[tr.v[0]], mesh.pos[tr.v[1]], mesh.pos[tr.v[2]]);
        if (da <= 0.0) ++inverted;
        def_area += da;
    }

    std::vector<int32_t> qcoords;
    qcoords.reserve(n * 2);
    for (size_t i = 0; i < n; ++i) {
        qcoords.push_back(quant_i32(mesh.pos[i].x));
        qcoords.push_back(quant_i32(mesh.pos[i].y));
    }
    uint64_t h = XXH64(&qcoords[0], qcoords.size() * sizeof(int32_t), 0x41524150ULL + mesh.id);

    ArapStats st{};
    st.num_verts = static_cast<uint32_t>(n);
    st.num_tris = static_cast<uint32_t>(mesh.tris.size());
    st.inverted_tris = inverted;
    st.initial_energy = initial_e;
    st.final_energy = final_e;
    st.area_ratio = rest_area > 1e-9 ? (def_area / rest_area) : 1.0;
    st.pos_hash = h;
    return st;
}
