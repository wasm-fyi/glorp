#include "lm.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static double simd_dot(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

static int cholesky_solve(const double *A, const double *b, double *L, double *y, double *x, int n) {
    for (int i = 0; i < n; i++) {
        for (int j = 0; j <= i; j++) {
            double s = A[i * n + j];
            const double *Li = L + i * n;
            const double *Lj = L + j * n;
            v128_t vacc = wasm_f64x2_splat(0.0);
            int k = 0;
            for (; k + 2 <= j; k += 2) {
                v128_t vi = wasm_v128_load(Li + k);
                v128_t vj = wasm_v128_load(Lj + k);
                vacc = wasm_f64x2_add(vacc, wasm_f64x2_mul(vi, vj));
            }
            s -= wasm_f64x2_extract_lane(vacc, 0) + wasm_f64x2_extract_lane(vacc, 1);
            for (; k < j; k++) {
                s -= Li[k] * Lj[k];
            }
            if (i == j) {
                if (s <= 1e-18 || !isfinite(s)) return 0;
                L[i * n + i] = sqrt(s);
            } else {
                L[i * n + j] = s / L[j * n + j];
            }
        }
    }
    // Forward substitution L * y = b
    for (int i = 0; i < n; i++) {
        double s = b[i] - simd_dot(L + i * n, y, i);
        y[i] = s / L[i * n + i];
    }
    // Back substitution L^T * x = y
    for (int i = n - 1; i >= 0; i--) {
        double s = y[i];
        for (int j = i + 1; j < n; j++) {
            s -= L[j * n + i] * x[j];
        }
        x[i] = s / L[i * n + i];
    }
    return 1;
}

lm_result_t lm_solve(
    const void *ctx,
    lm_eval_fn eval,
    double *x,
    int p,
    int m,
    int max_iters,
    double tol_grad,
    double tol_step
) {
    lm_result_t out = {0, 0, 0.0, 0.0, 0.0};

    double *r = (double *)glorp_malloc((size_t)m * sizeof(double));
    double *r_new = (double *)glorp_malloc((size_t)m * sizeof(double));
    double *jac = (double *)glorp_malloc((size_t)m * (size_t)p * sizeof(double));
    double *jtj = (double *)glorp_malloc((size_t)p * (size_t)p * sizeof(double));
    double *A = (double *)glorp_malloc((size_t)p * (size_t)p * sizeof(double));
    double *L = (double *)glorp_malloc((size_t)p * (size_t)p * sizeof(double));
    double *g = (double *)glorp_malloc((size_t)p * sizeof(double));
    double *rhs = (double *)glorp_malloc((size_t)p * sizeof(double));
    double *diag_scale = (double *)glorp_malloc((size_t)p * sizeof(double));
    double *y_tmp = (double *)glorp_malloc((size_t)p * sizeof(double));
    double *delta = (double *)glorp_malloc((size_t)p * sizeof(double));
    double *x_new = (double *)glorp_malloc((size_t)p * sizeof(double));

    eval(ctx, x, r, jac);
    double cost = 0.5 * simd_dot(r, r, m);
    out.init_cost = cost;

    double lambda = 1e-3;
    double nu = 2.0;

    for (int iter = 0; iter < max_iters; iter++) {
        out.iters = iter + 1;

        // Form normal equations J^T J and g = J^T r using SIMD128 column dots
        for (int j = 0; j < p; j++) {
            const double *cj = jac + (size_t)j * (size_t)m;
            g[j] = simd_dot(cj, r, m);
            for (int k = 0; k <= j; k++) {
                const double *ck = jac + (size_t)k * (size_t)m;
                double v = simd_dot(cj, ck, m);
                jtj[j * p + k] = v;
                jtj[k * p + j] = v;
            }
        }

        double max_g = 0.0;
        double max_diag = 0.0;
        for (int j = 0; j < p; j++) {
            double ag = fabs(g[j]);
            if (ag > max_g) max_g = ag;
            double d = jtj[j * p + j];
            if (d > max_diag) max_diag = d;
        }
        out.final_grad_inf = max_g;
        if (iter == 0 && max_diag > 0.0) {
            lambda = 1e-3 * max_diag;
        }
        if (max_g <= tol_grad) {
            break;
        }

        for (int j = 0; j < p; j++) {
            double d = jtj[j * p + j];
            diag_scale[j] = d > 1e-6 ? d : 1e-6;
            rhs[j] = -g[j];
        }

        int step_done = 0;
        for (int damp_try = 0; damp_try < 12; damp_try++) {
            for (int i = 0; i < p * p; i++) A[i] = jtj[i];
            for (int j = 0; j < p; j++) {
                A[j * p + j] += lambda * diag_scale[j];
            }

            if (!cholesky_solve(A, rhs, L, y_tmp, delta, p)) {
                lambda *= nu;
                nu *= 2.0;
                continue;
            }

            double step_sq = simd_dot(delta, delta, p);
            double x_sq = simd_dot(x, x, p);
            if (sqrt(step_sq) <= tol_step * (sqrt(x_sq) + tol_step)) {
                step_done = 1;
                break;
            }

            for (int j = 0; j < p; j++) {
                x_new[j] = x[j] + delta[j];
            }
            eval(ctx, x_new, r_new, NULL);
            double new_cost = 0.5 * simd_dot(r_new, r_new, m);

            // Predicted reduction: 0.5 * delta^T * (lambda * D * delta - g)
            double pred_red = 0.0;
            for (int j = 0; j < p; j++) {
                pred_red += delta[j] * (lambda * diag_scale[j] * delta[j] - g[j]);
            }
            pred_red *= 0.5;
            double act_red = cost - new_cost;

            if (pred_red > 0.0 && act_red > 0.0) {
                double rho = act_red / pred_red;
                for (int j = 0; j < p; j++) x[j] = x_new[j];
                cost = new_cost;
                out.accepted_steps++;

                double t = 2.0 * rho - 1.0;
                double factor = 1.0 - t * t * t;
                if (factor < 1.0 / 3.0) factor = 1.0 / 3.0;
                lambda *= factor;
                if (lambda < 1e-12) lambda = 1e-12;
                nu = 2.0;

                eval(ctx, x, r, jac);
                step_done = 2;
                break;
            } else {
                lambda *= nu;
                nu *= 2.0;
            }
        }

        if (step_done == 1) {
            break;
        }
        if (step_done == 0) {
            break;
        }
    }

    out.final_cost = cost;
    glorp_free(x_new);
    glorp_free(delta);
    glorp_free(y_tmp);
    glorp_free(diag_scale);
    glorp_free(rhs);
    glorp_free(g);
    glorp_free(L);
    glorp_free(A);
    glorp_free(jtj);
    glorp_free(jac);
    glorp_free(r_new);
    glorp_free(r);
    return out;
}

uint64_t lm_simd_hash_params(const double *x, int p, uint64_t h) {
    v128_t scale = wasm_f32x4_splat(10000.0f);
    int i = 0;
    for (; i + 4 <= p; i += 4) {
        v128_t vf = wasm_f32x4_make(
            (float)x[i + 0],
            (float)x[i + 1],
            (float)x[i + 2],
            (float)x[i + 3]
        );
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vf, scale));
        int32_t lanes[4];
        wasm_v128_store(lanes, qi);
        for (int k = 0; k < 4; k++) {
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)lanes[k]);
        }
    }
    for (; i < p; i++) {
        v128_t vf = wasm_f32x4_splat((float)x[i]);
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vf, scale));
        int32_t v = wasm_i32x4_extract_lane(qi, 0);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)v);
    }
    return h;
}
