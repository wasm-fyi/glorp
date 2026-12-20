#include "tps.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace tps {

static inline double tps_kernel_r2(double r2) {
    if (r2 <= 1e-24) return 0.0;
    /* phi(r) = r^2 * ln(r) = 0.5 * r^2 * ln(r^2) */
    return 0.5 * r2 * log(r2);
}

TpsModel fit_tps(const Site *sites, int32_t n, double regularization_lambda) {
    int32_t dim = n + 3;
    int32_t stride = (dim + 1) & ~1; /* even stride for 16-byte SIMD alignment */
    int32_t n_pad = (n + 1) & ~1;

    TpsModel model{};
    model.n = n;
    model.stride = stride;
    model.sx = static_cast<double *>(glorp_calloc(static_cast<size_t>(n_pad), sizeof(double)));
    model.sy = static_cast<double *>(glorp_calloc(static_cast<size_t>(n_pad), sizeof(double)));
    model.weights = static_cast<double *>(glorp_calloc(static_cast<size_t>(n_pad), sizeof(double)));

    double *A = static_cast<double *>(glorp_calloc(static_cast<size_t>(dim) * stride, sizeof(double)));
    double *A_copy = static_cast<double *>(glorp_calloc(static_cast<size_t>(dim) * stride, sizeof(double)));
    double *b = static_cast<double *>(glorp_calloc(static_cast<size_t>(stride), sizeof(double)));
    double *b_copy = static_cast<double *>(glorp_calloc(static_cast<size_t>(stride), sizeof(double)));
    double *sol = static_cast<double *>(glorp_calloc(static_cast<size_t>(stride), sizeof(double)));

    for (int32_t i = 0; i < n; i++) {
        model.sx[i] = sites[i].x;
        model.sy[i] = sites[i].y;
        b[i] = sites[i].z;
    }

    /* Assemble symmetric kernel block K + lambda*I */
    for (int32_t i = 0; i < n; i++) {
        double xi = sites[i].x;
        double yi = sites[i].y;
        A[(size_t)i * stride + i] = regularization_lambda;
        for (int32_t j = i + 1; j < n; j++) {
            double dx = xi - sites[j].x;
            double dy = yi - sites[j].y;
            double k_val = tps_kernel_r2(dx * dx + dy * dy);
            A[(size_t)i * stride + j] = k_val;
            A[(size_t)j * stride + i] = k_val;
        }
        /* Polynomial tail P = [1, x, y] */
        A[(size_t)i * stride + n + 0] = 1.0;
        A[(size_t)i * stride + n + 1] = xi;
        A[(size_t)i * stride + n + 2] = yi;

        A[(size_t)(n + 0) * stride + i] = 1.0;
        A[(size_t)(n + 1) * stride + i] = xi;
        A[(size_t)(n + 2) * stride + i] = yi;
    }

    memcpy(A_copy, A, static_cast<size_t>(dim) * stride * sizeof(double));
    memcpy(b_copy, b, static_cast<size_t>(stride) * sizeof(double));

    bool ok = lu_solve_simd(A, b, sol, dim, stride);
    if (!ok) {
        model.solve_residual_inf = 1e9;
        return model;
    }

    model.solve_residual_inf = verify_residual_inf(A_copy, sol, b_copy, dim, stride);

    for (int32_t i = 0; i < n; i++) {
        model.weights[i] = sol[i];
    }
    model.poly[0] = sol[n + 0];
    model.poly[1] = sol[n + 1];
    model.poly[2] = sol[n + 2];

    /* Compute TPS bending energy J(f) = w^T K w using original matrix */
    double energy = 0.0;
    for (int32_t i = 0; i < n; i++) {
        const double *row = &A_copy[(size_t)i * stride];
        v128_t vacc = wasm_f64x2_splat(0.0);
        int32_t j = 0;
        for (; j + 1 < n; j += 2) {
            v128_t vk = wasm_v128_load(&row[j]);
            v128_t vw = wasm_v128_load(&model.weights[j]);
            vacc = wasm_f64x2_add(vacc, wasm_f64x2_mul(vk, vw));
        }
        double row_kw = wasm_f64x2_extract_lane(vacc, 0) + wasm_f64x2_extract_lane(vacc, 1);
        if (j < n) row_kw += row[j] * model.weights[j];
        row_kw -= regularization_lambda * model.weights[i];
        energy += model.weights[i] * row_kw;
    }
    model.bending_energy = energy;
    return model;
}

double eval_tps_point(const TpsModel &model, double qx, double qy) {
    v128_t vqx = wasm_f64x2_splat(qx);
    v128_t vqy = wasm_f64x2_splat(qy);
    v128_t veps = wasm_f64x2_splat(1e-24);
    double sum = model.poly[0] + model.poly[1] * qx + model.poly[2] * qy;

    int32_t n = model.n;
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vsx = wasm_v128_load(&model.sx[i]);
        v128_t vsy = wasm_v128_load(&model.sy[i]);
        v128_t vdx = wasm_f64x2_sub(vqx, vsx);
        v128_t vdy = wasm_f64x2_sub(vqy, vsy);
        v128_t vr2 = wasm_f64x2_add(wasm_f64x2_mul(vdx, vdx), wasm_f64x2_mul(vdy, vdy));

        double r2_0 = wasm_f64x2_extract_lane(vr2, 0);
        double r2_1 = wasm_f64x2_extract_lane(vr2, 1);
        v128_t vlog = wasm_f64x2_make(
            (r2_0 > 1e-24) ? log(r2_0) : 0.0,
            (r2_1 > 1e-24) ? log(r2_1) : 0.0
        );
        v128_t vphi = wasm_f64x2_mul(wasm_f64x2_splat(0.5), wasm_f64x2_mul(vr2, vlog));
        v128_t vw = wasm_v128_load(&model.weights[i]);
        v128_t vprod = wasm_f64x2_mul(vw, vphi);
        (void)veps;
        sum += wasm_f64x2_extract_lane(vprod, 0) + wasm_f64x2_extract_lane(vprod, 1);
    }
    if (i < n) {
        double dx = qx - model.sx[i];
        double dy = qy - model.sy[i];
        sum += model.weights[i] * tps_kernel_r2(dx * dx + dy * dy);
    }
    return sum;
}

void eval_tps_grid(const TpsModel &model, int32_t gx, int32_t gy, double x0, double x1, double y0, double y1, double *out_dem) {
    for (int32_t iy = 0; iy < gy; iy++) {
        double ty = (gy > 1) ? static_cast<double>(iy) / static_cast<double>(gy - 1) : 0.0;
        double py = y0 + ty * (y1 - y0);
        for (int32_t ix = 0; ix < gx; ix++) {
            double tx = (gx > 1) ? static_cast<double>(ix) / static_cast<double>(gx - 1) : 0.0;
            double px = x0 + tx * (x1 - x0);
            out_dem[(size_t)iy * gx + ix] = eval_tps_point(model, px, py);
        }
    }
}

} // namespace tps
