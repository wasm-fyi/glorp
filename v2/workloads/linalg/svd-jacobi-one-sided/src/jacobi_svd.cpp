#include "jacobi_svd.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

ColMatrix ColMatrix::create(size_t r, size_t c) {
    ColMatrix m;
    m.rows = r;
    m.cols = c;
    m.ld   = (r + 1u) & ~size_t(1u); /* even stride so every column is 16-byte aligned */
    m.data = static_cast<double *>(glorp_calloc(m.ld * c, sizeof(double)));
    return m;
}

static inline void col_gram3_simd(const double *p, const double *q, size_t m,
                                  double &app, double &aqq, double &apq) {
    v128_t acc_pp = wasm_f64x2_splat(0.0);
    v128_t acc_qq = wasm_f64x2_splat(0.0);
    v128_t acc_pq = wasm_f64x2_splat(0.0);

    size_t i = 0;
    for (; i + 2 <= m; i += 2) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vq = wasm_v128_load(q + i);
        acc_pp = wasm_f64x2_add(acc_pp, wasm_f64x2_mul(vp, vp));
        acc_qq = wasm_f64x2_add(acc_qq, wasm_f64x2_mul(vq, vq));
        acc_pq = wasm_f64x2_add(acc_pq, wasm_f64x2_mul(vp, vq));
    }

    double s_pp = wasm_f64x2_extract_lane(acc_pp, 0) + wasm_f64x2_extract_lane(acc_pp, 1);
    double s_qq = wasm_f64x2_extract_lane(acc_qq, 0) + wasm_f64x2_extract_lane(acc_qq, 1);
    double s_pq = wasm_f64x2_extract_lane(acc_pq, 0) + wasm_f64x2_extract_lane(acc_pq, 1);

    for (; i < m; i++) {
        double xp = p[i];
        double xq = q[i];
        s_pp += xp * xp;
        s_qq += xq * xq;
        s_pq += xp * xq;
    }

    app = s_pp;
    aqq = s_qq;
    apq = s_pq;
}

static inline void apply_jacobi_rot_simd(double *p, double *q, size_t m, double c, double s) {
    v128_t vc = wasm_f64x2_splat(c);
    v128_t vs = wasm_f64x2_splat(s);
    size_t i = 0;
    for (; i + 2 <= m; i += 2) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vq = wasm_v128_load(q + i);
        v128_t np = wasm_f64x2_sub(wasm_f64x2_mul(vc, vp), wasm_f64x2_mul(vs, vq));
        v128_t nq = wasm_f64x2_add(wasm_f64x2_mul(vs, vp), wasm_f64x2_mul(vc, vq));
        wasm_v128_store(p + i, np);
        wasm_v128_store(q + i, nq);
    }
    for (; i < m; i++) {
        double xp = p[i];
        double xq = q[i];
        p[i] = c * xp - s * xq;
        q[i] = s * xp + c * xq;
    }
}

static inline double col_norm_simd(const double *p, size_t m) {
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 2 <= m; i += 2) {
        v128_t vp = wasm_v128_load(p + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(vp, vp));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < m; i++) {
        sum += p[i] * p[i];
    }
    return sqrt(sum);
}

static inline void scale_col_simd(double *p, size_t m, double alpha) {
    v128_t va = wasm_f64x2_splat(alpha);
    size_t i = 0;
    for (; i + 2 <= m; i += 2) {
        v128_t vp = wasm_v128_load(p + i);
        wasm_v128_store(p + i, wasm_f64x2_mul(vp, va));
    }
    for (; i < m; i++) {
        p[i] *= alpha;
    }
}

static inline void swap_cols(ColMatrix &mat, size_t c1, size_t c2) {
    if (c1 == c2) return;
    double *p = mat.col_ptr(c1);
    double *q = mat.col_ptr(c2);
    for (size_t i = 0; i < mat.rows; i++) {
        double tmp = p[i];
        p[i] = q[i];
        q[i] = tmp;
    }
}

