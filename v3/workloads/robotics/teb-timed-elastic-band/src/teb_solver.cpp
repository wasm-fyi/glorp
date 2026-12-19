#include "teb_types.hpp"
#include "glorp_shim.h"

namespace teb {

/* Relaxed-SIMD 4-wide f32 dot product used inside LM step norm check */
static inline float relaxed_norm2_4(const float *v) {
    v128_t x = wasm_v128_load(v);
    v128_t sq = wasm_f32x4_relaxed_madd(x, x, wasm_f32x4_splat(0.0f));
    float out[4];
    wasm_v128_store(out, sq);
    return (out[0] + out[1]) + (out[2] + out[3]);
}

static bool solve_cholesky_dense(int32_t dim, double *A, const double *b, double *x) {
    double *L = (double *)glorp_calloc((size_t)(dim * dim), sizeof(double));
    double *y = (double *)glorp_malloc((size_t)dim * sizeof(double));

    for (int32_t i = 0; i < dim; i++) {
        for (int32_t j = 0; j <= i; j++) {
            double s = A[i * dim + j];
            for (int32_t k = 0; k < j; k++) {
                s -= L[i * dim + k] * L[j * dim + k];
            }
            if (i == j) {
                if (s < 1e-12) s = 1e-12;
                L[i * dim + j] = sqrt(s);
            } else {
                L[i * dim + j] = s / L[j * dim + j];
            }
        }
    }

    for (int32_t i = 0; i < dim; i++) {
        double s = b[i];
        for (int32_t k = 0; k < i; k++) s -= L[i * dim + k] * y[k];
        y[i] = s / L[i * dim + i];
    }

    for (int32_t i = dim - 1; i >= 0; i--) {
        double s = y[i];
        for (int32_t k = i + 1; k < dim; k++) s -= L[k * dim + i] * x[k];
        x[i] = s / L[i * dim + i];
    }

    glorp_free(L);
    glorp_free(y);
    return true;
}

static double total_cost(const TebBand &band, double *r_buf, double *w_buf, int32_t *m_out) {
    double min_clr = 0.0;
    int32_t m = evaluate_teb_residuals(band, r_buf, w_buf, &min_clr);
    double c = 0.0;
    for (int32_t i = 0; i < m; i++) {
        c += w_buf[i] * r_buf[i] * r_buf[i];
    }
    if (m_out) *m_out = m;
    return c;
}

void optimize_teb_lm(TebBand &band, int outer_epochs, int inner_lm_iters) {
    static constexpr int32_t MAX_M = 512;
    static constexpr int32_t MAX_D = MAX_TEB_POSES * 4;

    double *r0 = (double *)glorp_malloc((size_t)MAX_M * sizeof(double));
    double *r1 = (double *)glorp_malloc((size_t)MAX_M * sizeof(double));
    double *w0 = (double *)glorp_malloc((size_t)MAX_M * sizeof(double));
    double *w1 = (double *)glorp_malloc((size_t)MAX_M * sizeof(double));
    double *J = (double *)glorp_malloc((size_t)(MAX_M * MAX_D) * sizeof(double));
    double *H = (double *)glorp_malloc((size_t)(MAX_D * MAX_D) * sizeof(double));
    double *g = (double *)glorp_malloc((size_t)MAX_D * sizeof(double));
    double *dx = (double *)glorp_malloc((size_t)MAX_D * sizeof(double));

    for (int epoch = 0; epoch < outer_epochs; epoch++) {
        teb_auto_resize(band);

        const int32_t n = band.n_poses;
        const int32_t n_int = n - 2;       /* free interior poses: 1 .. n-2 */
        const int32_t n_dt = n - 1;        /* free dt: 0 .. n-2 */
        const int32_t dim = n_int * 3 + n_dt;

        double lambda = 1e-2;
        TebBand scratch = band;

        for (int iter = 0; iter < inner_lm_iters; iter++) {
            int32_t m = 0;
            double cur_cost = total_cost(band, r0, w0, &m);

            /* Assemble Jacobian J (m x dim) via sparse-local finite differences */
            const double eps = 1e-5;
            for (int32_t col = 0; col < dim; col++) {
                scratch = band;
                if (col < n_int * 3) {
                    int32_t pidx = 1 + col / 3;
                    int32_t comp = col % 3;
                    if (comp == 0) scratch.poses[pidx].x += eps;
                    else if (comp == 1) scratch.poses[pidx].y += eps;
                    else scratch.poses[pidx].theta = wrap_angle(scratch.poses[pidx].theta + eps);
                } else {
                    int32_t didx = col - n_int * 3;
                    scratch.dt[didx] += eps;
                }
                double dummy_clr = 0.0;
                evaluate_teb_residuals(scratch, r1, w1, &dummy_clr);
                for (int32_t row = 0; row < m; row++) {
                    J[row * dim + col] = (r1[row] - r0[row]) / eps;
                }
            }

            /* Normal equations H = J^T W J + lambda I, g = -J^T W r0 */
            for (int32_t i = 0; i < dim; i++) {
                g[i] = 0.0;
                for (int32_t j = 0; j < dim; j++) H[i * dim + j] = 0.0;
            }

            for (int32_t row = 0; row < m; row++) {
                double wr = w0[row];
                const double *Jr = &J[row * dim];
                double r_val = r0[row];
                for (int32_t i = 0; i < dim; i++) {
                    double wji = wr * Jr[i];
                    if (wji == 0.0) continue;
                    g[i] -= wji * r_val;
                    for (int32_t j = 0; j <= i; j++) {
                        H[i * dim + j] += wji * Jr[j];
                    }
                }
            }
            for (int32_t i = 0; i < dim; i++) {
                for (int32_t j = i + 1; j < dim; j++) H[i * dim + j] = H[j * dim + i];
                H[i * dim + i] += lambda;
            }

            solve_cholesky_dense(dim, H, g, dx);

            /* Apply candidate step with trust-region clamping */
            scratch = band;
            float probe[4] = {0, 0, 0, 0};
            for (int32_t i = 0; i < n_int; i++) {
                double ux = dx[i * 3 + 0];
                double uy = dx[i * 3 + 1];
                double ut = dx[i * 3 + 2];
                if (ux > 0.35) ux = 0.35; else if (ux < -0.35) ux = -0.35;
                if (uy > 0.35) uy = 0.35; else if (uy < -0.35) uy = -0.35;
                if (ut > 0.40) ut = 0.40; else if (ut < -0.40) ut = -0.40;
                scratch.poses[1 + i].x += ux;
                scratch.poses[1 + i].y += uy;
                scratch.poses[1 + i].theta = wrap_angle(scratch.poses[1 + i].theta + ut);
                probe[i & 3] += (float)(ux * ux + uy * uy);
            }
            for (int32_t d = 0; d < n_dt; d++) {
                double udt = dx[n_int * 3 + d];
                if (udt > 0.08) udt = 0.08; else if (udt < -0.08) udt = -0.08;
                scratch.dt[d] += udt;
                if (scratch.dt[d] < 0.06) scratch.dt[d] = 0.06;
            }

            int32_t m_new = 0;
            double new_cost = total_cost(scratch, r1, w1, &m_new);
            if (new_cost < cur_cost) {
                band = scratch;
                lambda *= 0.5;
                if (lambda < 1e-5) lambda = 1e-5;
                if (relaxed_norm2_4(probe) < 1e-8f) break;
            } else {
                lambda *= 4.0;
                if (lambda > 1e4) break;
            }
        }
    }

    glorp_free(r0);
    glorp_free(r1);
    glorp_free(w0);
    glorp_free(w1);
    glorp_free(J);
    glorp_free(H);
    glorp_free(g);
    glorp_free(dx);
}

} // namespace teb
