#include "spiro_simd.h"
#include <math.h>
#include <wasm_simd128.h>

// 4-point Gauss-Legendre quadrature on [-0.5, 0.5] using SIMD128 f64x2 lanes
void spiro_integrate_simd(const double *ks, double *out_x, double *out_y) {
    // 4 Gauss-Legendre nodes on [-0.5, 0.5]
    static const double t_nodes[4] = {
        -0.4305681557970263,
        -0.1699905217924281,
         0.1699905217924281,
         0.4305681557970263
    };
    static const double w_nodes[4] = {
        0.1739274225687269,
        0.3260725774312731,
        0.3260725774312731,
        0.1739274225687269
    };

    const double k0 = ks[0];
    const double k1 = ks[1];
    const double k2 = ks[2];
    const double k3 = ks[3];

    // Evaluate theta(s) = k0*s + 0.5*k1*s^2 + (1/6)*k2*s^3 + (1/24)*k3*s^4
    // across 2 pairs of nodes simultaneously via f64x2 SIMD128
    v128_t vk0 = wasm_f64x2_splat(k0);
    v128_t vk1 = wasm_f64x2_splat(0.5 * k1);
    v128_t vk2 = wasm_f64x2_splat((1.0 / 6.0) * k2);
    v128_t vk3 = wasm_f64x2_splat((1.0 / 24.0) * k3);

    v128_t acc_x = wasm_f64x2_splat(0.0);
    v128_t acc_y = wasm_f64x2_splat(0.0);

    for (int i = 0; i < 4; i += 2) {
        v128_t s = wasm_v128_load(t_nodes + i);
        v128_t w = wasm_v128_load(w_nodes + i);
        // Horner: th = s * (k0 + s * (0.5*k1 + s * ((1/6)*k2 + s * (1/24)*k3)))
        v128_t th = wasm_f64x2_mul(s, wasm_f64x2_add(vk0,
                    wasm_f64x2_mul(s, wasm_f64x2_add(vk1,
                    wasm_f64x2_mul(s, wasm_f64x2_add(vk2, wasm_f64x2_mul(s, vk3)))))));
        double th0 = wasm_f64x2_extract_lane(th, 0);
        double th1 = wasm_f64x2_extract_lane(th, 1);
        v128_t vc = wasm_f64x2_make(cos(th0), cos(th1));
        v128_t vs = wasm_f64x2_make(sin(th0), sin(th1));
        acc_x = wasm_f64x2_add(acc_x, wasm_f64x2_mul(w, vc));
        acc_y = wasm_f64x2_add(acc_y, wasm_f64x2_mul(w, vs));
    }

    *out_x = wasm_f64x2_extract_lane(acc_x, 0) + wasm_f64x2_extract_lane(acc_x, 1);
    *out_y = wasm_f64x2_extract_lane(acc_y, 0) + wasm_f64x2_extract_lane(acc_y, 1);
}

// Evaluate cubic Bezier arc length, integrated bending energy, and quantized f32x4 hash
double spiro_eval_cubic_energy_simd(
    double x0, double y0, double x1, double y1,
    double x2, double y2, double x3, double y3,
    double *out_len, uint32_t *out_qhash
) {
    v128_t vp0 = wasm_f64x2_make(x0, y0);
    v128_t vp1 = wasm_f64x2_make(x1, y1);
    v128_t vp2 = wasm_f64x2_make(x2, y2);
    v128_t vp3 = wasm_f64x2_make(x3, y3);

    double prev_x = x0;
    double prev_y = y0;
    double prev_tx = 0.0, prev_ty = 0.0;
    double total_len = 0.0;
    double total_energy = 0.0;
    uint32_t qh = 2166136261u;

    const int STEPS = 8;
    for (int s = 1; s <= STEPS; ++s) {
        double t = (double)s / (double)STEPS;
        double u = 1.0 - t;
        v128_t b0 = wasm_f64x2_splat(u * u * u);
        v128_t b1 = wasm_f64x2_splat(3.0 * u * u * t);
        v128_t b2 = wasm_f64x2_splat(3.0 * u * t * t);
        v128_t b3 = wasm_f64x2_splat(t * t * t);

        v128_t pt = wasm_f64x2_add(
            wasm_f64x2_add(wasm_f64x2_mul(vp0, b0), wasm_f64x2_mul(vp1, b1)),
            wasm_f64x2_add(wasm_f64x2_mul(vp2, b2), wasm_f64x2_mul(vp3, b3))
        );
        double px = wasm_f64x2_extract_lane(pt, 0);
        double py = wasm_f64x2_extract_lane(pt, 1);

        double dx = px - prev_x;
        double dy = py - prev_y;
        double seg_len = __builtin_sqrt(dx * dx + dy * dy);
        total_len += seg_len;
        if (seg_len > 1e-9) {
            double tx = dx / seg_len;
            double ty = dy / seg_len;
            if (s > 1) {
                double dth = (tx - prev_tx) * (tx - prev_tx) + (ty - prev_ty) * (ty - prev_ty);
                total_energy += dth / seg_len;
            }
            prev_tx = tx;
            prev_ty = ty;
        }
        prev_x = px;
        prev_y = py;

        // Quantize with saturating float-to-int SIMD128
        v128_t qf = wasm_f32x4_make((float)(px * 16.0), (float)(py * 16.0), (float)(seg_len * 64.0), 0.0f);
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(qf);
        qh = (qh ^ (uint32_t)wasm_i32x4_extract_lane(qi, 0)) * 16777619u;
        qh = (qh ^ (uint32_t)wasm_i32x4_extract_lane(qi, 1)) * 16777619u;
        qh = (qh ^ (uint32_t)wasm_i32x4_extract_lane(qi, 2)) * 16777619u;
    }

    *out_len = total_len;
    *out_qhash = qh;
    return total_energy;
}

double spiro_hypot(double x, double y) { return __builtin_sqrt(x * x + y * y); }
double spiro_atan2(double y, double x) { return atan2(y, x); }
double spiro_sin(double x) { return sin(x); }
double spiro_cos(double x) { return cos(x); }
double spiro_fabs(double x) { return __builtin_fabs(x); }
double spiro_sqrt(double x) { return __builtin_sqrt(x); }
double spiro_fmod(double x, double y) { return fmod(x, y); }