JacobiSvdResult compute_one_sided_jacobi_svd(const ColMatrix &a, int max_sweeps, double tol) {
    const size_t m = a.rows;
    const size_t n = a.cols;

    JacobiSvdResult res;
    res.u = ColMatrix::create(m, n);
    res.v = ColMatrix::create(n, n);
    res.sigma = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    res.sweeps = 0;
    res.rotations = 0;

    memcpy(res.u.data, a.data, a.ld * n * sizeof(double));
    for (size_t j = 0; j < n; j++) {
        res.v(j, j) = 1.0;
    }

    /* Pre-order columns by descending norm for Drmac-Veselic fast convergence */
    double *norms = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    for (size_t j = 0; j < n; j++) {
        norms[j] = col_norm_simd(res.u.col_ptr(j), m);
    }
    for (size_t i = 0; i < n; i++) {
        size_t best = i;
        for (size_t j = i + 1; j < n; j++) {
            if (norms[j] > norms[best]) best = j;
        }
        if (best != i) {
            double tn = norms[i]; norms[i] = norms[best]; norms[best] = tn;
            swap_cols(res.u, i, best);
            swap_cols(res.v, i, best);
        }
    }

    for (int sweep = 0; sweep < max_sweeps; sweep++) {
        res.sweeps = sweep + 1;
        bool converged = true;

        for (size_t p = 0; p + 1 < n; p++) {
            for (size_t q = p + 1; q < n; q++) {
                double app, aqq, apq;
                col_gram3_simd(res.u.col_ptr(p), res.u.col_ptr(q), m, app, aqq, apq);

                double denom_sq = app * aqq;
                if (denom_sq <= 1e-300) continue;

                if (fabs(apq) > tol * sqrt(denom_sq)) {
                    converged = false;
                    double tau = (aqq - app) / (2.0 * apq);
                    double t;
                    if (tau >= 0.0) {
                        t = 1.0 / (tau + sqrt(1.0 + tau * tau));
                    } else {
                        t = -1.0 / (-tau + sqrt(1.0 + tau * tau));
                    }
                    double c = 1.0 / sqrt(1.0 + t * t);
                    double s = t * c;

                    apply_jacobi_rot_simd(res.u.col_ptr(p), res.u.col_ptr(q), m, c, s);
                    apply_jacobi_rot_simd(res.v.col_ptr(p), res.v.col_ptr(q), n, c, s);
                    res.rotations++;
                }
            }
        }
        if (converged) break;
    }

    /* Extract singular values and normalize columns of U */
    for (size_t j = 0; j < n; j++) {
        double s = col_norm_simd(res.u.col_ptr(j), m);
        res.sigma[j] = s;
        if (s > 1e-15) {
            scale_col_simd(res.u.col_ptr(j), m, 1.0 / s);
        }
    }

    /* Sort singular values descending (and permute U, V columns) */
    for (size_t i = 0; i < n; i++) {
        size_t best = i;
        for (size_t j = i + 1; j < n; j++) {
            if (res.sigma[j] > res.sigma[best]) best = j;
        }
        if (best != i) {
            double ts = res.sigma[i]; res.sigma[i] = res.sigma[best]; res.sigma[best] = ts;
            swap_cols(res.u, i, best);
            swap_cols(res.v, i, best);
        }
    }

    return res;
}

void verify_svd_accuracy(const ColMatrix &a, const JacobiSvdResult &res,
                         double &rel_recon_err, double &u_ortho_err, double &v_ortho_err) {
    const size_t m = a.rows;
    const size_t n = a.cols;

    double a_frob_sq = 0.0;
    double err_frob_sq = 0.0;
    for (size_t j = 0; j < n; j++) {
        for (size_t i = 0; i < m; i++) {
            double recon = 0.0;
            for (size_t k = 0; k < n; k++) {
                recon += res.u(i, k) * res.sigma[k] * res.v(j, k);
            }
            double av = a(i, j);
            double d = av - recon;
            a_frob_sq += av * av;
            err_frob_sq += d * d;
        }
    }
    rel_recon_err = sqrt(err_frob_sq) / sqrt(a_frob_sq > 1e-30 ? a_frob_sq : 1.0);

    double uo_sq = 0.0;
    double vo_sq = 0.0;
    for (size_t p = 0; p < n; p++) {
        for (size_t q = 0; q < n; q++) {
            double upq, upp, uqq;
            col_gram3_simd(res.u.col_ptr(p), res.u.col_ptr(q), m, upp, uqq, upq);
            double du = upq - (p == q ? 1.0 : 0.0);
            uo_sq += du * du;

            double vpq, vpp, vqq;
            col_gram3_simd(res.v.col_ptr(p), res.v.col_ptr(q), n, vpp, vqq, vpq);
            double dv = vpq - (p == q ? 1.0 : 0.0);
            vo_sq += dv * dv;
        }
    }
    u_ortho_err = sqrt(uo_sq);
    v_ortho_err = sqrt(vo_sq);
}
