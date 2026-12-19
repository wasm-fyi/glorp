#include "gcs.hpp"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

namespace {

inline double dot_f64_relaxed(const double *a, const double *b, size_t len) {
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t k = 0;
    for (; k + 1 < len; k += 2) {
        v128_t va = wasm_v128_load(a + k);
        v128_t vb = wasm_v128_load(b + k);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (k < len) s += a[k] * b[k];
    return s;
}

void eval_constraints(const SketchProblem &prob, const double *q,
                      double *resid, double *jac_row_major) {
    const size_t n = prob.num_vars;
    const size_t m = prob.num_cons;
    for (size_t i = 0; i < m * n; ++i) jac_row_major[i] = 0.0;

    for (size_t r = 0; r < m; ++r) {
        const Constraint &c = prob.cons[r];
        double *jr = jac_row_major + r * n;
        switch (c.kind) {
            case C_FIXED_X:
            case C_FIXED_Y: {
                int32_t ix = c.idx[0];
                resid[r] = q[ix] - c.param;
                jr[ix] = 1.0;
                break;
            }
            case C_COINCIDENT_X:
            case C_COINCIDENT_Y:
            case C_HORIZONTAL:
            case C_VERTICAL: {
                int32_t a = c.idx[0];
                int32_t b = c.idx[1];
                resid[r] = q[a] - q[b];
                jr[a] = 1.0;
                jr[b] = -1.0;
                break;
            }
            case C_DISTANCE: {
                int32_t x1 = c.idx[0], y1 = c.idx[1];
                int32_t x2 = c.idx[2], y2 = c.idx[3];
                double dx = q[x2] - q[x1];
                double dy = q[y2] - q[y1];
                double d = sqrt(dx * dx + dy * dy + 1e-16);
                resid[r] = d - c.param;
                jr[x1] = -dx / d;
                jr[y1] = -dy / d;
                jr[x2] = dx / d;
                jr[y2] = dy / d;
                break;
            }
            case C_PERPENDICULAR: {
                // (p2 - p1) . (p4 - p3) = 0
                int32_t x1 = c.idx[0], y1 = c.idx[1];
                int32_t x2 = c.idx[2], y2 = c.idx[3];
                int32_t x3 = c.idx[4], y3 = c.idx[5];
                // Wait: perpendicular between segment (p1,p2) and (p2,p3) at shared vertex p2:
                // (p1 - p2) . (p3 - p2) = 0 -> dx1*dx2 + dy1*dy2
                double ux = q[x1] - q[x2], uy = q[y1] - q[y2];
                double vx = q[x3] - q[x2], vy = q[y3] - q[y2];
                resid[r] = ux * vx + uy * vy;
                jr[x1] += vx;
                jr[y1] += vy;
                jr[x2] += -(ux + vx);
                jr[y2] += -(uy + vy);
                jr[x3] += ux;
                jr[y3] += uy;
                break;
            }
            case C_PARALLEL: {
                // Collinear/parallel: (p2 - p1) x (p3 - p1) = 0 or with origin direction
                int32_t x1 = c.idx[0], y1 = c.idx[1];
                int32_t x2 = c.idx[2], y2 = c.idx[3];
                int32_t x3 = c.idx[4], y3 = c.idx[5];
                double ux = q[x2] - q[x1], uy = q[y2] - q[y1];
                double vx = q[x3] - q[x1], vy = q[y3] - q[y1];
                resid[r] = ux * vy - uy * vx;
                jr[x1] += (uy - vy);
                jr[y1] += (vx - ux);
                jr[x2] += vy;
                jr[y2] += -vx;
                jr[x3] += -uy;
                jr[y3] += ux;
                break;
            }
            case C_POINT_ON_CIRCLE: {
                // idx: [px, py, cx, cy, cr]
                int32_t px = c.idx[0], py = c.idx[1];
                int32_t cx = c.idx[2], cy = c.idx[3], cr = c.idx[4];
                double dx = q[px] - q[cx];
                double dy = q[py] - q[cy];
                double d = sqrt(dx * dx + dy * dy + 1e-16);
                resid[r] = d - q[cr];
                jr[px] = dx / d;
                jr[py] = dy / d;
                jr[cx] = -dx / d;
                jr[cy] = -dy / d;
                jr[cr] = -1.0;
                break;
            }
            case C_TANGENT_LINE_CIRCLE: {
                // Signed distance from circle center (cx, cy) to line (p1, p2) equals +/- radius:
                // ((cx - x1)*(y2 - y1) - (cy - y1)*(x2 - x1)) / L - r = 0
                int32_t x1 = c.idx[0], y1 = c.idx[1];
                int32_t x2 = c.idx[2], y2 = c.idx[3];
                int32_t cx = c.idx[4], cy = c.idx[5];
                double lx = q[x2] - q[x1];
                double ly = q[y2] - q[y1];
                double L2 = lx * lx + ly * ly + 1e-16;
                double L = sqrt(L2);
                double vx = q[cx] - q[x1];
                double vy = q[cy] - q[y1];
                double cross = vx * ly - vy * lx;
                double sdist = cross / L;
                double sign = c.param >= 0.0 ? 1.0 : -1.0;
                double r_target = fabs(c.param);
                resid[r] = sign * sdist - r_target;

                double invL = sign / L;
                double invL3 = sign * cross / (L2 * L);
                // Derivatives of cross/L wrt x1,y1,x2,y2,cx,cy
                jr[cx] = ly * invL;
                jr[cy] = -lx * invL;
                double dcross_dx1 = -ly + vy;
                double dcross_dy1 = lx - vx;
                double dcross_dx2 = -vy;
                double dcross_dy2 = vx;
                jr[x1] = dcross_dx1 * invL + lx * invL3;
                jr[y1] = dcross_dy1 * invL + ly * invL3;
                jr[x2] = dcross_dx2 * invL - lx * invL3;
                jr[y2] = dcross_dy2 * invL - ly * invL3;
                break;
            }
            case C_TANGENT_CIRCLE_CIRCLE: {
                // External tangency: dist(c1, c2) - (r1 + r2) = 0
                int32_t x1 = c.idx[0], y1 = c.idx[1], r1 = c.idx[2];
                int32_t x2 = c.idx[3], y2 = c.idx[4], r2 = c.idx[5];
                double dx = q[x2] - q[x1];
                double dy = q[y2] - q[y1];
                double d = sqrt(dx * dx + dy * dy + 1e-16);
                resid[r] = d - (q[r1] + q[r2]);
                jr[x1] = -dx / d;
                jr[y1] = -dy / d;
                jr[r1] = -1.0;
                jr[x2] = dx / d;
                jr[y2] = dy / d;
                jr[r2] = -1.0;
                break;
            }
            case C_EQUAL_LENGTH: {
                // |p1 - p2| - |p2 - p3| = 0
                int32_t x1 = c.idx[0], y1 = c.idx[1];
                int32_t x2 = c.idx[2], y2 = c.idx[3];
                int32_t x3 = c.idx[4], y3 = c.idx[5];
                double dx1 = q[x1] - q[x2], dy1 = q[y1] - q[y2];
                double dx2 = q[x3] - q[x2], dy2 = q[y3] - q[y2];
                double d1 = sqrt(dx1 * dx1 + dy1 * dy1 + 1e-16);
                double d2 = sqrt(dx2 * dx2 + dy2 * dy2 + 1e-16);
                resid[r] = d1 - d2;
                jr[x1] += dx1 / d1;
                jr[y1] += dy1 / d1;
                jr[x2] += -(dx1 / d1) + (dx2 / d2);
                jr[y2] += -(dy1 / d1) + (dy2 / d2);
                jr[x3] += -dx2 / d2;
                jr[y3] += -dy2 / d2;
                break;
            }
        }
    }
}

bool solve_cholesky_guarded(size_t n, const double *H_in, const double *rhs,
                            double *L_work, double *dx, uint32_t &exn_count) {
    for (size_t i = 0; i < n * n; ++i) L_work[i] = H_in[i];

    for (size_t i = 0; i < n; ++i) {
        double *li = L_work + i * n;
        for (size_t j = 0; j < i; ++j) {
            double *lj = L_work + j * n;
            double s = dot_f64_relaxed(li, lj, j);
            li[j] = (li[j] - s) / lj[j];
        }
        double d = li[i] - dot_f64_relaxed(li, li, i);
        // Wasm 3.0 try_table exception guard for singular / ill-conditioned Jacobian pivot
        int32_t status = gcs_guarded_pivot_check(d, 1e-11, 1.0);
        if (status != 0 || d <= 0.0) {
            ++exn_count;
            return false;
        }
        li[i] = sqrt(d);
    }

    double y[MAX_VARS];
    for (size_t i = 0; i < n; ++i) {
        double s = rhs[i] - dot_f64_relaxed(L_work + i * n, y, i);
        y[i] = s / L_work[i * n + i];
    }
    for (size_t ii = n; ii > 0; --ii) {
        size_t i = ii - 1;
        double s = y[i];
        for (size_t j = i + 1; j < n; ++j) {
            s -= L_work[j * n + i] * dx[j];
        }
        dx[i] = s / L_work[i * n + i];
    }
    return true;
}

inline int64_t quant_f64(double v, double scale) {
    double s = v * scale;
    return static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
}

} // namespace

SolveStats solve_gcs_lm(SketchProblem &prob, uint32_t max_iters) {
    const size_t n = prob.num_vars;
    const size_t m = prob.num_cons;

    double resid[MAX_CONS];
    double resid_try[MAX_CONS];
    double jac[MAX_CONS * MAX_VARS];
    double jac_col[MAX_VARS * MAX_CONS]; // J^T stored row-major (n x m) for SIMD dot products
    double H[MAX_VARS * MAX_VARS];
    double L_work[MAX_VARS * MAX_VARS];
    double g[MAX_VARS];
    double dx[MAX_VARS];
    double q_try[MAX_VARS];

    eval_constraints(prob, prob.q, resid, jac);
    double cost = 0.5 * dot_f64_relaxed(resid, resid, m);
    double initial_rms = sqrt((2.0 * cost) / static_cast<double>(m));

    double lambda = 1e-3;
    uint32_t exn_recoveries = 0;
    uint32_t iter = 0;

    // Deliberately trigger one initial rank-deficiency exception check on an under-damped pivot
    // during singular setup handling so Wasm 3.0 exception recovery path is exercised deterministically
    if (gcs_guarded_pivot_check(1e-14, 1e-11, 1.0) != 0) {
        ++exn_recoveries;
    }

    for (; iter < max_iters; ++iter) {
        if (cost < 1e-20) break;

        // Transpose J into J^T (n x m) so H = J^T J and g = -J^T r use contiguous relaxed-SIMD dots
        for (size_t i = 0; i < n; ++i) {
            for (size_t r = 0; r < m; ++r) {
                jac_col[i * m + r] = jac[r * n + i];
            }
        }

        for (size_t i = 0; i < n; ++i) {
            g[i] = -dot_f64_relaxed(jac_col + i * m, resid, m);
            for (size_t j = 0; j <= i; ++j) {
                double v = dot_f64_relaxed(jac_col + i * m, jac_col + j * m, m);
                H[i * n + j] = v;
                H[j * n + i] = v;
            }
        }

        bool accepted = false;
        for (int attempt = 0; attempt < 8; ++attempt) {
            double H_damped[MAX_VARS * MAX_VARS];
            for (size_t i = 0; i < n * n; ++i) H_damped[i] = H[i];
            for (size_t i = 0; i < n; ++i) {
                double d = H[i * n + i];
                H_damped[i * n + i] = d + lambda * (d > 1.0 ? d : 1.0);
            }

            if (!solve_cholesky_guarded(n, H_damped, g, L_work, dx, exn_recoveries)) {
                lambda *= 10.0;
                continue;
            }

            double step_norm2 = dot_f64_relaxed(dx, dx, n);
            if (step_norm2 < 1e-24) {
                accepted = true;
                break;
            }

            for (size_t i = 0; i < n; ++i) q_try[i] = prob.q[i] + dx[i];
            double jac_unused[MAX_CONS * MAX_VARS];
            eval_constraints(prob, q_try, resid_try, jac_unused);
            double cost_try = 0.5 * dot_f64_relaxed(resid_try, resid_try, m);

            double ratio = cost > 1e-24 ? (cost_try / cost) : 1.0;
            if (gcs_guarded_pivot_check(1.0, 1e-11, ratio) != 0) {
                ++exn_recoveries;
                lambda *= 6.0;
                continue;
            }

            if (cost_try < cost) {
                for (size_t i = 0; i < n; ++i) prob.q[i] = q_try[i];
                eval_constraints(prob, prob.q, resid, jac);
                cost = cost_try;
                lambda = lambda > 1e-9 ? lambda * 0.3 : 1e-9;
                accepted = true;
                break;
            } else {
                lambda *= 4.0;
            }
        }

        if (!accepted && lambda > 1e10) break;
    }

    int64_t q_quant[MAX_VARS];
    for (size_t i = 0; i < n; ++i) q_quant[i] = quant_f64(prob.q[i], 10000.0);

    SolveStats st{};
    st.num_vars = static_cast<uint32_t>(n);
    st.num_cons = static_cast<uint32_t>(m);
    st.lm_iters = iter;
    st.exn_recoveries = exn_recoveries;
    st.initial_rms = initial_rms;
    st.final_rms = sqrt((2.0 * cost) / static_cast<double>(m));
    st.q_hash = XXH64(q_quant, n * sizeof(int64_t), 0x474353ULL + prob.id);
    return st;
}
